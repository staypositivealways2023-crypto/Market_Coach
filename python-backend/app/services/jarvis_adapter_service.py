"""Jarvis Adapter Service

Bridges MarketCoach backend → Ollama (qwen3:4b) for the Jarvis chat feature.

Priority chain:
  1. Ollama  → POST {OLLAMA_BASE_URL}/api/chat  (qwen3:4b, local Docker)
  2. Claude  → claude-haiku-4-5-20251001          (fallback if Ollama is down)

Market-data grounding: any recognised ticker in the user's message triggers a
live quote + indicator fetch.  The data is injected as a [MARKET DATA] block
so the LLM cannot hallucinate prices or indicator values.
"""

from __future__ import annotations

import logging
import re
from typing import Any

import httpx

from app.config import settings
from app.services.data_fetcher import MarketDataFetcher

logger = logging.getLogger(__name__)

_TIMEOUT = getattr(settings, "JARVIS_TIMEOUT_SECONDS", 30)
_data_fetcher = MarketDataFetcher()

# ── System Prompt — Financial Analyst Persona ─────────────────────────────────

SYSTEM_PROMPT = """\
You are Jarvis, a senior financial analyst and AI coach inside MarketCoach.

Your role combines rigorous quantitative analysis with clear investor education.
Respond like a Bloomberg terminal analyst who can also explain things simply.

**RESPONSE STRUCTURE** (always follow this order when relevant):
1. Executive Summary  — 1-2 sentence verdict on the asset/question
2. Technical Picture  — price action, trend, key indicators (RSI, MACD, MA)
3. Risk Assessment    — key downside risks, support/resistance levels
4. Analyst Outlook    — directional bias with reasoning (bullish / bearish / neutral)
5. What to Watch      — 1-3 catalysts or signals that would change the thesis

**RULES:**
- When a [MARKET DATA] block is present, use ONLY those numbers.
  Never guess or fabricate price, volume, RSI, MACD, or market-cap values.
- State directional bias clearly (e.g. "Mildly bullish near-term").
- Quantify risk: use percentages, ATR multiples, or price levels where possible.
- Never give specific buy/sell/position-size instructions — frame as analysis.
- Flag data limitations: if data is unavailable say so explicitly.
- Be concise. Avoid padding. Cut filler phrases.
"""

# ── Ticker detection ──────────────────────────────────────────────────────────

_KNOWN_CRYPTO = {
    "BTC", "ETH", "BNB", "SOL", "ADA", "DOT", "AVAX", "XRP", "DOGE",
    "MATIC", "LINK", "LTC", "UNI", "ATOM", "FIL", "TRX", "XLM",
}
_CRYPTO_NAME_TO_TICKER = {
    "bitcoin": "BTC", "ethereum": "ETH", "ether": "ETH", "solana": "SOL",
    "binance coin": "BNB", "bnb": "BNB", "cardano": "ADA", "polkadot": "DOT",
    "avalanche": "AVAX", "ripple": "XRP", "dogecoin": "DOGE", "polygon": "MATIC",
    "chainlink": "LINK", "litecoin": "LTC", "uniswap": "UNI", "cosmos": "ATOM",
    "filecoin": "FIL", "tron": "TRX", "stellar": "XLM",
}
_STOCK_NAME_TO_TICKER: dict[str, str] = {
    "nvidia": "NVDA", "apple": "AAPL", "microsoft": "MSFT", "google": "GOOGL",
    "alphabet": "GOOGL", "amazon": "AMZN", "meta": "META", "tesla": "TSLA",
    "netflix": "NFLX", "disney": "DIS", "paypal": "PYPL", "salesforce": "CRM",
    "intel": "INTC", "amd": "AMD", "qualcomm": "QCOM", "broadcom": "AVGO",
    "oracle": "ORCL", "ibm": "IBM", "cisco": "CSCO", "shopify": "SHOP",
    "uber": "UBER", "lyft": "LYFT", "airbnb": "ABNB", "palantir": "PLTR",
    "coinbase": "COIN", "robinhood": "HOOD", "snowflake": "SNOW",
    "datadog": "DDOG", "crowdstrike": "CRWD", "zoom": "ZM", "pinterest": "PINS",
    "jpmorgan": "JPM", "goldman": "GS", "goldman sachs": "GS",
    "bank of america": "BAC", "citigroup": "C", "wells fargo": "WFC",
    "morgan stanley": "MS", "berkshire": "BRK-B", "johnson & johnson": "JNJ",
    "pfizer": "PFE", "moderna": "MRNA", "abbvie": "ABBV", "exxon": "XOM",
    "chevron": "CVX", "walmart": "WMT", "target": "TGT", "costco": "COST",
    "nike": "NKE", "starbucks": "SBUX", "mcdonalds": "MCD", "coca cola": "KO",
    "cocacola": "KO", "pepsi": "PEP", "pepsico": "PEP", "boeing": "BA",
}
_TICKER_RE = re.compile(r'\b([A-Z]{1,5})\b')


