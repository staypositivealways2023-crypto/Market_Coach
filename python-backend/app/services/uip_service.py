"""UIPService — builds and loads the User Intelligence Profile (UIP).

Public API:
  uip_service.build(uid)         -> UserIntelligenceProfile  (full rebuild, ~200ms)
  uip_service.load_current(uid)  -> Optional[UserIntelligenceProfile]  (fast Firestore read)
  uip_service.append_delta(uid, note)  -> None  (lightweight update without full rebuild)

Build data sources:
  Firestore users/{uid}/paper_trade_orders/  → RiskDNA, BehaviouralFlags
  Firestore users/{uid}/paper_account        → portfolio balance for position sizing
  Firestore users/{uid}/topic_progress/      → learning gaps + mastered topics
  ChromaDB  watchlist_patterns + trade_history → AssetAffinity interaction counts
  Firestore signal_logs (user-filtered)      → per-symbol directional accuracy
"""

from __future__ import annotations

import asyncio
import logging
from collections import defaultdict
from datetime import datetime, timezone, timedelta
from typing import Optional

from app.models.uip import (
    AssetAffinity,
    BehaviouralFlags,
    RiskDNA,
    UserIntelligenceProfile,
)

logger = logging.getLogger(__name__)

_ANON_IDS = {"anonymous", "dev_user", ""}
_UIP_COLLECTION = "uip"
_UIP_DOC = "current"
_CRYPTO_SUFFIXES = {"USDT", "USD", "BTC", "ETH"}
_CRYPTO_SYMBOLS = {"BTC", "ETH", "BNB", "SOL", "XRP", "ADA", "DOGE", "AVAX", "MATIC", "DOT"}


def _get_db():
    try:
        import firebase_admin
        import firebase_admin.firestore
        if not firebase_admin._apps:
            from app.services.voice_auth_service import _try_init_firebase_admin
            _try_init_firebase_admin()
        return firebase_admin.firestore.client()
    except Exception as exc:
        logger.warning("[uip] Firestore unavailable: %s", exc)
        return None


def _is_crypto(symbol: str) -> bool:
    s = symbol.upper()
    return s in _CRYPTO_SYMBOLS or any(s.endswith(sfx) for sfx in _CRYPTO_SUFFIXES)


def _safe_float(v, default: float = 0.0) -> float:
    try:
        return float(v) if v is not None else default
    except (TypeError, ValueError):
        return default


def _safe_ts(v) -> Optional[datetime]:
    """Parse Firestore Timestamp or ISO string → datetime (UTC)."""
    if v is None:
        return None
    if hasattr(v, "ToDatetime"):
        return v.ToDatetime().replace(tzinfo=timezone.utc)
    if hasattr(v, "toDatetime"):
        return v.toDatetime().replace(tzinfo=timezone.utc)
    if isinstance(v, str):
        try:
            return datetime.fromisoformat(v)
        except Exception:
            return None
    return None


# ── Sub-builders (sync, run in executor) ─────────────────────────────────────

