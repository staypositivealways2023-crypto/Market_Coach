"""
AnalystEvidencePacket — the single structured object that flows from
evidence_collector → factor_scorer → reasoning → writer.

Design principle:
  All raw data is normalised here before any model sees it.
  Scores are calculated deterministically in factor_scorer.py.
  LLMs receive the scored summary, not raw JSON blobs.
"""

from __future__ import annotations

from datetime import datetime
from typing import Optional

from pydantic import BaseModel, Field


# ── Evidence sub-models ────────────────────────────────────────────────────────


class PriceData(BaseModel):
    current_price: float
    change_1d_pct: float = 0.0
    change_5d_pct: Optional[float] = None
    change_1m_pct: Optional[float] = None
    volume: Optional[float] = None
    avg_volume_20d: Optional[float] = None
    volume_ratio: Optional[float] = None          # volume / avg_volume_20d


class TechnicalData(BaseModel):
    rsi_14: Optional[float] = None
    macd_line: Optional[float] = None
    macd_signal: Optional[float] = None
    macd_histogram: Optional[float] = None
    ema_20: Optional[float] = None
    ema_50: Optional[float] = None
    ema_200: Optional[float] = None
    vwap: Optional[float] = None
    bb_upper: Optional[float] = None
    bb_lower: Optional[float] = None
    bb_mid: Optional[float] = None
    atr_14: Optional[float] = None
    support_levels: list[float] = Field(default_factory=list)
    resistance_levels: list[float] = Field(default_factory=list)
    trend_direction: Optional[str] = None         # "uptrend" | "downtrend" | "sideways"
    trend_strength: Optional[float] = None        # 0.0 – 1.0


class FundamentalsData(BaseModel):
    pe_ratio: Optional[float] = None
    pb_ratio: Optional[float] = None
    ev_ebitda: Optional[float] = None
    revenue_growth_yoy: Optional[float] = None    # fraction, e.g. 0.12 = 12 %
    earnings_growth_yoy: Optional[float] = None
    gross_margin: Optional[float] = None
    net_margin: Optional[float] = None
    debt_equity: Optional[float] = None
    free_cash_flow: Optional[float] = None        # absolute $
    intrinsic_value_estimate: Optional[float] = None
    margin_of_safety: Optional[float] = None      # fraction, e.g. 0.20 = 20 %


class EarningsData(BaseModel):
    next_earnings_date: Optional[str] = None      # ISO date string
    days_to_earnings: Optional[int] = None
    last_eps_surprise_pct: Optional[float] = None
    last_revenue_surprise_pct: Optional[float] = None
    consecutive_beats: int = 0
    eps_trend: Optional[str] = None               # "beat" | "miss" | "in-line"


class NewsItem(BaseModel):
    headline: str
    source: str = ""
    sentiment_score: float = 0.0                  # –1 (negative) to +1 (positive)
    relevance: float = 1.0                        # 0 – 1
    published_at: Optional[str] = None            # ISO datetime string


class MacroContext(BaseModel):
    vix: Optional[float] = None
    fed_funds_rate: Optional[float] = None
    yield_10y: Optional[float] = None
    sector_performance_1m: Optional[float] = None  # fraction
    sector_relative_strength: Optional[float] = None
    market_regime: Optional[str] = None            # "risk-on" | "risk-off" | "neutral"


class SentimentData(BaseModel):
    overall_score: Optional[float] = None          # –1 to +1
    news_sentiment: Optional[float] = None
    social_sentiment: Optional[float] = None
    options_put_call_ratio: Optional[float] = None
    short_interest_pct: Optional[float] = None


class UserContext(BaseModel):
    user_level: str = "intermediate"               # "beginner" | "intermediate" | "advanced"
    risk_tolerance: Optional[str] = None           # "conservative" | "moderate" | "aggressive"
    trading_style: Optional[str] = None            # "day_trader" | "swing_trader" | "long_term_investor"
    preferred_assets: list[str] = Field(default_factory=list)
    topic_proficiencies: dict[str, str] = Field(default_factory=dict)  # topic → level
    prior_symbol_analyses: list[dict] = Field(default_factory=list)
    coaching_notes: list[str] = Field(default_factory=list)
    memory_snippets: list[str] = Field(default_factory=list)


class AccuracyContext(BaseModel):
    directional_accuracy: Optional[float] = None  # 0 – 1
    n_signals: int = 0
    accuracy_by_horizon: dict[str, float] = Field(default_factory=dict)  # "1d" → 0.62
    last_signal_outcome: Optional[str] = None      # "correct" | "incorrect" | "pending"
    calibration_note: Optional[str] = None         # human-readable guidance


# ── Top-level evidence packet ──────────────────────────────────────────────────


class AnalystEvidencePacket(BaseModel):
    # Identity
    symbol: str
    asset_type: str                                # "stock" | "crypto" | "etf" | "fx"
    exchange: Optional[str] = None                 # "ASX" | "NASDAQ" | "NYSE" | "CRYPTO"
    timeframe: str = "1D"
    horizon: str = "5d"
    query_intent: str                              # "technical" | "fundamental" | "sentiment" | "general"
    timestamp: datetime = Field(default_factory=datetime.utcnow)

    # Evidence layers (all Optional except price)
    price: PriceData
    technical: Optional[TechnicalData] = None
    fundamentals: Optional[FundamentalsData] = None
    earnings: Optional[EarningsData] = None
    news: list[NewsItem] = Field(default_factory=list)
    macro: Optional[MacroContext] = None
    sentiment: Optional[SentimentData] = None
    user: UserContext = Field(default_factory=UserContext)
    accuracy: AccuracyContext = Field(default_factory=AccuracyContext)

    # Data quality tracking — populated by evidence_collector
    missing_sources: list[str] = Field(default_factory=list)
    failed_sources: list[str] = Field(default_factory=list)
    data_freshness: dict[str, str] = Field(default_factory=dict)  # source → "fresh"|"stale"|"missing"


# ── Factor score bundle ────────────────────────────────────────────────────────


class FactorScoreBundle(BaseModel):
    technical_score: float                         # 0 – 100
    fundamental_score: Optional[float] = None      # None for crypto / fx / general intent
    news_score: float = 50.0                       # 0 – 100
    macro_score: float = 50.0                      # 0 – 100
    sentiment_score: Optional[float] = None        # 0 – 100, None if no data
    earnings_score: Optional[float] = None         # 0 – 100, None for crypto
    risk_score: float = 50.0                       # 0 – 100 (higher = cleaner setup)
    data_quality_score: float = 50.0              # 0 – 100
    historical_accuracy_adjustment: float = 0.0    # –20 to +20
    composite_score: float = 50.0                 # intent-weighted combination
    composite_bias: str = "neutral"               # "bullish" | "bearish" | "neutral"
    score_rationale: dict[str, str] = Field(default_factory=dict)  # factor → one-line reason


# ── Reasoning output ───────────────────────────────────────────────────────────


class ReasoningOutput(BaseModel):
    bull_thesis: str
    bear_thesis: str
    base_case: str
    final_bias: str                                # "bullish" | "bearish" | "neutral"
    confidence: float                              # 0 – 100
    probable_move_low_pct: float                   # downside %, e.g. –8.0
    probable_move_high_pct: float                  # upside %, e.g. +12.0
    key_risks: list[str] = Field(default_factory=list)
    view_changers: list[str] = Field(default_factory=list)
    reasoning_chain: str = ""                      # CoT from model (stripped <think> block)
    model_used: str = ""
