"""Watchlist Pulse Worker — Layer 4 Phase 1.

Scheduled by APScheduler every 15 minutes. Scans every active user's
watchlist, runs a lightweight signal check on each symbol, compares
against the previous snapshot, and writes detected pulse events back
to Firestore so Flutter can surface them proactively.

Firestore layout (writes):
  users/{uid}/watchlist/{symbol}   ← updates `pulse` map in the existing doc

`pulse` map shape:
  {
    "snapshot": {
      "price":           float,
      "change_pct":      float,   # intraday % change
      "signal_label":    str,     # STRONG_BUY | BUY | NEUTRAL | SELL | STRONG_SELL
      "composite_score": float,   # -1.0 → +1.0
      "rsi":             float | None,
      "macd_signal":     str,
      "checked_at":      Timestamp,
    },
    "events": [                   # newest-first, capped at MAX_EVENTS_STORED
      {
        "event_id":   str,
        "event_type": str,        # see _EventType enum
        "severity":   str,        # critical | high | medium | low
        "title":      str,
        "body":       str,
        "from_value": str | None,
        "to_value":   str | None,
        "price":      float,
        "created_at": Timestamp,
        "seen":       bool,       # Flutter marks true once user views it
      }
    ],
    "last_event_at": Timestamp | None,   # for Flutter badge logic
  }

Deduplication:
  Same event_type on the same symbol won't fire again within COOLDOWN_MINUTES
  (stored as `last_{event_type}_at` in the snapshot).
"""

from __future__ import annotations

import asyncio
import logging
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from typing import Optional

logger = logging.getLogger(__name__)

# ── Tunables ──────────────────────────────────────────────────────────────────
MAX_WATCHLIST_PER_USER = 25      # cap to protect API quota
MAX_EVENTS_STORED      = 10      # newest-first ring buffer per symbol
COOLDOWN_MINUTES       = 30      # min gap between same event_type per symbol
PRICE_MOVE_MEDIUM_PCT  = 2.0     # ≥ 2 % → medium severity price event
PRICE_MOVE_HIGH_PCT    = 5.0     # ≥ 5 % → high severity price event
RSI_OVERBOUGHT         = 70.0
RSI_OVERSOLD           = 30.0
RSI_EXTREME_OB         = 75.0    # critical threshold
RSI_EXTREME_OS         = 25.0    # critical threshold

# ── Event types ───────────────────────────────────────────────────────────────
class _ET:
    PRICE_MOVE     = "price_move"
    SIGNAL_FLIP    = "signal_flip"
    RSI_EXTREME    = "rsi_extreme"
    MACD_CROSS     = "macd_cross"
    PATTERN        = "pattern"


# ── Result summary ────────────────────────────────────────────────────────────
@dataclass
class PulseRunSummary:
    users_scanned:  int = 0
    symbols_checked: int = 0
    events_emitted: int = 0
    errors:         list[str] = field(default_factory=list)


# ── Main entry point ──────────────────────────────────────────────────────────

async def run(db, data_fetcher, indicator_svc, signal_engine_inst) -> PulseRunSummary:
    """Scan all active users' watchlists and emit pulse events.

    Args:
        db:                  Firestore client (firebase_admin)
        data_fetcher:        MarketDataFetcher instance
        indicator_svc:       TechnicalIndicatorService instance
        signal_engine_inst:  SignalEngine instance
    """
    summary = PulseRunSummary()
    loop = asyncio.get_event_loop()

    # ── 1. Collect active user UIDs ───────────────────────────────────────────
    def _get_active_uids() -> list[str]:
        try:
            cutoff = datetime.now(timezone.utc) - timedelta(days=14)
            uids: list[str] = []
            for doc in db.collection("users").stream():
                if doc.id in ("anonymous", "dev_user", ""):
                    continue
                data = doc.to_dict() or {}
                last_seen = data.get("last_seen_at")
                if last_seen is None:
                    uids.append(doc.id)
                    continue
                try:
                    if hasattr(last_seen, "ToDatetime"):
                        dt = last_seen.ToDatetime().replace(tzinfo=timezone.utc)
                    elif hasattr(last_seen, "toDatetime"):
                        dt = last_seen.toDatetime().replace(tzinfo=timezone.utc)
                    else:
                        dt = cutoff + timedelta(days=1)  # include if unknown
                    if dt >= cutoff:
                        uids.append(doc.id)
                except Exception:
                    uids.append(doc.id)
            return uids
        except Exception as exc:
            logger.error("[pulse_worker] get_active_uids error: %s", exc)
            return []

    uids = await loop.run_in_executor(None, _get_active_uids)
    summary.users_scanned = len(uids)
    logger.info("[pulse_worker] Scanning %d active users", len(uids))

    for uid in uids:
        try:
            emitted = await _process_user(
                uid, db, loop, data_fetcher, indicator_svc, signal_engine_inst
            )
            summary.symbols_checked += emitted.symbols_checked
            summary.events_emitted  += emitted.events_emitted
            summary.errors.extend(emitted.errors)
        except Exception as exc:
            logger.error("[pulse_worker] user=%s unhandled error: %s", uid, exc)
            summary.errors.append(f"{uid}: {exc}")

    logger.info(
        "[pulse_worker] Done — users=%d symbols=%d events=%d errors=%d",
        summary.users_scanned,
        summary.symbols_checked,
        summary.events_emitted,
        len(summary.errors),
    )
    return summary


