"""
Phase 4 — Factor Scorer node.

Pure Python, zero LLM calls.
Receives AnalystEvidencePacket from evidence_collector and produces
FactorScoreBundle before any model sees the data.

Scoring philosophy:
  - All rules are explicit and deterministic.
  - Scores are 0–100 per factor; composite is intent-weighted.
  - composite_bias ("bullish" / "bearish" / "neutral") is the pre-LLM verdict.
  - The reasoning model is asked to EXPLAIN the scores, not re-derive them.
"""

import logging
from datetime import datetime, timezone
from typing import Optional

from app.graph.state import AnalystState
from app.models.evidence_packet import (
    AnalystEvidencePacket,
    FactorScoreBundle,
    TechnicalData,
    FundamentalsData,
    EarningsData,
    MacroContext,
    SentimentData,
    NewsItem,
    AccuracyContext,
)

logger = logging.getLogger(__name__)


# ── Helpers ────────────────────────────────────────────────────────────────────

def _clamp(value: float, lo: float = 0.0, hi: float = 100.0) -> float:
    return max(lo, min(hi, value))


def _news_recency_weight(published_at: Optional[str]) -> float:
    """Return a recency weight based on publication time."""
    if not published_at:
        return 0.4  # unknown age — treat as 3–7 day old
    try:
        pub = datetime.fromisoformat(published_at.replace("Z", "+00:00"))
        now = datetime.now(timezone.utc)
        age_days = (now - pub).total_seconds() / 86400
        if age_days < 1:
            return 1.0
        elif age_days < 3:
            return 0.7
        elif age_days < 7:
            return 0.4
        else:
            return 0.15
    except (ValueError, TypeError):
        return 0.4


# ── Individual factor scorers ──────────────────────────────────────────────────

def _score_technical(t: Optional[TechnicalData], price: float) -> tuple[float, dict]:
    """Score 0–100 from technical indicators. Returns (score, rationale)."""
    if t is None:
        return 50.0, {"technical": "No technical data — neutral default"}

    score = 50.0
    rationale: list[str] = []

    # RSI
    if t.rsi_14 is not None:
        rsi = t.rsi_14
        if rsi < 30:
            score += 15; rationale.append(f"RSI {rsi:.1f} oversold (+15)")
        elif rsi < 40:
            score += 8;  rationale.append(f"RSI {rsi:.1f} approaching oversold (+8)")
        elif rsi > 70:
            score -= 15; rationale.append(f"RSI {rsi:.1f} overbought (−15)")
        elif rsi > 60:
            score -= 8;  rationale.append(f"RSI {rsi:.1f} approaching overbought (−8)")

    # MACD histogram
    if t.macd_histogram is not None:
        hist = t.macd_histogram
        if hist > 0:
            score += 10; rationale.append(f"MACD hist {hist:+.3f} positive (+10)")
        else:
            score -= 10; rationale.append(f"MACD hist {hist:+.3f} negative (−10)")

    # EMA stack
    emas = [v for v in [t.ema_20, t.ema_50, t.ema_200] if v is not None]
    if len(emas) == 3 and price > 0:
        e20, e50, e200 = t.ema_20, t.ema_50, t.ema_200
        if price > e20 > e50 > e200:
            score += 15; rationale.append("Full bullish EMA stack (+15)")
        elif price < e20 < e50 < e200:
            score -= 15; rationale.append("Full bearish EMA stack (−15)")
        elif price > e200:
            score += 5;  rationale.append("Price above EMA200 (+5)")
        else:
            score -= 5;  rationale.append("Price below EMA200 (−5)")
    elif t.ema_200 is not None and price > 0:
        if price > t.ema_200:
            score += 5;  rationale.append("Price above EMA200 (+5)")
        else:
            score -= 5;  rationale.append("Price below EMA200 (−5)")

    # Volume ratio (requires trend context)
    if t.trend_direction and t.trend_direction != "sideways":
        vr = getattr(t, "volume_ratio", None)
        # volume_ratio lives on PriceData — passed in via caller if needed
        # We skip here; caller may inject it via trend_strength proxy

    # Support/resistance proximity
    if t.support_levels and price > 0:
        nearest_support = max((s for s in t.support_levels if s < price), default=None)
        if nearest_support and abs(price - nearest_support) / price < 0.02:
            score += 5; rationale.append(f"Near support ${nearest_support:.2f} (+5)")

    if t.resistance_levels and price > 0:
        nearest_resistance = min((r for r in t.resistance_levels if r > price), default=None)
        if nearest_resistance and abs(nearest_resistance - price) / price < 0.02:
            score -= 5; rationale.append(f"Near resistance ${nearest_resistance:.2f} (−5)")

    # Trend direction
    if t.trend_direction == "uptrend":
        score += 5; rationale.append("Uptrend confirmed (+5)")
    elif t.trend_direction == "downtrend":
        score -= 5; rationale.append("Downtrend confirmed (−5)")

    return _clamp(score), {"technical": "; ".join(rationale) or "Mixed signals"}


