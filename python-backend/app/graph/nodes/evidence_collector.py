"""
Phase 3 (v2) — Evidence Collector node.

Replaces tool_router's intent-specific branching with a single parallel fetch
that always produces an AnalystEvidencePacket regardless of intent.

Design:
  - All fetches run concurrently via asyncio.gather with per-fetch timeouts.
  - Failures are isolated: one failing source never blocks the rest.
  - The packet is serialised to dict and stored in state["evidence_packet"].
  - state["tool_results"] is ALSO populated for backward compatibility with
    the old reasoning/verification nodes during migration.

Intent routing:
  - technical:    price + technicals + news + macro + sentiment (if available)
  - fundamental:  price + technicals + fundamentals + earnings + news + macro
  - sentiment:    price + news + sentiment + macro
  - general:      price (if symbol) + macro
  All intents always attempt all layers — intent only affects weights in factor_scorer.
"""

import asyncio
import logging
from datetime import datetime, timezone
from typing import Optional

from app.graph.state import AnalystState
from app.models.evidence_packet import (
    AnalystEvidencePacket,
    PriceData,
    TechnicalData,
    FundamentalsData,
    EarningsData,
    NewsItem,
    MacroContext,
    SentimentData,
    UserContext,
    AccuracyContext,
)
from app.services.indicator_service import TechnicalIndicatorService
from app.services.data_fetcher import MarketDataFetcher
from app.services.valuation_service import ValuationService
from app.services.news_service import NewsService
from app.services.earnings_service import EarningsService

logger = logging.getLogger(__name__)

# ── Module-level service singletons ───────────────────────────────────────────
_fetcher       = MarketDataFetcher()
_indicator_svc = TechnicalIndicatorService()
_valuation_svc = ValuationService()
_news_svc      = NewsService()
_earnings_svc  = EarningsService()

# Per-fetch timeouts (seconds)
_T_QUOTE      = 8.0
_T_CANDLES    = 15.0
_T_INDICATORS = 20.0
_T_VALUATION  = 15.0
_T_EARNINGS   = 10.0
_T_NEWS       = 10.0
_T_MACRO      = 8.0
_T_ACCURACY   = 2.0


# ── Asset type detection ───────────────────────────────────────────────────────

_CRYPTO_SYMBOLS = {
    "BTC", "ETH", "BNB", "SOL", "ADA", "XRP", "DOGE", "AVAX",
    "DOT", "MATIC", "LINK", "UNI", "ATOM", "LTC", "BCH",
}
_CRYPTO_SUFFIXES = ("-USD", "-USDT", "USDT", "BUSD")


def _detect_asset_type(symbol: str) -> tuple[str, Optional[str]]:
    """Return (asset_type, exchange). e.g. ("crypto", None), ("stock", "ASX")."""
    upper = symbol.upper()
    if upper in _CRYPTO_SYMBOLS or any(upper.endswith(s) for s in _CRYPTO_SUFFIXES):
        return "crypto", "CRYPTO"
    if upper.endswith(".AX"):
        return "stock", "ASX"
    if upper.endswith(".L"):
        return "stock", "LSE"
    if upper.endswith(".T"):
        return "stock", "TSE"
    if upper.endswith(".HK"):
        return "stock", "HKEX"
    return "stock", None


# ── Individual fetch helpers ───────────────────────────────────────────────────

async def _fetch_price(symbol: str, failed: list) -> Optional[PriceData]:
    try:
        quote = await asyncio.wait_for(_fetcher.get_quote(symbol), timeout=_T_QUOTE)
        if not quote:
            failed.append("quote")
            return None

        # Try to get 5-day and 1-month changes from yfinance info if available
        change_5d = None
        change_1m = None
        try:
            import yfinance as yf
            import asyncio as _asyncio
            info = await _asyncio.to_thread(lambda: yf.Ticker(symbol).fast_info)
            change_5d = getattr(info, "five_day_return", None)
            change_1m = getattr(info, "one_month_return", None)
        except Exception:
            pass

        return PriceData(
            current_price=quote.price,
            change_1d_pct=getattr(quote, "change_percent", 0.0) or 0.0,
            change_5d_pct=change_5d,
            change_1m_pct=change_1m,
            volume=getattr(quote, "volume", None),
        )
    except asyncio.TimeoutError:
        logger.warning("[evidence_collector] quote timeout for %s", symbol)
        failed.append("quote")
        return None
    except Exception as exc:
        logger.warning("[evidence_collector] quote error for %s: %s", symbol, exc)
        failed.append("quote")
        return None


