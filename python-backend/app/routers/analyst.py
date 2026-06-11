"""
/api/analyst — Analyst Cycle endpoints.

POST /api/analyst/query   — run the full 5-node LangGraph cycle
GET  /api/analyst/audio/{file_id} — serve Cartesia-generated MP3
"""

import uuid
import os
import logging
from pathlib import Path
from typing import Optional

from fastapi import APIRouter, BackgroundTasks, HTTPException
from fastapi.responses import FileResponse
from pydantic import BaseModel

from app.graph.graph import analyst_graph
from app.graph.state import AnalystState
from app.services.signal_log_service import signal_log_service
from app.workers.analyst_memory_writer import run as _run_memory_writer

logger = logging.getLogger(__name__)
router = APIRouter()

AUDIO_DIR = Path("/app/audio_cache")


# ── Request / Response models ─────────────────────────────────────────────────

class AnalystQueryRequest(BaseModel):
    message: str
    user_id: str = "anonymous"
    thread_id: str | None = None   # Supply to resume a prior conversation


class AnalystQueryResponse(BaseModel):
    thread_id: str
    intent: str | None = None
    symbol: str | None = None
    intent_confidence: float | None = None
    cot_thinking: str | None = None
    reasoning_answer: str | None = None
    verification_passed: bool | None = None
    verification_score: float | None = None
    flagged_claims: list[str] | None = None
    coach_response: str | None = None
    scenario_cards: dict | None = None
    audio_url: str | None = None
    error: str | None = None
    signal_id: str | None = None            # set when signal was successfully logged
    coaching_lesson_id: str | None = None   # lesson to surface based on topic progression
    # Evidence pipeline fields (new, additive — Flutter ignores unknown JSON fields)
    evidence_packet: dict | None = None     # serialised AnalystEvidencePacket
    factor_scores: dict | None = None       # serialised FactorScoreBundle
    reasoning_output: dict | None = None    # serialised ReasoningOutput
    model_chain_used: list[str] | None = None  # which models were actually invoked


# ── Background helpers ────────────────────────────────────────────────────────

async def _fetch_price(symbol: str) -> Optional[float]:
    """Fetch current price via yfinance fast_info. Returns None on any error."""
    try:
        import asyncio
        import yfinance as yf

        def _sync():
            ticker = yf.Ticker(symbol if not symbol.endswith("-USD") else symbol)
            fi = ticker.fast_info
            return float(getattr(fi, "last_price", None) or 0) or None

        price = await asyncio.wait_for(
            asyncio.get_event_loop().run_in_executor(None, _sync),
            timeout=5.0,
        )
        return price
    except Exception as exc:
        logger.warning("[analyst] Price fetch failed for %s: %s", symbol, exc)
        return None


def _infer_direction_from_state(state: dict) -> str:
    """Scan coach_response for a direction word. Default: neutral."""
    text = (state.get("coach_response") or "").lower()
    if "bullish" in text:
        return "bullish"
    if "bearish" in text:
        return "bearish"
    return "neutral"


async def _write_memory_background(state: dict, user_id: str) -> None:
    """Fire-and-forget memory writer. Never raises."""
    try:
        symbol = state.get("symbol")
        if not symbol or user_id in ("anonymous", "dev_user", ""):
            return
        await _run_memory_writer(
            uid=user_id,
            symbol=symbol,
            intent=state.get("intent", "general"),
            user_message=state.get("user_message", ""),
            coach_response=state.get("coach_response") or "",
            reasoning_answer=state.get("reasoning_answer") or "",
            direction=_infer_direction_from_state(state),
            verification_score=state.get("verification_score") or 0.0,
        )
    except Exception as exc:
        logger.error("[analyst] Memory write background error: %s", exc)


async def _log_signal_background(state: dict, user_id: str, thread_id: str) -> None:
    """Background task: fetch price and write signal log. Never raises."""
    symbol = state.get("symbol")
    if not symbol:
        return  # general-intent queries have no symbol — skip

    price = await _fetch_price(symbol)
    if price is None:
        logger.warning("[analyst] Skipping signal log — price unavailable for %s", symbol)
        return

    await signal_log_service.log_signal(
        user_id=user_id,
        thread_id=thread_id,
        symbol=symbol,
        intent=state.get("intent", "general"),
        price_at_signal=price,
        verification_score=state.get("verification_score") or 0.0,
        scenario_cards=state.get("scenario_cards"),
        component_scores=state.get("signal_component_scores"),  # Layer 2: per-component scores
    )


