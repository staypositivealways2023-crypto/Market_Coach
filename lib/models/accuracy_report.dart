/// AccuracyReport — mirrors the backend AccuracyReport model.
library;

class SymbolAccuracy {
  final String symbol;
  final int signalCount;
  final double directionalAccuracy;
  final double avgReturnPct;

  const SymbolAccuracy({
    required this.symbol,
    required this.signalCount,
    required this.directionalAccuracy,
    required this.avgReturnPct,
  });

  factory SymbolAccuracy.fromJson(Map<String, dynamic> j) => SymbolAccuracy(
        symbol: j['symbol'] as String? ?? '',
        signalCount: j['signal_count'] as int? ?? 0,
        directionalAccuracy: (j['directional_accuracy'] as num?)?.toDouble() ?? 0.0,
        avgReturnPct: (j['avg_return_pct'] as num?)?.toDouble() ?? 0.0,
      );
}

class ScenarioCalibration {
  final double avgPredictedPct;
  final double actualHitRate;
  final double calibrationError;

  const ScenarioCalibration({
    required this.avgPredictedPct,
    required this.actualHitRate,
    required this.calibrationError,
  });

  factory ScenarioCalibration.fromJson(Map<String, dynamic> j) => ScenarioCalibration(
        avgPredictedPct: (j['avg_predicted_pct'] as num?)?.toDouble() ?? 0.0,
        actualHitRate: (j['actual_hit_rate'] as num?)?.toDouble() ?? 0.0,
        calibrationError: (j['calibration_error'] as num?)?.toDouble() ?? 0.0,
      );
}

class AccuracyReport {
  final String horizon;
  final int daysBack;
  final int totalSignals;
  final int signalsWithOutcome;

  final double? directionalAccuracy;
  final double? bullTargetHitRate;
  final double? baseTargetHitRate;
  final double? bearTargetHitRate;
  final double? avgActualReturnPct;
  final double avgVerificationScore;

  final ScenarioCalibration? bullCalibration;
  final ScenarioCalibration? baseCalibration;
  final ScenarioCalibration? bearCalibration;

  final double? rolling7dDirectional;

  final List<SymbolAccuracy> bySymbol;

  const AccuracyReport({
    required this.horizon,
    required this.daysBack,
    required this.totalSignals,
    required this.signalsWithOutcome,
    this.directionalAccuracy,
    this.bullTargetHitRate,
    this.baseTargetHitRate,
    this.bearTargetHitRate,
    this.avgActualReturnPct,
    required this.avgVerificationScore,
    this.bullCalibration,
    this.baseCalibration,
    this.bearCalibration,
    this.rolling7dDirectional,
    required this.bySymbol,
  });

  factory AccuracyReport.fromJson(Map<String, dynamic> j) => AccuracyReport(
        horizon: j['horizon'] as String? ?? '5d',
        daysBack: j['days_back'] as int? ?? 30,
        totalSignals: j['total_signals'] as int? ?? 0,
        signalsWithOutcome: j['signals_with_outcome'] as int? ?? 0,
        directionalAccuracy: (j['directional_accuracy'] as num?)?.toDouble(),
        bullTargetHitRate: (j['bull_target_hit_rate'] as num?)?.toDouble(),
        baseTargetHitRate: (j['base_target_hit_rate'] as num?)?.toDouble(),
        bearTargetHitRate: (j['bear_target_hit_rate'] as num?)?.toDouble(),
        avgActualReturnPct: (j['avg_actual_return_pct'] as num?)?.toDouble(),
        avgVerificationScore: (j['avg_verification_score'] as num?)?.toDouble() ?? 0.0,
        bullCalibration: j['bull_calibration'] != null
            ? ScenarioCalibration.fromJson(j['bull_calibration'] as Map<String, dynamic>)
            : null,
        baseCalibration: j['base_calibration'] != null
            ? ScenarioCalibration.fromJson(j['base_calibration'] as Map<String, dynamic>)
            : null,
        bearCalibration: j['bear_calibration'] != null
            ? ScenarioCalibration.fromJson(j['bear_calibration'] as Map<String, dynamic>)
            : null,
        rolling7dDirectional: (j['rolling_7d_directional'] as num?)?.toDouble(),
        bySymbol: (j['by_symbol'] as List<dynamic>? ?? [])
            .map((e) => SymbolAccuracy.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  /// True when there are enough outcomes to show meaningful stats.
  bool get hasData => signalsWithOutcome >= 5;
}
