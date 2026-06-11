"""
Phase 5 — Reasoning node (v2).

Two paths depending on settings.USE_EVIDENCE_PIPELINE:

  NEW PATH (USE_EVIDENCE_PIPELINE=True):
    Reads evidence_packet + factor_scores from state.
    Builds a compact scored-evidence prompt (400–700 tokens).
    Tries models in REASONING_MODEL_CHAIN order until one succeeds:
      qwen3:4b (Ollama) → deepseek-r1:14b (Ollama) → Groq → Together → Claude Haiku → Sonnet
    Produces structured ReasoningOutput JSON + writes reasoning_answer for synthesis.

  LEGACY PATH (USE_EVIDENCE_PIPELINE=False):
    Identical to the original implementation — reads tool_results, uses ANALYST_DEEPSEEK_MODEL.
    Kept for rollback safety.

Temperature: 0.3 (factual financial reasoning).
Max tokens: 1500 (CoT + JSON answer fits comfortably).
"""

import json
import logging
import re

import httpx

from app.config import settings
from app.graph.state import AnalystState
from app.graph.prompts import (
    TECHNICAL_PROMPT,
    FUNDAMENTAL_PROMPT,
    SENTIMENT_PROMPT,
    GENERAL_PROMPT,
)
from app.models.evidence_packet import (
    AnalystEvidencePacket,
    FactorScoreBundle,
    ReasoningOutput,
)

logger = logging.getLogger(__name__)

TIMEOUT = 120.0


# ══════════════════════════════════════════════════════════════════════════════
# EVIDENCE PIPELINE — new reasoning path
# ══════════════════════════════════════════════════════════════════════════════

EVIDENCE_REASONING_PROMPT = """\
You are a financial analyst. The factor scores and evidence have been pre-calculated.
Your job: use the scores as your starting point, build the three scenario theses, \
assess risk, and flag what would change the view.

RULES:
- DO NOT recalculate scores — they are given.
- ONLY cite numbers that appear in the Evidence section below.
- NEVER use your training knowledge for prices, indicators, or targets.
- Keep each thesis to 2–3 sentences.

=== FACTOR SCORES ({intent}) ===
Technical:    {technical_score:.0f}/100 — {tech_rationale}
Fundamental:  {fundamental_score}
News:         {news_score:.0f}/100 — {news_rationale}
Macro:        {macro_score:.0f}/100 — {macro_rationale}
Sentiment:    {sentiment_score}
Earnings:     {earnings_score}
Risk setup:   {risk_score:.0f}/100
Data quality: {data_quality:.0f}/100
Hist. accuracy adjustment: {hist_adj:+.0f} ({hist_note})
──────────────────────────────────────────────────────
Composite:    {composite:.0f}/100 → pre-model bias = {bias}

=== KEY EVIDENCE ===
Symbol: {symbol} ({asset_type}{exchange})
Price:  ${price:.4f}  ({change_1d:+.2f}% today{change_5d})
{volume_line}
{tech_block}
{fund_block}
{earnings_block}
{news_block}
{macro_block}

=== USER ===
Level: {user_level} | Risk: {risk_tolerance} | Style: {trading_style}
{prior_note}

=== TASK ===
Return ONLY valid JSON — no text outside the JSON block:
{{
  "bull_thesis": "...",
  "bear_thesis": "...",
  "base_case": "...",
  "final_bias": "bullish|bearish|neutral",
  "confidence": <0-100>,
  "probable_move_low_pct": <negative float, e.g. -8.0>,
  "probable_move_high_pct": <positive float, e.g. 12.0>,
  "key_risks": ["...", "..."],
  "view_changers": ["...", "..."]
}}
{retry_note}"""


def _opt_score(score, rationale_key, rationale_dict) -> str:
    if score is None:
        return "N/A"
    r = rationale_dict.get(rationale_key, "")
    return f"{score:.0f}/100 — {r}" if r else f"{score:.0f}/100"


