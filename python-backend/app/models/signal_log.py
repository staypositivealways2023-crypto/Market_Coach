"""Signal Log Models — persist every analyst decision for accuracy tracking.

Firestore layout:
  signal_logs/{signal_id}                      → SignalLog
  signal_logs/{signal_id}/outcomes/{horizon}   → OutcomeRecord

Horizons: "1d", "5d", "10d", "30d"
"""

from __future__ import annotations

import re
import uuid
from datetime import datetime, timezone
from typing import Literal, Optional

from pydantic import BaseModel, Field


# ── Helpers ───────────────────────────────────────────────────────────────────

HORIZONS = ("1d", "5d", "10d", "30d")

HorizonStr = Literal["1d", "5d", "10d", "30d"]
DirectionStr = Literal["bullish", "bearish", "neutral"]
StatusStr = Literal["awaiting_outcome", "partial", "completed"]
IntentStr = Literal["technical", "fundamental", "sentiment", "general"]


def parse_price_target(target: Optional[str]) -> Optional[float]:
    """Extract a numeric value from a target string.

    Handles:
      "$205"      → 205.0   (absolute price)
      "$205.50"   → 205.5
      "+8%"       → None    (relative — caller must handle via pct field)
      "-15%"      → None
      "205"       → 205.0

    Returns None when the string is a relative-% expression or unparseable.
    """
    if not target:
        return None
    # Reject pure-percentage strings like "+8%" / "-15%" / "8%"
    if re.search(r'%', target):
        return None
    # Strip currency symbols and commas, then parse
    cleaned = re.sub(r'[$,]', '', target.strip())
    try:
        return float(cleaned)
    except ValueError:
        return None


def parse_pct_target(target: Optional[str]) -> Optional[float]:
    """Return the numeric percentage from a relative target like '+8%' or '-15%'.

    Returns None for absolute price strings.
    """
    if not target:
        return None
    m = re.search(r'([+-]?\d+(?:\.\d+)?)\s*%', target)
    if m:
        return float(m.group(1))
    return None


def infer_direction(scenario_cards: Optional[dict]) -> DirectionStr:
    """Derive a direction label from scenario card probabilities.

    Rule:
      bull_prob > bear_prob AND bull_prob >= 40 → bullish
      bear_prob > bull_prob AND bear_prob >= 40 → bearish
      else                                       → neutral
    """
    if not scenario_cards:
        return "neutral"

    def _prob(card_key: str) -> float:
        card = scenario_cards.get(card_key, {})
        raw = card.get("probability", "0%")
        if isinstance(raw, (int, float)):
            return float(raw)
        m = re.search(r'(\d+(?:\.\d+)?)', str(raw))
        return float(m.group(1)) if m else 0.0

    bull = _prob("bull")
    bear = _prob("bear")

    if bull >= bear and bull >= 40:
        return "bullish"
    if bear > bull and bear >= 40:
        return "bearish"
    return "neutral"


# ── Core models ───────────────────────────────────────────────────────────────

