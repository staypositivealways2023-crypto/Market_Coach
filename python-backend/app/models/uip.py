"""User Intelligence Profile (UIP) — structured, versioned per-user trader profile.

Built deterministically from Firestore + ChromaDB data, rebuilt daily.
Stored at: users/{uid}/uip/current

The coaching_preamble (400 tokens) is the only LLM-generated field (Phase 2).
All other fields are pure computation — never hallucinated.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Optional
from pydantic import BaseModel, Field


class RiskDNA(BaseModel):
    """Derived from paper trade outcomes — how this user actually sizes and manages risk."""

    avg_position_size_pct: float = 0.0    # avg position value as % of portfolio balance
    max_loss_pct: float = 0.0             # worst single trade loss as % of position value
    avg_win_pct: float = 0.0              # avg winning trade return %
    avg_loss_pct: float = 0.0             # avg losing trade return %
    win_rate: float = 0.0                 # % of closed trades that were profitable
    stop_discipline_rate: float = 0.0     # % of closed trades closed by SL (vs manual)
    avg_hold_hours: float = 0.0           # avg hours between open and close
    total_trades: int = 0                 # total closed trades analysed
    regime: str = "unknown"               # "aggressive" | "moderate" | "conservative" | "unknown"


class AssetAffinity(BaseModel):
    """How deeply a user engages with a specific symbol."""

    symbol: str
    interaction_count: int = 0            # analyses run + paper trades opened
    is_crypto: bool = False
    directional_accuracy: Optional[float] = None   # hit rate from signal_logs outcomes
    total_signals: int = 0                # total signals logged for this symbol
    last_seen_at: Optional[datetime] = None


class BehaviouralFlags(BaseModel):
    """Detected trading behaviour patterns from paper trade data."""

    overconcentration_flag: bool = False       # any single position > 40% of portfolio
    overconcentration_symbol: Optional[str] = None
    stop_discipline_ok: bool = True            # stop_discipline_rate >= 0.5
    negative_expectancy: bool = False          # avg_loss_pct > avg_win_pct (losing more than winning)
    low_win_rate: bool = False                 # win_rate < 0.40


class UserIntelligenceProfile(BaseModel):
    """Structured, versioned per-user trader profile.

    All fields except coaching_preamble and dna_summary are computed
    deterministically — no LLM involvement in the base build.
    """

    uid: str
    version: int = 1                      # increments on each rebuild
    generated_at: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))

    # Risk DNA — from paper trade outcomes
    risk_dna: RiskDNA = Field(default_factory=RiskDNA)

    # Asset affinity — symbols the user actually interacts with (top 15)
    asset_affinity: list[AssetAffinity] = Field(default_factory=list)

    # Learning state — from topic_progress
    learning_gaps: list[str] = Field(default_factory=list)    # "new" or "familiar" topics
    mastered_topics: list[str] = Field(default_factory=list)  # "proficient" or "advanced"

    # Signal accuracy per symbol (directional hit rate, requires >= 5 outcomes)
    signal_accuracy_by_symbol: dict[str, float] = Field(default_factory=dict)

    # Behavioural flags
    behavioural_flags: BehaviouralFlags = Field(default_factory=BehaviouralFlags)

    # LLM-generated fields (populated in Phase 2 by Haiku)
    coaching_preamble: str = ""            # 400-token personalised preamble for CoachAgent
    dna_summary: str = ""                  # 3-sentence "Your Trading DNA" shown on Profile screen
    preamble_generated_at: Optional[datetime] = None

    # Delta notes — appended by analyst_memory_writer after each run
    delta_notes: list[str] = Field(default_factory=list)

    # ── Serialisation ─────────────────────────────────────────────────────────

    def to_firestore(self) -> dict:
        """Firestore-safe dict."""
        d = self.model_dump(mode="json")
        d["generated_at"] = self.generated_at.isoformat()
        if self.preamble_generated_at:
            d["preamble_generated_at"] = self.preamble_generated_at.isoformat()
        # Serialize asset_affinity datetimes
        for af in d.get("asset_affinity", []):
            if af.get("last_seen_at") and not isinstance(af["last_seen_at"], str):
                af["last_seen_at"] = af["last_seen_at"].isoformat() if af["last_seen_at"] else None
        return d

    @classmethod
    def from_firestore(cls, data: dict) -> "UserIntelligenceProfile":
        """Re-hydrate from Firestore document dict."""
        for key in ("generated_at", "preamble_generated_at"):
            val = data.get(key)
            if isinstance(val, str):
                try:
                    data[key] = datetime.fromisoformat(val)
                except Exception:
                    data[key] = None
        # Re-hydrate asset_affinity last_seen_at
        for af in data.get("asset_affinity", []):
            val = af.get("last_seen_at")
            if isinstance(val, str):
                try:
                    af["last_seen_at"] = datetime.fromisoformat(val)
                except Exception:
                    af["last_seen_at"] = None
        return cls(**data)

    def to_legacy_profile(self) -> dict:
        """Return a legacy-compatible dict for user_context_service backwards compatibility."""
        return {
            "risk_regime": self.risk_dna.regime,
            "win_rate": self.risk_dna.win_rate,
            "stop_discipline": self.risk_dna.stop_discipline_rate,
            "learning_gaps": self.learning_gaps,
            "mastered_topics": self.mastered_topics,
            "top_symbols": [a.symbol for a in self.asset_affinity[:5]],
        }
