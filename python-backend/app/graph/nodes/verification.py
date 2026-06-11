"""
Phase 6 — Deterministic Verification node (v2).

Claude Sonnet has been removed from this node. All checks are now pure Python.

Checks performed:
  1. Empty guard — reasoning_answer must be non-empty (unchanged from v1).
  2. Price integrity hard gate — existing deterministic regex check (unchanged).
  3. Bias alignment (new) — if composite_score is extreme (>70 or <30) and
     final_bias directly contradicts it, reduce confidence by 15 (not hard fail).
  4. Confidence bounds — clamp ReasoningOutput.confidence to 0–100.
  5. General intent auto-pass — unchanged.

Cost: $0. Runs in microseconds.

Legacy behaviour preserved:
  - verification_passed / verification_score / flagged_claims fields still written.
  - retry logic in graph.py is unchanged.
  - When evidence pipeline is disabled (USE_EVIDENCE_PIPELINE=False), the old
    price-integrity + auto-pass logic still runs correctly.
"""

import logging
import re
from typing import Optional

from app.config import settings
from app.graph.state import AnalystState

logger = logging.getLogger(__name__)


# ── Price Integrity Hard Gate (unchanged from v1) ────────────────────────────

_CURRENT_PRICE_RE = re.compile(
    r"""
    (?:
        currently?\s+(?:trading|priced?)\s+(?:at|around|near)\s*\$?\s*   |
        current\s+(?:market\s+)?price\s+(?:is|of|at|=|:)\s*\$?\s*        |
        (?:stock|share)s?\s+(?:is\s+)?(?:trading\s+)?at\s+\$\s*          |
        trading\s+at\s+(?:approximately\s+)?\$\s*                         |
        price[:\s]+\$\s*
    )
    ([\d,]+\.?\d*)
    """,
    re.IGNORECASE | re.VERBOSE,
)


def _check_price_integrity(tool_results: dict, reasoning_answer: str) -> list[str]:
    """
    Deterministic price integrity check (pure Python, no API).
    Returns a list with one flag string on violation, empty list if clean.
    """
    raw_price: Optional[float] = None
    try:
        raw_price = float(tool_results.get("quote", {}).get("price", 0) or 0)
    except (TypeError, ValueError):
        pass

    if not raw_price or raw_price <= 0:
        return []

    match = _CURRENT_PRICE_RE.search(reasoning_answer)
    if match is None:
        return []

    try:
        cited_price = float(match.group(1).replace(",", ""))
    except ValueError:
        return []

    if cited_price <= 1.0:
        return []

    deviation = abs(cited_price - raw_price) / raw_price
    if deviation > 0.01:
        return [
            f"DATA INTEGRITY FAIL: reasoning cites ${cited_price:.2f} as current price "
            f"but raw quote = ${raw_price:.2f} "
            f"(deviation {deviation * 100:.1f}% > 1.0% hard threshold). "
            "Retry required — do not use internal knowledge for prices."
        ]
    return []


# ── Bias alignment check (new, pure Python) ───────────────────────────────────

def _check_bias_alignment(
    factor_scores: Optional[dict],
    reasoning_output: Optional[dict],
) -> tuple[float, list[str]]:
    """
    Cross-check final_bias from ReasoningOutput against composite_score from FactorScores.
    Only flags when composite_score is extreme AND bias is a direct contradiction.

    Returns (confidence_penalty, flags).
    penalty is 0 normally; –15 on contradiction (reduces confidence but not hard fail).
    """
    if not factor_scores or not reasoning_output:
        return 0.0, []

    composite = factor_scores.get("composite_score", 50.0)
    composite_bias = factor_scores.get("composite_bias", "neutral")
    final_bias = reasoning_output.get("final_bias", "neutral")

    # Only flag extreme contradictions
    if composite > 70 and final_bias == "bearish":
        return -15.0, [
            f"Bias contradiction: composite_score={composite:.0f} (bullish territory) "
            f"but model concluded bearish — confidence reduced by 15."
        ]
    if composite < 30 and final_bias == "bullish":
        return -15.0, [
            f"Bias contradiction: composite_score={composite:.0f} (bearish territory) "
            f"but model concluded bullish — confidence reduced by 15."
        ]

    return 0.0, []