def _build_evidence_prompt(state: AnalystState) -> str:
    """Build the compact evidence-based prompt from packet + scores."""
    raw_packet = state.get("evidence_packet") or {}
    raw_scores = state.get("factor_scores") or {}

    try:
        packet = AnalystEvidencePacket.model_validate(raw_packet)
    except Exception:
        packet = None

    try:
        scores = FactorScoreBundle.model_validate(raw_scores)
    except Exception:
        scores = None

    if not packet or not scores:
        logger.warning("[reasoning] evidence_packet or factor_scores missing — falling back to general prompt")
        return _build_general_prompt(state)

    rat = scores.score_rationale

    # Technical block
    t = packet.technical
    tech_lines = []
    if t:
        if t.rsi_14 is not None:      tech_lines.append(f"RSI-14: {t.rsi_14:.1f}")
        if t.macd_histogram is not None: tech_lines.append(f"MACD hist: {t.macd_histogram:+.3f}")
        if t.ema_200 is not None:      tech_lines.append(f"EMA200: {t.ema_200:.4f}")
        if t.ema_50 is not None:       tech_lines.append(f"EMA50: {t.ema_50:.4f}")
        if t.vwap is not None:         tech_lines.append(f"VWAP: {t.vwap:.4f}")
        if t.atr_14 is not None:       tech_lines.append(f"ATR-14: {t.atr_14:.4f}")
        if t.trend_direction:          tech_lines.append(f"Trend: {t.trend_direction}")
        if t.support_levels:           tech_lines.append(f"Support: {t.support_levels[:2]}")
        if t.resistance_levels:        tech_lines.append(f"Resistance: {t.resistance_levels[:2]}")
    tech_block = "Technicals: " + " | ".join(tech_lines) if tech_lines else "Technicals: No data"

    # Fundamentals block (stocks only)
    f = packet.fundamentals
    fund_lines = []
    if f:
        if f.pe_ratio is not None:              fund_lines.append(f"P/E: {f.pe_ratio:.1f}")
        if f.ev_ebitda is not None:             fund_lines.append(f"EV/EBITDA: {f.ev_ebitda:.1f}")
        if f.margin_of_safety is not None:      fund_lines.append(f"MoS: {f.margin_of_safety*100:.1f}%")
        if f.intrinsic_value_estimate is not None: fund_lines.append(f"DCF fair value: ${f.intrinsic_value_estimate:.2f}")
        if f.revenue_growth_yoy is not None:    fund_lines.append(f"Rev growth: {f.revenue_growth_yoy*100:.1f}%")
        if f.net_margin is not None:            fund_lines.append(f"Net margin: {f.net_margin*100:.1f}%")
        if f.debt_equity is not None:           fund_lines.append(f"D/E: {f.debt_equity:.2f}")
    fund_block = "Fundamentals: " + " | ".join(fund_lines) if fund_lines else ""

    # Earnings block
    e = packet.earnings
    earn_block = ""
    if e:
        parts = []
        if e.days_to_earnings is not None: parts.append(f"Next earnings in {e.days_to_earnings}d")
        if e.last_eps_surprise_pct is not None: parts.append(f"Last EPS surprise: {e.last_eps_surprise_pct:+.1f}%")
        if e.consecutive_beats:            parts.append(f"{e.consecutive_beats} consecutive beats")
        if parts:
            earn_block = "Earnings: " + " | ".join(parts)

    # News block (top 3)
    news_lines = []
    for n in packet.news[:3]:
        sign = "+" if n.sentiment_score > 0 else ""
        news_lines.append(f"  [{sign}{n.sentiment_score:.2f}] {n.headline[:80]}")
    news_block = "News:\n" + "\n".join(news_lines) if news_lines else "News: None available"

    # Macro block
    m = packet.macro
    macro_lines = []
    if m:
        if m.vix is not None:           macro_lines.append(f"VIX: {m.vix:.1f}")
        if m.fed_funds_rate is not None: macro_lines.append(f"Fed rate: {m.fed_funds_rate:.2f}%")
        if m.yield_10y is not None:     macro_lines.append(f"10Y yield: {m.yield_10y:.2f}%")
        if m.market_regime:             macro_lines.append(f"Regime: {m.market_regime}")
    macro_block = "Macro: " + " | ".join(macro_lines) if macro_lines else "Macro: No data"

    # User
    u = packet.user
    prior_note = ""
    if u.prior_symbol_analyses:
        last = str(u.prior_symbol_analyses[0].get("text", ""))[:120]
        prior_note = f"Prior analysis: {last}"

    # Volume
    p = packet.price
    volume_line = ""
    if p.volume and p.avg_volume_20d:
        volume_line = f"Volume: {p.volume:,.0f} ({p.volume_ratio:.1f}x 20d avg)"

    # Exchange display
    exch = f", {packet.exchange}" if packet.exchange and packet.exchange != "CRYPTO" else ""

    change_5d = f", {p.change_5d_pct:+.1f}% 5d" if p.change_5d_pct is not None else ""

    # Retry note
    flagged = state.get("flagged_claims") or []
    retry_note = ""
    if flagged:
        retry_note = (
            "\n\n⚠️ CORRECTION REQUIRED — previous answer had these errors:\n"
            + "; ".join(flagged)
            + "\nAddress each point specifically in your revised answer."
        )

    return EVIDENCE_REASONING_PROMPT.format(
        intent=packet.query_intent,
        technical_score=scores.technical_score,
        tech_rationale=rat.get("technical", ""),
        fundamental_score=_opt_score(scores.fundamental_score, "fundamental", rat),
        news_score=scores.news_score,
        news_rationale=rat.get("news", ""),
        macro_score=scores.macro_score,
        macro_rationale=rat.get("macro", ""),
        sentiment_score=_opt_score(scores.sentiment_score, "sentiment", rat),
        earnings_score=_opt_score(scores.earnings_score, "earnings", rat),
        risk_score=scores.risk_score,
        data_quality=scores.data_quality_score,
        hist_adj=scores.historical_accuracy_adjustment,
        hist_note=rat.get("historical_accuracy", "no history"),
        composite=scores.composite_score,
        bias=scores.composite_bias,
        symbol=packet.symbol,
        asset_type=packet.asset_type,
        exchange=exch,
        price=p.current_price,
        change_1d=p.change_1d_pct,
        change_5d=change_5d,
        volume_line=volume_line,
        tech_block=tech_block,
        fund_block=fund_block,
        earnings_block=earn_block,
        news_block=news_block,
        macro_block=macro_block,
        user_level=u.user_level,
        risk_tolerance=u.risk_tolerance or "not set",
        trading_style=u.trading_style or "not set",
        prior_note=prior_note,
        retry_note=retry_note,
    )