async def _fetch_technicals(
    symbol: str,
    price: float,
    failed: list,
    missing: list,
) -> Optional[TechnicalData]:
    try:
        candles = await asyncio.wait_for(
            _fetcher.get_candles(symbol, interval="1d", limit=100),
            timeout=_T_CANDLES,
        )
        if not candles:
            missing.append("candles")
            return None

        loop = asyncio.get_event_loop()
        indicators = await asyncio.wait_for(
            loop.run_in_executor(
                None, _indicator_svc.calculate_indicators, symbol, candles, price
            ),
            timeout=_T_INDICATORS,
        )
        if not indicators:
            missing.append("indicators")
            return None

        # Map TechnicalIndicators → TechnicalData
        rsi  = indicators.rsi  or {}
        macd = indicators.macd or {}
        bb   = indicators.bollinger_bands or {}

        # Determine trend direction from EMA structure
        sma20  = getattr(indicators, "sma_20",  None)
        sma50  = getattr(indicators, "sma_50",  None)
        sma200 = getattr(indicators, "sma_200", None)
        ema12  = getattr(indicators, "ema_12",  None)
        ema26  = getattr(indicators, "ema_26",  None)

        trend_dir = None
        if sma20 and sma50 and sma200:
            if price > sma20 > sma50 > sma200:
                trend_dir = "uptrend"
            elif price < sma20 < sma50 < sma200:
                trend_dir = "downtrend"
            else:
                trend_dir = "sideways"

        # Support / resistance — use Bollinger bands as proxy if no dedicated S/R service
        support_levels = []
        resistance_levels = []
        bb_lower = _f(bb, "lower")
        bb_upper = _f(bb, "upper")
        if bb_lower and bb_lower < price:
            support_levels.append(round(bb_lower, 4))
        if sma200 and sma200 < price:
            support_levels.append(round(sma200, 4))
        if bb_upper and bb_upper > price:
            resistance_levels.append(round(bb_upper, 4))

        # Average volume for volume_ratio (attach to packet.price via caller)
        avg_vol = None
        try:
            avg_vol = sum(c.volume for c in candles[-20:] if c.volume) / 20
        except Exception:
            pass

        return TechnicalData(
            rsi_14=_f(rsi, "value") if hasattr(rsi, "__getitem__") else getattr(rsi, "value", None),
            macd_line=_f(macd, "macd") if hasattr(macd, "__getitem__") else getattr(macd, "macd", None),
            macd_signal=_f(macd, "signal") if hasattr(macd, "__getitem__") else getattr(macd, "signal", None),
            macd_histogram=_f(macd, "histogram") if hasattr(macd, "__getitem__") else getattr(macd, "histogram", None),
            ema_20=sma20,
            ema_50=sma50,
            ema_200=sma200,
            vwap=getattr(indicators, "vwap", None),
            bb_upper=bb_upper,
            bb_lower=bb_lower,
            bb_mid=_f(bb, "middle") if hasattr(bb, "__getitem__") else getattr(bb, "middle", None),
            atr_14=getattr(indicators, "atr", None),
            support_levels=support_levels,
            resistance_levels=resistance_levels,
            trend_direction=trend_dir,
            trend_strength=None,  # future: ADX-based
        ), avg_vol

    except asyncio.TimeoutError:
        logger.warning("[evidence_collector] indicators timeout for %s", symbol)
        failed.append("indicators")
        return None, None
    except Exception as exc:
        logger.warning("[evidence_collector] indicators error for %s: %s", symbol, exc)
        failed.append("indicators")
        return None, None