# ── Main node ─────────────────────────────────────────────────────────────────

async def run(state: AnalystState) -> dict:
    """
    Deterministic verification node (pure Python, no LLM).

    Evidence-pipeline path: runs bias-alignment check + price integrity.
    Legacy path: runs price integrity only (same as v1 without Claude).
    """
    retry_count     = state.get("retry_count", 0)
    reasoning_answer = state.get("reasoning_answer", "")
    reasoning_error  = state.get("error")
    tool_results     = state.get("tool_results") or {}
    intent           = state.get("intent", "general")
    factor_scores    = state.get("factor_scores")
    reasoning_output = state.get("reasoning_output")

    # ── Guard: empty reasoning answer ────────────────────────────────────────
    if not reasoning_answer or not reasoning_answer.strip():
        if reasoning_error and "Ollama/model not reachable" in str(reasoning_error):
            logger.warning("[verification] model unreachable: %s", reasoning_error)
            return {
                "verification_passed": False,
                "verification_score": 0.0,
                "flagged_claims": [reasoning_error],
                "retry_count": settings.ANALYST_MAX_RETRIES,
            }
        logger.warning(
            "[verification] reasoning_answer empty — hard-failing (retry %d/%d)",
            retry_count, settings.ANALYST_MAX_RETRIES,
        )
        return {
            "verification_passed": False,
            "verification_score": 0.0,
            "flagged_claims": ["Reasoning answer was empty — model returned no output. Retry required."],
            "retry_count": retry_count + 1,
        }

    # ── General intent auto-pass ──────────────────────────────────────────────
    if intent == "general":
        logger.info("[verification] general intent — auto-pass")
        return {
            "verification_passed": True,
            "verification_score": 1.0,
            "flagged_claims": [],
            "retry_count": retry_count,
        }

    # ── Price integrity hard gate (deterministic) ────────────────────────────
    price_flags = _check_price_integrity(tool_results, reasoning_answer)
    if price_flags:
        logger.warning("[verification] price integrity FAIL: %s", price_flags)
        return {
            "verification_passed": False,
            "verification_score": 0.0,
            "flagged_claims": price_flags,
            "retry_count": retry_count + 1,
        }

    # ── Bias alignment (evidence pipeline only) ──────────────────────────────
    all_flags: list[str] = []
    confidence_penalty = 0.0

    if settings.USE_EVIDENCE_PIPELINE and factor_scores and reasoning_output:
        penalty, bias_flags = _check_bias_alignment(factor_scores, reasoning_output)
        confidence_penalty += penalty
        all_flags.extend(bias_flags)
        if bias_flags:
            logger.info("[verification] bias alignment warning: %s", bias_flags)

    # ── Derive verification_score ────────────────────────────────────────────
    # Base confidence from reasoning_output (if available) or default
    base_confidence = 1.0
    if reasoning_output:
        raw_conf = reasoning_output.get("confidence", 80)
        base_confidence = min(float(raw_conf) / 100.0, 1.0)

    # Apply penalty (penalty is –15 → –0.15 on 0–1 scale)
    score = max(0.0, base_confidence + confidence_penalty / 100.0)
    passed = score >= settings.ANALYST_VERIFICATION_THRESHOLD

    logger.info(
        "[verification] intent=%s score=%.2f passed=%s flags=%d penalty=%.0f retry=%d",
        intent, score, passed, len(all_flags), confidence_penalty, retry_count,
    )

    return {
        "verification_passed": passed,
        "verification_score": round(score, 3),
        "flagged_claims": all_flags,
        "retry_count": retry_count + (0 if passed else 1),
    }
