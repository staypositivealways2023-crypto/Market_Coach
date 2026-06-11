"""APScheduler setup for MarketCoach backend.

Jobs:
  check_paper_trades  - every 1 min    - auto-close OPEN paper trades that hit TP/SL
  check_outcomes      - every 1 hour   - run OutcomeCheckerService.run_all_horizons()
  accuracy_snapshot   - daily 00:00 UTC - compute & store AccuracyService.snapshot()
  rebuild_uip         - daily 03:00 UTC - rebuild UserIntelligenceProfile for active users
  watchlist_pulse     - every 15 min   - Layer 4 Ph1: scan watchlists, emit pulse events
"""

from __future__ import annotations

import asyncio
import logging
from datetime import datetime, timezone

from apscheduler.schedulers.asyncio import AsyncIOScheduler
from apscheduler.triggers.cron import CronTrigger
from apscheduler.triggers.interval import IntervalTrigger

logger = logging.getLogger(__name__)

_scheduler: AsyncIOScheduler | None = None


# -- Job functions -------------------------------------------------------------

async def _job_check_outcomes() -> None:
    """Hourly: check pending signal outcomes across all horizons."""
    from app.services.outcome_checker_service import outcome_checker

    started = datetime.now(timezone.utc)
    logger.info("[scheduler] check_outcomes starting at %s", started.isoformat())
    try:
        summaries = await outcome_checker.run_all_horizons()
        total = sum(s.checked for s in summaries.values())
        skipped = sum(s.skipped for s in summaries.values())
        logger.info(
            "[scheduler] check_outcomes done -- checked=%d skipped=%d elapsed=%.1fs",
            total, skipped, (datetime.now(timezone.utc) - started).total_seconds(),
        )
    except Exception as exc:
        logger.error("[scheduler] check_outcomes failed: %s", exc)


async def _job_check_paper_trades() -> None:
    """Every minute: auto-close any OPEN paper trades that hit TP or SL."""
    from app.services.paper_trade_checker_service import paper_trade_checker

    try:
        result = await paper_trade_checker.run()
        if result.closed_tp + result.closed_sl > 0:
            logger.info(
                "[scheduler] paper_trades -- scanned=%d tp_hit=%d sl_hit=%d errors=%d",
                result.scanned, result.closed_tp, result.closed_sl, len(result.errors),
            )
        if result.errors:
            logger.warning("[scheduler] paper_trades errors: %s", result.errors)
    except Exception as exc:
        logger.error("[scheduler] paper_trades failed: %s", exc)


async def _job_accuracy_snapshot() -> None:
    """Daily: compute global accuracy report and store in Firestore."""
    from app.services.accuracy_service import accuracy_service

    started = datetime.now(timezone.utc)
    logger.info("[scheduler] accuracy_snapshot starting at %s", started.isoformat())
    try:
        await accuracy_service.snapshot()
        logger.info(
            "[scheduler] accuracy_snapshot done -- elapsed=%.1fs",
            (datetime.now(timezone.utc) - started).total_seconds(),
        )
    except Exception as exc:
        logger.error("[scheduler] accuracy_snapshot failed: %s", exc)


async def _job_signal_calibration() -> None:
    """Daily 02:00 UTC: run logistic regression calibration for all active users."""
    from app.services.signal_calibration_service import calibration_service

    started = datetime.now(timezone.utc)
    logger.info("[scheduler] signal_calibration starting at %s", started.isoformat())

    try:
        try:
            import firebase_admin
            db = firebase_admin.firestore.client()
        except Exception as exc:
            logger.error("[scheduler] signal_calibration -- Firestore unavailable: %s", exc)
            return

        loop = asyncio.get_event_loop()

        def _get_active_uids():
            try:
                docs = db.collection("users").stream()
                return [doc.id for doc in docs if doc.id not in ("anonymous", "dev_user", "")]
            except Exception as exc:
                logger.warning("[scheduler] signal_calibration get_uids error: %s", exc)
                return []

        uids = await loop.run_in_executor(None, _get_active_uids)
        calibrated = 0
        for uid in uids:
            try:
                await loop.run_in_executor(None, calibration_service.run_for_user, uid)
                calibrated += 1
            except Exception as exc:
                logger.warning("[scheduler] signal_calibration uid=%s: %s", uid, exc)

        logger.info(
            "[scheduler] signal_calibration done -- users=%d elapsed=%.1fs",
            calibrated, (datetime.now(timezone.utc) - started).total_seconds(),
        )
    except Exception as exc:
        logger.error("[scheduler] signal_calibration failed: %s", exc)


