import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/market_detail.dart';
import '../../providers/usage_analytics_provider.dart';
import '../../services/backend_service.dart';
import '../../services/usage_analytics_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/macro_card.dart';
import '../../widgets/subscription_gate.dart';
import '../../widgets/ui/app_card.dart';
import '../../widgets/ui/section_header.dart';

class MacroDashboardScreen extends ConsumerStatefulWidget {
  const MacroDashboardScreen({super.key});

  @override
  ConsumerState<MacroDashboardScreen> createState() =>
      _MacroDashboardScreenState();
}

class _MacroCache {
  final Map<String, dynamic>? fearGreed;
  final Map<String, dynamic>? macroRegime;
  final List<Map<String, dynamic>> yieldHistory;
  final List<Map<String, dynamic>> econCalendar;
  final DateTime savedAt;

  const _MacroCache({
    required this.fearGreed,
    required this.macroRegime,
    required this.yieldHistory,
    required this.econCalendar,
    required this.savedAt,
  });

  bool get isFresh => DateTime.now().difference(savedAt) < const Duration(minutes: 10);

  bool get hasData =>
      fearGreed != null ||
      macroRegime != null ||
      yieldHistory.isNotEmpty ||
      econCalendar.isNotEmpty;
}

class _MacroOverviewCache {
  final MacroOverview overview;
  final DateTime savedAt;

  const _MacroOverviewCache({
    required this.overview,
    required this.savedAt,
  });

  bool get isFresh => DateTime.now().difference(savedAt) < const Duration(hours: 12);
}

class _MacroDashboardScreenState extends ConsumerState<MacroDashboardScreen> {
  final _backend = BackendService();

  static _MacroCache? _memoryCache;
  static _MacroOverviewCache? _overviewMemoryCache;

  Map<String, dynamic>? _fearGreed;
  Map<String, dynamic>? _macroRegime;
  List<Map<String, dynamic>> _yieldHistory = [];
  List<Map<String, dynamic>> _econCalendar = [];
  MacroOverview? _macroOverview;

  bool _loading = true;
  bool _showingCache = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final cached = _memoryCache;
    setState(() {
      if (cached != null) {
        _applyCache(cached);
        _showingCache = true;
        _loading = !cached.isFresh;
      } else {
        _loading = true;
        _showingCache = false;
      }
      _error = null;
    });

    _loadMacroOverview();

    if (cached?.isFresh == true) return;

    ref
        .read(usageAnalyticsProvider)
        ?.logFeatureUsed(UsageFeature.macroDashboard);

