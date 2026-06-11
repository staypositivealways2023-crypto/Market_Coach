"""Quick smoke-test for Jarvis chat + voice endpoints.

Run from python-backend/ with the backend already running:
    python test_jarvis.py

Requires: DEV_BYPASS_AUTH=true in .env  (skips Firebase token verification)
          Backend running on http://localhost:8000
"""

import asyncio
import json
import sys

import httpx

BASE = "http://localhost:8000"
# With DEV_BYPASS_AUTH=true, any uid in a minimal JWT works.
DUMMY_TOKEN = "dummy.dGVzdF91c2VyXzAwMQ.sig"   # base64("test_user_001") middle segment

HEADERS = {
    "Content-Type": "application/json",
    "Authorization": f"Bearer {DUMMY_TOKEN}",
}

# trust_env=False prevents httpx from picking up system SOCKS/HTTP proxy env vars,
# which would cause ImportError: socksio not installed on machines with proxy settings.
_CLIENT_KWARGS = {"trust_env": False}


async def test_jarvis_status():
    print("\n── /api/jarvis/status ───────────────────────────────")
    async with httpx.AsyncClient(**_CLIENT_KWARGS, timeout=15) as client:
        r = await client.get(f"{BASE}/api/jarvis/status", headers=HEADERS)
        print(f"  Status: {r.status_code}")
        data = r.json()
        print(f"  online={data.get('online')}  model={data.get('model')}  detail={data.get('detail')}")
        assert r.status_code == 200, f"Expected 200, got {r.status_code}"
        print("  ✅ PASS")
    return data


async def test_jarvis_chat_general():
    print("\n── /api/jarvis/chat — general question ─────────────")
    payload = {
        "message": "What does a high RSI reading tell us about a stock?",
        "history": [],
    }
    async with httpx.AsyncClient(**_CLIENT_KWARGS, timeout=60) as client:
        r = await client.post(f"{BASE}/api/jarvis/chat", headers=HEADERS, json=payload)
        print(f"  Status: {r.status_code}")
        if r.status_code == 200:
            data = r.json()
            reply = data.get("reply", "")
            print(f"  Reply ({len(reply)} chars): {reply[:200]}…")
            assert reply, "Empty reply"
            print("  ✅ PASS")
        elif r.status_code == 503:
            print("  ⚠️  Ollama + Claude both offline — check .env")
        else:
            print(f"  ❌ FAIL: {r.text[:300]}")


async def test_jarvis_chat_with_ticker():
    print("\n── /api/jarvis/chat — ticker grounding (AAPL) ──────")
    payload = {
        "message": "What's the current RSI on AAPL and is it overbought?",
        "history": [],
    }
    async with httpx.AsyncClient(**_CLIENT_KWARGS, timeout=60) as client:
        r = await client.post(f"{BASE}/api/jarvis/chat", headers=HEADERS, json=payload)
        print(f"  Status: {r.status_code}")
        if r.status_code == 200:
            data = r.json()
            reply = data.get("reply", "")
            print(f"  Reply ({len(reply)} chars): {reply[:300]}…")
            print("  ✅ PASS")
        elif r.status_code == 503:
            print("  ⚠️  AI backend offline")
        else:
            print(f"  ❌ FAIL: {r.text[:300]}")


async def test_jarvis_multi_turn():
    print("\n── /api/jarvis/chat — multi-turn history ────────────")
    history = [
        {"role": "user", "content": "I want to understand MACD."},
        {"role": "assistant", "content": "MACD (Moving Average Convergence Divergence) measures the relationship between two EMAs..."},
    ]
    payload = {
        "message": "So if the MACD histogram is turning positive, what does that mean?",
        "history": history,
    }
    async with httpx.AsyncClient(**_CLIENT_KWARGS, timeout=60) as client:
        r = await client.post(f"{BASE}/api/jarvis/chat", headers=HEADERS, json=payload)
        print(f"  Status: {r.status_code}")
        if r.status_code == 200:
            data = r.json()
            reply = data.get("reply", "")
            print(f"  Reply ({len(reply)} chars): {reply[:200]}…")
            print("  ✅ PASS")
        else:
            print(f"  ⚠️  {r.status_code}: {r.text[:200]}")


async def test_voice_status():
    print("\n── /api/voice/usage/status ──────────────────────────")
    async with httpx.AsyncClient(**_CLIENT_KWARGS, timeout=10) as client:
        r = await client.get(f"{BASE}/api/voice/usage/status", headers=HEADERS)
        print(f"  Status: {r.status_code}")
        if r.status_code == 200:
            data = r.json()
            print(f"  tier={data.get('tier')}  "
                  f"voice_minutes_used={data.get('voice_minutes_used')}  "
                  f"sessions_used={data.get('voice_sessions_used')}")
            print("  ✅ PASS")
        else:
            print(f"  ⚠️  {r.status_code}: {r.text[:200]}")


async def main():
    print("=" * 56)
    print("MarketCoach — Jarvis + Voice endpoint smoke tests")
    print(f"Target: {BASE}")
    print("=" * 56)

    # Health check first
    async with httpx.AsyncClient(**_CLIENT_KWARGS, timeout=5) as client:
        try:
            r = await client.get(f"{BASE}/health", timeout=5)
            print(f"\nBackend health: {r.status_code}")
        except Exception as e:
            print(f"\n❌ Backend not reachable at {BASE}: {e}")
            print("   Start it with: cd python-backend && docker-compose up -d")
            sys.exit(1)

    await test_jarvis_status()
    await test_jarvis_chat_general()
    await test_jarvis_chat_with_ticker()
    await test_jarvis_multi_turn()
    await test_voice_status()

    print("\n" + "=" * 56)
    print("Done.")


if __name__ == "__main__":
    asyncio.run(main())
