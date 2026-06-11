"""
LangGraph Analyst Cycle — stateful graph.

Pipeline (USE_EVIDENCE_PIPELINE=True, default):
  intent → user_context_loader → evidence_collector → factor_scorer
         → reasoning → verification → synthesis → END

Legacy pipeline (USE_EVIDENCE_PIPELINE=False):
  intent → user_context_loader → tool_router → reasoning → verification → synthesis → END

The feature flag is read at graph-build time so the correct set of nodes/edges
is compiled once at startup. Restart the API to switch pipelines.

Verification conditional edge:
  - score >= threshold → synthesis → END
  - score <  threshold AND retry_count < max → reasoning (retry)
  - score <  threshold AND retry_count >= max → error_node → END
"""

import logging

from langgraph.graph import StateGraph, END
from langgraph.checkpoint.memory import MemorySaver

from app.graph.state import AnalystState
from app.graph.nodes import intent, reasoning, verification, synthesis, user_context_loader
from app.config import settings

logger = logging.getLogger(__name__)


def _route_after_verification(state: AnalystState) -> str:
    if state.get("verification_passed"):
        logger.info("[graph] verification PASSED — routing to synthesis")
        return "synthesis"

    retry_count = state.get("retry_count", 0)
    max_retries = settings.ANALYST_MAX_RETRIES

    if retry_count < max_retries:
        logger.warning(
            "[graph] verification FAILED (score=%.2f) — retry %d/%d",
            state.get("verification_score", 0.0),
            retry_count,
            max_retries,
        )
        return "retry"

    logger.error(
        "[graph] verification FAILED after %d retries — ending with error",
        retry_count,
    )
    return "error"


def _inject_error(state: AnalystState) -> dict:
    flagged = state.get("flagged_claims", []) or []
    if flagged and str(flagged[0]).startswith("Deep analysis unavailable:"):
        return {"error": str(flagged[0])}
    return {
        "error": (
            f"Analysis could not be verified after {state.get('retry_count', 0)} retries. "
            f"Flagged issues: {', '.join(flagged or ['unknown'])}"
        )
    }


def build_analyst_graph():
    """Build and compile the analyst StateGraph.

    Selects evidence pipeline or legacy pipeline based on settings.USE_EVIDENCE_PIPELINE.
    """
    graph = StateGraph(AnalystState)

    # ── Shared nodes (both pipelines) ────────────────────────────────────────
    graph.add_node("intent",              intent.run)
    graph.add_node("user_context_loader", user_context_loader.run)
    graph.add_node("reasoning",           reasoning.run)
    graph.add_node("verification",        verification.run)
    graph.add_node("synthesis",           synthesis.run)
    graph.add_node("error_node",          _inject_error)

    graph.set_entry_point("intent")
    graph.add_edge("intent", "user_context_loader")

    if settings.USE_EVIDENCE_PIPELINE:
        # ── Evidence pipeline nodes ───────────────────────────────────────
        from app.graph.nodes import evidence_collector, factor_scorer

        graph.add_node("evidence_collector", evidence_collector.run)
        graph.add_node("factor_scorer",      factor_scorer.run)

        graph.add_edge("user_context_loader", "evidence_collector")
        graph.add_edge("evidence_collector",  "factor_scorer")
        graph.add_edge("factor_scorer",       "reasoning")

        logger.info("[graph] Evidence pipeline enabled: evidence_collector → factor_scorer → reasoning")
    else:
        # ── Legacy pipeline nodes ─────────────────────────────────────────
        from app.graph.nodes import tool_router

        graph.add_node("tool_router", tool_router.run)

        graph.add_edge("user_context_loader", "tool_router")
        graph.add_edge("tool_router",         "reasoning")

        logger.info("[graph] Legacy pipeline enabled: tool_router → reasoning")

    # ── Shared downstream edges ───────────────────────────────────────────────
    graph.add_edge("reasoning",   "verification")
    graph.add_edge("synthesis",   END)
    graph.add_edge("error_node",  END)

    graph.add_conditional_edges(
        "verification",
        _route_after_verification,
        {
            "synthesis": "synthesis",
            "retry":     "reasoning",
            "error":     "error_node",
        },
    )

    checkpointer = MemorySaver()
    compiled = graph.compile(checkpointer=checkpointer)
    pipeline = "evidence" if settings.USE_EVIDENCE_PIPELINE else "legacy"
    logger.info("[graph] Analyst cycle compiled successfully (pipeline=%s)", pipeline)
    return compiled


# Module-level singleton — imported by the FastAPI router
analyst_graph = build_analyst_graph()