def _parse_reasoning_json(raw: str) -> tuple[str, str]:
    """
    Parse reasoning output that may be JSON (new path) or free text (legacy path).
    Returns (cot_thinking, reasoning_answer).
    reasoning_answer is always the raw string for synthesis compatibility.
    """
    # Strip CoT block first (DeepSeek-R1 style)
    think_match = re.search(r"<think>(.*?)</think>", raw, re.DOTALL)
    cot = think_match.group(1).strip() if think_match else ""
    answer = re.sub(r"<think>.*?</think>", "", raw, flags=re.DOTALL).strip()

    # Try to extract JSON from the answer
    # Some models wrap JSON in ```json fences
    json_match = re.search(r"```(?:json)?\s*([\s\S]*?)```", answer)
    if json_match:
        answer = json_match.group(1).strip()

    return cot, answer


def _json_to_reasoning_answer(json_str: str, symbol: str) -> tuple[str, dict]:
    """
    Parse ReasoningOutput JSON and produce both:
      - reasoning_answer (plain text for synthesis/legacy nodes)
      - reasoning_output dict (structured, for new path)
    Returns (reasoning_answer, reasoning_output_dict).
    """
    try:
        data = json.loads(json_str)
    except json.JSONDecodeError:
        # Not valid JSON — treat as free text (model chose not to use JSON format)
        return json_str, {}

    # Validate with Pydantic
    try:
        ro = ReasoningOutput(
            bull_thesis=data.get("bull_thesis", ""),
            bear_thesis=data.get("bear_thesis", ""),
            base_case=data.get("base_case", ""),
            final_bias=data.get("final_bias", "neutral"),
            confidence=float(data.get("confidence", 50)),
            probable_move_low_pct=float(data.get("probable_move_low_pct", -5.0)),
            probable_move_high_pct=float(data.get("probable_move_high_pct", 5.0)),
            key_risks=data.get("key_risks", []),
            view_changers=data.get("view_changers", []),
        )
    except Exception as exc:
        logger.warning("[reasoning] ReasoningOutput validation failed: %s", exc)
        return json_str, {}

    # Build plain-text reasoning_answer for synthesis / writer node
    bias_label = ro.final_bias.upper()
    move_range = f"{ro.probable_move_low_pct:+.1f}% to {ro.probable_move_high_pct:+.1f}%"
    lines = [
        f"{symbol} — {bias_label} (confidence: {ro.confidence:.0f}/100)",
        f"Probable move: {move_range}",
        "",
        f"Bull: {ro.bull_thesis}",
        f"Bear: {ro.bear_thesis}",
        f"Base: {ro.base_case}",
        "",
        "Key risks: " + "; ".join(ro.key_risks),
        "View changers: " + "; ".join(ro.view_changers),
    ]
    reasoning_answer = "\n".join(lines)

    return reasoning_answer, ro.model_dump()