def _score_fundamental(f: Optional[FundamentalsData]) -> tuple[Optional[float], dict]:
    """Score 0–100 from fundamentals. Returns (None, {}) if not a stock."""
    if f is None:
        return None, {}

    score = 50.0
    rationale: list[str] = []

    # Margin of safety
    if f.margin_of_safety is not None:
        mos = f.margin_of_safety
        if mos > 0.20:
            score += 20; rationale.append(f"MoS {mos*100:.0f}% deep value (+20)")
        elif mos > 0:
            score += 5;  rationale.append(f"MoS {mos*100:.0f}% slight discount (+5)")
        else:
            score -= 15; rationale.append(f"MoS {mos*100:.0f}% overvalued (−15)")

    # Revenue growth
    if f.revenue_growth_yoy is not None:
        rev = f.revenue_growth_yoy
        if rev > 0.20:
            score += 10; rationale.append(f"Revenue growth {rev*100:.0f}% (+10)")
        elif rev > 0.10:
            score += 5;  rationale.append(f"Revenue growth {rev*100:.0f}% (+5)")
        elif rev < 0:
            score -= 10; rationale.append(f"Revenue declining {rev*100:.0f}% (−10)")

    # Earnings growth
    if f.earnings_growth_yoy is not None:
        eg = f.earnings_growth_yoy
        if eg > 0.20:
            score += 8;  rationale.append(f"Earnings growth {eg*100:.0f}% (+8)")
        elif eg < 0:
            score -= 8;  rationale.append(f"Earnings declining {eg*100:.0f}% (−8)")

    # Free cash flow
    if f.free_cash_flow is not None:
        if f.free_cash_flow > 0:
            score += 5;  rationale.append("Positive FCF (+5)")
        else:
            score -= 5;  rationale.append("Negative FCF (−5)")

    # Debt/equity
    if f.debt_equity is not None:
        de = f.debt_equity
        if de < 0.5:
            score += 5;  rationale.append(f"D/E {de:.2f} low leverage (+5)")
        elif de > 2.0:
            score -= 10; rationale.append(f"D/E {de:.2f} high leverage (−10)")

    return _clamp(score), {"fundamental": "; ".join(rationale) or "Neutral fundamentals"}


def _score_news(news: list[NewsItem]) -> tuple[float, dict]:
    """Score 0–100 from news sentiment."""
    if not news:
        return 50.0, {"news": "No news data — neutral default"}

    total_weight = 0.0
    weighted_sentiment = 0.0

    for item in news:
        w = _news_recency_weight(item.published_at) * item.relevance
        weighted_sentiment += item.sentiment_score * w
        total_weight += w

    if total_weight == 0:
        return 50.0, {"news": "News items had zero weight"}

    avg_sentiment = weighted_sentiment / total_weight  # –1 to +1
    score = (avg_sentiment + 1.0) / 2.0 * 100          # → 0 to 100
    direction = "positive" if avg_sentiment > 0.1 else ("negative" if avg_sentiment < -0.1 else "mixed")
    return _clamp(score), {"news": f"{len(news)} items, {direction} tone (avg {avg_sentiment:+.2f})"}