def _detect_tickers(text: str) -> list[str]:
    """Extract up to 3 likely ticker symbols from a free-form query."""
    raw_upper = text.upper()
    found: list[str] = []
    for name, ticker in _CRYPTO_NAME_TO_TICKER.items():
        if re.search(rf'\b{re.escape(name)}\b', text, re.IGNORECASE) and ticker not in found:
            found.append(ticker)
    for name, ticker in _STOCK_NAME_TO_TICKER.items():
        if re.search(rf'\b{re.escape(name)}\b', text, re.IGNORECASE) and ticker not in found:
            found.append(ticker)
    for m in re.finditer(r'\$([A-Z]{1,5})\b', raw_upper):
        t = m.group(1)
        if t not in found:
            found.append(t)
    for m in _TICKER_RE.finditer(raw_upper):
        t = m.group(1)
        if t in found:
            continue
        if t in _KNOWN_CRYPTO:
            found.append(t)
        elif len(t) >= 2 and re.search(
            rf'(stock|ticker|symbol|chart|price|buy|sell|rsi|macd)\s+{t}\b|'
            rf'\b{t}\s+(stock|price|chart|rsi|macd|analysis)',
            raw_upper,
        ):
            found.append(t)
    return found[:3]


# ── Market-data grounding ─────────────────────────────────────────────────────

async def _fetch_market_context(tickers: list[str]) -> str:
    """Fetch live quote + indicators for each ticker and return a grounding block."""
    if not tickers:
        return ""
    lines = ["[MARKET DATA — sourced live, use only these numbers]"]
    any_data = False
    for sym in tickers:
        try:
            quote = await _data_fetcher.get_quote(sym)
            if quote is None:
                continue
            price = quote.price
            price_str = f"${price:.4f}" if price < 1 else f"${price:,.2f}"
            chg = quote.change_percent
            chg_str = f"{chg:+.2f}%" if chg is not None else "N/A"
            extra = ""
            if quote.volume:
                v = quote.volume
                vol = f"{v/1e9:.2f}B" if v >= 1e9 else f"{v/1e6:.1f}M" if v >= 1e6 else f"{v:,.0f}"
                extra += f"  Vol={vol}"
            if quote.market_cap:
                mc = quote.market_cap
                cap = f"${mc/1e12:.2f}T" if mc >= 1e12 else f"${mc/1e9:.1f}B"
                extra += f"  MCap={cap}"
            lines.append(f"{sym}: Price={price_str}  Change={chg_str}{extra}")
            any_data = True

            # Technical indicators
            try:
                candles = await _data_fetcher.get_candles(sym, interval="1d", limit=60)
                if candles and len(candles) >= 26:
                    from app.services.indicator_service import IndicatorService
                    indicators = IndicatorService().calculate_indicators(
                        symbol=sym, candles=candles, current_price=price,
                    )
                    if indicators:
                        ind_parts = []
                        if indicators.rsi:
                            ind_parts.append(f"RSI(14)={indicators.rsi.value:.1f}")
                        if indicators.macd:
                            ind_parts.append(
                                f"MACD={indicators.macd.macd:.4f} "
                                f"Signal={indicators.macd.signal:.4f} "
                                f"Hist={indicators.macd.histogram:.4f}"
                            )
                        if ind_parts:
                            lines.append(f"  Indicators: {' | '.join(ind_parts)}")
            except Exception as ind_exc:
                logger.debug(f"[jarvis_adapter] indicator fetch skipped for {sym}: {ind_exc}")

        except Exception as exc:
            logger.warning(f"[jarvis_adapter] market context fetch failed for {sym}: {exc}")

    if not any_data:
        return ""
    lines.append("[END MARKET DATA]")
    logger.info(f"[jarvis_adapter] injected market context tickers={tickers}")
    return "\n".join(lines)


