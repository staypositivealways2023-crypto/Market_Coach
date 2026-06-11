"""UIP debug/admin endpoints.

GET  /api/uip/{uid}           — Return current UIP for a user (read-only)
POST /api/uip/{uid}/rebuild   — Trigger immediate UIP rebuild + preamble generation
"""

from __future__ import annotations

import logging

from fastapi import APIRouter, HTTPException

logger = logging.getLogger(__name__)
router = APIRouter()


@router.get("/{uid}")
async def get_uip(uid: str):
    """Return the current UserIntelligenceProfile for a user.

    Returns 404 if no UIP has been built yet for this user.
    """
    from app.services.uip_service import uip_service

    uip = await uip_service.load_current(uid)
    if uip is None:
        raise HTTPException(
            status_code=404,
            detail=f"No UIP found for uid={uid}. Trigger a rebuild first.",
        )
    return uip.to_firestore()


@router.post("/{uid}/rebuild")
async def rebuild_uip(uid: str):
    """Trigger an immediate full UIP rebuild + Haiku preamble generation.

    Use this to test the UIP pipeline without waiting for the daily scheduler.
    """
    from app.services.uip_service import uip_service

    if uid in ("anonymous", "dev_user", ""):
        raise HTTPException(status_code=400, detail="Cannot build UIP for anonymous users.")

    uip = await uip_service.build_with_preamble(uid)
    if uip is None:
        raise HTTPException(
            status_code=500,
            detail="UIP build failed — check logs for details.",
        )

    return {
        "status": "ok",
        "uid": uid,
        "version": uip.version,
        "risk_regime": uip.risk_dna.regime,
        "closed_trades": uip.risk_dna.total_trades,
        "asset_affinity_count": len(uip.asset_affinity),
        "learning_gaps": uip.learning_gaps,
        "mastered_topics": uip.mastered_topics,
        "preamble_length": len(uip.coaching_preamble),
        "dna_summary": uip.dna_summary,
        "generated_at": uip.generated_at.isoformat(),
    }
