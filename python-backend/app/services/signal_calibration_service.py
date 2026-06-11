"""SignalCalibrationService — per-user, per-symbol logistic regression on signal component weights.

Approach (Tiered — Option C from architecture plan):
  - If user has >= 30 outcomes for a symbol: use personal calibration
  - If 10-29 outcomes: use global (all-user) calibration for that symbol
  - If < 10 outcomes: return None (fallback to static defaults in SignalEngine)

Stores calibrated weights in ChromaDB under category "signal_calibration":
  text: "NVDA signal calibration: candle=0.15 rsi=0.31 macd=0.18 ema=0.22 bb=0.09 vol=0.05 (n=47)"
  metadata: { category: "signal_calibration", symbol: "NVDA", uid: uid, n_outcomes: 47 }

Public API:
  calibration_service.calibrate_symbol(uid, symbol)  -> Optional[dict]  (run + store)
  calibration_service.recall_weights(uid, symbol)    -> Optional[dict]  (fast ChromaDB read)
  calibration_service.run_for_user(uid)              -> None  (calibrate all symbols for a user)
"""

from __future__ import annotations

import json
import logging
from collections import defaultdict
from datetime import datetime, timezone, timedelta
from typing import Optional

logger = logging.getLogger(__name__)

_MIN_USER_OUTCOMES = 30   # minimum for personal calibration
_MIN_GLOBAL_OUTCOMES = 10  # minimum for global calibration fallback
_COMPONENTS = ["candle", "rsi", "macd", "ema", "bb", "vol"]
_ANON_IDS = {"anonymous", "dev_user", ""}


def _get_db():
    try:
        import firebase_admin
        import firebase_admin.firestore
        if not firebase_admin._apps:
            from app.services.voice_auth_service import _try_init_firebase_admin
            _try_init_firebase_admin()
        return firebase_admin.firestore.client()
    except Exception as exc:
        logger.warning("[calibration] Firestore unavailable: %s", exc)
        return None


def _softmax_positive(values: list[float]) -> list[float]:
    """Convert arbitrary floats to positive weights that sum to 1.0.

    Uses exp(max(v, 0)) so negative coefficients still contribute positively
    but at a lower weight than positive ones.
    """
    import math
    exps = [math.exp(max(v, 0.0)) for v in values]
    total = sum(exps) or 1.0
    return [e / total for e in exps]


def _fit_logistic(X: list[list[float]], y: list[int]) -> Optional[list[float]]:
    """Fit logistic regression and return feature coefficients.

    Returns None if sklearn is unavailable or fitting fails.
    Coefficients correspond to _COMPONENTS order.
    """
    try:
        from sklearn.linear_model import LogisticRegression
        import numpy as np

        X_arr = np.array(X)
        y_arr = np.array(y)

        # Skip if only one class present (all wins or all losses)
        if len(set(y_arr)) < 2:
            logger.debug("[calibration] Only one class in y — skipping fit")
            return None

        model = LogisticRegression(max_iter=500, C=1.0, solver="lbfgs")
        model.fit(X_arr, y_arr)
        return model.coef_[0].tolist()  # shape (n_features,)
    except Exception as exc:
        logger.warning("[calibration] logistic regression failed: %s", exc)
        return None


def _fetch_signals_with_outcomes(db, uid: Optional[str], symbol: str) -> list[dict]:
    """Fetch signal_logs + 1d outcomes for (uid, symbol) or all users for that symbol.

    If uid is None: fetches all users (global calibration).
    Only includes signals where component_scores are present.
    """
    try:
        cutoff = datetime.now(timezone.utc) - timedelta(days=365)
        query = db.collection("signal_logs").where("symbol", "==", symbol.upper())
        if uid:
            query = query.where("user_id", "==", uid)

        records = []
        for doc in query.stream():
            data = doc.to_dict()
            # Must have component_scores (only available after Layer 2 Phase 1 deployment)
            cs = data.get("component_scores")
            if not cs or not isinstance(cs, dict):
                continue
            # Must have all 6 components
            if not all(k in cs for k in _COMPONENTS):
                continue
            # Fetch 1d outcome
            outcome_doc = (
                db.collection("signal_logs")
                .document(doc.id)
                .collection("outcomes")
                .document("1d")
                .get()
            )
            if not outcome_doc.exists:
                continue
            hit = outcome_doc.to_dict().get("directional_hit", False)
            records.append({
                "component_scores": cs,
                "directional_hit": bool(hit),
            })
        return records
    except Exception as exc:
        logger.warning("[calibration] fetch_signals uid=%s sym=%s: %s", uid, symbol, exc)
        return []


def _weights_from_records(records: list[dict]) -> Optional[dict]:
    """Run logistic regression on records and return calibrated weight dict."""
    if not records:
        return None

    X = [[r["component_scores"].get(c, 0.0) for c in _COMPONENTS] for r in records]
    y = [int(r["directional_hit"]) for r in records]

    coefs = _fit_logistic(X, y)
    if coefs is None:
        return None

    weights = _softmax_positive(coefs)
    return dict(zip(_COMPONENTS, [round(w, 4) for w in weights]))