    try {
      final results = await Future.wait([
        _backend.getFearGreed(),
        _backend.getMacroRegime('SPY'),
        _backend.getMacroSeries('yield_curve', limit: 24),
        _backend.getEconomicCalendar(daysAhead: 21),
      ]);
      if (!mounted) return;

      final cache = _MacroCache(
        fearGreed: results[0] as Map<String, dynamic>?,
        macroRegime: results[1] as Map<String, dynamic>?,
        yieldHistory: (results[2] as List<Map<String, dynamic>>?) ?? [],
        econCalendar: (results[3] as List<Map<String, dynamic>>?) ?? [],
        savedAt: DateTime.now(),
      );
      if (cache.hasData) {
        _memoryCache = cache;
      }

      setState(() {
        _applyCache(cache);
        _loading = false;
        _showingCache = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _memoryCache == null ? 'Failed to load macro data.' : null;
      });
    }
  }

  void _applyCache(_MacroCache cache) {
    _fearGreed = cache.fearGreed;
    _macroRegime = cache.macroRegime;
    _yieldHistory = cache.yieldHistory;
    _econCalendar = cache.econCalendar;
  }

  Future<void> _loadMacroOverview({bool force = false}) async {
    final cached = _overviewMemoryCache;
    if (cached != null) {
      if (mounted) {
        setState(() => _macroOverview = cached.overview);
      }
      if (!force && cached.isFresh) return;
    }

    final overview = await _backend.getMacroOverview();
    if (!mounted || overview == null) return;

    _overviewMemoryCache = _MacroOverviewCache(
      overview: overview,
      savedAt: DateTime.now(),
    );
    setState(() => _macroOverview = overview);
  }

  Color _fearGreedColor(double score) {
    if (score < 20) return AppColors.downInk;
    if (score < 40) return AppColors.down;
    if (score < 60) return AppColors.warn;
    if (score < 80) return AppColors.up;
    return AppColors.upInk;
  }

  Color _regimeColor(String? regime) {
    if (regime == null) return AppColors.text3;
    final r = regime.toUpperCase();
    if (r.contains('RISK_ON')) return AppColors.upInk;
    if (r.contains('RISK_OFF')) return AppColors.downInk;
    if (r.contains('STAGFLATION')) return AppColors.warn;
    return AppColors.text2;
  }

  IconData _regimeIcon(String? regime) {
    if (regime == null) return Icons.help_outline_rounded;
    final r = regime.toUpperCase();
    if (r.contains('RISK_ON')) return Icons.trending_up_rounded;
    if (r.contains('RISK_OFF')) return Icons.trending_down_rounded;
    if (r.contains('STAGFLATION')) return Icons.warning_amber_rounded;
    return Icons.trending_flat_rounded;
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: AppCard(
        depth: 2,
        gradient: AppGradients.accentHero,
        borderColor: AppColors.accentDeep,
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppColors.accentSoft,
                borderRadius: BorderRadius.circular(AppRadius.r1),
                border: Border.all(color: AppColors.accentDeep),
              ),
              child: const Icon(
                Icons.public_rounded,
                color: AppColors.accentInk,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('MACRO DASHBOARD', style: AppText.caps()),
                  const SizedBox(height: 5),
                  Text('Market regime and event risk', style: AppText.h3),
                ],
              ),
            ),
            _StatusPill(
              label: _loading
                  ? (_showingCache ? 'Refreshing' : 'Loading')
                  : (_showingCache ? 'Cached' : 'Live'),
              active: _loading,
            ),
          ],
        ),
      ),
    );
  }

  Widget _fearGreedCard() {
    if (_fearGreed == null) {
      return _stateCard(
        icon: Icons.psychology_rounded,
        title: 'Fear & Greed Index',
        message: _loading ? 'Loading sentiment score...' : 'Fear & Greed unavailable',
      );
    }

    final score = (_fearGreed!['score'] as num?)?.toDouble() ?? 50.0;
    final label = _fearGreed!['label'] as String? ?? 'Neutral';
    final components = _fearGreed!['components'] as Map<String, dynamic>? ?? {};
    final color = _fearGreedColor(score);

    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardTitle(
            icon: Icons.psychology_rounded,
            title: 'Fear & Greed Index',
            trailing: _Tag(label: label, color: color),
          ),
          const SizedBox(height: 18),
          Center(
            child: SizedBox(
              width: 250,
              height: 150,
              child: CustomPaint(
                painter: _ArcGaugePainter(score: score),
                child: Align(
                  alignment: const Alignment(0, 0.40),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        score.toStringAsFixed(0),
                        style: AppText.price(34, color: color),
                      ),
                      Text('/ 100', style: AppText.caption),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _InfoLine(
            text:
                'Combines volatility, market momentum, and SPY position into a 0-100 sentiment score.',
          ),
          if (components.isNotEmpty) ...[
            const SizedBox(height: 14),
            for (final entry in components.entries) _componentRow(entry),
          ],
        ],
      ),
    );
  }

  Widget _componentRow(MapEntry<String, dynamic> entry) {
    final comp = entry.value as Map<String, dynamic>;
    final score = (comp['score'] as num?)?.toDouble() ?? 50.0;
    final color = _fearGreedColor(score);
    final label = entry.key.replaceAll('_', ' ').toUpperCase();

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(
            width: 116,
            child: Text(label, style: AppText.caps(color: AppColors.text4)),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: score / 100,
                minHeight: 5,
                backgroundColor: AppColors.surface3,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(score.toStringAsFixed(0), style: AppText.mono(11, color: color)),
        ],
      ),
    );
  }

  Widget _macroRegimeCard() {
    if (_macroRegime == null) {
      return _stateCard(
        icon: Icons.language_rounded,
        title: 'Macro Regime',
        message: _loading ? 'Classifying macro regime...' : 'Macro regime unavailable',
      );
    }

    final regime =
        _macroRegime!['regime'] as String? ??
        _macroRegime!['macro_regime'] as String? ??
        'UNKNOWN';
    final color = _regimeColor(regime);
    final driftAdj = (_macroRegime!['drift_adj'] as num?)?.toDouble();
    final volAdj = (_macroRegime!['vol_adj'] as num?)?.toDouble();
    final rationale =
        _macroRegime!['rationale'] as String? ??
        _macroRegime!['summary'] as String?;

    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardTitle(
            icon: Icons.language_rounded,
            title: 'Macro Regime',
            trailing: _Tag(
              label: regime.replaceAll('_', ' '),
              color: color,
              icon: _regimeIcon(regime),
            ),
          ),
          if (driftAdj != null || volAdj != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                if (driftAdj != null)
                  Expanded(child: _StatBox(label: 'Drift Adj.', value: '${driftAdj.toStringAsFixed(2)}x')),
                if (volAdj != null) ...[
                  const SizedBox(width: 10),
                  Expanded(child: _StatBox(label: 'Vol Adj.', value: '${volAdj.toStringAsFixed(2)}x')),
                ],
              ],
            ),
          ],
          if (rationale != null && rationale.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(rationale, style: AppText.body),
          ],
          const SizedBox(height: 10),
          const _InfoLine(
            text:
                'Regime context helps explain whether broad markets support or fight individual trade setups.',
          ),
        ],
      ),
    );
  }

  Widget _yieldCurveCard() {
    if (_yieldHistory.isEmpty) {
      return _stateCard(
        icon: Icons.show_chart_rounded,
        title: 'Yield Curve',
        message: _loading ? 'Loading yield curve...' : 'Yield curve unavailable',
      );
    }

    final recent = _yieldHistory.length > 12
        ? _yieldHistory.sublist(_yieldHistory.length - 12)
        : _yieldHistory;
    final values = recent
        .map((p) => (p['value'] as num?)?.toDouble())
        .whereType<double>()
        .toList();
    if (values.isEmpty) return const SizedBox.shrink();

    final latest = values.last;
    final isInverted = latest < 0;
    final color = isInverted ? AppColors.downInk : AppColors.upInk;
    final maxAbs = values.map((v) => v.abs()).reduce(math.max);

    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardTitle(
            icon: Icons.show_chart_rounded,
            title: 'Yield Curve (10Y-2Y)',
            trailing: _Tag(label: isInverted ? 'INVERTED' : 'NORMAL', color: color),
          ),
          const SizedBox(height: 10),
          Text(
            '${latest >= 0 ? "+" : ""}${latest.toStringAsFixed(2)}%',
            style: AppText.price(26, color: color),
          ),
          const SizedBox(height: 2),
          Text('10-year minus 2-year Treasury yield', style: AppText.caption),
          const SizedBox(height: 16),
          SizedBox(
            height: 64,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: values.map((value) {
                final norm = maxAbs > 0 ? value.abs() / maxAbs : 0.0;
                final height = (norm * 52).clamp(4.0, 52.0);
                final barColor = value < 0 ? AppColors.downInk : AppColors.upInk;
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (value >= 0) SizedBox(height: 52 - height),
                        Container(
                          height: height,
                          decoration: BoxDecoration(
                            color: barColor.withValues(alpha: 0.82),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        if (value < 0) SizedBox(height: 52 - height),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          const _InfoLine(
            text:
                'A negative 10Y-2Y spread is an inverted curve and often signals tighter growth conditions.',
          ),
        ],
      ),
    );
  }

  Widget _econCalendarCard() {
    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardTitle(
            icon: Icons.event_rounded,
            title: 'Fed & Economic Calendar',
          ),
          const SizedBox(height: 14),
          if (_econCalendar.isEmpty)
            Text('No upcoming high-impact events.', style: AppText.body)
          else
            for (final event in _econCalendar.take(8)) _econEventTile(event),
        ],
      ),
    );
  }

  Widget _econEventTile(Map<String, dynamic> event) {
    final date = event['date'] as String? ?? '';
    final name = event['event'] as String? ?? '';
    final impact = event['impact'] as String? ?? 'low';
    final forecast = event['forecast'] as String?;
    final previous = event['previous'] as String?;
    final actual = event['actual'] as String?;

    final impactColor = switch (impact) {
      'high' => AppColors.downInk,
      'medium' => AppColors.warn,
      _ => AppColors.text3,
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 44,
            child: Text(_shortDate(date), style: AppText.mono(10, color: AppColors.text3)),
          ),
          Container(
            width: 7,
            height: 7,
            margin: const EdgeInsets.only(top: 5, right: 9),
            decoration: BoxDecoration(color: impactColor, shape: BoxShape.circle),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: AppText.label(12, color: AppColors.text, weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  actual != null
                      ? 'Actual: $actual  Prev: ${previous ?? "--"}'
                      : forecast != null
                          ? 'Forecast: $forecast  Prev: ${previous ?? "--"}'
                          : impact.toUpperCase(),
                  style: AppText.micro,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stateCard({
    required IconData icon,
    required String title,
    required String message,
  }) {
    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Icon(icon, color: AppColors.accentInk, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.h4),
                const SizedBox(height: 3),
                Text(message, style: AppText.caption),
              ],
            ),
          ),
          if (_loading)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.accent,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SubscriptionGateScreen(
      feature: 'Macro Dashboard',
      description:
          'Fear & Greed index, global macro regime, yield curve, and economic calendar.',
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          backgroundColor: AppColors.bg,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppColors.text, size: 18),
            onPressed: () => Navigator.pop(context),
          ),
          titleSpacing: 0,
          title: Text('Macro Dashboard', style: AppText.h4),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded, color: AppColors.text2),
              onPressed: () {
                _loadMacroOverview(force: true);
                _loadAll();
              },
            ),
          ],
        ),
        body: _error != null
            ? Center(child: Text(_error!, style: AppText.body.copyWith(color: AppColors.downInk)))
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 120),
                children: [
                  _header(),
                  // ── FRED Macro Indicators (moved from chart Macro tab) ──
                  if (_macroOverview != null) ...[
                    const SectionHeader(
                      title: 'FRED Macro Indicators',
                      padding: EdgeInsets.fromLTRB(0, 18, 0, 8),
                    ),
                    MacroCard(macro: _macroOverview),
                  ],
                  const SectionHeader(
                    title: 'Market Sentiment',
                    padding: EdgeInsets.fromLTRB(0, 18, 0, 8),
                  ),
                  _fearGreedCard(),
                  const SectionHeader(
                    title: 'Global Macro Regime',
                    padding: EdgeInsets.fromLTRB(0, 18, 0, 8),
                  ),
                  _macroRegimeCard(),
                  const SectionHeader(
                    title: 'Yield Curve',
                    padding: EdgeInsets.fromLTRB(0, 18, 0, 8),
                  ),
                  _yieldCurveCard(),
                  const SectionHeader(
                    title: 'Upcoming Events',
                    padding: EdgeInsets.fromLTRB(0, 18, 0, 8),
                  ),
                  _econCalendarCard(),
                ],
              ),
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? trailing;

  const _CardTitle({
    required this.icon,
    required this.title,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: AppColors.accentInk, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: AppText.h4)),
        ?trailing,
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const _Tag({required this.label, required this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.r1),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: color, size: 13),
            const SizedBox(width: 5),
          ],
          Text(label, style: AppText.mono(10, color: color, weight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _StatBox extends StatelessWidget {
  final String label;
  final String value;

  const _StatBox({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(AppRadius.r1),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.caps(color: AppColors.text4)),
          const SizedBox(height: 6),
          Text(value, style: AppText.mono(15, color: AppColors.text, weight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final String text;

  const _InfoLine({required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline_rounded, color: AppColors.text3, size: 14),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: AppText.caption)),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final bool active;

  const _StatusPill({required this.label, required this.active});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: active ? AppColors.warn.withValues(alpha: 0.14) : AppColors.upSoft,
        borderRadius: BorderRadius.circular(AppRadius.r1),
        border: Border.all(
          color: active
              ? AppColors.warn.withValues(alpha: 0.35)
              : AppColors.up.withValues(alpha: 0.35),
        ),
      ),
      child: Text(
        label,
        style: AppText.mono(
          10,
          color: active ? AppColors.warn : AppColors.upInk,
          weight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ArcGaugePainter extends CustomPainter {
  final double score;

  const _ArcGaugePainter({required this.score});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height * 0.88;
    final r = size.width / 2 - 18;
    final rect = Rect.fromCircle(center: Offset(cx, cy), radius: r);

    final trackPaint = Paint()
      ..color = AppColors.surface3
      ..strokeWidth = 14
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, math.pi, math.pi, false, trackPaint);

    const segments = [
      AppColors.downInk,
      AppColors.down,
      AppColors.warn,
      AppColors.up,
      AppColors.upInk,
    ];
    final segmentPaint = Paint()
      ..strokeWidth = 14
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt;
    const gap = 0.018;
    final segmentSweep = math.pi / segments.length;
    for (var i = 0; i < segments.length; i++) {
      segmentPaint.color = segments[i];
      canvas.drawArc(
        rect,
        math.pi + (i * segmentSweep) + gap,
        segmentSweep - (gap * 2),
        false,
        segmentPaint,
      );
    }

    final pct = (score / 100).clamp(0.0, 1.0);
    final needleAngle = math.pi + (math.pi * pct);
    final needleEnd = Offset(
      cx + (r - 2) * math.cos(needleAngle),
      cy + (r - 2) * math.sin(needleAngle),
    );
    final needlePaint = Paint()
      ..color = AppColors.text
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cx, cy), needleEnd, needlePaint);
    canvas.drawCircle(Offset(cx, cy), 5, Paint()..color = AppColors.text);
  }

  @override
  bool shouldRepaint(_ArcGaugePainter oldDelegate) => oldDelegate.score != score;
}

String _shortDate(String iso) {
  try {
    final d = DateTime.parse(iso);
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[d.month - 1]} ${d.day}';
  } catch (_) {
    return iso;
  }
}