# ── Per-user processing ───────────────────────────────────────────────────────

async def _process_user(uid, db, loop, data_fetcher, indicator_svc, signal_engine_inst) -> PulseRunSummary:
    result = PulseRunSummary()

    # Read watchlist symbols
    def _get_watchlist() -> list[dict]:
        try:
            docs = (
                db.collection("users")
                .document(uid)
                .collection("watchlist")
                .limit(MAX_WATCHLIST_PER_USER)
                .stream()
            )
            return [{"id": doc.id, **doc.to_dict()} for doc in docs]
        except Exception as exc:
            logger.warning("[pulse_worker] uid=%s watchlist read error: %s", uid, exc)
            return []

    watchlist = await loop.run_in_executor(None, _get_watchlist)
    if not watchlist:
        return result

    # Process each symbol (sequential — respects API rate limits)
    for item in watchlist:
        symbol = (item.get("symbol") or item.get("id") or "").upper().strip()
        if not symbol:
            continue
        try:
            emitted = await _process_symbol(
                uid, symbol, item, db, loop, data_fetcher, indicator_svc, signal_engine_inst
            )
            result.symbols_checked += 1
            result.events_emitted  += emitted
        except Exception as exc:
            msg = f"{uid}/{symbol}: {exc}"
            logger.warning("[pulse_worker] %s", msg)
            result.errors.append(msg)

        # Yield control between symbols to avoid blocking the event loop
        await asyncio.sleep(0)

    return result


# ── Per-symbol processing ─────────────────────────────────────────────────────

async def _process_symbol(
    uid: str,
    symbol: str,
    watchlist_doc: dict,
    db,
    loop,
    data_fetcher,
    indicator_svc,
    signal_engine_inst,
) -> int:
    """Run signal check for one symbol, detect pulse events, write to Firestore.

    Returns number of events emitted.
    """
    # ── a. Fetch quote ─────────────────────────────────────────────────────────
    quote = await data_fetcher.get_quote(symbol)
    if quote is None:
        logger.debug("[pulse_worker] %s/%s no quote", uid, symbol)
        return 0

    # ── b. Fetch candles (30 daily bars — enough for indicators) ─────────────
    try:
        candles = await data_fetcher.get_candles(symbol, interval="1d", limit=30)
    except Exception as exc:
        logger.debug("[pulse_worker] %s/%s candles error: %s", uid, symbol, exc)
        candles = []

    # ── c. Run indicators + signal engine ────────────────────────────────────
    indicators = None
    computed   = None
    if len(candles) >= 14:
        try:
            indicators = indicator_svc.calculate(candles)
        except Exception as exc:
            logger.debug("[pulse_worker] %s/%s indicators error: %s", uid, symbol, exc)
        if indicators is not None:
            try:
                computed = signal_engine_inst.run(candles, indicators)
            except Exception as exc:
                logger.debug("[pulse_worker] %s/%s signal engine error: %s", uid, symbol, exc)

    # ── d. Build current snapshot ─────────────────────────────────────────────
    now = datetime.now(timezone.utc)
    current = {
        "price":           float(quote.price or 0),
        "change_pct":      float(quote.change_percent or 0),
        "signal_label":    computed.signal_label.value if computed else "NEUTRAL",
        "composite_score": float(computed.composite_score) if computed else 0.0,
        "rsi":             float(indicators.rsi[-1]) if (indicators and indicators.rsi) else None,
        "macd_signal":     computed.indicators.macd_signal if computed else "NEUTRAL",
        "pattern":         computed.candlestick.pattern if computed else None,
        "pattern_signal":  computed.candlestick.signal if computed else "NEUTRAL",
    }

    # ── e. Read previous pulse data from Firestore ────────────────────────────
    def _read_prev() -> dict:
        try:
            doc = (
                db.collection("users")
                .document(uid)
                .collection("watchlist")
                .document(symbol)
                .get()
            )
            if doc.exists:
                return (doc.to_dict() or {}).get("pulse", {})
        except Exception:
            pass
        return {}

    prev_pulse = await loop.run_in_executor(None, _read_prev)
    prev_snap  = prev_pulse.get("snapshot", {})
    prev_events: list[dict] = list(prev_pulse.get("events", []))

    # ── f. Detect pulse events ────────────────────────────────────────────────
    new_events: list[dict] = []

    _detect_price_move(current, prev_snap, now, new_events)
    _detect_signal_flip(current, prev_snap, now, new_events)
    _detect_rsi_extreme(current, prev_snap, now, new_events)
    _detect_macd_cross(current, prev_snap, now, new_events)
    _detect_pattern(current, prev_snap, now, new_events)

    # Apply cooldown deduplication
    cooldown_ts = prev_snap.get("cooldowns", {})
    new_events = [
        e for e in new_events
        if _passes_cooldown(e["event_type"], cooldown_ts, now)
    ]

    # ── g. Write back to Firestore if anything changed ────────────────────────
    if not new_events and not _snapshot_changed(current, prev_snap):
        return 0

    # Merge new events at head, cap ring buffer
    merged_events = new_events + prev_events
    merged_events = merged_events[:MAX_EVENTS_STORED]

    # Update cooldown timestamps for emitted event types
    new_cooldowns = dict(cooldown_ts)
    for e in new_events:
        new_cooldowns[e["event_type"]] = now.isoformat()

    pulse_data = {
        "snapshot": {
            **current,
            "checked_at": now.isoformat(),
            "cooldowns": new_cooldowns,
        },
        "events": merged_events,
        "last_event_at": new_events[0]["created_at"] if new_events else prev_pulse.get("last_event_at"),
    }

    def _write_pulse():
        try:
            db.collection("users").document(uid).collection("watchlist").document(symbol).set(
                {"pulse": pulse_data},
                merge=True,
            )
        except Exception as exc:
            logger.warning("[pulse_worker] write %s/%s failed: %s", uid, symbol, exc)

    await loop.run_in_executor(None, _write_pulse)

    if new_events:
        logger.info(
            "[pulse_worker] %s/%s — %d event(s): %s",
            uid, symbol,
            len(new_events),
            [e["event_type"] for e in new_events],
        )

    return len(new_events)


