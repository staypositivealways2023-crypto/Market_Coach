"""
/api/analyst/accuracy — Analyst signal accuracy reporting.

GET  /api/analyst/accuracy                  — global report (admin only)
GET  /api/analyst/accuracy/me               — current user's report
GET  /api/analyst/accuracy/symbol/{symbol}  — per-symbol report (any auth'd user)
POST /api/analyst/accuracy/trigger-check    — manually run outcome checker (admin only)
"""

from __future__ import annotations

import logging
from typing import Annotated, List, Optional

import firebase_admin
import firebase_admin.auth
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app.config import settings
from app.models.accuracy import AccuracyReport
from app.services.accuracy_service import accuracy_service
from app.services.outcome_checker_service import outcome_checker
from app.services.voice_auth_service import get_verified_uid

router = APIRouter()
logger = logging.getLogger(__name__)

_bearer = HTTPBearer(auto_error=False)


# ── Topic / lesson models ─────────────────────────────────────────────────────

class TopicProgressEntry(BaseModel):
    topic: str
    count: int
    level: str          # new | familiar | proficient | advanced
    last_seen_at: Optional[str] = None


class LessonSuggestion(BaseModel):
    topic: str
    lesson_id: str
    triggered_at: Optional[str] = None


# ── Auth helpers ──────────────────────────────────────────────────────────────

async def _get_uid_and_email(
    credentials: HTTPAuthorizationCredentials = Depends(_bearer),
) -> tuple[str, str]:
    """Verify Firebase token → (uid, email). Raises 401 on failure."""
    if not credentials:
        raise HTTPException(status_code=401, detail="Authorization header required")

    token = credentials.credentials

    # Dev bypass
    if settings.DEV_BYPASS_AUTH:
        return ("dev_user", settings.ADMIN_EMAIL)

    try:
        decoded = firebase_admin.auth.verify_id_token(token)
        uid = decoded.get("uid", "")
        email = decoded.get("email", "")
        return uid, email
    except Exception as exc:
        logger.warning("[accuracy] Token verification failed: %s", exc)
        raise HTTPException(status_code=401, detail="Invalid or expired token")


async def _require_admin(
    auth: tuple[str, str] = Depends(_get_uid_and_email),
) -> str:
    """Return uid only if the token belongs to the admin account."""
    uid, email = auth
    if email != settings.ADMIN_EMAIL:
        raise HTTPException(status_code=403, detail="Admin access required")
    return uid


# ── Endpoints ─────────────────────────────────────────────────────────────────

@router.get("/accuracy", response_model=AccuracyReport, tags=["Accuracy"])
async def global_accuracy(
    horizon: str = Query("5d", description="1d | 5d | 10d | 30d"),
    days_back: int = Query(30, ge=1, le=365),
    intent: Optional[str] = Query(None, description="technical | fundamental | sentiment"),
    symbol: Optional[str] = Query(None),
    _uid: str = Depends(_require_admin),
):
    """Global accuracy report across all users. Admin only."""
    return await accuracy_service.get_accuracy_report(
        user_id=None,
        symbol=symbol,
        intent=intent,
        horizon=horizon,
        days_back=days_back,
    )


@router.get("/accuracy/me", response_model=AccuracyReport, tags=["Accuracy"])
async def my_accuracy(
    horizon: str = Query("5d", description="1d | 5d | 10d | 30d"),
    days_back: int = Query(30, ge=1, le=365),
    symbol: Optional[str] = Query(None),
    auth: tuple[str, str] = Depends(_get_uid_and_email),
):
    """Accuracy report for the authenticated user only."""
    uid, _ = auth
    return await accuracy_service.get_accuracy_report(
        user_id=uid,
        symbol=symbol,
        horizon=horizon,
        days_back=days_back,
    )


@router.get("/accuracy/symbol/{symbol}", response_model=AccuracyReport, tags=["Accuracy"])
async def symbol_accuracy(
    symbol: str,
    horizon: str = Query("5d", description="1d | 5d | 10d | 30d"),
    days_back: int = Query(90, ge=1, le=365),
    auth: tuple[str, str] = Depends(_get_uid_and_email),
):
    """Accuracy report filtered to one symbol. Available to any authenticated user."""
    return await accuracy_service.get_accuracy_report(
        user_id=None,
        symbol=symbol.upper(),
        horizon=horizon,
        days_back=days_back,
    )


@router.post("/accuracy/trigger-check", tags=["Accuracy"])
async def trigger_outcome_check(
    _uid: str = Depends(_require_admin),
):
    """Manually trigger outcome checking across all horizons. Admin only."""
    summaries = await outcome_checker.run_all_horizons()
    return {
        "status": "completed",
        "results": {
            horizon: {
                "checked": s.checked,
                "skipped": s.skipped,
                "errors": s.errors,
            }
            for horizon, s in summaries.items()
        },
    }


# ── Topic progress endpoints ──────────────────────────────────────────────────

def _get_db():
    try:
        import firebase_admin
        import firebase_admin.firestore
        if not firebase_admin._apps:
            from app.services.voice_auth_service import _try_init_firebase_admin
            _try_init_firebase_admin()
        return firebase_admin.firestore.client()
    except Exception as exc:
        logger.warning("[topics] Firestore unavailable: %s", exc)
        return None


@router.get("/topics/me", response_model=List[TopicProgressEntry], tags=["Topics"])
async def my_topic_progress(
    auth: tuple[str, str] = Depends(_get_uid_and_email),
):
    """Return the authenticated user's topic progress (all tracked concepts)."""
    uid, _ = auth
    db = _get_db()
    if db is None:
        return []
    try:
        docs = (
            db.collection("users")
            .document(uid)
            .collection("topic_progress")
            .stream()
        )
        result = []
        for doc in docs:
            data = doc.to_dict()
            last = data.get("last_seen_at")
            result.append(TopicProgressEntry(
                topic=data.get("topic", doc.id),
                count=data.get("count", 0),
                level=data.get("level", "new"),
                last_seen_at=last.isoformat() if hasattr(last, "isoformat") else str(last) if last else None,
            ))
        result.sort(key=lambda x: x.count, reverse=True)
        return result
    except Exception as exc:
        logger.error("[topics] my_topic_progress failed uid=%s: %s", uid, exc)
        return []


@router.get("/topics/suggestions/me", response_model=List[LessonSuggestion], tags=["Topics"])
async def my_lesson_suggestions(
    auth: tuple[str, str] = Depends(_get_uid_and_email),
):
    """Return pending lesson suggestions based on the user's topic progression."""
    uid, _ = auth
    db = _get_db()
    if db is None:
        return []
    try:
        docs = (
            db.collection("users")
            .document(uid)
            .collection("lesson_suggestions")
            .stream()
        )
        result = []
        for doc in docs:
            data = doc.to_dict()
            triggered = data.get("triggered_at")
            result.append(LessonSuggestion(
                topic=data.get("topic", doc.id),
                lesson_id=data.get("lesson_id", ""),
                triggered_at=triggered.isoformat() if hasattr(triggered, "isoformat") else str(triggered) if triggered else None,
            ))
        return result
    except Exception as exc:
        logger.error("[topics] my_lesson_suggestions failed uid=%s: %s", uid, exc)
        return []