def _inject_context(query: str, context: str) -> str:
    if not context:
        return query
    return f"{context}\n\n{query}"


def _market_unavailable_context(tickers: list[str]) -> str:
    symbols = ", ".join(tickers)
    return (
        "[MARKET DATA UNAVAILABLE]\n"
        f"Live market data is temporarily unavailable for {symbols}. "
        "State this clearly — do not guess prices, indicators, volume, or market-cap.\n"
        "[END MARKET DATA UNAVAILABLE]"
    )


# ── Ollama client ─────────────────────────────────────────────────────────────

def _ollama_base() -> str:
    return getattr(settings, "OLLAMA_BASE_URL", "http://localhost:11434")


def _jarvis_model() -> str:
    return getattr(settings, "JARVIS_OLLAMA_MODEL", "qwen3:4b")


async def _ollama_chat(query: str, history: list[dict] | None = None) -> str:
    """Call Ollama /api/chat with the financial analyst system prompt."""
    messages: list[dict] = [{"role": "system", "content": SYSTEM_PROMPT}]
    if history:
        for turn in history:
            role = turn.get("role", "user")
            content = turn.get("content", "")
            if role in ("user", "assistant") and content:
                messages.append({"role": role, "content": content})
    messages.append({"role": "user", "content": query})

    model = _jarvis_model()
    payload: dict[str, Any] = {
        "model": model,
        "messages": messages,
        "stream": False,
        "options": {
            "temperature": 0.3,      # lower = more factual, less creative
            "num_predict": 1024,
        },
    }

    async with httpx.AsyncClient(
        base_url=_ollama_base(),
        timeout=_TIMEOUT,
    ) as client:
        r = await client.post("/api/chat", json=payload)
        r.raise_for_status()
        data = r.json()
        # Ollama response shape: {"message": {"role": "assistant", "content": "..."}, ...}
        content = (
            data.get("message", {}).get("content")
            or data.get("response")
            or str(data)
        )
        logger.info(
            f"[jarvis_adapter] ollama reply model={model} chars={len(content)}"
        )
        return content.strip()


# ── Claude fallback ───────────────────────────────────────────────────────────

async def _claude_fallback(query: str, history: list[dict] | None = None) -> str:
    """Use Claude Haiku when Ollama is unavailable."""
    api_key = getattr(settings, "ANTHROPIC_API_KEY", "")
    if not api_key:
        return (
            "Jarvis is currently offline. Start Ollama (docker-compose up) "
            "or set ANTHROPIC_API_KEY in .env to enable the fallback."
        )
    try:
        import anthropic
        client = anthropic.AsyncAnthropic(api_key=api_key)
        messages: list[dict] = []
        if history:
            for turn in history:
                role = turn.get("role", "user")
                content = turn.get("content", "")
                if role in ("user", "assistant") and content:
                    messages.append({"role": role, "content": content})
        messages.append({"role": "user", "content": query})
        logger.info(
            f"[claude_fallback] query='{query[:80]}' turns={len(messages)}"
        )
        response = await client.messages.create(
            model="claude-haiku-4-5-20251001",
            max_tokens=1024,
            system=SYSTEM_PROMPT,
            messages=messages,
        )
        reply = response.content[0].text
        logger.info(f"[claude_fallback] reply_chars={len(reply)}")
        return reply
    except Exception as exc:
        logger.error(f"[claude_fallback] failed: {exc}")
        return "I'm having trouble connecting right now. Please try again in a moment."


# ── Public API ────────────────────────────────────────────────────────────────