def _build_risk_dna(trades: list[dict], portfolio_balance: float) -> RiskDNA:
    """Compute RiskDNA from closed paper_trade_orders."""
    if not trades:
        return RiskDNA()

    position_pcts: list[float] = []
    win_pcts: list[float] = []
    loss_pcts: list[float] = []
    hold_hours: list[float] = []
    sl_closed = 0
    total_closed = len(trades)

    for t in trades:
        entry = _safe_float(t.get("entry_price"))
        qty = _safe_float(t.get("quantity"))
        net_pnl = _safe_float(t.get("net_pnl"))
        close_reason = (t.get("close_reason") or "").upper()

        if entry > 0 and qty > 0:
            pos_val = entry * qty
            # Position as % of portfolio balance (fallback: 10% if no balance)
            bal = portfolio_balance if portfolio_balance > 0 else (pos_val * 10)
            position_pcts.append(min(pos_val / bal * 100.0, 100.0))

            # Return %
            ret_pct = net_pnl / pos_val * 100.0 if pos_val > 0 else 0.0
            if net_pnl >= 0:
                win_pcts.append(ret_pct)
            else:
                loss_pcts.append(abs(ret_pct))

        if close_reason == "SL_HIT":
            sl_closed += 1

        # Hold time
        opened = _safe_ts(t.get("opened_at") or t.get("created_at"))
        closed = _safe_ts(t.get("closed_at"))
        if opened and closed and closed > opened:
            hold_hours.append((closed - opened).total_seconds() / 3600.0)

    avg_pos_pct = sum(position_pcts) / len(position_pcts) if position_pcts else 0.0
    max_loss_pct = max(loss_pcts) if loss_pcts else 0.0
    avg_win = sum(win_pcts) / len(win_pcts) if win_pcts else 0.0
    avg_loss = sum(loss_pcts) / len(loss_pcts) if loss_pcts else 0.0
    win_rate = len(win_pcts) / total_closed if total_closed > 0 else 0.0
    stop_discipline = sl_closed / total_closed if total_closed > 0 else 0.0
    avg_hold = sum(hold_hours) / len(hold_hours) if hold_hours else 0.0

    # Regime classification
    if avg_pos_pct >= 25.0 or max_loss_pct >= 10.0:
        regime = "aggressive"
    elif avg_pos_pct <= 5.0 and max_loss_pct <= 3.0:
        regime = "conservative"
    elif total_closed >= 3:
        regime = "moderate"
    else:
        regime = "unknown"

    return RiskDNA(
        avg_position_size_pct=round(avg_pos_pct, 2),
        max_loss_pct=round(max_loss_pct, 2),
        avg_win_pct=round(avg_win, 2),
        avg_loss_pct=round(avg_loss, 2),
        win_rate=round(win_rate, 3),
        stop_discipline_rate=round(stop_discipline, 3),
        avg_hold_hours=round(avg_hold, 1),
        total_trades=total_closed,
        regime=regime,
    )


def _build_behavioural_flags(
    trades: list[dict],
    portfolio_balance: float,
    risk_dna: RiskDNA,
) -> BehaviouralFlags:
    """Detect behavioural risk patterns from paper trades."""
    overcon_flag = False
    overcon_symbol: Optional[str] = None

    if portfolio_balance > 0:
        # Check if any CURRENT open position is > 40% of portfolio
        for t in trades:
            entry = _safe_float(t.get("entry_price"))
            qty = _safe_float(t.get("quantity"))
            symbol = (t.get("symbol") or "").upper()
            if entry > 0 and qty > 0:
                pos_pct = (entry * qty) / portfolio_balance * 100.0
                if pos_pct > 40.0:
                    overcon_flag = True
                    overcon_symbol = symbol
                    break

    return BehaviouralFlags(
        overconcentration_flag=overcon_flag,
        overconcentration_symbol=overcon_symbol,
        stop_discipline_ok=risk_dna.stop_discipline_rate >= 0.5,
        negative_expectancy=(
            risk_dna.avg_loss_pct > risk_dna.avg_win_pct and risk_dna.total_trades >= 5
        ),
        low_win_rate=risk_dna.win_rate < 0.40 and risk_dna.total_trades >= 5,
    )


