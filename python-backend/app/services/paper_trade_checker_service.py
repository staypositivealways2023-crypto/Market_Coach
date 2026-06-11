"""PaperTradeCheckerService — server-side TP/SL auto-closer for paper trades.

Runs on a 1-minute scheduler job so trades close even when the Flutter app
is in the background.

Firestore layout (mirrored from Flutter PaperTradingService):
  users/{uid}/paper_trade_orders/{id}   — OPEN / CLOSED orders
  users/{uid}/paper/account             — cash_balance

Algorithm per run:
  1. Collection-group query: paper_trade_orders WHERE status == 'OPEN'
  2. Deduplicate symbols → batch-fetch prices via yfinance
  3. For each trade: if price >= TP (long) or <= TP (short) → close TP_HIT
                     if price <= SL (long) or >= SL (short) → close SL_HIT
  4. Write closed order + update account cash in a Firestore batch
"""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Optional

import yfinance as yf
from google.cloud import firestore

logger = logging.getLogger(__name__)

COMMISSION_RATE = 0.003   # 0.3 % of exit value

_YF_SEM = asyncio.Semaphore(6)

_CRYPTO_SYMBOLS = {
    "BTC", "ETH", "BNB", "SOL", "XRP", "ADA", "DOGE", "AVAX",
    "MATIC", "DOT", "LTC", "LINK", "UNI", "ATOM", "TRX",
}


def _is_crypto(symbol: str) -> bool:
    return symbol.upper() in _CRYPTO_SYMBOLS or symbol.upper().endswith("USDT")


async def _fetch_price(symbol: str) -> Optional[float]:
    """Fetch latest price for symbol via yfinance. Returns None on failure."""
    yf_symbol = f"{symbol}-USD" if _is_crypto(symbol) else symbol
    async with _YF_SEM:
        try:
            def _sync() -> Optional[float]:
                ticker = yf.Ticker(yf_symbol)
                fi = ticker.fast_info
                price = getattr(fi, "last_price", None)
                if price is None:
                    hist = ticker.history(period="1d")
                    if not hist.empty:
                        price = float(hist["Close"].iloc[-1])
                return float(price) if price else None

            return await asyncio.wait_for(
                asyncio.get_event_loop().run_in_executor(None, _sync),
                timeout=8.0,
            )
        except asyncio.TimeoutError:
            logger.warning("[paper_checker] price timeout: %s", yf_symbol)
            return None
        except Exception as exc:
            logger.warning("[paper_checker] price error %s: %s", yf_symbol, exc)
            return None


def _get_db() -> Optional[firestore.Client]:
    try:
        import firebase_admin
        import firebase_admin.firestore
        if not firebase_admin._apps:
            from app.services.voice_auth_service import _try_init_firebase_admin
            _try_init_firebase_admin()
        return firebase_admin.firestore.client()
    except Exception as exc:
        logger.warning("[paper_checker] Firestore unavailable: %s", exc)
        return None


@dataclass
class CheckResult:
    scanned: int = 0
    closed_tp: int = 0
    closed_sl: int = 0
    errors: list[str] = field(default_factory=list)


class PaperTradeCheckerService:

    async def run(self) -> CheckResult:
        result = CheckResult()
        db = _get_db()
        if db is None:
            result.errors.append("Firestore unavailable")
            return result

        # 1. Fetch all OPEN paper trade orders across all users
        try:
            snap = db.collection_group("paper_trade_orders") \
                     .where("status", "==", "OPEN") \
                     .get()
        except Exception as exc:
            result.errors.append(f"collection_group query failed: {exc}")
            logger.error("[paper_checker] query error: %s", exc)
            return result

        if not snap:
            return result

        # 2. Deduplicate symbols and fetch prices concurrently
        symbols: set[str] = {doc.get("symbol", "").upper() for doc in snap}
        price_tasks = {sym: _fetch_price(sym) for sym in symbols if sym}
        prices: dict[str, Optional[float]] = {}
        for sym, coro in price_tasks.items():
            prices[sym] = await coro

        # 3. Check each trade
        for doc in snap:
            result.scanned += 1
            try:
                data = doc.to_dict()
                symbol = (data.get("symbol") or "").upper()
                current_price = prices.get(symbol)
                if current_price is None:
                    continue

                direction = data.get("direction", "LONG")
                entry_price = float(data.get("entry_price", 0))
                take_profit = float(data.get("take_profit", 0))
                stop_loss   = float(data.get("stop_loss", 0))
                quantity    = float(data.get("quantity", 0))

                reason: Optional[str] = None
                if direction == "LONG":
                    if current_price >= take_profit:
                        reason = "TP_HIT"
                    elif current_price <= stop_loss:
                        reason = "SL_HIT"
                else:  # SHORT
                    if current_price <= take_profit:
                        reason = "TP_HIT"
                    elif current_price >= stop_loss:
                        reason = "SL_HIT"

                if reason is None:
                    continue

                # 4. Close the trade and update account cash
                uid = doc.reference.parent.parent.id   # users/{uid}/paper_trade_orders/{id}
                await self._close_trade(
                    db=db,
                    uid=uid,
                    order_ref=doc.reference,
                    direction=direction,
                    entry_price=entry_price,
                    close_price=current_price,
                    quantity=quantity,
                    reason=reason,
                )

                if reason == "TP_HIT":
                    result.closed_tp += 1
                else:
                    result.closed_sl += 1

            except Exception as exc:
                msg = f"trade {doc.id}: {exc}"
                result.errors.append(msg)
                logger.error("[paper_checker] %s", msg)

        return result

    async def _close_trade(
        self,
        db: firestore.Client,
        uid: str,
        order_ref,
        direction: str,
        entry_price: float,
        close_price: float,
        quantity: float,
        reason: str,
    ) -> None:
        """Atomically close a paper trade and credit/debit the account cash."""
        account_ref = (
            db.collection("users").document(uid)
              .collection("paper").document("account")
        )

        # Run in executor — Firestore Python SDK is synchronous
        def _commit():
            @firestore.transactional
            def _tx(transaction):
                account_snap = account_ref.get(transaction=transaction)
                if not account_snap.exists:
                    raise ValueError(f"No paper account for uid={uid}")

                cash_balance = float(account_snap.get("cash_balance") or 0)
                position_value = entry_price * quantity
                exit_value = close_price * quantity
                commission = exit_value * COMMISSION_RATE

                if direction == "LONG":
                    gross_pnl = (close_price - entry_price) * quantity
                else:
                    gross_pnl = (entry_price - close_price) * quantity

                net_pnl = gross_pnl - commission
                cash_return = position_value + net_pnl
                new_cash = cash_balance + cash_return

                transaction.update(account_ref, {"cash_balance": new_cash})
                transaction.update(order_ref, {
                    "status":      "CLOSED",
                    "close_reason": reason,
                    "close_price": close_price,
                    "gross_pnl":   gross_pnl,
                    "commission":  commission,
                    "net_pnl":     net_pnl,
                    "cash_after":  new_cash,
                    "closed_at":   firestore.SERVER_TIMESTAMP,
                })

            _tx(db.transaction())

        await asyncio.get_event_loop().run_in_executor(None, _commit)
        logger.info(
            "[paper_checker] closed %s trade %s @ %.4f (%s)",
            direction, order_ref.id, close_price, reason,
        )


paper_trade_checker = PaperTradeCheckerService()