async def _fetch_fundamentals(
    symbol: str,
    asset_type: str,
    failed: list,
    missing: list,
) -> Optional[FundamentalsData]:
    if asset_type == "crypto":
        return None  # no fundamentals for crypto

    try:
        metrics_task = asyncio.create_task(_valuation_svc.calculate_metrics(symbol))
        dcf_task     = asyncio.create_task(_valuation_svc.calculate_dcf(symbol))
        metrics, dcf = await asyncio.wait_for(
            asyncio.gather(metrics_task, dcf_task, return_exceptions=True),
            timeout=_T_VALUATION,
        )

        if isinstance(metrics, Exception):
            logger.warning("[evidence_collector] metrics error for %s: %s", symbol, metrics)
            metrics = None
        if isinstance(dcf, Exception):
            logger.warning("[evidence_collector] DCF error for %s: %s", symbol, dcf)
            dcf = None

        if not metrics and not dcf:
            missing.append("fundamentals")
            return None

        def _g(obj, *keys):
            for k in keys:
                if obj is None:
                    return None
                if hasattr(obj, "__getitem__"):
                    obj = obj.get(k)
                else:
                    obj = getattr(obj, k, None)
            return obj

        mos = _g(dcf, "margin_of_safety")
        if mos is not None and not isinstance(mos, float):
            try:
                mos = float(str(mos).strip("%")) / 100
            except (ValueError, TypeError):
                mos = None

        return FundamentalsData(
            pe_ratio=_g(metrics, "pe_ratio"),
            pb_ratio=_g(metrics, "pb_ratio"),
            ev_ebitda=_g(metrics, "ev_ebitda"),
            revenue_growth_yoy=_g(metrics, "revenue_growth"),
            earnings_growth_yoy=_g(metrics, "earnings_growth"),
            gross_margin=_g(metrics, "gross_margin"),
            net_margin=_g(metrics, "profit_margin"),
            debt_equity=_g(metrics, "debt_to_equity"),
            free_cash_flow=None,  # available in DCF calc input
            intrinsic_value_estimate=_g(dcf, "fair_value"),
            margin_of_safety=mos,
        )

    except asyncio.TimeoutError:
        logger.warning("[evidence_collector] fundamentals timeout for %s", symbol)
        failed.append("fundamentals")
        return None
    except Exception as exc:
        logger.warning("[evidence_collector] fundamentals error for %s: %s", symbol, exc)
        failed.append("fundamentals")
        return None


async def _fetch_earnings(
    symbol: str,
    asset_type: str,
    failed: list,
    missing: list,
) -> Optional[EarningsData]:
    if asset_type == "crypto":
        return None

    try:
        upcoming_task = asyncio.create_task(_earnings_svc.get_upcoming_earnings(symbol))
        history_task  = asyncio.create_task(_earnings_svc.get_earnings_history(symbol, limit=4))
        upcoming, history = await asyncio.wait_for(
            asyncio.gather(upcoming_task, history_task, return_exceptions=True),
            timeout=_T_EARNINGS,
        )

        if isinstance(upcoming, Exception): upcoming = None
        if isinstance(history, Exception):  history = []

        days_to = None
        next_date = None
        if upcoming and getattr(upcoming, "earnings_date", None):
            try:
                next_dt = datetime.fromisoformat(
                    str(upcoming.earnings_date).replace("Z", "+00:00")
                )
                now = datetime.now(timezone.utc)
                days_to = max(0, (next_dt.date() - now.date()).days)
                next_date = str(upcoming.earnings_date)
            except (ValueError, TypeError):
                pass

        # Analyse last 4 earnings for beat streak
        last_surprise = None
        consecutive = 0
        eps_trend = None
        if history:
            recent = sorted(history, key=lambda e: e.report_date, reverse=True)
            if recent:
                last = recent[0]
                last_surprise = getattr(last, "eps_surprise_pct", None)
                if last_surprise is not None:
                    eps_trend = "beat" if last_surprise > 0 else ("miss" if last_surprise < 0 else "in-line")
            for e in recent:
                s = getattr(e, "eps_surprise_pct", None)
                if s is not None and s > 0:
                    consecutive += 1
                else:
                    break

        if not next_date and not last_surprise:
            missing.append("earnings")
            return None

        return EarningsData(
            next_earnings_date=next_date,
            days_to_earnings=days_to,
            last_eps_surprise_pct=last_surprise,
            last_revenue_surprise_pct=None,
            consecutive_beats=consecutive,
            eps_trend=eps_trend,
        )

    except asyncio.TimeoutError:
        logger.warning("[evidence_collector] earnings timeout for %s", symbol)
        failed.append("earnings")
        return None
    except Exception as exc:
        logger.warning("[evidence_collector] earnings error for %s: %s", symbol, exc)
        failed.append("earnings")
        return None