def _score_macro(m: Optional[MacroContext]) -> tuple[float, dict]:
    """Score 0–100 from macro context."""
    if m is None:
        return 50.0, {"macro": "No macro data — neutral default"}

    score = 50.0
    rationale: list[str] = []

    # VIX
    if m.vix is not None:
        vix = m.vix
        if vix < 15:
            score += 15; rationale.append(f"VIX {vix:.1f} low fear (+15)")
        elif vix > 30:
            score -= 15; rationale.append(f"VIX {vix:.1f} high fear (−15)")
        elif vix > 25:
            score -= 7;  rationale.append(f"VIX {vix:.1f} elevated (−7)")

    # Sector performance
    if m.sector_performance_1m is not None:
        sp = m.sector_performance_1m
        if sp > 0.05:
            score += 10; rationale.append(f"Sector +{sp*100:.1f}% 1m (+10)")
        elif sp < -0.05:
            score -= 10; rationale.append(f"Sector {sp*100:.1f}% 1m (−10)")

    # Market regime
    if m.market_regime == "risk-on":
        score += 10; rationale.append("Risk-on regime (+10)")
    elif m.market_regime == "risk-off":
        score -= 10; rationale.append("Risk-off regime (−10)")

    return _clamp(score), {"macro": "; ".join(rationale) or "Neutral macro"}


def _score_sentiment(s: Optional[SentimentData]) -> tuple[Optional[float], dict]:
    """Score 0–100 from sentiment indicators."""
    if s is None:
        return None, {}

    has_data = any(v is not None for v in [
        s.overall_score, s.news_sentiment, s.social_sentiment,
        s.options_put_call_ratio, s.short_interest_pct,
    ])
    if not has_data:
        return None, {}

    score = 50.0
    rationale: list[str] = []

    # Overall sentiment (–1 to +1 → 0 to 100)
    if s.overall_score is not None:
        score = (s.overall_score + 1.0) / 2.0 * 100
        rationale.append(f"Overall sentiment {s.overall_score:+.2f}")

    # Options P/C ratio
    if s.options_put_call_ratio is not None:
        pcr = s.options_put_call_ratio
        if pcr < 0.7:
            score += 10; rationale.append(f"P/C {pcr:.2f} bullish (+10)")
        elif pcr > 1.2:
            score -= 10; rationale.append(f"P/C {pcr:.2f} bearish (−10)")

    # Short interest
    if s.short_interest_pct is not None:
        si = s.short_interest_pct
        if si < 3:
            score += 5;  rationale.append(f"Low short interest {si:.1f}% (+5)")
        elif si > 20:
            score -= 10; rationale.append(f"High short interest {si:.1f}% (−10)")
        elif si > 10:
            score -= 5;  rationale.append(f"Elevated short interest {si:.1f}% (−5)")

    return _clamp(score), {"sentiment": "; ".join(rationale) or "Mixed sentiment"}


def _score_earnings(e: Optional[EarningsData]) -> tuple[Optional[float], dict]:
    """Score 0–100 from earnings data. None if not a stock."""
    if e is None:
        return None, {}

    score = 50.0
    rationale: list[str] = []

    # Days to earnings — uncertainty premium
    if e.days_to_earnings is not None:
        dte = e.days_to_earnings
        if dte < 7:
            score -= 10; rationale.append(f"Earnings in {dte}d — uncertainty (−10)")

    # Last EPS surprise
    if e.last_eps_surprise_pct is not None:
        eps = e.last_eps_surprise_pct
        if eps > 5:
            score += 15; rationale.append(f"EPS beat +{eps:.1f}% (+15)")
        elif eps > 0:
            score += 5;  rationale.append(f"EPS beat +{eps:.1f}% (+5)")
        elif eps < -5:
            score -= 15; rationale.append(f"EPS miss {eps:.1f}% (−15)")
        else:
            score -= 5;  rationale.append(f"EPS miss {eps:.1f}% (−5)")

    # Consecutive beats (max +15 total)
    beats = min(e.consecutive_beats, 3)
    if beats > 0:
        score += beats * 5
        rationale.append(f"{beats} consecutive beats (+{beats*5})")

    return _clamp(score), {"earnings": "; ".join(rationale) or "Neutral earnings"}