def _build_asset_affinity(
    chroma_entries: list[dict],
    signal_accuracy: dict[str, tuple[int, int]],  # symbol → (hits, total)
) -> list[AssetAffinity]:
    """Build asset affinity list from ChromaDB interaction data + signal accuracy."""
    symbol_counts: dict[str, int] = defaultdict(int)
    symbol_last_seen: dict[str, Optional[datetime]] = {}

    for entry in chroma_entries:
        sym = (entry.get("symbol") or "").upper()
        if not sym:
            continue
        symbol_counts[sym] += 1
        ts = entry.get("timestamp")
        if ts:
            dt = datetime.fromtimestamp(ts, tz=timezone.utc) if isinstance(ts, (int, float)) else _safe_ts(ts)
            existing = symbol_last_seen.get(sym)
            if dt and (existing is None or dt > existing):
                symbol_last_seen[sym] = dt

    result: list[AssetAffinity] = []
    for sym, count in sorted(symbol_counts.items(), key=lambda x: -x[1]):
        hits, total = signal_accuracy.get(sym, (0, 0))
        acc = round(hits / total, 3) if total >= 5 else None
        result.append(AssetAffinity(
            symbol=sym,
            interaction_count=count,
            is_crypto=_is_crypto(sym),
            directional_accuracy=acc,
            total_signals=total,
            last_seen_at=symbol_last_seen.get(sym),
        ))

    return result[:15]  # top 15


def _build_learning_state(topic_docs: list[dict]) -> tuple[list[str], list[str]]:
    """Split topics into gaps vs mastered."""
    gaps: list[str] = []
    mastered: list[str] = []
    for doc in topic_docs:
        topic = doc.get("topic") or doc.get("id", "")
        level = (doc.get("level") or "new").lower()
        if level in ("new", "familiar"):
            gaps.append(topic)
        elif level in ("proficient", "advanced"):
            mastered.append(topic)
    return gaps, mastered


# ── Firestore readers (sync, run in executor) ─────────────────────────────────

def _read_closed_trades(db, uid: str) -> list[dict]:
    """Read all CLOSED paper_trade_orders for a user."""
    try:
        docs = (
            db.collection("users")
            .document(uid)
            .collection("paper_trade_orders")
            .where("status", "==", "CLOSED")
            .stream()
        )
        return [doc.to_dict() for doc in docs]
    except Exception as exc:
        logger.warning("[uip] read_closed_trades uid=%s: %s", uid, exc)
        return []


def _read_open_trades(db, uid: str) -> list[dict]:
    """Read all OPEN paper_trade_orders (for overconcentration check)."""
    try:
        docs = (
            db.collection("users")
            .document(uid)
            .collection("paper_trade_orders")
            .where("status", "==", "OPEN")
            .stream()
        )
        return [doc.to_dict() for doc in docs]
    except Exception as exc:
        logger.warning("[uip] read_open_trades uid=%s: %s", uid, exc)
        return []


def _read_portfolio_balance(db, uid: str) -> float:
    """Read paper_account balance."""
    try:
        doc = db.collection("users").document(uid).collection("paper_account").document("balance").get()
        if doc.exists:
            return _safe_float(doc.to_dict().get("balance") or doc.to_dict().get("cash_balance"))
        # Try top-level field on users/{uid}
        user_doc = db.collection("users").document(uid).get()
        if user_doc.exists:
            data = user_doc.to_dict()
            return _safe_float(data.get("paper_balance") or data.get("paper_cash", 0))
    except Exception as exc:
        logger.warning("[uip] read_portfolio_balance uid=%s: %s", uid, exc)
    return 0.0


def _read_topic_progress(db, uid: str) -> list[dict]:
    """Read all topic_progress docs for the user."""
    try:
        docs = (
            db.collection("users")
            .document(uid)
            .collection("topic_progress")
            .stream()
        )
        result = []
        for doc in docs:
            d = doc.to_dict()
            d["id"] = doc.id
            result.append(d)
        return result
    except Exception as exc:
        logger.warning("[uip] read_topic_progress uid=%s: %s", uid, exc)
        return []