# ══════════════════════════════════════════════════════════════════════════════
# MODEL CHAIN — Ollama → Groq → Together → Anthropic
# ══════════════════════════════════════════════════════════════════════════════

def _ollama_url() -> str:
    return settings.OLLAMA_BASE_URL.rstrip("/") + "/api/generate"


async def _try_ollama(model: str, prompt: str) -> str | None:
    payload = {
        "model": model,
        "prompt": prompt,
        "stream": False,
        "options": {
            "temperature": 0.3,
            "top_p": 0.9,
            "num_predict": settings.ANALYST_MAX_REASONING_TOKENS,
        },
    }
    try:
        async with httpx.AsyncClient(timeout=TIMEOUT) as client:
            resp = await client.post(_ollama_url(), json=payload)
            resp.raise_for_status()
            return resp.json().get("response", "")
    except httpx.HTTPStatusError as exc:
        if exc.response.status_code == 404:
            logger.info("[reasoning] Ollama model %s not found (404)", model)
        else:
            logger.warning("[reasoning] Ollama HTTP %d for model %s", exc.response.status_code, model)
        return None
    except Exception as exc:
        logger.warning("[reasoning] Ollama error for %s: %s", model, exc)
        return None


async def _try_groq(model: str, prompt: str) -> str | None:
    if not settings.GROQ_API_KEY:
        return None
    try:
        import httpx as _httpx
        headers = {
            "Authorization": f"Bearer {settings.GROQ_API_KEY}",
            "Content-Type": "application/json",
        }
        payload = {
            "model": model,
            "messages": [{"role": "user", "content": prompt}],
            "temperature": 0.3,
            "max_tokens": settings.ANALYST_MAX_REASONING_TOKENS,
        }
        async with _httpx.AsyncClient(timeout=30.0) as client:
            resp = await client.post(
                "https://api.groq.com/openai/v1/chat/completions",
                json=payload, headers=headers,
            )
            resp.raise_for_status()
            return resp.json()["choices"][0]["message"]["content"]
    except Exception as exc:
        logger.warning("[reasoning] Groq error for %s: %s", model, exc)
        return None