async def _job_rebuild_uip() -> None:
    """Daily 03:00 UTC: rebuild UserIntelligenceProfile for all active users."""
    from app.services.uip_service import uip_service
    import firebase_admin.firestore

    started = datetime.now(timezone.utc)
    cutoff_14d = started.replace(tzinfo=None) - __import__('datetime').timedelta(days=14)
    logger.info("[scheduler] rebuild_uip starting at %s", started.isoformat())

    try:
        try:
            import firebase_admin
            db = firebase_admin.firestore.client()
        except Exception as exc:
            logger.error("[scheduler] rebuild_uip -- Firestore unavailable: %s", exc)
            return

        def _get_active_uids():
            uids = []
            try:
                docs = db.collection("users").stream()
                for doc in docs:
                    data = doc.to_dict() or {}
                    last_seen = data.get("last_seen_at")
                    if last_seen:
                        import datetime as _dt
                        if hasattr(last_seen, "ToDatetime"):
                            dt = last_seen.ToDatetime()
                        elif hasattr(last_seen, "toDatetime"):
                            dt = last_seen.toDatetime()
                        elif isinstance(last_seen, str):
                            try:
                                dt = _dt.datetime.fromisoformat(last_seen)
                            except Exception:
                                dt = None
                        else:
                            dt = None
                        if dt and dt >= cutoff_14d:
                            uids.append(doc.id)
                    else:
                        uids.append(doc.id)
            except Exception as exc:
                logger.warning("[scheduler] rebuild_uip _get_active_uids error: %s", exc)
            return uids

        loop = asyncio.get_event_loop()
        uids = await loop.run_in_executor(None, _get_active_uids)

        built = 0
        failed = 0
        for uid in uids:
            if uid in ("anonymous", "dev_user", ""):
                continue
            try:
                result = await uip_service.build_with_preamble(uid)
                if result:
                    built += 1
                else:
                    failed += 1
            except Exception as exc:
                logger.warning("[scheduler] rebuild_uip uid=%s error: %s", uid, exc)
                failed += 1

        logger.info(
            "[scheduler] rebuild_uip done -- users=%d built=%d failed=%d elapsed=%.1fs",
            len(uids), built, failed,
            (datetime.now(timezone.utc) - started).total_seconds(),
        )

    except Exception as exc:
        logger.error("[scheduler] rebuild_uip failed: %s", exc)


async def _job_watchlist_pulse() -> None:
    """Every 15 min: scan all users watchlists and emit pulse events (Layer 4 Ph1)."""
    from app.workers import watchlist_pulse_worker
    from app.services.data_fetcher import MarketDataFetcher
    from app.services.indicator_service import TechnicalIndicatorService
    from app.services.signal_engine import SignalEngine

    started = datetime.now(timezone.utc)
    logger.info("[scheduler] watchlist_pulse starting at %s", started.isoformat())

    try:
        try:
            import firebase_admin
            db = firebase_admin.firestore.client()
        except Exception as exc:
            logger.error("[scheduler] watchlist_pulse -- Firestore unavailable: %s", exc)
            return

        summary = await watchlist_pulse_worker.run(
            db=db,
            data_fetcher=MarketDataFetcher(),
            indicator_svc=TechnicalIndicatorService(),
            signal_engine_inst=SignalEngine(),
        )
        logger.info(
            "[scheduler] watchlist_pulse done -- users=%d symbols=%d events=%d errors=%d elapsed=%.1fs",
            summary.users_scanned,
            summary.symbols_checked,
            summary.events_emitted,
            len(summary.errors),
            (datetime.now(timezone.utc) - started).total_seconds(),
        )
    except Exception as exc:
        logger.error("[scheduler] watchlist_pulse failed: %s", exc)


# -- Lifecycle -----------------------------------------------------------------

def start_scheduler() -> None:
    """Start the APScheduler. Call once from FastAPI lifespan startup."""
    global _scheduler

    if _scheduler and _scheduler.running:
        logger.warning("[scheduler] Already running -- skipping start")
        return

    _scheduler = AsyncIOScheduler(timezone="UTC")

    # Paper trade TP/SL checker -- every minute
    _scheduler.add_job(
        _job_check_paper_trades,
        trigger=IntervalTrigger(minutes=1),
        id="check_paper_trades",
        name="Paper Trade TP/SL Checker",
        replace_existing=True,
        misfire_grace_time=30,
    )

    # Outcome checker -- every hour
    _scheduler.add_job(
        _job_check_outcomes,
        trigger=IntervalTrigger(hours=1),
        id="check_outcomes",
        name="Analyst Outcome Checker",
        replace_existing=True,
        misfire_grace_time=300,
    )

    # Accuracy snapshot -- daily at midnight UTC
    _scheduler.add_job(
        _job_accuracy_snapshot,
        trigger=CronTrigger(hour=0, minute=0, timezone="UTC"),
        id="accuracy_snapshot",
        name="Daily Accuracy Snapshot",
        replace_existing=True,
        misfire_grace_time=3600,
    )

    # UIP rebuild -- daily 03:00 UTC
    _scheduler.add_job(
        _job_rebuild_uip,
        trigger=CronTrigger(hour=3, minute=0, timezone="UTC"),
        id="rebuild_uip",
        name="Daily UIP Rebuild",
        replace_existing=True,
        misfire_grace_time=3600,
    )

    # Signal calibration -- daily 02:00 UTC
    _scheduler.add_job(
        _job_signal_calibration,
        trigger=CronTrigger(hour=2, minute=0, timezone="UTC"),
        id="signal_calibration",
        name="Daily Signal Weight Calibration",
        replace_existing=True,
        misfire_grace_time=3600,
    )

    # Watchlist pulse -- every 15 minutes (Layer 4 Phase 1)
    _scheduler.add_job(
        _job_watchlist_pulse,
        trigger=IntervalTrigger(minutes=15),
        id="watchlist_pulse",
        name="Watchlist Pulse Scanner",
        replace_existing=True,
        misfire_grace_time=120,
    )

    _scheduler.start()
    logger.info("[scheduler] Started -- jobs: %s", [j.id for j in _scheduler.get_jobs()])


def stop_scheduler() -> None:
    """Gracefully shut down the scheduler. Call from FastAPI lifespan shutdown."""
    global _scheduler
    if _scheduler and _scheduler.running:
        _scheduler.shutdown(wait=False)
        logger.info("[scheduler] Stopped")