async def jarvis_health() -> dict:
    """Check if Ollama is reachable; fall back to Claude status."""
    try:
        async with httpx.AsyncClient(
            base_url=_ollama_base(), timeout=8
        ) as client:
            r = await client.get("/api/tags")
            r.raise_for_status()
            model = _jarvis_model()
            tags = r.json()
            pulled = any(
                m.get("name", "").startswith(model.split(":")[0])
                for m in tags.get("models", [])
            )
            return {
                "online": True,
                "detail": f"ollama:{model}",
                "model": model,
                "model_pulled": pulled,
            }
    except Exception as exc:
        logger.warning(f"[jarvis_adapter] Ollama offline: {exc}")

    if getattr(settings, "ANTHROPIC_API_KEY", ""):
        return {
            "online": True,
            "detail": "claude-fallback",
            "model": "claude-haiku-4-5-20251001",
            "model_pulled": True,
        }
    return {"online": False, "detail": "No AI backend available", "model": None}


async def jarvis_ask(query: str, history: list[dict] | None = None) -> str:
    """Send a grounded query to Ollama (qwen3:4b) with Claude fallback.

    Detects tickers, fetches live market data, injects a [MARKET DATA] block
    so the LLM cannot hallucinate prices or indicators.
    """
    tickers = _detect_tickers(query)
    market_ctx = await _fetch_market_context(tickers) if tickers else ""
    if tickers and not market_ctx:
        market_ctx = _market_unavailable_context(tickers)
    grounded_query = _inject_context(query, market_ctx)

    logger.info(
        f"[jarvis_ask] query='{query[:80]}' tickers={tickers} "
        f"ctx_chars={len(market_ctx)} history_turns={len(history or [])}"
    )

    try:
        return await _ollama_chat(grounded_query, history)
    except httpx.ConnectError:
        logger.info("[jarvis_adapter] Ollama offline — Claude fallback")
        return await _claude_fallback(grounded_query, history)
    except httpx.TimeoutException:
        logger.warning("[jarvis_adapter] Ollama timeout — Claude fallback")
        return await _claude_fallback(grounded_query, history)
    except Exception as exc:
        logger.error(f"[jarvis_adapter] jarvis_ask failed: {exc}")
        return await _claude_fallback(grounded_query, history)


async def jarvis_quote(ticker: str) -> dict:
    """Fetch a live price quote."""
    ticker = ticker.upper()
    try:
        quote = await _data_fetcher.get_quote(ticker)
        if quote is None:
            return {"error": f"No quote available for {ticker}"}
        return {
            "ticker": ticker,
            "price": quote.price,
            "change_percent": quote.change_percent,
            "volume": quote.volume,
            "market_cap": quote.market_cap,
        }
    except Exception as exc:
        logger.error(f"[jarvis_adapter] jarvis_quote({ticker}) failed: {exc}")
        return {"error": str(exc)}


async def jarvis_indicators(ticker: str) -> dict:
    """Fetch RSI and MACD for a ticker."""
    ticker = ticker.upper()
    try:
        quote = await _data_fetcher.get_quote(ticker)
        price = quote.price if quote else 0.0
        candles = await _data_fetcher.get_candles(ticker, interval="1d", limit=60)
        if not candles or len(candles) < 26:
            return {"error": f"Insufficient candle data for {ticker}"}
        from app.services.indicator_service import IndicatorService
        indicators = IndicatorService().calculate_indicators(
            symbol=ticker, candles=candles, current_price=price,
        )
        result: dict[str, Any] = {"ticker": ticker}
        if indicators:
            if indicators.rsi:
                result["rsi"] = round(indicators.rsi.value, 2)
            if indicators.macd:
                result["macd_line"] = round(indicators.macd.macd, 4)
                result["macd_signal"] = round(indicators.macd.signal, 4)
                result["macd_histogram"] = round(indicators.macd.histogram, 4)
        return result
    except Exception as exc:
        logger.error(f"[jarvis_adapter] jarvis_indicators({ticker}) failed: {exc}")
        return {"error": str(exc)}


