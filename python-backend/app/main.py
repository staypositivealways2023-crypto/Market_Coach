"""FastAPI Application Entry Point"""

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from contextlib import asynccontextmanager
import logging

from slowapi import _rate_limit_exceeded_handler
from slowapi.errors import RateLimitExceeded

from app.routers import internal, market, indicators, analysis, macro, news, earnings, fundamentals, portfolio
from app.routers import analyse as analyse_router
from app.routers import chat as chat_router
from app.routers import voice as voice_router
from app.routers import voice_ws as voice_ws_router
from app.routers import jarvis_chat as jarvis_chat_router
from app.routers import analyst as analyst_router
from app.routers import vision as vision_router
from app.routers import orderbook as orderbook_router
from app.routers import market_stream as market_stream_router
from app.routers import backtest as backtest_router
from app.routers import accuracy as accuracy_router
from app.routers import uip as uip_router
from app.config import settings
from app.utils.logger import setup_logger
from app.utils.rate_limit import limiter
from app.scheduler import start_scheduler, stop_scheduler

# Setup logging
logger = setup_logger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Lifecycle manager for FastAPI app"""
    logger.info("Starting MarketCoach Backend API...")
    logger.info(f"Environment: {settings.ENVIRONMENT}")
    logger.info(f"Firebase Project: {settings.FIREBASE_PROJECT_ID}")
    # Validate and initialize Firebase auth paths
    try:
        from app.services.voice_auth_service import validate_auth_config
        auth_ok = validate_auth_config()
        if not auth_ok:
            logger.warning(
                "[startup] No auth paths available. Voice endpoints will fail authentication."
            )
    except Exception as _auth_exc:
        logger.warning(f"[startup] Auth validation error: {_auth_exc}")
    # Start background scheduler (outcome checker, accuracy snapshots)
    try:
        start_scheduler()
    except Exception as _sched_exc:
        logger.warning(f"[startup] Scheduler failed to start: {_sched_exc}")
    yield
    logger.info("Shutting down MarketCoach Backend API...")
    try:
        stop_scheduler()
    except Exception:
        pass


# Create FastAPI app
app = FastAPI(
    title="MarketCoach Backend API",
    description="Market data, technical indicators, and valuation services",
    version="0.1.0",
    lifespan=lifespan,
    docs_url="/api/docs",
    redoc_url="/api/redoc",
    openapi_url="/api/openapi.json",
)

# Rate limiting
app.state.limiter = limiter
app.add_exception_handler(RateLimitExceeded, _rate_limit_exceeded_handler)

# CORS middleware
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.CORS_ORIGINS,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# ── Routers ───────────────────────────────────────────────────────────────────
app.include_router(internal.router,              prefix="/internal",       tags=["Internal"])
app.include_router(market.router,                prefix="/api/market",     tags=["Market Data"])
app.include_router(indicators.router,            prefix="/api/indicators", tags=["Technical Indicators"])
app.include_router(analysis.router,              prefix="/api",            tags=["AI Analysis"])
app.include_router(macro.router,                 prefix="/api/macro",      tags=["Macro Data"])
app.include_router(news.router,                  prefix="/api/news",       tags=["News"])
app.include_router(earnings.router,              prefix="/api/earnings",   tags=["Earnings"])
app.include_router(fundamentals.router,          prefix="/api/fundamentals", tags=["Fundamentals"])
app.include_router(analyse_router.router,        prefix="/api",            tags=["Signal Engine"])
app.include_router(portfolio.router,             prefix="/api/portfolio",  tags=["Portfolio"])
app.include_router(chat_router.router,           prefix="/api",            tags=["Chat"])
app.include_router(voice_router.router,          prefix="/api/voice",      tags=["Voice Coach"])
app.include_router(voice_ws_router.router,       prefix="/api/voice",      tags=["Voice WebSocket Proxy"])
app.include_router(jarvis_chat_router.router,    prefix="/api/jarvis",     tags=["Jarvis Local AI"])
app.include_router(analyst_router.router,        prefix="/api/analyst",    tags=["Analyst Cycle"])
app.include_router(vision_router.router,         prefix="/api/analyst",    tags=["Chart Vision"])
# Phase 5 — Real-Time Data
app.include_router(orderbook_router.router,      prefix="/api/market",     tags=["Order Book & Options"])
app.include_router(market_stream_router.router,  prefix="/api/market",     tags=["Market Stream"])
app.include_router(backtest_router.router,       prefix="/api/backtest",   tags=["Backtest"])
app.include_router(accuracy_router.router,      prefix="/api/analyst",    tags=["Accuracy"])
app.include_router(uip_router.router,           prefix="/api/uip",        tags=["User Intelligence Profile"])


@app.get("/")
async def root():
    """Root endpoint - health check"""
    return {
        "service": "MarketCoach Backend API",
        "version": "0.1.0",
        "status": "operational",
        "docs": "/api/docs",
    }


@app.get("/health")
async def health_check():
    """Health check endpoint for monitoring"""
    return {
        "status": "healthy",
        "environment": settings.ENVIRONMENT,
        "firebase_configured": bool(settings.FIREBASE_PROJECT_ID),
    }


@app.exception_handler(Exception)
async def global_exception_handler(request: Request, exc: Exception):
    """Global exception handler"""
    logger.error(f"Unhandled exception: {exc}", exc_info=True)
    return JSONResponse(
        status_code=500,
        content={
            "error": "Internal server error",
            "detail": str(exc) if settings.DEBUG else "An unexpected error occurred",
        },
    )


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(
        "app.main:app",
        host="0.0.0.0",
        port=8000,
        reload=settings.DEBUG,
        log_level="info",
    )