async def _fetch_news(
    symbol: str,
    failed: list,
    missing: list,
) -> list[NewsItem]:
    try:
        articles = await asyncio.wait_for(
            _news_svc.get_news(symbol, limit=10),
            timeout=_T_NEWS,
        )
        if not articles:
            missing.append("news")
            return []

        items = []
        for a in articles[:10]:
            items.append(NewsItem(
                headline=getattr(a, "title", "") or "",
                source=getattr(a, "source", "") or "",
                sentiment_score=getattr(a, "sentiment_score", 0.0) or 0.0,
                relevance=1.0,
                published_at=getattr(a, "published_at", None),
            ))
        return items

    except asyncio.TimeoutError:
        logger.warning("[evidence_collector] news timeout for %s", symbol)
        failed.append("news")
        return []
    except Exception as exc:
        logger.warning("[evidence_collector] news error for %s: %s", symbol, exc)
        failed.append("news")
        return []


async def _fetch_macro(failed: list, missing: list) -> Optional[MacroContext]:
    try:
        from app.services.fred_service import FredService
        fred = FredService()

        vix_task = asyncio.create_task(_fetch_vix())
        fred_task = asyncio.create_task(fred.get_latest_values())

        vix, fred_data = await asyncio.wait_for(
            asyncio.gather(vix_task, fred_task, return_exceptions=True),
            timeout=_T_MACRO,
        )

        if isinstance(vix, Exception):      vix = None
        if isinstance(fred_data, Exception): fred_data = {}

        fred_data = fred_data or {}

        yield_10y = fred_data.get("yield_10y") or fred_data.get("yield_curve")
        fed_rate  = fred_data.get("fed_funds_rate")

        return MacroContext(
            vix=vix,
            fed_funds_rate=fed_rate,
            yield_10y=yield_10y,
            sector_performance_1m=None,   # future: yfinance sector ETF
            sector_relative_strength=None,
            market_regime=_infer_regime(vix),
        )

    except asyncio.TimeoutError:
        logger.warning("[evidence_collector] macro timeout")
        failed.append("macro")
        return None
    except Exception as exc:
        logger.warning("[evidence_collector] macro error: %s", exc)
        failed.append("macro")
        return None


async def _fetch_vix() -> Optional[float]:
    """Fetch VIX from yfinance (^VIX)."""
    try:
        import yfinance as yf
        info = await asyncio.to_thread(lambda: yf.Ticker("^VIX").fast_info)
        return getattr(info, "last_price", None)
    except Exception:
        return None


def _infer_regime(vix: Optional[float]) -> Optional[str]:
    if vix is None:
        return None
    if vix < 15:
        return "risk-on"
    elif vix > 28:
        return "risk-off"
    return "neutral"


async def _fetch_accuracy_context(
    symbol: Optional[str],
    intent: str,
    user_id: Optional[str],
) -> AccuracyContext:
    """Load historical accuracy from accuracy_service (2s timeout, always safe)."""
    if not symbol or intent == "general":
        return AccuracyContext()
    try:
        from app.services.accuracy_service import accuracy_service
        report = await asyncio.wait_for(
            accuracy_service.get_accuracy_report(
                user_id=user_id,
                symbol=symbol,
                intent=intent,
                horizon="5d",
                days_back=60,
            ),
            timeout=_T_ACCURACY,
        )
        dir_acc = report.directional_accuracy
        n = report.signals_with_outcome
        note = None
        if n >= 10 and dir_acc is not None:
            note = f"{dir_acc*100:.0f}% directional accuracy over {n} signals (60d)"

        return AccuracyContext(
            directional_accuracy=dir_acc,
            n_signals=n or 0,
            accuracy_by_horizon={
                "1d": report.rolling_7d_directional or dir_acc or 0.0,
                "5d": dir_acc or 0.0,
            },
            last_signal_outcome=None,
            calibration_note=note,
        )
    except Exception as exc:
        logger.debug("[evidence_collector] accuracy context unavailable: %s", exc)
        return AccuracyContext()


# ── Utility ────────────────────────────────────────────────────────────────────

def _f(obj, key: str) -> Optional[float]:
    """Safe float getter from dict or object."""
    if obj is None:
        return None
    val = obj.get(key) if hasattr(obj, "get") else getattr(obj, key, None)
    if val is None:
        return None
    try:
        return float(val)
    except (TypeError, ValueError):
        return None


