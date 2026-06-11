"""OutcomeCheckerService — fetch actual prices and evaluate analyst signal accuracy.

For each pending SignalLog at each horizon (1d / 5d / 10d / 30d):
  1. Fetch current price via yfinance
  2. Compute directional hit, target hits, return %
  3. Persist OutcomeRecord via SignalLogService

Public API:
  check_outcomes_for_horizon(horizon) → CheckSummary
  run_all_horizons()                  → dict[horizon, CheckSummary]
"""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Optional

import yfinance as yf

from app.models.signal_log import (
    HORIZONS,
    HorizonStr,
    OutcomeRecord,
    SignalLog,
)
from app.services.signal_log_service import signal_log_service

logger = logging.getLogger(__name__)

# Semaphore: yfinance is unthrottled — limit concurrent requests
_YF_SEM = asyncio.Semaphore(4)


# ── Result container ──────────────────────────────────────────────────────────

@dataclass
class CheckSummary:
    horizon: str
    checked: int = 0
    skipped: int = 0          # price unavailable
    errors: list[str] = field(default_factory=list)


# ── Price fetch ───────────────────────────────────────────────────────────────

async def _fetch_price(symbol: str) -> Optional[float]:
    """Return latest price from yfinance fast_info. None on failure.

    Crypto: pass symbol as-is (e.g. "BTC") — converted to "BTC-USD" internally.
    """
    yf_symbol = f"{symbol}-USD" if _is_crypto(symbol) else symbol

    async with _YF_SEM:
        try:
            def _sync() -> Optional[float]:
                ticker = yf.Ticker(yf_symbol)
                fi = ticker.fast_info
                price = getattr(fi, "last_price", None)
                if price is None:
                    # Fallback: history last close
                    hist = ticker.history(period="1d")
                    if not hist.empty:
                        price = float(hist["Close"].iloc[-1])
                return float(price) if price else None

            return await asyncio.wait_for(
                asyncio.get_event_loop().run_in_executor(None, _sync),
                timeout=8.0,
            )
        except asyncio.TimeoutError:
            logger.warning("[outcome] Price fetch timed out for %s", yf_symbol)
            return None
        except Exception as exc:
            logger.warning("[outcome] Price fetch error %s: %s", yf_symbol, exc)
            return None


_CRYPTO_SYMBOLS = {
    "BTC", "ETH", "BNB", "SOL", "XRP", "ADA", "DOGE", "AVAX",
    "MATIC", "DOT", "LTC", "LINK", "UNI", "ATOM", "TRX",
}

def _is_crypto(symbol: str) -> bool:
    return symbol.upper() in _CRYPTO_SYMBOLS or symbol.upper().endswith("USDT")


# ── Outcome evaluation ────────────────────────────────────────────────────────

def _evaluate_target_hit(
    sig: SignalLog,
    current_price: float,
    scenario: str,          # "bull" | "base" | "bear"
) -> tuple[bool, Optional[float]]:
    """Return (hit: bool, pct_from_target: float | None).

    Target hit logic:
      bull → current_price >= target  (price rose to or above target)
      bear → current_price <= target  (price fell to or below target)
      base → abs(current - target) / target <= 2%  (within ±2% band)

    Handles both absolute price targets and %-relative targets.
    """
    price_target: Optional[float]
    pct_target: Optional[float]

    if scenario == "bull":
        price_target = sig.bull_target_price
        pct_target   = sig.bull_target_pct
    elif scenario == "base":
        price_target = sig.base_target_price
        pct_target   = sig.base_target_pct
    else:  # bear
        price_target = sig.bear_target_price
        pct_target   = sig.bear_target_pct

    # Resolve effective absolute target
    effective_target: Optional[float] = None
    if price_target is not None:
        effective_target = price_target
    elif pct_target is not None:
        # Convert relative % to absolute price
        effective_target = sig.price_at_signal * (1 + pct_target / 100.0)

    if effective_target is None:
        return False, None

    pct_from = (current_price - effective_target) / effective_target * 100.0

    if scenario == "bull":
        hit = current_price >= effective_target
    elif scenario == "bear":
        hit = current_price <= effective_target
    else:  # base — within ±2%
        hit = abs(pct_from) <= 2.0

    return hit, round(pct_from, 4)


