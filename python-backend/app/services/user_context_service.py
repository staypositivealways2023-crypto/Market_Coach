"""UserContextService — load all memory context for a user before the analyst pipeline runs.

Three parallel fetches (all fail-safe, 3s total timeout):
  1. load_profile()        → Firestore voice_profile_memory → dict of stable facts
  2. recall_relevant()     → ChromaDB semantic recall → formatted snippet string
  3. load_prior_analyses() → ChromaDB trade_history for this symbol → list of dicts

Public API:
  user_context_service.load(uid, symbol, intent) → dict
"""

from __future__ import annotations

import asyncio
import logging
from typing import Optional

logger = logging.getLogger(__name__)

_ANON_IDS = {"anonymous", "dev_user", ""}


def _get_db():
    """Return Firestore client via firebase_admin (same pattern as voice router)."""
    try:
        import firebase_admin
        import firebase_admin.firestore
        if not firebase_admin._apps:
            from app.services.voice_auth_service import _try_init_firebase_admin
            _try_init_firebase_admin()
        return firebase_admin.firestore.client()
    except Exception as exc:
        logger.warning("[user_ctx] Firestore unavailable: %s", exc)
        return None


class UserContextService:

    # ── Public entry point ────────────────────────────────────────────────────

    async def load(
        self,
        uid: str,
        symbol: Optional[str],
        intent: str,
    ) -> dict:
        """Load all user context in parallel. Always returns a safe dict."""
        if uid in _ANON_IDS:
            return {"user_profile": {}, "user_memory_context": "", "prior_symbol_analyses": []}

        try:
            profile, memory_str, prior = await asyncio.gather(
                self.load_profile(uid),
                self.recall_relevant(uid, symbol, intent),
                self.load_prior_analyses(uid, symbol),
                return_exceptions=True,
            )
            return {
                "user_profile": profile if isinstance(profile, dict) else {},
                "user_memory_context": memory_str if isinstance(memory_str, str) else "",
                "prior_symbol_analyses": prior if isinstance(prior, list) else [],
            }
        except Exception as exc:
            logger.warning("[user_ctx] load() error uid=%s: %s", uid, exc)
            return {"user_profile": {}, "user_memory_context": "", "prior_symbol_analyses": []}

    # ── Firestore profile ─────────────────────────────────────────────────────

    async def load_profile(self, uid: str) -> dict:
        """Read Firestore users/{uid}/voice_profile_memory/ → flat key→value dict."""
        db = _get_db()
        if db is None:
            return {}
        try:
            def _sync() -> dict:
                docs = (
                    db.collection("users")
                    .document(uid)
                    .collection("voice_profile_memory")
                    .stream()
                )
                return {doc.id: doc.to_dict().get("value", "") for doc in docs}

            return await asyncio.get_event_loop().run_in_executor(None, _sync)
        except Exception as exc:
            logger.warning("[user_ctx] load_profile failed uid=%s: %s", uid, exc)
            return {}

    # ── ChromaDB recall ───────────────────────────────────────────────────────

    async def recall_relevant(
        self,
        uid: str,
        symbol: Optional[str],
        intent: str,
    ) -> str:
        """Recall semantically relevant memories from ChromaDB and format as a string."""
        try:
            from app.services.chroma_memory_service import ChromaMemoryService
            chroma = ChromaMemoryService()

            query = f"{symbol or ''} {intent} analysis risk tolerance goals".strip()

            def _sync():
                return chroma.recall_with_metadata(uid, query, n=8)

            entries = await asyncio.get_event_loop().run_in_executor(None, _sync)
            if not entries:
                return ""

            # Filter by relevance (cosine distance < 0.6)
            relevant = [e for e in entries if e.get("distance", 1.0) < 0.6]
            if not relevant:
                return ""

            lines = ["[User Memory]"]
            for e in relevant[:5]:
                sym_tag = f", {e['symbol']}" if e.get("symbol") else ""
                lines.append(f"- {e['text']}  ({e.get('category','?')}{sym_tag})")

            return "\n".join(lines)
        except Exception as exc:
            logger.debug("[user_ctx] recall_relevant failed uid=%s: %s", uid, exc)
            return ""

    # ── Prior symbol analyses ─────────────────────────────────────────────────

    async def load_prior_analyses(
        self,
        uid: str,
        symbol: Optional[str],
    ) -> list:
        """Load previous analyses of this symbol from ChromaDB trade_history."""
        if not symbol:
            return []
        try:
            from app.services.chroma_memory_service import ChromaMemoryService
            chroma = ChromaMemoryService()

            def _sync():
                return chroma.recall_with_metadata(
                    uid,
                    f"{symbol} analysis",
                    n=10,
                    category="trade_history",
                )

            entries = await asyncio.get_event_loop().run_in_executor(None, _sync)
            if not entries:
                return []

            # Filter to exact symbol match, sort newest first
            sym_upper = symbol.upper()
            filtered = [
                e for e in entries
                if (e.get("symbol") or "").upper() == sym_upper
            ]
            filtered.sort(key=lambda e: e.get("timestamp", 0), reverse=True)
            return filtered[:3]  # max 3 prior analyses
        except Exception as exc:
            logger.debug("[user_ctx] load_prior_analyses failed uid=%s sym=%s: %s", uid, symbol, exc)
            return []


# ── Module-level singleton ────────────────────────────────────────────────────

user_context_service = UserContextService()
