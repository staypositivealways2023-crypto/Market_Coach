"""AnalystMemoryWriter — lightweight post-query memory extraction.

Runs as a FastAPI BackgroundTask after every successful analyst query.
Does NOT call any LLM — uses keyword matching only, so it's fast and cheap.

What it stores:
  ChromaDB trade_history    — symbol + direction + coaching snippet
  ChromaDB watchlist_patterns — symbol interest signal
  Firestore topic_progress  — per-topic mention counts + levels
  Firestore lesson_suggestions — when a topic first reaches "familiar" (count == 3)

Returns: Optional[str] — lesson_id if a new lesson was just triggered, else None
"""

from __future__ import annotations

import logging
from typing import Optional

logger = logging.getLogger(__name__)

# ── Topic keyword map ─────────────────────────────────────────────────────────

TOPIC_KEYWORDS: dict[str, list[str]] = {
    "rsi":                ["rsi", "relative strength index", "overbought", "oversold"],
    "macd":               ["macd", "moving average convergence", "histogram", "signal line"],
    "bollinger_bands":    ["bollinger", "bb bands", "bandwidth", "%b", "upper band", "lower band"],
    "support_resistance": ["support", "resistance", "key level", "s/r", "pivot"],
    "moving_averages":    ["sma", "ema", "200-day", "50-day", "moving average", "golden cross", "death cross"],
    "volume":             ["volume", "obv", "on-balance", "accumulation", "distribution"],
    "momentum":           ["momentum", "roc", "rate of change", "velocity"],
    "dcf":                ["dcf", "discounted cash flow", "intrinsic value", "fair value"],
    "fundamentals":       ["p/e", "pe ratio", "earnings", "revenue", "margin", "roe", "wacc"],
    "options":            ["options", "calls", "puts", "strike", "expiry", "implied volatility", "theta"],
    "risk_management":    ["stop-loss", "stop loss", "position size", "risk/reward", "atr", "drawdown"],
    "candlestick":        ["candlestick", "doji", "engulfing", "hammer", "shooting star", "harami"],
}

# Lesson IDs mapped to topics (matches Firestore lessons collection)
LESSON_MAP: dict[str, str] = {
    "rsi":                "lesson_rsi_deep_dive",
    "macd":               "lesson_macd_mastery",
    "bollinger_bands":    "lesson_bollinger_bands",
    "support_resistance": "lesson_key_levels",
    "moving_averages":    "lesson_moving_averages",
    "volume":             "lesson_volume_analysis",
    "dcf":                "lesson_dcf_valuation",
    "fundamentals":       "lesson_fundamental_analysis",
    "options":            "lesson_options_basics",
    "risk_management":    "lesson_risk_management",
    "candlestick":        "lesson_candlestick_patterns",
}

# Topic experience levels by mention count
def _count_to_level(count: int) -> str:
    if count < 3:   return "new"
    if count < 8:   return "familiar"
    if count < 20:  return "proficient"
    return "advanced"


def _get_db():
    try:
        import firebase_admin
        import firebase_admin.firestore
        if not firebase_admin._apps:
            from app.services.voice_auth_service import _try_init_firebase_admin
            _try_init_firebase_admin()
        return firebase_admin.firestore.client()
    except Exception as exc:
        logger.warning("[memory_writer] Firestore unavailable: %s", exc)
        return None


async def run(
    uid: str,
    symbol: Optional[str],
    intent: str,
    user_message: str,
    coach_response: str,
    reasoning_answer: str,
    direction: str,
    verification_score: float,
) -> Optional[str]:
    """
    Main entry point. Returns lesson_id if a new milestone was just triggered.
    Never raises — all errors are logged and swallowed.

    Layer 3 addition: also appends a delta note to users/{uid}/uip/current
    so the next UIP rebuild incorporates this analysis in its delta_notes.
    """
    import asyncio

    try:
        tasks = [
            _store_trade_history(uid, symbol, direction, coach_response),
            _store_watchlist_pattern(uid, symbol, user_message),
            _update_topic_progress(uid, reasoning_answer, coach_response),
            _append_uip_delta(uid, symbol, direction),
        ]
        results = await asyncio.gather(*tasks, return_exceptions=True)

        # _update_topic_progress returns Optional[str] (the lesson_id)
        topic_result = results[2]
        if isinstance(topic_result, str):
            return topic_result
        return None

    except Exception as exc:
        logger.error("[memory_writer] Unexpected error uid=%s: %s", uid, exc)
        return None


# ── ChromaDB writers ──────────────────────────────────────────────────────────