async def _try_together(model: str, prompt: str) -> str | None:
    if not settings.TOGETHER_API_KEY:
        return None
    try:
        import httpx as _httpx
        headers = {
            "Authorization": f"Bearer {settings.TOGETHER_API_KEY}",
            "Content-Type": "application/json",
        }
        payload = {
            "model": model,
            "messages": [{"role": "user", "content": prompt}],
            "temperature": 0.3,
            "max_tokens": settings.ANALYST_MAX_REASONING_TOKENS,
        }
        async with _httpx.AsyncClient(timeout=60.0) as client:
            resp = await client.post(
                "https://api.together.xyz/v1/chat/completions",
                json=payload, headers=headers,
            )
            resp.raise_for_status()
            return resp.json()["choices"][0]["message"]["content"]
    except Exception as exc:
        logger.warning("[reasoning] Together error for %s: %s", model, exc)
        return None


async def _try_anthropic(model: str, prompt: str) -> str | None:
    if not settings.ANTHROPIC_API_KEY:
        return None
    try:
        import anthropic
        client = anthropic.AsyncAnthropic(api_key=settings.ANTHROPIC_API_KEY)
        msg = await client.messages.create(
            model=model,
            max_tokens=settings.ANALYST_MAX_REASONING_TOKENS,
            messages=[{"role": "user", "content": prompt}],
        )
        return msg.content[0].text
    except Exception as exc:
        logger.warning("[reasoning] Anthropic error for %s: %s", model, exc)
        return None


async def _run_model_chain(prompt: str) -> tuple[str, str]:
    """
    Try each model in REASONING_MODEL_CHAIN until one returns a non-empty response.
    Returns (raw_output, model_id_used).
    """
    for entry in settings.REASONING_MODEL_CHAIN:
        parts = entry.split(":", 1)
        if len(parts) != 2:
            continue
        provider, model = parts[0], parts[1]

        logger.info("[reasoning] trying %s / %s", provider, model)
        raw = None

        if provider == "ollama":
            raw = await _try_ollama(model, prompt)
        elif provider == "groq":
            raw = await _try_groq(model, prompt)
        elif provider == "together":
            raw = await _try_together(model, prompt)
        elif provider == "anthropic":
            raw = await _try_anthropic(model, prompt)

        if raw and raw.strip():
            logger.info("[reasoning] SUCCESS with %s / %s (%d chars)", provider, model, len(raw))
            return raw, f"{provider}:{model}"

    return "", "none"


# ══════════════════════════════════════════════════════════════════════════════
# LEGACY PATH helpers (unchanged from original implementation)
# ══════════════════════════════════════════════════════════════════════════════

def _safe(value, fallback: str = "N/A") -> str:
    if value is None:
        return fallback
    return str(value)


def _bool_label(value, true_label: str = "Yes", false_label: str = "No") -> str:
    if value is None:
        return "N/A"
    return true_label if value else false_label


def _build_user_context(state: AnalystState) -> str:
    profile    = state.get("user_profile") or {}
    memory_ctx = state.get("user_memory_context") or ""
    prior      = state.get("prior_symbol_analyses") or []
    symbol     = state.get("symbol", "")
    lines = []
    if profile.get("experience_level"): lines.append(f"Experience level: {profile['experience_level']}")
    if profile.get("risk_tolerance"):   lines.append(f"Risk tolerance: {profile['risk_tolerance']}")
    if profile.get("trading_style"):    lines.append(f"Trading style: {profile['trading_style']}")
    if memory_ctx:                       lines.append(memory_ctx)
    if prior:
        lines.append(f"Prior {symbol} analyses ({len(prior)}):")
        for p in prior[:2]:
            lines.append(f"  - {str(p.get('text',''))[:200]}")
    return "\n".join(lines) if lines else "No user profile available yet."


def _retry_note(flagged: list) -> str:
    if not flagged:
        return ""
    return (
        f"\n\n⚠️  CORRECTION REQUIRED — previous answer had these errors:\n{'; '.join(flagged)}\n"
        "Please address each point specifically in your revised answer."
    )


