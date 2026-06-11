"""AccuracyService — aggregate analyst signal outcomes into accuracy metrics.

Public API:
  get_accuracy_report(user_id, symbol, intent, horizon, days_back) → AccuracyReport
  snapshot()  →  None  (daily job: compute & store global reports)
"""

from __future__ import annotations

import logging
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from typing import Optional

from app.models.accuracy import AccuracyReport, ScenarioCalibration, SymbolAccuracy
from app.models.signal_log import OutcomeRecord, SignalLog
from app.services.signal_log_service import signal_log_service

logger = logging.getLogger(__name__)


# ── Core aggregation ──────────────────────────────────────────────────────────

def _safe_mean(values: list[float]) -> Optional[float]:
    return round(sum(values) / len(values), 4) if values else None


def _calibration(
    predicted_pcts: list[float],
    hit_flags: list[bool],
) -> Optional[ScenarioCalibration]:
    if not predicted_pcts or not hit_flags:
        return None
    avg_pred = sum(predicted_pcts) / len(predicted_pcts)
    actual_hit = sum(1 for h in hit_flags if h) / len(hit_flags)
    return ScenarioCalibration(
        avg_predicted_pct=round(avg_pred, 2),
        actual_hit_rate=round(actual_hit, 4),
        calibration_error=round(abs(avg_pred / 100.0 - actual_hit), 4),
    )


def _compute_report(
    signals: list[SignalLog],
    outcomes_map: dict[str, OutcomeRecord],   # signal_id → OutcomeRecord
    horizon: str,
    days_back: int,
    cutoff_7d: datetime,
) -> AccuracyReport:
    """Build an AccuracyReport from pre-fetched signals and their outcomes."""

    now = datetime.now(timezone.utc)

    signals_with_outcome = [s for s in signals if s.signal_id in outcomes_map]

    # ── Overall metrics ───────────────────────────────────────────────────────
    dir_hits: list[bool] = []
    bull_hits: list[bool] = []
    base_hits: list[bool] = []
    bear_hits: list[bool] = []
    returns: list[float] = []
    v_scores: list[float] = []

    bull_preds: list[float] = []
    base_preds: list[float] = []
    bear_preds: list[float] = []

    dir_7d: list[bool] = []

    for sig in signals:
        v_scores.append(sig.verification_score)

        oc = outcomes_map.get(sig.signal_id)
        if oc is None:
            continue

        dir_hits.append(oc.directional_hit)
        bull_hits.append(oc.bull_target_hit)
        base_hits.append(oc.base_target_hit)
        bear_hits.append(oc.bear_target_hit)
        returns.append(oc.actual_return_pct)

        if sig.bull_probability is not None:
            bull_preds.append(sig.bull_probability * 100)
        if sig.base_probability is not None:
            base_preds.append(sig.base_probability * 100)
        if sig.bear_probability is not None:
            bear_preds.append(sig.bear_probability * 100)

        ts = sig.timestamp
        if ts.tzinfo is None:
            ts = ts.replace(tzinfo=timezone.utc)
        if ts >= cutoff_7d:
            dir_7d.append(oc.directional_hit)

    # ── By-intent breakdown ───────────────────────────────────────────────────
    by_intent_signals: dict[str, list[SignalLog]] = defaultdict(list)
    for sig in signals:
        by_intent_signals[sig.intent].append(sig)

    by_intent: dict[str, AccuracyReport] = {}
    for intent, intent_sigs in by_intent_signals.items():
        intent_outcomes = {
            s.signal_id: outcomes_map[s.signal_id]
            for s in intent_sigs
            if s.signal_id in outcomes_map
        }
        by_intent[intent] = _compute_report(
            intent_sigs, intent_outcomes, horizon, days_back, cutoff_7d
        )

    # ── By-symbol top 10 ─────────────────────────────────────────────────────
    sym_data: dict[str, dict] = defaultdict(lambda: {"hits": [], "returns": []})
    for sig in signals:
        oc = outcomes_map.get(sig.signal_id)
        if oc:
            sym_data[sig.symbol]["hits"].append(oc.directional_hit)
            sym_data[sig.symbol]["returns"].append(oc.actual_return_pct)

    by_symbol = sorted(
        [
            SymbolAccuracy(
                symbol=sym,
                signal_count=len(data["hits"]),
                directional_accuracy=round(
                    sum(1 for h in data["hits"] if h) / len(data["hits"]), 4
                ) if data["hits"] else 0.0,
                avg_return_pct=round(
                    sum(data["returns"]) / len(data["returns"]), 4
                ) if data["returns"] else 0.0,
            )
            for sym, data in sym_data.items()
        ],
        key=lambda x: x.signal_count,
        reverse=True,
    )[:10]

    return AccuracyReport(
        horizon=horizon,
        days_back=days_back,
        total_signals=len(signals),
        signals_with_outcome=len(signals_with_outcome),
        directional_accuracy=_safe_mean([1.0 if h else 0.0 for h in dir_hits]),
        bull_target_hit_rate=_safe_mean([1.0 if h else 0.0 for h in bull_hits]),
        base_target_hit_rate=_safe_mean([1.0 if h else 0.0 for h in base_hits]),
        bear_target_hit_rate=_safe_mean([1.0 if h else 0.0 for h in bear_hits]),
        avg_actual_return_pct=_safe_mean(returns),
        avg_verification_score=round(sum(v_scores) / len(v_scores), 4) if v_scores else 0.0,
        bull_calibration=_calibration(bull_preds, bull_hits),
        base_calibration=_calibration(base_preds, base_hits),
        bear_calibration=_calibration(bear_preds, bear_hits),
        by_intent=by_intent,
        by_symbol=by_symbol,
        rolling_7d_directional=_safe_mean([1.0 if h else 0.0 for h in dir_7d]),
        computed_at=now,
    )