async def _store_trade_history(
    uid: str,
    symbol: Optional[str],
    direction: str,
    coach_response: str,
) -> None:
    if not symbol:
        return
    try:
        import asyncio
        from app.services.chroma_memory_service import ChromaMemoryService
        chroma = ChromaMemoryService()
        snippet = coach_response[:300] if coach_response else ""
        text = f"{symbol} analysis: {direction}. {snippet}"
        await asyncio.get_event_loop().run_in_executor(
            None, lambda: chroma.store(uid, text, category="trade_history", symbol=symbol)
        )
        logger.debug("[memory_writer] trade_history stored uid=%s sym=%s", uid, symbol)
    except Exception as exc:
        logger.warning("[memory_writer] trade_history write failed uid=%s: %s", uid, exc)


async def _store_watchlist_pattern(
    uid: str,
    symbol: Optional[str],
    user_message: str,
) -> None:
    if not symbol:
        return
    try:
        import asyncio
        from app.services.chroma_memory_service import ChromaMemoryService
        chroma = ChromaMemoryService()
        text = f"User asked about {symbol}. Message: {user_message[:150]}"
        await asyncio.get_event_loop().run_in_executor(
            None, lambda: chroma.store(uid, text, category="watchlist_patterns", symbol=symbol)
        )
    except Exception as exc:
        logger.warning("[memory_writer] watchlist_patterns write failed uid=%s: %s", uid, exc)


# ── UIP delta writer ─────────────────────────────────────────────────────────

async def _append_uip_delta(
    uid: str,
    symbol: Optional[str],
    direction: str,
) -> None:
    """Layer 3: append a delta note to users/{uid}/uip/current after each run.

    The note is a lightweight timestamped string picked up by the next daily
    UIP rebuild. Never raises — failure is non-fatal.
    """
    if not symbol:
        return
    try:
        import asyncio
        from datetime import datetime, timezone
        from app.services.uip_service import uip_service

        now = datetime.now(timezone.utc).strftime("%Y-%m-%d")
        note = f"{now}: Ran {symbol} analysis. Direction: {direction}. Outcome: pending."
        await uip_service.append_delta(uid, note)
        logger.debug("[memory_writer] UIP delta appended uid=%s sym=%s", uid, symbol)
    except Exception as exc:
        logger.warning("[memory_writer] UIP delta write failed uid=%s: %s", uid, exc)


# ── Topic progress ────────────────────────────────────────────────────────────

async def _update_topic_progress(
    uid: str,
    reasoning_answer: str,
    coach_response: str,
) -> Optional[str]:
    """
    Detect topics, update Firestore counts, and return a lesson_id if a new
    milestone (count==3, first "familiar") was reached.
    """
    db = _get_db()
    if db is None:
        return None

    text = (reasoning_answer + " " + coach_response).lower()
    mentioned = [
        topic for topic, keywords in TOPIC_KEYWORDS.items()
        if any(kw in text for kw in keywords)
    ]
    if not mentioned:
        return None

    import asyncio
    from google.cloud.firestore import SERVER_TIMESTAMP

    triggered_lesson: Optional[str] = None

    def _sync_update():
        nonlocal triggered_lesson
        for topic in mentioned:
            ref = (
                db.collection("users")
                .document(uid)
                .collection("topic_progress")
                .document(topic)
            )
            snap = ref.get()
            existing = snap.to_dict() if snap.exists else {}
            old_count = existing.get("count", 0)
            new_count = old_count + 1
            level = _count_to_level(new_count)
            ref.set(
                {"topic": topic, "count": new_count, "level": level, "last_seen_at": SERVER_TIMESTAMP},
                merge=True,
            )
            # First time reaching "familiar" → store a lesson suggestion
            if new_count == 3 and topic in LESSON_MAP:
                lesson_id = LESSON_MAP[topic]
                sug_ref = (
                    db.collection("users")
                    .document(uid)
                    .collection("lesson_suggestions")
                    .document(topic)
                )
                sug_ref.set(
                    {"topic": topic, "lesson_id": lesson_id, "triggered_at": SERVER_TIMESTAMP},
                    merge=True,
                )
                logger.info(
                    "[memory_writer] Lesson suggestion triggered uid=%s topic=%s lesson=%s",
                    uid, topic, lesson_id,
                )
                if triggered_lesson is None:
                    triggered_lesson = lesson_id

    try:
        await asyncio.get_event_loop().run_in_executor(None, _sync_update)
        return triggered_lesson
    except Exception as exc:
        logger.warning("[memory_writer] topic_progress update failed uid=%s: %s", uid, exc)
        return None
