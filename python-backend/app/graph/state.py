"""AnalystState — the single source of truth flowing through every graph node."""

from typing import TypedDict, Optional, List, Literal


class AnalystState(TypedDict):
    """
    Canonical state object for the Analyst Cycle graph.
    Every node reads from and writes to this dict.
    LangGraph merges node return dicts into this state automatically.
    """

    # ── Input ────────────────────────────────────────────────────────────────
    user_message: str
    user_id: str
    thread_id: Optional[str]       # LangGraph checkpointer thread key

    # ── Phase 1: Intent Classification ───────────────────────────────────────
    intent: Optional[Literal["technical", "fundamental", "sentiment", "general"]]
    symbol: Optional[str]          # Extracted ticker (e.g. "AAPL", "BTC")
    intent_confidence: Optional[float]

    # ── Phase 2: Tool Selection & Data Fetch ─────────────────────────────────
    tool_results: Optional[dict]   # Serialised output from all tools called

    # ── Phase 3: DeepSeek-R1 Reasoning ───────────────────────────────────────
    cot_thinking: Optional[str]    # Raw <think>...</think> content (CoT)
    reasoning_answer: Optional[str]  # Final answer after </think>

    # ── Phase 4: Verification ─────────────────────────────────────────────────
    verification_passed: Optional[bool]
    verification_score: Optional[float]
    flagged_claims: Optional[List[str]]
    retry_count: int               # Increments on each failed verification

    # ── Phase 1.5: User Memory Context (loaded before reasoning) ────────────────
    user_profile: Optional[dict]            # Firestore profile facts {experience_level, risk_tolerance, …}
    user_memory_context: Optional[str]      # ChromaDB recalled snippets (formatted string)
    prior_symbol_analyses: Optional[List]   # Previous analyses of same symbol for this user

    # ── UIP / Persistent Analyst fields (Layer 1+2+3) ────────────────────────
    uip: Optional[dict]                     # Full UserIntelligenceProfile dict
    coaching_preamble: Optional[str]        # 400-token synthesized preamble for CoachAgent
    calibrated_weights: Optional[dict]      # Per-user/symbol learned weights from logistic regression
    signal_component_scores: Optional[dict] # {"candle": 0.6, "rsi": -0.3, ...} — for accuracy learning

    # ── Phase 5: Synthesis & Output ──────────────────────────────────────────
    coach_response: Optional[str]      # Dean persona short narration
    scenario_cards: Optional[dict]     # {"bull": {...}, "base": {...}, "bear": {...}}
    audio_url: Optional[str]           # Served MP3 path if Cartesia enabled
    coaching_lesson_id: Optional[str]  # Lesson to surface based on topic progression

    # ── Phase 3 (v2): Evidence Pipeline ──────────────────────────────────────
    # Populated by evidence_collector → factor_scorer → reasoning (new path).
    # All fields are Optional so the old tool_router path still works unchanged.
    evidence_packet: Optional[dict]       # serialised AnalystEvidencePacket
    factor_scores: Optional[dict]         # serialised FactorScoreBundle
    reasoning_output: Optional[dict]      # serialised ReasoningOutput (structured)
    model_chain_used: Optional[List[str]] # which models were actually invoked, in order

    # ── Error Handling ────────────────────────────────────────────────────────
    error: Optional[str]
