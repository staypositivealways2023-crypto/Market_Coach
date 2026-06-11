"""Accuracy models — aggregated analyst signal accuracy report."""

from __future__ import annotations

from datetime import datetime
from typing import Optional

from pydantic import BaseModel


class SymbolAccuracy(BaseModel):
    symbol: str
    signal_count: int
    directional_accuracy: float     # 0.0–1.0
    avg_return_pct: float           # average actual return across signals


class ScenarioCalibration(BaseModel):
    """How well the predicted probability matches the observed hit rate."""
    avg_predicted_pct: float        # mean of stated probabilities (e.g. 35.0)
    actual_hit_rate: float          # fraction of signals where target was hit (e.g. 0.33)
    calibration_error: float        # abs(avg_predicted_pct/100 - actual_hit_rate)


class AccuracyReport(BaseModel):
    """Aggregated accuracy metrics for a set of analyst signals."""

    horizon: str                    # "1d" | "5d" | "10d" | "30d"
    days_back: int

    # Sample sizes
    total_signals: int
    signals_with_outcome: int       # has an outcome record for this horizon

    # Core metrics (None when signals_with_outcome == 0)
    directional_accuracy: Optional[float] = None    # % directional hits
    bull_target_hit_rate: Optional[float] = None
    base_target_hit_rate: Optional[float] = None
    bear_target_hit_rate: Optional[float] = None
    avg_actual_return_pct: Optional[float] = None   # mean return if signal followed
    avg_verification_score: float = 0.0

    # Scenario calibration
    bull_calibration: Optional[ScenarioCalibration] = None
    base_calibration: Optional[ScenarioCalibration] = None
    bear_calibration: Optional[ScenarioCalibration] = None

    # Breakdowns
    by_intent: dict[str, "AccuracyReport"] = {}     # keyed by intent string
    by_symbol: list[SymbolAccuracy] = []             # top 10 by signal count

    # Trend — last 7 days directional accuracy (may differ from overall)
    rolling_7d_directional: Optional[float] = None

    computed_at: datetime


# Allow self-reference in by_intent
AccuracyReport.model_rebuild()
