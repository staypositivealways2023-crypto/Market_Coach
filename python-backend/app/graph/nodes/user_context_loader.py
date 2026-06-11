"""UIP Loader -- graph node that runs between intent and tool_router.

Layer 3 upgrade: loads the full UserIntelligenceProfile (UIP) from Firestore
and calibrated signal weights from ChromaDB, in addition to the legacy
user_context_service data.

Backwards-compatible: if UIP has not been built for a user yet, the node
falls back to current behaviour and returns empty UIP fields.

This node NEVER blocks the pipeline -- any error produces empty context.
"""

from __future__ import annotations

import asyncio
import logging

from app.graph.state import AnalystState

logger = logging.getLogger(__name__)

_ANON_IDS = {"anonymous", "dev_user", ""}
_UIP_TIMEOUT = 3.0


async def _async_none():
    return None


def _empty_ctx() -> dict:
    return {
        "user_profile": {},
        "user_memory_context": "",
        "prior_symbol_analyses": [],
        "uip": {},
        "coaching_preamble": "",
        "calibrated_weights": None,
    }


async def _load_uip_and_weights(uid, symbol):
    """Load UIP from Firestore + calibrated weights from ChromaDB in parallel.
    Returns (uip_dict, coaching_preamble, calibrated_weights).
    Non-fatal -- returns empty values on any error.
    """
    uip_dict = {}
    coaching_preamble = ""
    calibrated_weights = None

    try:
        from app.services.uip_service import uip_service
        from app.services.signal_calibration_service import calibration_service

        uip, cal_weights = await asyncio.gather(
            uip_service.load_current(uid),
            calibration_service.recall_weights(uid, symbol) if symbol else _async_none(),
            return_exceptions=True,
        )

        if uip and not isinstance(uip, Exception):
            uip_dict = uip.dict()
            coaching_preamble = uip.coaching_preamble or ""
            logger.info(
                "[uip_loader] UIP loaded uid=%s v%d preamble=%d chars",
                uid, uip.version, len(coaching_preamble),
            )
        elif isinstance(uip, Exception):
            logger.warning("[uip_loader] UIP load error uid=%s: %s", uid, uip)
        else:
            logger.debug("[uip_loader] No UIP yet uid=%s -- using legacy context", uid)

        if cal_weights and not isinstance(cal_weights, Exception):
            calibrated_weights = cal_weights
            logger.debug(
                "[uip_loader] Calibrated weights uid=%s sym=%s: %s",
                uid, symbol, calibrated_weights,
            )
        elif isinstance(cal_weights, Exception):
            logger.warning("[uip_loader] cal_weights error uid=%s: %s", uid, cal_weights)

    except Exception as exc:
        logger.warning("[uip_loader] UIP/calibration load failed uid=%s: %s", uid, exc)

    return uip_dict, coaching_preamble, calibrated_weights


async def run(state: AnalystState) -> dict:
    uid = state.get("user_id", "")
    symbol = state.get("symbol")
    intent = state.get("intent", "general")

    if uid in _ANON_IDS:
        logger.debug("[uip_loader] Skipping context load for anonymous user")
        return _empty_ctx()

    try:
        from app.services.user_context_service import user_context_service

        # Load legacy context + UIP concurrently
        legacy_coro = asyncio.wait_for(
            user_context_service.load(uid, symbol, intent),
            timeout=_UIP_TIMEOUT,
        )
        uip_coro = _load_uip_and_weights(uid, symbol)

        ctx, (uip_dict, coaching_preamble, calibrated_weights) = await asyncio.gather(
            legacy_coro, uip_coro, return_exceptions=False,
        )

        profile = ctx.get("user_profile", {})
        memory_str = ctx.get("user_memory_context", "")
        prior = ctx.get("prior_symbol_analyses", [])

        logger.info(
            "[uip_loader] Context ready uid=%s symbol=%s -- profile_keys=%d "
            "memories=%s prior=%d uip=%s preamble=%d weights=%s",
            uid, symbol, len(profile),
            "yes" if memory_str else "none",
            len(prior),
            "yes" if uip_dict else "no",
            len(coaching_preamble),
            "yes" if calibrated_weights else "no",
        )

        return {
            "user_profile": profile,
            "user_memory_context": memory_str,
            "prior_symbol_analyses": prior,
            "uip": uip_dict,
            "coaching_preamble": coaching_preamble,
            "calibrated_weights": calibrated_weights,
        }

    except asyncio.TimeoutError:
        logger.warning("[uip_loader] Timeout loading context uid=%s -- continuing without", uid)
        return _empty_ctx()

    except Exception as exc:
        logger.warning("[uip_loader] Failed to load context uid=%s: %s -- continuing", uid, exc)
        return _empty_ctx()