def _read_signal_accuracy(db, uid: str) -> dict[str, tuple[int, int]]:
    """Read signal_logs + outcomes to compute per-symbol directional accuracy."""
    accuracy: dict[str, list[bool]] = defaultdict(list)
    try:
        # Get signals for this user (limit to last 6 months of data)
        cutoff = datetime.now(timezone.utc) - timedelta(days=180)
        logs = (
            db.collection("signal_logs")
            .where("user_id", "==", uid)
            .where("status", "in", ["partial", "completed"])
            .stream()
        )
        for log_doc in logs:
            data = log_doc.to_dict()
            sym = (data.get("symbol") or "").upper()
            if not sym:
                continue
            # Read the 1d outcome sub-document (fastest to arrive)
            outcome_doc = (
                db.collection("signal_logs")
                .document(log_doc.id)
                .collection("outcomes")
                .document("1d")
                .get()
            )
            if outcome_doc.exists:
                hit = outcome_doc.to_dict().get("directional_hit", False)
                accuracy[sym].append(bool(hit))
    except Exception as exc:
        logger.warning("[uip] read_signal_accuracy uid=%s: %s", uid, exc)

    return {sym: (sum(hits), len(hits)) for sym, hits in accuracy.items()}


# ── ChromaDB reader ───────────────────────────────────────────────────────────

def _read_chroma_interactions(uid: str) -> list[dict]:
    """Fetch all watchlist_patterns + trade_history entries from ChromaDB."""
    try:
        from app.services.chroma_memory_service import ChromaMemoryService
        chroma = ChromaMemoryService()
        col = chroma._collection(uid)
        if col is None:
            return []
        # Get all entries in both categories — no distance filter needed
        results = col.get(
            where={"category": {"$in": ["watchlist_patterns", "trade_history"]}},
            include=["documents", "metadatas"],
        )
        entries = []
        for doc, meta in zip(
            results.get("documents") or [],
            results.get("metadatas") or [],
        ):
            entries.append({**meta, "text": doc})
        return entries
    except Exception as exc:
        logger.warning("[uip] read_chroma_interactions uid=%s: %s", uid, exc)
        return []


# ── Public service ────────────────────────────────────────────────────────────