def _build_outcome(
    sig: SignalLog,
    horizon: HorizonStr,
    current_price: float,
) -> OutcomeRecord:
    """Compute all accuracy fields and build an OutcomeRecord."""

    actual_return_pct = (current_price - sig.price_at_signal) / sig.price_at_signal * 100.0

    # Directional hit
    if sig.direction == "bullish":
        directional_hit = actual_return_pct > 0
    elif sig.direction == "bearish":
        directional_hit = actual_return_pct < 0
    else:  # neutral — within ±2%
        directional_hit = abs(actual_return_pct) < 2.0

    bull_hit, pct_from_bull = _evaluate_target_hit(sig, current_price, "bull")
    base_hit, pct_from_base = _evaluate_target_hit(sig, current_price, "base")
    bear_hit, pct_from_bear = _evaluate_target_hit(sig, current_price, "bear")

    return OutcomeRecord(
        signal_id=sig.signal_id,
        horizon=horizon,
        checked_at=datetime.now(timezone.utc),
        price_at_check=current_price,
        actual_return_pct=round(actual_return_pct, 4),
        directional_hit=directional_hit,
        bull_target_hit=bull_hit,
        base_target_hit=base_hit,
        bear_target_hit=bear_hit,
        pct_from_bull=pct_from_bull,
        pct_from_base=pct_from_base,
        pct_from_bear=pct_from_bear,
    )


# ── Main checker ──────────────────────────────────────────────────────────────

class OutcomeCheckerService:

    async def check_outcomes_for_horizon(self, horizon: HorizonStr) -> CheckSummary:
        """Process all pending signals for one horizon."""
        summary = CheckSummary(horizon=horizon)

        pending = await signal_log_service.get_pending_signals(horizon)
        if not pending:
            logger.info("[outcome] No pending signals for horizon=%s", horizon)
            return summary

        logger.info("[outcome] Checking %d signals for horizon=%s", len(pending), horizon)

        # Fetch prices concurrently
        symbols = list({sig.symbol for sig in pending})
        price_tasks = [_fetch_price(sym) for sym in symbols]
        prices_list = await asyncio.gather(*price_tasks, return_exceptions=True)

        price_map: dict[str, Optional[float]] = {}
        for sym, result in zip(symbols, prices_list):
            if isinstance(result, Exception):
                logger.warning("[outcome] Price fetch exception %s: %s", sym, result)
                price_map[sym] = None
            else:
                price_map[sym] = result

        # Evaluate each signal
        for sig in pending:
            current_price = price_map.get(sig.symbol)
            if current_price is None:
                logger.warning(
                    "[outcome] Skipping signal %s — no price for %s", sig.signal_id, sig.symbol
                )
                summary.skipped += 1
                continue

            try:
                outcome = _build_outcome(sig, horizon, current_price)
                await signal_log_service.save_outcome(sig.signal_id, outcome)
                summary.checked += 1
                logger.debug(
                    "[outcome] signal=%s %s dir_hit=%s return=%.2f%%",
                    sig.signal_id, sig.symbol, outcome.directional_hit, outcome.actual_return_pct,
                )
            except Exception as exc:
                msg = f"signal={sig.signal_id} symbol={sig.symbol}: {exc}"
                logger.error("[outcome] Evaluation error — %s", msg)
                summary.errors.append(msg)

        return summary

    async def run_all_horizons(self) -> dict[str, CheckSummary]:
        """Run outcome checks for all 4 horizons concurrently."""
        tasks = [self.check_outcomes_for_horizon(h) for h in HORIZONS]
        results = await asyncio.gather(*tasks, return_exceptions=True)

        output: dict[str, CheckSummary] = {}
        for horizon, result in zip(HORIZONS, results):
            if isinstance(result, Exception):
                logger.error("[outcome] Horizon %s failed: %s", horizon, result)
                output[horizon] = CheckSummary(
                    horizon=horizon, errors=[str(result)]
                )
            else:
                output[horizon] = result

        total_checked = sum(s.checked for s in output.values())
        total_skipped = sum(s.skipped for s in output.values())
        logger.info(
            "[outcome] run_all_horizons complete — checked=%d skipped=%d",
            total_checked, total_skipped,
        )
        return output


# ── Module-level singleton ────────────────────────────────────────────────────

outcome_checker = OutcomeCheckerService()