# ── Service class ─────────────────────────────────────────────────────────────

class AccuracyService:

    async def get_accuracy_report(
        self,
        *,
        user_id: Optional[str] = None,
        symbol: Optional[str] = None,
        intent: Optional[str] = None,
        horizon: str = "5d",
        days_back: int = 30,
    ) -> AccuracyReport:
        """Build and return an AccuracyReport. user_id=None → global (admin)."""

        if user_id:
            signals = await signal_log_service.get_signals_for_user(
                user_id, symbol=symbol, days_back=days_back
            )
        else:
            signals = await signal_log_service.get_all_signals(
                symbol=symbol, intent=intent, days_back=days_back
            )

        if not signals:
            return AccuracyReport(
                horizon=horizon,
                days_back=days_back,
                total_signals=0,
                signals_with_outcome=0,
                computed_at=datetime.now(timezone.utc),
            )

        # Fetch outcomes for all signals concurrently
        import asyncio
        outcomes_list = await asyncio.gather(
            *[signal_log_service.get_outcomes_for_signal(s.signal_id) for s in signals],
            return_exceptions=True,
        )

        # Build signal_id → OutcomeRecord map (for requested horizon only)
        outcomes_map: dict[str, OutcomeRecord] = {}
        for sig, result in zip(signals, outcomes_list):
            if isinstance(result, Exception):
                logger.warning("[accuracy] Outcome fetch error signal=%s: %s", sig.signal_id, result)
                continue
            oc = result.get(horizon)
            if oc:
                outcomes_map[sig.signal_id] = oc

        cutoff_7d = datetime.now(timezone.utc) - timedelta(days=7)
        return _compute_report(signals, outcomes_map, horizon, days_back, cutoff_7d)

    async def snapshot(self) -> None:
        """Daily job: compute global AccuracyReport for each horizon, store in Firestore."""
        try:
            import firebase_admin
            import firebase_admin.firestore
            if not firebase_admin._apps:
                from app.services.voice_auth_service import _try_init_firebase_admin
                _try_init_firebase_admin()
            db = firebase_admin.firestore.client()
        except Exception as exc:
            logger.warning("[accuracy] Snapshot aborted — Firestore unavailable: %s", exc)
            return

        from app.models.signal_log import HORIZONS
        date_str = datetime.now(timezone.utc).strftime("%Y-%m-%d")

        for horizon in HORIZONS:
            try:
                report = await self.get_accuracy_report(horizon=horizon, days_back=90)
                data = report.model_dump()
                data["computed_at"] = report.computed_at.isoformat()
                # Flatten nested AccuracyReports in by_intent
                data["by_intent"] = {
                    k: {**v, "computed_at": v["computed_at"].isoformat() if isinstance(v.get("computed_at"), datetime) else v.get("computed_at")}
                    for k, v in data.get("by_intent", {}).items()
                }
                db.collection("accuracy_snapshots").document(date_str).collection(
                    "horizons"
                ).document(horizon).set(data)
                logger.info("[accuracy] Snapshot stored — date=%s horizon=%s signals=%d",
                            date_str, horizon, report.total_signals)
            except Exception as exc:
                logger.error("[accuracy] Snapshot failed horizon=%s: %s", horizon, exc)


# ── Module-level singleton ────────────────────────────────────────────────────

accuracy_service = AccuracyService()