def _score_data_quality(packet: AnalystEvidencePacket) -> tuple[float, dict]:
    """Score 0–100 based on how much data was successfully collected."""
    score = 0.0
    rationale: list[str] = []

    # Price data — mandatory (25 pts)
    score += 25
    rationale.append("Price data present (+25)")

    # Technical indicators — up to 25 pts (5 per indicator)
    if packet.technical:
        t = packet.technical
        tech_present = sum(1 for v in [
            t.rsi_14, t.macd_histogram, t.ema_200, t.vwap,
            t.support_levels or None,
        ] if v is not None)
        pts = min(tech_present * 5, 25)
        score += pts
        rationale.append(f"{tech_present} technical indicators (+{pts})")
    else:
        rationale.append("No technical data (+0)")

    # Fundamentals — 20 pts (stocks only, full credit if present)
    if packet.asset_type == "stock":
        if packet.fundamentals:
            score += 20
            rationale.append("Fundamentals present (+20)")
        else:
            rationale.append("Fundamentals missing for stock (+0)")
    else:
        score += 20  # not applicable to crypto/fx — don't penalise
        rationale.append("Non-stock asset — fundamentals N/A (+20)")

    # News — up to 15 pts (5 per article, min 3 for full)
    news_pts = min(len(packet.news) * 5, 15)
    score += news_pts
    rationale.append(f"{len(packet.news)} news items (+{news_pts})")

    # Macro — 15 pts
    if packet.macro:
        score += 15
        rationale.append("Macro context present (+15)")
    else:
        rationale.append("No macro data (+0)")

    return _clamp(score, 0, 100), {"data_quality": "; ".join(rationale)}


def _score_risk(
    data_quality: float,
    earnings: Optional[EarningsData],
    technical: Optional[TechnicalData],
    volume_ratio: Optional[float],
) -> tuple[float, dict]:
    """Score 0–100 for setup quality / risk. Higher = cleaner, lower-risk setup."""
    score = 50.0
    rationale: list[str] = []

    # Data quality proxy
    if data_quality > 80:
        score += 15; rationale.append("High data quality (+15)")
    elif data_quality < 40:
        score -= 15; rationale.append("Low data quality (−15)")

    # Earnings proximity
    if earnings and earnings.days_to_earnings is not None:
        dte = earnings.days_to_earnings
        if dte > 21:
            score += 10; rationale.append("No imminent earnings (+10)")
        elif dte < 7:
            score -= 10; rationale.append(f"Earnings in {dte}d — elevated risk (−10)")

    # Volume confirms direction
    if volume_ratio and volume_ratio > 1.2:
        score += 10; rationale.append(f"Volume confirms move {volume_ratio:.1f}x avg (+10)")

    # RSI extreme
    if technical and technical.rsi_14 is not None:
        rsi = technical.rsi_14
        if rsi < 20 or rsi > 80:
            score -= 10; rationale.append(f"RSI at extreme {rsi:.1f} (−10)")

    return _clamp(score), {"risk": "; ".join(rationale) or "Average risk setup"}


def _accuracy_adjustment(accuracy: AccuracyContext) -> tuple[float, str]:
    """Return historical accuracy adjustment (–20 to +20) and note."""
    if accuracy.n_signals < 10:
        return 0.0, f"Insufficient history ({accuracy.n_signals} signals)"

    dir_acc = accuracy.directional_accuracy or 0.0
    if dir_acc > 0.70:
        return +10.0, f"Strong historical accuracy {dir_acc*100:.0f}% (+10)"
    elif dir_acc > 0.60:
        return +5.0,  f"Good historical accuracy {dir_acc*100:.0f}% (+5)"
    elif dir_acc < 0.45:
        return -10.0, f"Poor historical accuracy {dir_acc*100:.0f}% (−10)"
    elif dir_acc < 0.55:
        return -5.0,  f"Below-average accuracy {dir_acc*100:.0f}% (−5)"
    return 0.0, f"Average historical accuracy {dir_acc*100:.0f}% (0)"


# ── Composite weights by intent ────────────────────────────────────────────────