def _build_technical_prompt(state: AnalystState) -> str:
    tool = state.get("tool_results") or {}
    ind  = tool.get("indicators") or {}
    rsi  = ind.get("rsi") or {}
    macd = ind.get("macd") or {}
    bb   = ind.get("bollinger_bands") or {}
    quote = tool.get("quote") or {}
    return TECHNICAL_PROMPT.format(
        user_context=_build_user_context(state),
        symbol=_safe(state.get("symbol")),
        price=_safe(quote.get("price")),
        rsi_value=_safe(rsi.get("value")), rsi_signal=_safe(rsi.get("signal")),
        macd_value=_safe(macd.get("macd")), macd_signal=_safe(macd.get("signal")),
        histogram=_safe(macd.get("histogram")), macd_trend=_safe(macd.get("trend")),
        bb_upper=_safe(bb.get("upper")), bb_middle=_safe(bb.get("middle")),
        bb_lower=_safe(bb.get("lower")), percent_b=_safe(bb.get("percent_b")),
        bandwidth=_safe(bb.get("bandwidth")),
        sma_20=_safe(ind.get("sma_20")), sma_50=_safe(ind.get("sma_50")),
        sma_200=_safe(ind.get("sma_200")),
        above_sma_20=_bool_label(ind.get("above_sma_20"), "Above", "Below"),
        above_sma_50=_bool_label(ind.get("above_sma_50"), "Above", "Below"),
        above_sma_200=_bool_label(ind.get("above_sma_200"), "Above", "Below"),
        atr=_safe(ind.get("atr")), obv=_safe(ind.get("obv")),
        user_message=state["user_message"],
        retry_note=_retry_note(state.get("flagged_claims") or []),
    )


def _build_fundamental_prompt(state: AnalystState) -> str:
    tool = state.get("tool_results") or {}
    vm   = tool.get("valuation_metrics") or {}
    dcf  = tool.get("dcf") or {}
    quote = tool.get("quote") or {}
    return FUNDAMENTAL_PROMPT.format(
        user_context=_build_user_context(state),
        symbol=_safe(state.get("symbol")),
        price=_safe(quote.get("price")),
        pe_ratio=_safe(vm.get("pe_ratio")), pb_ratio=_safe(vm.get("pb_ratio")),
        ev_ebitda=_safe(vm.get("ev_ebitda")), profit_margin=_safe(vm.get("profit_margin")),
        roe=_safe(vm.get("roe")), debt_equity=_safe(vm.get("debt_to_equity")),
        dcf_value=_safe(dcf.get("fair_value")),
        margin_of_safety=_safe(dcf.get("margin_of_safety")),
        wacc=_safe(dcf.get("wacc")),
        rag_context=tool.get("rag_context") or "No supporting documents retrieved.",
        user_message=state["user_message"],
        retry_note=_retry_note(state.get("flagged_claims") or []),
    )


def _build_sentiment_prompt(state: AnalystState) -> str:
    tool = state.get("tool_results") or {}
    sentiment = tool.get("sentiment") or {}
    quote = tool.get("quote") or {}
    return SENTIMENT_PROMPT.format(
        user_context=_build_user_context(state),
        symbol=_safe(state.get("symbol")),
        price=_safe(quote.get("price")),
        news_sentiment=_safe(sentiment.get("news")),
        social_signal=_safe(sentiment.get("social")),
        analyst_consensus=_safe(sentiment.get("analyst_consensus")),
        short_interest=_safe(sentiment.get("short_interest")),
        user_message=state["user_message"],
        retry_note=_retry_note(state.get("flagged_claims") or []),
    )


def _build_general_prompt(state: AnalystState) -> str:
    return GENERAL_PROMPT.format(
        user_context=_build_user_context(state),
        user_message=state["user_message"],
        retry_note=_retry_note(state.get("flagged_claims") or []),
    )


def _build_legacy_prompt(state: AnalystState) -> str:
    intent = state.get("intent", "general")
    builders = {
        "technical":   _build_technical_prompt,
        "fundamental": _build_fundamental_prompt,
        "sentiment":   _build_sentiment_prompt,
        "general":     _build_general_prompt,
    }
    return builders.get(intent, _build_general_prompt)(state)