class SignalCalibrationService:
    """Per-user, per-symbol logistic regression for signal component weights."""

    # ── Public API ────────────────────────────────────────────────────────────

    def calibrate_symbol(self, uid: str, symbol: str) -> Optional[dict]:
        """Calibrate weights for (uid, symbol). Stores result in ChromaDB.

        Returns the calibrated weight dict, or None if insufficient data.
        """
        if uid in _ANON_IDS:
            return None
        db = _get_db()
        if db is None:
            return None

        symbol = symbol.upper()

        # Try personal calibration first
        personal_records = _fetch_signals_with_outcomes(db, uid, symbol)
        if len(personal_records) >= _MIN_USER_OUTCOMES:
            weights = _weights_from_records(personal_records)
            if weights:
                n = len(personal_records)
                self._store(uid, symbol, weights, n, scope="personal")
                logger.info(
                    "[calibration] Personal calibration uid=%s sym=%s n=%d weights=%s",
                    uid, symbol, n, weights,
                )
                return weights

        # Fall back to global (all users) calibration
        global_records = _fetch_signals_with_outcomes(db, None, symbol)
        if len(global_records) >= _MIN_GLOBAL_OUTCOMES:
            weights = _weights_from_records(global_records)
            if weights:
                n = len(global_records)
                self._store(uid, symbol, weights, n, scope="global")
                logger.info(
                    "[calibration] Global calibration uid=%s sym=%s n=%d weights=%s",
                    uid, symbol, n, weights,
                )
                return weights

        logger.debug(
            "[calibration] Insufficient data uid=%s sym=%s personal=%d global=%d",
            uid, symbol, len(personal_records), len(global_records),
        )
        return None

    async def recall_weights(self, uid: str, symbol: str) -> Optional[dict]:
        """Fast ChromaDB read — returns calibrated weights or None if not available.

        Called by the UIP loader node before every analysis. Should be <10ms.
        Declared async so it can be awaited inside asyncio.gather in user_context_loader.
        """
        if uid in _ANON_IDS:
            return None
        try:
            from app.services.chroma_memory_service import ChromaMemoryService
            chroma = ChromaMemoryService()
            col = chroma._collection(uid)
            if col is None:
                return None

            results = col.get(
                where={"$and": [
                    {"category": {"$eq": "signal_calibration"}},
                    {"symbol": {"$eq": symbol.upper()}},
                ]},
                include=["documents", "metadatas"],
            )
            docs = results.get("documents") or []
            metas = results.get("metadatas") or []
            if not docs:
                return None

            # Parse the most recent entry (metadata has n_outcomes for ranking)
            best = None
            best_n = 0
            for doc, meta in zip(docs, metas):
                n = meta.get("n_outcomes", 0)
                if n > best_n:
                    best_n = n
                    best = doc

            if not best:
                return None

            # Parse weight string: "NVDA signal calibration: candle=0.15 rsi=0.31 ..."
            weights = {}
            for component in _COMPONENTS:
                import re
                m = re.search(rf"{component}=([0-9.]+)", best)
                if m:
                    weights[component] = float(m.group(1))
            return weights if len(weights) == len(_COMPONENTS) else None

        except Exception as exc:
            logger.debug("[calibration] recall_weights uid=%s sym=%s: %s", uid, symbol, exc)
            return None

    def run_for_user(self, uid: str) -> None:
        """Calibrate all symbols the user has traded. Called by the daily scheduler."""
        if uid in _ANON_IDS:
            return
        db = _get_db()
        if db is None:
            return
        try:
            # Get all distinct symbols with component_scores
            docs = (
                db.collection("signal_logs")
                .where("user_id", "==", uid)
                .stream()
            )
            symbols = set()
            for doc in docs:
                data = doc.to_dict()
                if data.get("component_scores") and data.get("symbol"):
                    symbols.add(data["symbol"].upper())

            for sym in symbols:
                self.calibrate_symbol(uid, sym)
        except Exception as exc:
            logger.warning("[calibration] run_for_user uid=%s: %s", uid, exc)

    # ── Internal ──────────────────────────────────────────────────────────────

    def _store(self, uid: str, symbol: str, weights: dict, n: int, scope: str) -> None:
        """Store calibrated weights in ChromaDB under signal_calibration category."""
        try:
            from app.services.chroma_memory_service import ChromaMemoryService
            import time

            chroma = ChromaMemoryService()
            col = chroma._collection(uid)
            if col is None:
                return

            # Format: "NVDA signal calibration: candle=0.15 rsi=0.31 macd=0.18 ema=0.22 bb=0.09 vol=0.05 (n=47, scope=personal)"
            weight_str = " ".join(f"{k}={v}" for k, v in weights.items())
            text = f"{symbol} signal calibration: {weight_str} (n={n}, scope={scope})"

            doc_id = f"cal_{uid[:20]}_{symbol}_{scope}"
            col.upsert(
                ids=[doc_id],
                documents=[text],
                metadatas=[{
                    "category": "signal_calibration",
                    "symbol": symbol,
                    "uid": uid,
                    "n_outcomes": n,
                    "scope": scope,
                    "timestamp": int(time.time()),
                }],
            )
            logger.debug("[calibration] Stored uid=%s sym=%s scope=%s n=%d", uid, symbol, scope, n)
        except Exception as exc:
            logger.warning("[calibration] _store failed uid=%s sym=%s: %s", uid, symbol, exc)


# ── Module-level singleton ────────────────────────────────────────────────────

calibration_service = SignalCalibrationService()