def _build_user_context(state: AnalystState) -> UserContext:
    profile = state.get("user_profile") or {}
    memory_ctx = state.get("user_memory_context") or ""
    prior = state.get("prior_symbol_analyses") or []

    snippets = [s.strip() for s in memory_ctx.split("\n") if s.strip()][:5]
    prior_dicts = [p if isinstance(p, dict) else {"text": str(p)} for p in prior[:3]]

    return UserContext(
        user_level=profile.get("experience_level", "intermediate"),
        risk_tolerance=profile.get("risk_tolerance"),
        trading_style=profile.get("trading_style"),
        preferred_assets=profile.get("preferred_assets", []),
        topic_proficiencies=profile.get("topic_proficiencies", {}),
        prior_symbol_analyses=prior_dicts,
        coaching_notes=[profile.get("goal", "")] if profile.get("goal") else [],
        memory_snippets=snippets,
    )


def _backward_compat_tool_results(
    quote,
    technical_data: Optional[TechnicalData],
    avg_vol: Optional[float],
    fund_data: Optional[FundamentalsData],
    dcf_signal: Optional[str],
    news_items: list[NewsItem],
) -> dict:
    """Populate tool_results in the old format so legacy reasoning/verification nodes
    still work during the migration period when USE_EVIDENCE_PIPELINE=False."""
    tr: dict = {}
    if quote:
        tr["quote"] = {"price": quote.current_price, "change_percent": quote.change_1d_pct}
    if technical_data:
        tr["indicators"] = {
            "rsi":    {"value": technical_data.rsi_14, "signal": "N/A"},
            "macd":   {
                "macd":      technical_data.macd_line,
                "signal":    technical_data.macd_signal,
                "histogram": technical_data.macd_histogram,
                "trend":     "bullish" if (technical_data.macd_histogram or 0) > 0 else "bearish",
            },
            "bollinger_bands": {
                "upper":   technical_data.bb_upper,
                "middle":  technical_data.bb_mid,
                "lower":   technical_data.bb_lower,
            },
            "sma_20":  technical_data.ema_20,
            "sma_50":  technical_data.ema_50,
            "sma_200": technical_data.ema_200,
            "above_sma_200": (
                (quote.current_price > technical_data.ema_200)
                if quote and technical_data.ema_200 else None
            ),
            "atr":  technical_data.atr_14,
            "vwap": technical_data.vwap,
        }
        if avg_vol and quote:
            vol = quote.volume or 0
            tr["indicators"]["volume_ratio"] = round(vol / avg_vol, 2) if avg_vol else None
    if fund_data:
        tr["valuation_metrics"] = {
            "pe_ratio":      fund_data.pe_ratio,
            "pb_ratio":      fund_data.pb_ratio,
            "ev_ebitda":     fund_data.ev_ebitda,
            "profit_margin": fund_data.net_margin,
            "debt_to_equity":fund_data.debt_equity,
        }
        tr["dcf"] = {
            "fair_value":      fund_data.intrinsic_value_estimate,
            "margin_of_safety": fund_data.margin_of_safety,
            "signal":          dcf_signal,
        }
    if news_items:
        tr["news"] = [
            {"title": n.headline, "source": n.source, "sentiment": n.sentiment_score}
            for n in news_items
        ]
    return tr


# ── Main node ──────────────────────────────────────────────────────────────────

