"""SignalLogService — write and read analyst signal logs from Firestore.

Collection layout:
  signal_logs/{signal_id}                     → SignalLog document
  signal_logs/{signal_id}/outcomes/{horizon}  → OutcomeRecord document

Public API:
  log_signal(...)             → str   (signal_id)
  get_pending_signals(horizon)→ list[SignalLog]
  save_outcome(...)           → None
  get_signals_for_user(...)   → list[SignalLog]
  get_all_signals(...)        → list[SignalLog]
"""

from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Optional

from app.models.signal_log import (
    HORIZONS,
    HorizonStr,
    OutcomeRecord,
    SignalLog,
)

logger = logging.getLogger(__name__)

# Horizon → timedelta
_HORIZON_DELTA: dict[str, timedelta] = {
    "1d":  timedelta(days=1),
    "5d":  timedelta(days=5),
    "10d": timedelta(days=10),
    "30d": timedelta(days=30),
}


def _get_db():
    """Return Firestore client via firebase_admin (same pattern as voice router)."""
    try:
        import firebase_admin
        import firebase_admin.firestore
        if not firebase_admin._apps:
            from app.services.voice_auth_service import _try_init_firebase_admin
            _try_init_firebase_admin()
        return firebase_admin.firestore.client()
    except Exception as exc:
        logger.warning("[signal_log] Firestore unavailable: %s", exc)
        return None