def _parse_deepseek_output(raw: str) -> tuple[str, str]:
    think_match = re.search(r"<think>(.*?)</think>", raw, re.DOTALL)
    cot = think_match.group(1).strip() if think_match else ""
    answer = re.sub(r"<think>.*?</think>", "", raw, flags=re.DOTALL).strip()
    return cot, answer


async def _run_legacy_ollama(prompt: str, model: str) -> tuple[str, str]:
    """Original Ollama call — only used when USE_EVIDENCE_PIPELINE=False."""
    url = _ollama_url()
    payload = {
        "model": model,
        "prompt": prompt,
        "stream": False,
        "options": {
            "temperature": 0.3,
            "top_p": 0.9,
            "num_predict": settings.ANALYST_MAX_REASONING_TOKENS,
        },
    }
    try:
        async with httpx.AsyncClient(timeout=TIMEOUT) as client:
            resp = await client.post(url, json=payload)
            resp.raise_for_status()
            raw = resp.json().get("response", "")
        return raw, model
    except httpx.TimeoutException:
        return "", f"timeout:{model}"
    except Exception as exc:
        return "", f"error:{exc}"


# ══════════════════════════════════════════════════════════════════════════════
# MAIN NODE
# ══════════════════════════════════════════════════════════════════════════════

async def run(state: AnalystState) -> dict:
    """
    Reasoning node — dispatches to evidence pipeline or legacy path.
    """
    intent      = state.get("intent", "general")
    symbol      = state.get("symbol", "N/A")
    retry_count = state.get("retry_count", 0)

    use_evidence = settings.USE_EVIDENCE_PIPELINE and bool(state.get("evidence_packet"))

    logger.info(
        "[reasoning] intent=%s symbol=%s retry=%d evidence_pipeline=%s",
        intent, symbol, retry_count, use_evidence,
    )

    # ── EVIDENCE PIPELINE PATH ─────────────────────────────────────────────────
    if use_evidence:
        prompt = _build_evidence_prompt(state)
        raw, model_used = await _run_model_chain(prompt)

        if not raw or not raw.strip():
            logger.error("[reasoning] All models failed — no output")
            return {
                "cot_thinking": "",
                "reasoning_answer": "",
                "reasoning_output": None,
                "model_chain_used": ["none"],
                "error": "Deep analysis unavailable: all reasoning models failed",
            }

        cot, answer_raw = _parse_reasoning_json(raw)
        reasoning_answer, reasoning_output = _json_to_reasoning_answer(answer_raw, symbol)

        # Attach model_used to reasoning_output
        if reasoning_output:
            reasoning_output["model_used"] = model_used

        logger.info(
            "[reasoning] evidence path done — model=%s answer=%d chars json=%s",
            model_used, len(reasoning_answer), "yes" if reasoning_output else "no",
        )

        return {
            "cot_thinking":    cot,
            "reasoning_answer": reasoning_answer,
            "reasoning_output": reasoning_output or None,
            "model_chain_used": [model_used],
        }

    # ── LEGACY PATH ────────────────────────────────────────────────────────────
    model = settings.ANALYST_DEEPSEEK_MODEL
    prompt = _build_legacy_prompt(state)

    logger.info("[reasoning] legacy path — model=%s url=%s", model, _ollama_url())

    raw, used = await _run_legacy_ollama(prompt, model)

    if not raw or not raw.strip():
        return {
            "cot_thinking": "",
            "reasoning_answer": "",
            "reasoning_output": None,
            "model_chain_used": [used],
            "error": "Deep analysis unavailable: Ollama/model not reachable",
        }

    cot, answer = _parse_deepseek_output(raw)

    logger.info(
        "[reasoning] legacy done — cot=%d chars, answer=%d chars",
        len(cot), len(answer),
    )

    return {
        "cot_thinking":    cot,
        "reasoning_answer": answer,
        "reasoning_output": None,
        "model_chain_used": [model],
    }