_WEIGHTS: dict[str, dict[str, float]] = {
    "technical": {
        "technical": 0.40, "fundamental": 0.00, "news": 0.15,
        "macro": 0.20, "sentiment": 0.10, "earnings": 0.10, "risk": 0.05,
    },
    "fundamental": {
        "technical": 0.20, "fundamental": 0.40, "news": 0.10,
        "macro": 0.15, "sentiment": 0.00, "earnings": 0.15, "risk": 0.00,
    },
    "sentiment": {
        "technical": 0.10, "fundamental": 0.00, "news": 0.30,
        "macro": 0.20, "sentiment": 0.40, "earnings": 0.00, "risk": 0.00,
    },
    "general": {
        "technical": 0.25, "fundamental": 0.15, "news": 0.20,
        "macro": 0.20, "sentiment": 0.10, "earnings": 0.10, "risk": 0.00,
    },
}


def _composite(
    intent: str,
    tech: float,
    fund: Optional[float],
    news: float,
    macro: float,
    sent: Optional[float],
    earn: Optional[float],
    risk: float,
    hist_adj: float,
) -> float:
    """Compute intent-weighted composite score."""
    weights = _WEIGHTS.get(intent, _WEIGHTS["general"])
    total_w = 0.0
    total_s = 0.0

    mapping = {
        "technical":   tech,
        "fundamental": fund,
        "news":        news,
        "macro":       macro,
        "sentiment":   sent,
        "earnings":    earn,
        "risk":        risk,
    }

    for factor, w in weights.items():
        value = mapping.get(factor)
        if value is None or w == 0.0:
            continue
        total_s += value * w
        total_w += w

    base = (total_s / total_w) if total_w > 0 else 50.0
    return _clamp(base + hist_adj)


# ── Main node ──────────────────────────────────────────────────────────────────

async def run(state: AnalystState) -> dict:
    """
    Factor Scorer node.

    Reads evidence_packet from state, computes all factor scores deterministically,
    writes factor_scores back to state.
    """
    raw = state.get("evidence_packet")
    if not raw:
        logger.warning("[factor_scorer] No evidence_packet in state — skipping scoring")
        return {"factor_scores": None}

    try:
        packet = AnalystEvidencePacket.model_validate(raw)
    except Exception as exc:
        logger.error("[factor_scorer] Failed to parse evidence_packet: %s", exc)
        return {"factor_scores": None}

    intent = packet.query_intent
    price = packet.price.current_price
    volume_ratio = packet.price.volume_ratio

    # ── Score each factor ──────────────────────────────────────────────────────
    tech_score,  tech_rat  = _score_technical(packet.technical, price)
    fund_score,  fund_rat  = _score_fundamental(packet.fundamentals)
    news_score,  news_rat  = _score_news(packet.news)
    macro_score, macro_rat = _score_macro(packet.macro)
    sent_score,  sent_rat  = _score_sentiment(packet.sentiment)
    earn_score,  earn_rat  = _score_earnings(packet.earnings)
    dq_score,    dq_rat    = _score_data_quality(packet)
    risk_score,  risk_rat  = _score_risk(dq_score, packet.earnings, packet.technical, volume_ratio)
    hist_adj,    hist_note = _accuracy_adjustment(packet.accuracy)

    composite = _composite(
        intent, tech_score, fund_score, news_score, macro_score,
        sent_score, earn_score, risk_score, hist_adj,
    )

    if composite > 60:
        bias = "bullish"
    elif composite < 40:
        bias = "bearish"
    else:
        bias = "neutral"

    rationale = {
        **tech_rat, **fund_rat, **news_rat, **macro_rat,
        **sent_rat, **earn_rat, **dq_rat, **risk_rat,
        "historical_accuracy": hist_note,
    }

    bundle = FactorScoreBundle(
        technical_score=tech_score,
        fundamental_score=fund_score,
        news_score=news_score,
        macro_score=macro_score,
        sentiment_score=sent_score,
        earnings_score=earn_score,
        risk_score=risk_score,
        data_quality_score=dq_score,
        historical_accuracy_adjustment=hist_adj,
        composite_score=composite,
        composite_bias=bias,
        score_rationale=rationale,
    )

    logger.info(
        "[factor_scorer] symbol=%s intent=%s composite=%.1f bias=%s dq=%.1f",
        packet.symbol, intent, composite, bias, dq_score,
    )

    return {"factor_scores": bundle.model_dump()}