# ── Detectors ─────────────────────────────────────────────────────────────────

def _detect_price_move(current: dict, prev: dict, now: datetime, out: list) -> None:
    """Emit price_move if |change_pct| or |delta from last snapshot| ≥ threshold."""
    change = abs(current.get("change_pct", 0.0))

    # Also check delta from last stored price
    prev_price = prev.get("price")
    if prev_price and prev_price > 0:
        snap_delta = abs((current["price"] - prev_price) / prev_price * 100)
        change = max(change, snap_delta)

    if change < PRICE_MOVE_MEDIUM_PCT:
        return

    direction = "up" if current.get("change_pct", 0) >= 0 else "down"
    arrow     = "▲" if direction == "up" else "▼"
    severity  = "high" if change >= PRICE_MOVE_HIGH_PCT else "medium"

    out.append(_make_event(
        event_type=_ET.PRICE_MOVE,
        severity=severity,
        title=f"{arrow} {change:.1f}% price move",
        body=f"Price moved {direction} {change:.1f}% to ${current['price']:.2f}",
        from_value=f"{prev_price:.2f}" if prev_price else None,
        to_value=f"{current['price']:.2f}",
        price=current["price"],
        now=now,
    ))


def _detect_signal_flip(current: dict, prev: dict, now: datetime, out: list) -> None:
    """Emit signal_flip when signal_label changes to a different label."""
    prev_label = prev.get("signal_label", "NEUTRAL")
    curr_label = current.get("signal_label", "NEUTRAL")
    if prev_label == curr_label or not prev_label:
        return

    # Only emit if the direction changed meaningfully
    _bullish = {"STRONG_BUY", "BUY"}
    _bearish  = {"STRONG_SELL", "SELL"}
    direction_changed = (
        (prev_label in _bullish and curr_label in _bearish) or
        (prev_label in _bearish  and curr_label in _bullish) or
        ("STRONG" in curr_label)   # any STRONG label flip is worth noting
    )
    if not direction_changed:
        return

    severity = "critical" if "STRONG" in curr_label else "high"
    out.append(_make_event(
        event_type=_ET.SIGNAL_FLIP,
        severity=severity,
        title=f"Signal flipped to {curr_label.replace('_', ' ')}",
        body=(
            f"Signal changed from {prev_label.replace('_', ' ')} "
            f"to {curr_label.replace('_', ' ')} "
            f"(score: {current['composite_score']:+.2f})"
        ),
        from_value=prev_label,
        to_value=curr_label,
        price=current["price"],
        now=now,
    ))