class SignalLog(BaseModel):
    """One analyst decision logged at signal_logs/{signal_id}."""

    signal_id: str = Field(default_factory=lambda: str(uuid.uuid4()))
    user_id: str
    thread_id: Optional[str] = None

    # What was analysed
    symbol: str
    intent: IntentStr

    # When and at what price
    timestamp: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))
    price_at_signal: float

    # The verdict
    direction: DirectionStr
    verification_score: float = 0.0

    # Scenario targets (raw strings as returned by synthesis)
    bull_target_str: Optional[str] = None      # e.g. "$205"
    bull_probability: Optional[float] = None   # 0.0–1.0
    base_target_str: Optional[str] = None
    base_probability: Optional[float] = None
    bear_target_str: Optional[str] = None
    bear_probability: Optional[float] = None

    # Parsed numeric targets (None for %-relative targets)
    bull_target_price: Optional[float] = None
    bull_target_pct: Optional[float] = None    # set when target is "+8%"
    base_target_price: Optional[float] = None
    base_target_pct: Optional[float] = None
    bear_target_price: Optional[float] = None
    bear_target_pct: Optional[float] = None

    # Risk levels
    stop_loss: Optional[float] = None
    take_profit: Optional[float] = None

    # Component scores at time of signal — populated by SignalEngine (Layer 2)
    # {"candle": 0.6, "rsi": -0.3, "macd": 0.8, "ema": 0.5, "bb": 0.2, "vol": 0.1}
    # Used by signal_calibration_service for per-user logistic regression.
    component_scores: Optional[dict] = None

    # Lifecycle
    status: StatusStr = "awaiting_outcome"
    created_at: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))

    # ── Factory ──────────────────────────────────────────────────────────────

    @classmethod
    def from_analyst_response(
        cls,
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
    ) -> "SignalLog":
        """Build a SignalLog from an AnalystQueryResponse dict."""

        direction = infer_direction(scenario_cards)

        def _prob_float(card_key: str) -> Optional[float]:
            if not scenario_cards:
                return None
            card = scenario_cards.get(card_key, {})
            raw = card.get("probability", None)
            if raw is None:
                return None
            if isinstance(raw, (int, float)):
                return float(raw) / 100.0
            m = re.search(r'(\d+(?:\.\d+)?)', str(raw))
            return float(m.group(1)) / 100.0 if m else None

        def _target_str(card_key: str) -> Optional[str]:
            if not scenario_cards:
                return None
            return scenario_cards.get(card_key, {}).get("target")

        bull_str  = _target_str("bull")
        base_str  = _target_str("base")
        bear_str  = _target_str("bear")

        return cls(
            user_id=user_id,
            thread_id=thread_id,
            symbol=symbol.upper(),
            intent=intent if intent in ("technical", "fundamental", "sentiment", "general") else "general",
            price_at_signal=price_at_signal,
            direction=direction,
            verification_score=verification_score,
            bull_target_str=bull_str,
            bull_probability=_prob_float("bull"),
            base_target_str=base_str,
            base_probability=_prob_float("base"),
            bear_target_str=bear_str,
            bear_probability=_prob_float("bear"),
            bull_target_price=parse_price_target(bull_str),
            bull_target_pct=parse_pct_target(bull_str),
            base_target_price=parse_price_target(base_str),
            base_target_pct=parse_pct_target(base_str),
            bear_target_price=parse_price_target(bear_str),
            bear_target_pct=parse_pct_target(bear_str),
            stop_loss=stop_loss,
            take_profit=take_profit,
            component_scores=component_scores,
        )

    # ── Serialisation ─────────────────────────────────────────────────────────

    def to_firestore(self) -> dict:
        """Firestore-safe dict (datetime → ISO string)."""
        d = self.model_dump()
        d["timestamp"] = self.timestamp.isoformat()
        d["created_at"] = self.created_at.isoformat()
        return d

    @classmethod
    def from_firestore(cls, data: dict) -> "SignalLog":
        """Re-hydrate from a Firestore document dict."""
        for key in ("timestamp", "created_at"):
            val = data.get(key)
            if isinstance(val, str):
                data[key] = datetime.fromisoformat(val)
        return cls(**data)


# ── Outcome record ────────────────────────────────────────────────────────────

class OutcomeRecord(BaseModel):
    """Price outcome for one horizon, stored at
    signal_logs/{signal_id}/outcomes/{horizon}.
    """

    signal_id: str
    horizon: HorizonStr
    checked_at: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))

    # Actual market data at check time
    price_at_check: float
    actual_return_pct: float   # (price_at_check - price_at_signal) / price_at_signal * 100

    # Directional accuracy
    directional_hit: bool      # price moved in predicted direction

    # Target accuracy
    bull_target_hit: bool = False
    base_target_hit: bool = False
    bear_target_hit: bool = False

    # Distance from targets (positive = target exceeded, negative = fell short)
    pct_from_bull: Optional[float] = None   # (price_at_check - bull_target) / bull_target * 100
    pct_from_base: Optional[float] = None
    pct_from_bear: Optional[float] = None

    def to_firestore(self) -> dict:
        d = self.model_dump()
        d["checked_at"] = self.checked_at.isoformat()
        return d

    @classmethod
    def from_firestore(cls, data: dict) -> "OutcomeRecord":
        val = data.get("checked_at")
        if isinstance(val, str):
            data["checked_at"] = datetime.fromisoformat(val)
        return cls(**data)