async def run(state: AnalystState) -> dict:
    """
    Evidence Collector node.

    Runs all data fetches in parallel, builds AnalystEvidencePacket,
    and writes both evidence_packet (new) and tool_results (legacy compat) to state.
    """
    intent  = state.get("intent", "general")
    symbol  = state.get("symbol")
    user_id = state.get("user_id")

    logger.info("[evidence_collector] intent=%s symbol=%s", intent, symbol)

    failed:  list[str] = []
    missing: list[str] = []

    # ── Determine asset type ───────────────────────────────────────────────────
    asset_type, exchange = ("stock", None)
    if symbol:
        asset_type, exchange = _detect_asset_type(symbol)

    # ── Parallel fetch ─────────────────────────────────────────────────────────
    price_data: Optional[PriceData] = None
    tech_data:  Optional[TechnicalData] = None
    avg_vol:    Optional[float] = None
    fund_data:  Optional[FundamentalsData] = None
    earn_data:  Optional[EarningsData] = None
    news_items: list[NewsItem] = []
    macro_ctx:  Optional[MacroContext] = None

    if symbol:
        # Fetch price first — technicals depend on it
        price_data = await _fetch_price(symbol, failed)
        price_val  = price_data.current_price if price_data else 0.0

        # All other fetches in parallel
        results = await asyncio.gather(
            _fetch_technicals(symbol, price_val, failed, missing),
            _fetch_fundamentals(symbol, asset_type, failed, missing),
            _fetch_earnings(symbol, asset_type, failed, missing),
            _fetch_news(symbol, failed, missing),
            _fetch_macro(failed, missing),
            _fetch_accuracy_context(symbol, intent, user_id),
            return_exceptions=True,
        )

        tech_result, fund_result, earn_result, news_result, macro_result, acc_result = results

        # Technicals returns (TechnicalData, avg_vol) tuple
        if isinstance(tech_result, Exception):
            logger.warning("[evidence_collector] tech gather exception: %s", tech_result)
            failed.append("technicals")
        elif tech_result is not None:
            tech_data, avg_vol = tech_result if isinstance(tech_result, tuple) else (tech_result, None)

        # Volume ratio back-fill on PriceData
        if price_data and avg_vol and price_data.volume:
            price_data.avg_volume_20d = round(avg_vol, 0)
            price_data.volume_ratio = round(price_data.volume / avg_vol, 2)

        fund_data  = fund_result  if not isinstance(fund_result, Exception)  else None
        earn_data  = earn_result  if not isinstance(earn_result, Exception)  else None
        news_items = news_result  if not isinstance(news_result, Exception)  else []
        macro_ctx  = macro_result if not isinstance(macro_result, Exception) else None
        acc_ctx    = acc_result   if not isinstance(acc_result, Exception)   else AccuracyContext()
    else:
        # General intent with no symbol — fetch macro only
        macro_ctx = await _fetch_macro(failed, missing)
        acc_ctx = AccuracyContext()

    # Guard: if no price data, create a minimal placeholder so packet is always valid
    if price_data is None:
        price_data = PriceData(current_price=0.0)
        missing.append("price")

    # ── Detect intent horizon and timeframe ────────────────────────────────────
    timeframe_map = {
        "technical":   ("1D",  "5d"),
        "fundamental": ("1D",  "90d"),
        "sentiment":   ("1D",  "5d"),
        "general":     ("1D",  "5d"),
    }
    timeframe, horizon = timeframe_map.get(intent, ("1D", "5d"))

    # ── Assemble evidence packet ───────────────────────────────────────────────
    packet = AnalystEvidencePacket(
        symbol=symbol or "GENERAL",
        asset_type=asset_type,
        exchange=exchange,
        timeframe=timeframe,
        horizon=horizon,
        query_intent=intent,
        timestamp=datetime.now(timezone.utc),
        price=price_data,
        technical=tech_data,
        fundamentals=fund_data,
        earnings=earn_data,
        news=news_items,
        macro=macro_ctx,
        sentiment=None,   # future: FinBERT + Reddit wired here
        user=_build_user_context(state),
        accuracy=acc_ctx,
        missing_sources=missing,
        failed_sources=failed,
        data_freshness={
            "price":        "fresh" if price_data and price_data.current_price > 0 else "missing",
            "technicals":   "fresh" if tech_data else ("missing" if "technicals" in missing else "failed"),
            "fundamentals": "fresh" if fund_data else "missing",
            "earnings":     "fresh" if earn_data else "missing",
            "news":         "fresh" if news_items else "missing",
            "macro":        "fresh" if macro_ctx  else "missing",
        },
    )

    logger.info(
        "[evidence_collector] packet built: symbol=%s asset=%s tech=%s fund=%s "
        "news=%d macro=%s failed=%s missing=%s",
        packet.symbol, packet.asset_type,
        "ok" if tech_data else "none",
        "ok" if fund_data else "none",
        len(news_items),
        "ok" if macro_ctx else "none",
        failed, missing,
    )

    # ── Legacy tool_results for backward compat ────────────────────────────────
    dcf_signal = None
    if fund_data and fund_data.intrinsic_value_estimate and price_data.current_price > 0:
        upside = (fund_data.intrinsic_value_estimate - price_data.current_price) / price_data.current_price
        dcf_signal = "undervalued" if upside > 0.15 else ("overvalued" if upside < -0.10 else "fair_value")

    tool_results = _backward_compat_tool_results(
        price_data, tech_data, avg_vol, fund_data, dcf_signal, news_items
    )

    return {
        "evidence_packet": packet.model_dump(mode="json"),
        "tool_results":    tool_results,   # legacy compat
    }