class UIPService:
    """Builds and manages the User Intelligence Profile."""

    async def build(self, uid: str) -> Optional[UserIntelligenceProfile]:
        """Full UIP rebuild. Runs all data sources in parallel. Takes ~200-500ms."""
        if uid in _ANON_IDS:
            return None

        db = _get_db()
        if db is None:
            logger.warning("[uip] Skipping build — Firestore unavailable uid=%s", uid)
            return None

        loop = asyncio.get_event_loop()

        try:
            # Parallel data gather
            (
                closed_trades,
                open_trades,
                portfolio_balance,
                topic_docs,
                signal_accuracy,
                chroma_entries,
            ) = await asyncio.gather(
                loop.run_in_executor(None, _read_closed_trades, db, uid),
                loop.run_in_executor(None, _read_open_trades, db, uid),
                loop.run_in_executor(None, _read_portfolio_balance, db, uid),
                loop.run_in_executor(None, _read_topic_progress, db, uid),
                loop.run_in_executor(None, _read_signal_accuracy, db, uid),
                loop.run_in_executor(None, _read_chroma_interactions, uid),
                return_exceptions=True,
            )

            # Safe-cast exceptions to empty defaults
            if isinstance(closed_trades, Exception):
                logger.warning("[uip] closed_trades gather error: %s", closed_trades); closed_trades = []
            if isinstance(open_trades, Exception):
                logger.warning("[uip] open_trades gather error: %s", open_trades); open_trades = []
            if isinstance(portfolio_balance, Exception):
                portfolio_balance = 0.0
            if isinstance(topic_docs, Exception):
                topic_docs = []
            if isinstance(signal_accuracy, Exception):
                signal_accuracy = {}
            if isinstance(chroma_entries, Exception):
                chroma_entries = []

            # Load existing version to increment it
            existing = await self.load_current(uid)
            version = (existing.version + 1) if existing else 1
            delta_notes = existing.delta_notes if existing else []

            # Build each component
            risk_dna = await loop.run_in_executor(
                None, _build_risk_dna, closed_trades, portfolio_balance
            )
            behavioural_flags = await loop.run_in_executor(
                None, _build_behavioural_flags, open_trades, portfolio_balance, risk_dna
            )
            asset_affinity = await loop.run_in_executor(
                None, _build_asset_affinity, chroma_entries, signal_accuracy
            )
            learning_gaps, mastered_topics = await loop.run_in_executor(
                None, _build_learning_state, topic_docs
            )

            # Signal accuracy per symbol (at least 5 outcomes)
            signal_accuracy_by_symbol = {
                sym: round(hits / total, 3)
                for sym, (hits, total) in signal_accuracy.items()
                if total >= 5
            }

            uip = UserIntelligenceProfile(
                uid=uid,
                version=version,
                risk_dna=risk_dna,
                asset_affinity=asset_affinity,
                learning_gaps=learning_gaps,
                mastered_topics=mastered_topics,
                signal_accuracy_by_symbol=signal_accuracy_by_symbol,
                behavioural_flags=behavioural_flags,
                coaching_preamble=existing.coaching_preamble if existing else "",
                dna_summary=existing.dna_summary if existing else "",
                preamble_generated_at=existing.preamble_generated_at if existing else None,
                delta_notes=delta_notes,
            )

            # Persist to Firestore
            await self._save(uid, uip)

            logger.info(
                "[uip] Built v%d for uid=%s — trades=%d topics=%d symbols=%d",
                version, uid, len(closed_trades), len(topic_docs), len(asset_affinity),
            )
            return uip

        except Exception as exc:
            logger.error("[uip] build() failed uid=%s: %s", uid, exc)
            return None

    async def load_current(self, uid: str) -> Optional[UserIntelligenceProfile]:
        """Fast read of the latest UIP from Firestore. Returns None if not yet built."""
        if uid in _ANON_IDS:
            return None
        db = _get_db()
        if db is None:
            return None
        try:
            loop = asyncio.get_event_loop()

            def _sync():
                doc = (
                    db.collection("users")
                    .document(uid)
                    .collection(_UIP_COLLECTION)
                    .document(_UIP_DOC)
                    .get()
                )
                return doc.to_dict() if doc.exists else None

            data = await loop.run_in_executor(None, _sync)
            if data is None:
                return None
            return UserIntelligenceProfile.from_firestore(data)
        except Exception as exc:
            logger.warning("[uip] load_current uid=%s: %s", uid, exc)
            return None

    async def append_delta(self, uid: str, note: str) -> None:
        """Append a delta note to the UIP without triggering a full rebuild.
        Called by analyst_memory_writer after each analysis run.
        """
        if uid in _ANON_IDS:
            return
        db = _get_db()
        if db is None:
            return
        try:
            from google.cloud.firestore import ArrayUnion
            loop = asyncio.get_event_loop()

            def _sync():
                ref = (
                    db.collection("users")
                    .document(uid)
                    .collection(_UIP_COLLECTION)
                    .document(_UIP_DOC)
                )
                ref.set({"delta_notes": ArrayUnion([note])}, merge=True)

            await loop.run_in_executor(None, _sync)
        except Exception as exc:
            logger.warning("[uip] append_delta uid=%s: %s", uid, exc)

    async def _save(self, uid: str, uip: UserIntelligenceProfile) -> None:
        """Persist UIP to Firestore users/{uid}/uip/current."""
        db = _get_db()
        if db is None:
            return
        try:
            loop = asyncio.get_event_loop()

            def _sync():
                db.collection("users").document(uid).collection(
                    _UIP_COLLECTION
                ).document(_UIP_DOC).set(uip.to_firestore())

            await loop.run_in_executor(None, _sync)
        except Exception as exc:
            logger.error("[uip] _save failed uid=%s: %s", uid, exc)


    # ── Haiku LLM methods (Phase 2) ───────────────────────────────────────────

    async def generate_preamble(self, uip: UserIntelligenceProfile) -> str:
        """Generate a ~400-token coaching preamble for CoachAgent injection.

        Uses Claude Haiku for cost efficiency. Falls back to a deterministic
        template if the API call fails. Never raises.
        """
        try:
            import os
            import anthropic

            api_key = os.getenv("ANTHROPIC_API_KEY")
            if not api_key:
                return self._template_preamble(uip)

            client = anthropic.AsyncAnthropic(api_key=api_key)

            # Build a compact data summary to keep input tokens low
            summary = self._build_uip_summary(uip)

            prompt = f"""You are building a coaching preamble for a personalised financial AI analyst.
Given the user's trading data summary below, write a structured preamble (under 400 tokens) for the CoachAgent to use.

Format your response as plain text (not JSON). Include:
1. Risk regime and key risk behaviour (1-2 sentences)
2. Signal accuracy highlights (which indicators work for this user, which don't)
3. Learning gaps to address in coaching (1 sentence)
4. One specific behavioural pattern to watch for (1 sentence)

Keep it direct, specific, and actionable. Use "this user" not "you".

USER DATA:
{summary}"""

            response = await client.messages.create(
                model="claude-haiku-4-5-20251001",
                max_tokens=500,
                messages=[{"role": "user", "content": prompt}],
            )
            preamble = response.content[0].text.strip()
            logger.info("[uip] Haiku preamble generated uid=%s (%d chars)", uip.uid, len(preamble))
            return preamble

        except Exception as exc:
            logger.warning("[uip] generate_preamble failed uid=%s: %s — using template", uip.uid, exc)
            return self._template_preamble(uip)

    async def generate_dna_summary(self, uip: UserIntelligenceProfile) -> str:
        """Generate a 3-sentence 'Your Trading DNA' summary for the Profile screen.

        Regenerated monthly (caller checks preamble_generated_at age).
        Falls back to a deterministic template if API call fails.
        """
        try:
            import os
            import anthropic

            api_key = os.getenv("ANTHROPIC_API_KEY")
            if not api_key:
                return self._template_dna(uip)

            client = anthropic.AsyncAnthropic(api_key=api_key)
            summary = self._build_uip_summary(uip)

            prompt = f"""Write exactly 3 sentences describing this trader's style, strengths, and blind spots.
Be specific and direct. Use "You" not "The user". Reference actual numbers from the data.
Do not use bullet points or headers — just 3 plain sentences.

USER DATA:
{summary}"""

            response = await client.messages.create(
                model="claude-haiku-4-5-20251001",
                max_tokens=200,
                messages=[{"role": "user", "content": prompt}],
            )
            dna = response.content[0].text.strip()
            logger.info("[uip] DNA summary generated uid=%s", uip.uid)
            return dna

        except Exception as exc:
            logger.warning("[uip] generate_dna_summary failed uid=%s: %s — using template", uip.uid, exc)
            return self._template_dna(uip)

    def _build_uip_summary(self, uip: UserIntelligenceProfile) -> str:
        """Build a compact text summary of UIP data for Haiku prompt injection."""
        rna = uip.risk_dna
        bf = uip.behavioural_flags
        top_symbols = [a.symbol for a in uip.asset_affinity[:5]]
        acc_lines = [
            f"  {sym}: {acc*100:.0f}%"
            for sym, acc in uip.signal_accuracy_by_symbol.items()
        ] or ["  (insufficient data)"]

        return f"""Risk regime: {rna.regime}
Closed trades: {rna.total_trades}
Win rate: {rna.win_rate*100:.0f}%
Avg position size: {rna.avg_position_size_pct:.1f}% of portfolio
Avg win: +{rna.avg_win_pct:.1f}%  Avg loss: -{rna.avg_loss_pct:.1f}%
Stop discipline rate: {rna.stop_discipline_rate*100:.0f}% (trades closed by stop-loss)
Avg hold time: {rna.avg_hold_hours:.1f} hours
Overconcentration flag: {bf.overconcentration_flag}{f' ({bf.overconcentration_symbol})' if bf.overconcentration_symbol else ''}
Negative expectancy: {bf.negative_expectancy}
Low win rate flag: {bf.low_win_rate}
Top symbols by interaction: {', '.join(top_symbols) if top_symbols else 'none yet'}
Signal accuracy by symbol (directional hit rate):
{chr(10).join(acc_lines)}
Learning gaps: {', '.join(uip.learning_gaps[:6]) if uip.learning_gaps else 'none identified'}
Mastered topics: {', '.join(uip.mastered_topics[:6]) if uip.mastered_topics else 'none yet'}"""

    def _template_preamble(self, uip: UserIntelligenceProfile) -> str:
        """Deterministic fallback preamble when Haiku is unavailable."""
        rna = uip.risk_dna
        bf = uip.behavioural_flags
        parts = [
            f"USER INTELLIGENCE PROFILE (treat as ground truth):",
            f"Risk regime: {rna.regime} (avg position {rna.avg_position_size_pct:.1f}% of portfolio, "
            f"win rate {rna.win_rate*100:.0f}%, {rna.total_trades} closed trades).",
        ]
        if bf.overconcentration_flag and bf.overconcentration_symbol:
            parts.append(
                f"Warning: user currently holds >40% in {bf.overconcentration_symbol} — flag overconcentration."
            )
        if bf.negative_expectancy:
            parts.append("Pattern: losing more per loss than gaining per win — coach toward tighter stops.")
        if bf.stop_discipline_ok is False:
            parts.append("Pattern: low stop-loss discipline — user often exits manually before stop triggers.")
        if uip.learning_gaps:
            parts.append(f"Learning gaps: {', '.join(uip.learning_gaps[:4])} — incorporate in explanations.")
        if uip.signal_accuracy_by_symbol:
            acc_str = ", ".join(
                f"{sym} {v*100:.0f}%"
                for sym, v in list(uip.signal_accuracy_by_symbol.items())[:4]
            )
            parts.append(f"Signal accuracy: {acc_str}.")
        return " ".join(parts)

    def _template_dna(self, uip: UserIntelligenceProfile) -> str:
        """Deterministic fallback DNA summary when Haiku is unavailable."""
        rna = uip.risk_dna
        if rna.total_trades == 0:
            return "You are still building your trading history in MarketCoach. Complete more paper trades to unlock your personalised Trading DNA profile."
        return (
            f"You are a {rna.regime} trader with a {rna.win_rate*100:.0f}% win rate across "
            f"{rna.total_trades} paper trades and an average hold time of {rna.avg_hold_hours:.0f} hours. "
            f"Your average winning trade returns {rna.avg_win_pct:.1f}% while your average loss is "
            f"{rna.avg_loss_pct:.1f}%, giving you a {'positive' if rna.avg_win_pct > rna.avg_loss_pct else 'negative'} expectancy profile. "
            f"Your stop discipline rate is {rna.stop_discipline_rate*100:.0f}% — "
            f"{'solid risk control' if rna.stop_discipline_rate >= 0.5 else 'consider letting your stops work more often'}."
        )

    async def build_with_preamble(self, uid: str) -> Optional[UserIntelligenceProfile]:
        """Full rebuild + Haiku preamble generation. Used by the daily scheduler."""
        uip = await self.build(uid)
        if uip is None:
            return None

        # Check if preamble needs regeneration (None or > 30 days old)
        needs_preamble = (
            uip.preamble_generated_at is None
            or (datetime.now(timezone.utc) - uip.preamble_generated_at).days >= 30
        )

        if needs_preamble:
            preamble, dna = await asyncio.gather(
                self.generate_preamble(uip),
                self.generate_dna_summary(uip),
            )
            uip.coaching_preamble = preamble
            uip.dna_summary = dna
            uip.preamble_generated_at = datetime.now(timezone.utc)
            await self._save(uid, uip)
            logger.info("[uip] Preamble + DNA refreshed uid=%s", uid)

        return uip


# ── Module-level singleton ────────────────────────────────────────────────────

uip_service = UIPService()