class SignalLogService:
    """Firestore-backed persistence for analyst signal logs and outcomes."""

    COLLECTION = "signal_logs"

    # ── Write ─────────────────────────────────────────────────────────────────

    async def log_signal(
        self,
        *,
        user_id: str,
        thread_id: Optional[str],
        symbol: str,
        intent: str,
        price_at_signal: float,
        verification_score: float,
        scenario_cards: Optional[dict],
        stop_loss: Optional[float] = None,
        take_profit: Optional[float] = None,
        component_scores: Optional[dict] = None,
    ) -> Optional[str]:
        """Build and persist a SignalLog. Returns signal_id, or None on failure."""
        db = _get_db()
        if db is None:
            logger.warning("[signal_log] Skipping log — Firestore unavailable")
            return None

        try:
            log = SignalLog.from_analyst_response(
                user_id=user_id,
                thread_id=thread_id,
                symbol=symbol,
                intent=intent,
                price_at_signal=price_at_signal,
                verification_score=verification_score,
                scenario_cards=scenario_cards,
                stop_loss=stop_loss,
                take_profit=take_profit,
                component_scores=component_scores,
            )
            db.collection(self.COLLECTION).document(log.signal_id).set(log.to_firestore())
            logger.info(
                "[signal_log] Logged signal %s — %s %s @ %.2f dir=%s",
                log.signal_id, log.intent, log.symbol, price_at_signal, log.direction,
            )
            return log.signal_id
        except Exception as exc:
            logger.error("[signal_log] Failed to log signal: %s", exc)
            return None

    async def save_outcome(self, signal_id: str, outcome: OutcomeRecord) -> None:
        """Persist an OutcomeRecord and update parent SignalLog status."""
        db = _get_db()
        if db is None:
            return

        try:
            # Write the outcome sub-document
            db.collection(self.COLLECTION).document(signal_id).collection(
                "outcomes"
            ).document(outcome.horizon).set(outcome.to_firestore())

            # Check how many horizons are now complete
            outcomes_ref = (
                db.collection(self.COLLECTION)
                .document(signal_id)
                .collection("outcomes")
            )
            completed_horizons = {doc.id for doc in outcomes_ref.stream()}
            all_done = all(h in completed_horizons for h in HORIZONS)

            new_status = "completed" if all_done else "partial"
            db.collection(self.COLLECTION).document(signal_id).update(
                {"status": new_status}
            )
            logger.info(
                "[signal_log] Outcome saved — signal=%s horizon=%s status=%s",
                signal_id, outcome.horizon, new_status,
            )
        except Exception as exc:
            logger.error(
                "[signal_log] Failed to save outcome signal=%s horizon=%s: %s",
                signal_id, outcome.horizon, exc,
            )

    # ── Read ──────────────────────────────────────────────────────────────────

    async def get_pending_signals(self, horizon: HorizonStr) -> list[SignalLog]:
        """Return signals that are old enough for this horizon but don't yet have
        an outcome record for it."""
        db = _get_db()
        if db is None:
            return []

        try:
            delta = _HORIZON_DELTA[horizon]
            cutoff = datetime.now(timezone.utc) - delta

            # Signals created before the cutoff and not yet fully completed
            docs = (
                db.collection(self.COLLECTION)
                .where("status", "in", ["awaiting_outcome", "partial"])
                .stream()
            )

            pending: list[SignalLog] = []
            for doc in docs:
                data = doc.to_dict()
                try:
                    sig = SignalLog.from_firestore(data)
                except Exception as parse_exc:
                    logger.warning("[signal_log] Could not parse signal %s: %s", doc.id, parse_exc)
                    continue

                # Only include signals old enough for this horizon
                ts = sig.timestamp
                if ts.tzinfo is None:
                    ts = ts.replace(tzinfo=timezone.utc)
                if ts > cutoff:
                    continue

                # Skip if we already have an outcome for this horizon
                outcome_doc = (
                    db.collection(self.COLLECTION)
                    .document(sig.signal_id)
                    .collection("outcomes")
                    .document(horizon)
                    .get()
                )
                if outcome_doc.exists:
                    continue

                pending.append(sig)

            logger.info("[signal_log] Found %d pending signals for horizon=%s", len(pending), horizon)
            return pending
        except Exception as exc:
            logger.error("[signal_log] get_pending_signals failed horizon=%s: %s", horizon, exc)
            return []

    async def get_signals_for_user(
        self,
        user_id: str,
        *,
        symbol: Optional[str] = None,
        days_back: int = 30,
    ) -> list[SignalLog]:
        """Fetch signals for a single user, optionally filtered by symbol."""
        db = _get_db()
        if db is None:
            return []

        try:
            cutoff = datetime.now(timezone.utc) - timedelta(days=days_back)
            query = db.collection(self.COLLECTION).where("user_id", "==", user_id)
            if symbol:
                query = query.where("symbol", "==", symbol.upper())

            return self._stream_to_signals(query, cutoff)
        except Exception as exc:
            logger.error("[signal_log] get_signals_for_user failed user=%s: %s", user_id, exc)
            return []

    async def get_all_signals(
        self,
        *,
        symbol: Optional[str] = None,
        intent: Optional[str] = None,
        days_back: int = 30,
    ) -> list[SignalLog]:
        """Global signal query — for admin accuracy endpoint."""
        db = _get_db()
        if db is None:
            return []

        try:
            cutoff = datetime.now(timezone.utc) - timedelta(days=days_back)
            query = db.collection(self.COLLECTION)
            if symbol:
                query = query.where("symbol", "==", symbol.upper())
            if intent:
                query = query.where("intent", "==", intent)

            return self._stream_to_signals(query, cutoff)
        except Exception as exc:
            logger.error("[signal_log] get_all_signals failed: %s", exc)
            return []

    async def get_outcomes_for_signal(
        self, signal_id: str
    ) -> dict[str, OutcomeRecord]:
        """Return all outcome records for a signal keyed by horizon string."""
        db = _get_db()
        if db is None:
            return {}

        try:
            docs = (
                db.collection(self.COLLECTION)
                .document(signal_id)
                .collection("outcomes")
                .stream()
            )
            result: dict[str, OutcomeRecord] = {}
            for doc in docs:
                try:
                    result[doc.id] = OutcomeRecord.from_firestore(doc.to_dict())
                except Exception as e:
                    logger.warning("[signal_log] Bad outcome doc %s: %s", doc.id, e)
            return result
        except Exception as exc:
            logger.error("[signal_log] get_outcomes_for_signal %s: %s", signal_id, exc)
            return {}

    # ── Internal helpers ──────────────────────────────────────────────────────

    def _stream_to_signals(self, query, cutoff: datetime) -> list[SignalLog]:
        """Stream a Firestore query, filter by cutoff, return parsed SignalLogs."""
        result: list[SignalLog] = []
        for doc in query.stream():
            data = doc.to_dict()
            try:
                sig = SignalLog.from_firestore(data)
            except Exception as e:
                logger.warning("[signal_log] Parse error doc=%s: %s", doc.id, e)
                continue
            ts = sig.timestamp
            if ts.tzinfo is None:
                ts = ts.replace(tzinfo=timezone.utc)
            if ts >= cutoff:
                result.append(sig)
        return result


# ── Module-level singleton ────────────────────────────────────────────────────

signal_log_service = SignalLogService()