def _detect_rsi_extreme(current: dict, prev: dict, now: datetime, out: list) -> None:
    """Emit rsi_extreme when RSI enters overbought/oversold zone."""
    rsi = current.get("rsi")
    if rsi is None:
        return

    prev_rsi = prev.get("rsi")
    if prev_rsi is None:
        return  # Need a baseline to detect a crossing

    # Oversold crossing (prev above → current below)
    if prev_rsi >= RSI_OVERSOLD and rsi < RSI_OVERSOLD:
        severity = "critical" if rsi < RSI_EXTREME_OS else "high"
        out.append(_make_event(
            event_type=_ET.RSI_EXTREME,
            severity=severity,
            title=f"RSI oversold ({rsi:.0f})",
            body=f"RSI dropped to {rsi:.1f} — potential reversal zone",
            from_value=f"{prev_rsi:.1f}",
            to_value=f"{rsi:.1f}",
            price=current["price"],
            now=now,
        ))
    # Overbought crossing (prev below → current above)
    elif prev_rsi <= RSI_OVERBOUGHT and rsi > RSI_OVERBOUGHT:
        severity = "critical" if rsi > RSI_EXTREME_OB else "medium"
        out.append(_make_event(
            event_type=_ET.RSI_EXTREME,
            severity=severity,
            title=f"RSI overbought ({rsi:.0f})",
            body=f"RSI climbed to {rsi:.1f} — potential pullback zone",
            from_value=f"{prev_rsi:.1f}",
            to_value=f"{rsi:.1f}",
            price=current["price"],
            now=now,
        ))


def _detect_macd_cross(current: dict, prev: dict, now: datetime, out: list) -> None:
    """Emit macd_cross when MACD signal crosses (BULLISH_CROSS or BEARISH_CROSS)."""
    curr_macd = current.get("macd_signal", "NEUTRAL")
    prev_macd = prev.get("macd_signal", "NEUTRAL")
    if curr_macd == prev_macd:
        return

    is_bullish = curr_macd == "BULLISH_CROSS"
    is_bearish = curr_macd == "BEARISH_CROSS"
    if not (is_bullish or is_bearish):
        return

    direction = "bullish" if is_bullish else "bearish"
    out.append(_make_event(
        event_type=_ET.MACD_CROSS,
        severity="medium",
        title=f"MACD {direction} crossover",
        body=f"MACD produced a {direction} signal cross — momentum shifting {direction}",
        from_value=prev_macd,
        to_value=curr_macd,
        price=current["price"],
        now=now,
    ))


def _detect_pattern(current: dict, prev: dict, now: datetime, out: list) -> None:
    """Emit pattern if a non-NEUTRAL candlestick pattern fired that wasn't there before."""
    pattern = current.get("pattern")
    pattern_sig = current.get("pattern_signal", "NEUTRAL")
    prev_pattern = prev.get("pattern")

    if not pattern or pattern_sig == "NEUTRAL":
        return
    if pattern == prev_pattern:
        return  # Same pattern already noted

    direction_word = "bullish" if pattern_sig == "BULLISH" else "bearish"
    out.append(_make_event(
        event_type=_ET.PATTERN,
        severity="low",
        title=f"{pattern.replace('_', ' ').title()} pattern",
        body=f"A {direction_word} {pattern.replace('_', ' ').lower()} candlestick pattern formed",
        from_value=prev_pattern,
        to_value=pattern,
        price=current["price"],
        now=now,
    ))


# ── Helpers ───────────────────────────────────────────────────────────────────

def _make_event(
    *,
    event_type: str,
    severity: str,
    title: str,
    body: str,
    from_value: Optional[str],
    to_value: Optional[str],
    price: float,
    now: datetime,
) -> dict:
    return {
        "event_id":   str(uuid.uuid4()),
        "event_type": event_type,
        "severity":   severity,
        "title":      title,
        "body":       body,
        "from_value": from_value,
        "to_value":   to_value,
        "price":      price,
        "created_at": now.isoformat(),
        "seen":       False,
    }


def _passes_cooldown(event_type: str, cooldowns: dict, now: datetime) -> bool:
    """Return True if event_type is outside its cooldown window."""
    last_str = cooldowns.get(event_type)
    if not last_str:
        return True
    try:
        last = datetime.fromisoformat(last_str)
        if last.tzinfo is None:
            last = last.replace(tzinfo=timezone.utc)
        return (now - last) >= timedelta(minutes=COOLDOWN_MINUTES)
    except Exception:
        return True


def _snapshot_changed(current: dict, prev: dict) -> bool:
    """Return True if price or signal changed enough to warrant a snapshot update."""
    if not prev:
        return True
    prev_price = prev.get("price", 0)
    curr_price = current.get("price", 0)
    if prev_price and curr_price:
        if abs((curr_price - prev_price) / prev_price) > 0.001:  # >0.1%
            return True
    return current.get("signal_label") != prev.get("signal_label")