# ── Routes ────────────────────────────────────────────────────────────────────

@router.post("/query", response_model=AnalystQueryResponse)
async def run_analyst_query(request: AnalystQueryRequest, background_tasks: BackgroundTasks):
    """
    Run the full Analyst Cycle (intent → tools → reasoning → verify → synthesis).
    Supply thread_id to continue an existing session with memory.
    """
    thread_id = request.thread_id or str(uuid.uuid4())

    # Build initial state — only required fields; LangGraph fills the rest
    initial_state: AnalystState = {
        "user_message":        request.message,
        "user_id":             request.user_id,
        "thread_id":           thread_id,
        "intent":                  None,
        "symbol":                  None,
        "intent_confidence":       None,
        "user_profile":            None,
        "user_memory_context":     None,
        "prior_symbol_analyses":   None,
        # UIP / Persistent Analyst fields (Layer 1+2+3)
        "uip":                     None,
        "coaching_preamble":       None,
        "calibrated_weights":      None,
        "signal_component_scores": None,
        "tool_results":            None,
        "cot_thinking":            None,
        "reasoning_answer":        None,
        "verification_passed":     None,
        "verification_score":      None,
        "flagged_claims":          None,
        "retry_count":             0,
        "coach_response":          None,
        "scenario_cards":          None,
        "audio_url":               None,
        "coaching_lesson_id":      None,
        "error":                   None,
        # Evidence pipeline fields
        "evidence_packet":     None,
        "factor_scores":       None,
        "reasoning_output":    None,
        "model_chain_used":    None,
    }

    config = {"configurable": {"thread_id": thread_id}}

    try:
        logger.info(
            "[analyst] Starting query for user=%s thread=%s msg=%r",
            request.user_id, thread_id, request.message[:80],
        )
        final_state = await analyst_graph.ainvoke(initial_state, config=config)

    except Exception as e:
        logger.exception("[analyst] Graph execution failed: %s", e)
        raise HTTPException(status_code=500, detail=f"Analyst graph error: {e}")

    # Fire background tasks only for successful, symbol-bearing analyses
    if final_state.get("verification_passed") and final_state.get("symbol"):
        background_tasks.add_task(
            _log_signal_background, final_state, request.user_id, thread_id
        )
        background_tasks.add_task(
            _write_memory_background, final_state, request.user_id
        )

    return AnalystQueryResponse(
        thread_id=           thread_id,
        intent=              final_state.get("intent"),
        symbol=              final_state.get("symbol"),
        intent_confidence=   final_state.get("intent_confidence"),
        cot_thinking=        final_state.get("cot_thinking"),
        reasoning_answer=    final_state.get("reasoning_answer"),
        verification_passed= final_state.get("verification_passed"),
        verification_score=  final_state.get("verification_score"),
        flagged_claims=      final_state.get("flagged_claims"),
        coach_response=       final_state.get("coach_response"),
        scenario_cards=       final_state.get("scenario_cards"),
        audio_url=            final_state.get("audio_url"),
        error=                final_state.get("error"),
        coaching_lesson_id=   final_state.get("coaching_lesson_id"),
        # Evidence pipeline fields
        evidence_packet=      final_state.get("evidence_packet"),
        factor_scores=        final_state.get("factor_scores"),
        reasoning_output=     final_state.get("reasoning_output"),
        model_chain_used=     final_state.get("model_chain_used"),
    )


@router.get("/audio/{file_id}")
async def serve_audio(file_id: str):
    """Serve a Cartesia-generated WAV by file ID."""
    # Sanitise file_id — only allow UUID-shaped strings
    try:
        uuid.UUID(file_id)
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid file_id")

    filepath = AUDIO_DIR / f"{file_id}.wav"
    if not filepath.exists():
        raise HTTPException(status_code=404, detail="Audio file not found")

    return FileResponse(filepath, media_type="audio/wav")