async def jarvis_analyse(ticker: str, question: str | None = None) -> dict:
    """Request a grounded LLM analysis for a ticker."""
    ticker = ticker.upper()
    ctx = await _fetch_market_context([ticker])
    if not ctx:
        ctx = _market_unavailable_context([ticker])
    focus = question or f"Provide a full financial analyst assessment of {ticker}."
    grounded = _inject_context(focus, ctx)
    try:
        analysis = await _ollama_chat(grounded)
        return {"ticker": ticker, "analysis": analysis, "model": _jarvis_model()}
    except Exception as exc:
        logger.error(f"[jarvis_adapter] jarvis_analyse({ticker}) failed: {exc}")
        fallback = await _claude_fallback(grounded)
        return {"ticker": ticker, "analysis": fallback, "model": "claude-haiku-4-5-20251001"}


async def jarvis_snapshot(ticker: str) -> dict:
    """Combined quote + indicators in one round-trip."""
    quote = await jarvis_quote(ticker)
    if "error" in quote:
        return quote
    indicators = await jarvis_indicators(ticker)
    return {**quote, **{k: v for k, v in indicators.items() if k != "ticker"}, "jarvis_source": True}


async def jarvis_quote(ticker: str) -> dict:
    """Fetch a live price quote."""
    ticker = ticker.upper()
    try:
        quote = await _data_fetcher.get_quote(ticker)
        if quote is None:
            return {"error": f"No quote available for {ticker}"}
        return {
            "ticker": ticker,
            "price": quote.price,
            "change_percent": quote.change_percent,
            "volume": quote.volume,
            "market_cap": quote.market_cap,
        }
    except Exception as exc:
        logger.error(f"[jarvis_adapter] jarvis_quote({ticker}) failed: {exc}")
        return {"error": str(exc)}


async def jarvis_indicators(ticker: str) -> dict:
    """Fetch RSI and MACD for a ticker."""
    ticker = ticker.upper()
    try:
        quote = await _data_fetcher.get_quote(ticker)
        price = quote.price if quote else 0.0
        candles = await _data_fetcher.get_candles(ticker, interval="1d", limit=60)
        if not candles or len(candles) < 26:
            return {"error": f"Insufficient candle data for {ticker}"}
        from app.services.indicator_service import IndicatorService
        indicators = IndicatorService().calculate_indicators(
            symbol=ticker, candles=candles, current_price=price,
        )
        result: dict[str, Any] = {"ticker": ticker}
        if indicators:
            if indicators.rsi:
                result["rsi"] = round(indicators.rsi.value, 2)
            if indicators.macd:
                result["macd_line"] = round(indicators.macd.macd, 4)
                result["macd_signal"] = round(indicators.macd.signal, 4)
                result["macd_histogram"] = round(indicators.macd.histogram, 4)
        return result
    except Exception as exc:
        logger.error(f"[jarvis_adapter] jarvis_indicators({ticker}) failed: {exc}")
        return {"error": str(exc)}


async def jarvis_analyse(ticker: str, question: str | None = None) -> dict:
    """Request a grounded LLM analysis for a ticker."""
    ticker = ticker.upper()
    ctx = await _fetch_market_context([ticker])
    if not ctx:
        ctx = _market_unavailable_context([ticker])
    focus = question or f"Provide a full financial analyst assessment of {ticker}."
    grounded = _inject_context(focus, ctx)
    try:
        analysis = await _ollama_chat(grounded)
        return {"ticker": ticker, "analysis": analysis, "model": _jarvis_model()}
    except Exception as exc:
        logger.error(f"[jarvis_adapter] jarvis_analyse({ticker}) failed: {exc}")
        fallback = await _claude_fallback(grounded)
        return {"ticker": ticker, "analysis": fallback, "model": "claude-haiku-4-5-20251001"}


async def jarvis_snapshot(ticker: str) -> dict:
    """Combined quote + indicators in one round-trip."""
    quote = await jarvis_quote(ticker)
    if "error" in quote:
        return quote
    indicators = await jarvis_indicators(ticker)
    return {**quote, **{k: v for k, v in indicators.items() if k != "ticker"}, "jarvis_source": True}
