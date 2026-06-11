/// AccuracyDashboard — collapsible widget showing analyst signal accuracy.
///
/// Displays:
///   - Directional accuracy % (colour-coded)
///   - Bull / Base / Bear target hit rates (progress bars)
///   - Rolling 7-day trend
///   - Horizon selector (1d / 5d / 10d / 30d)
///
/// Placed below scenario cards on the Analysis screen.
library;

import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/accuracy_report.dart';
import '../utils/backend_http.dart';

class AccuracyDashboard extends StatefulWidget {
  const AccuracyDashboard({super.key, this.symbol});

  /// When provided, fetches accuracy filtered to this symbol.
  /// When null, fetches the user's overall accuracy.
  final String? symbol;

  @override
  State<AccuracyDashboard> createState() => _AccuracyDashboardState();
}

class _AccuracyDashboardState extends State<AccuracyDashboard> {
  String _horizon = '5d';
  bool _expanded = false;
  AccuracyReport? _report;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(AccuracyDashboard old) {
    super.didUpdateWidget(old);
    if (old.symbol != widget.symbol || old.key != widget.key) _fetch();
  }

  Future<void> _fetch() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final headers = await _authHeaders();
      final sym = widget.symbol;
      final path = sym != null
          ? '/api/analyst/accuracy/symbol/$sym?horizon=$_horizon&days_back=90'
          : '/api/analyst/accuracy/me?horizon=$_horizon&days_back=90';

      final resp = await BackendHttp.get(path, headers: headers);
      if (!mounted) return;

      if (resp == null || resp.statusCode != 200) {
        setState(() {
          _error = 'Could not load accuracy data';
          _loading = false;
        });
        return;
      }

      final json = jsonDecode(resp.body) as Map<String, dynamic>;
      setState(() {
        _report = AccuracyReport.fromJson(json);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<Map<String, String>> _authHeaders() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return {'Content-Type': 'application/json'};
    try {
      final token = await user.getIdToken();
      return {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'};
    } catch (_) {
      return {'Content-Type': 'application/json'};
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF111925),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E2D3D)),
      ),
      child: Column(
        children: [
          _Header(
            expanded: _expanded,
            report: _report,
            onToggle: () => setState(() => _expanded = !_expanded),
          ),
          if (_expanded) ...[
            const Divider(color: Color(0xFF1E2D3D), height: 1),
            _HorizonSelector(
              selected: _horizon,
              onSelect: (h) {
                setState(() => _horizon = h);
                _fetch();
              },
            ),
            if (_loading) const _LoadingBody(),
            if (!_loading && _error != null) const SizedBox.shrink(),
            if (!_loading && _error == null && _report != null) _Body(report: _report!),
          ],
        ],
      ),
    );
  }
}

// ── Header ────────────────────────────────────────────────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.expanded, required this.report, required this.onToggle});
  final bool expanded;
  final AccuracyReport? report;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final acc = report?.directionalAccuracy;
    final pct = acc != null ? '${(acc * 100).toStringAsFixed(1)}%' : '—';
    final color = _dirColor(acc);

    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.analytics_outlined, color: Color(0xFF12A28C), size: 18),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Signal Accuracy',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
            if (report != null && report!.hasData) ...[
              Text(
                pct,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                'dir',
                style: TextStyle(color: color.withAlpha(178), fontSize: 11),
              ),
              const SizedBox(width: 8),
            ],
            Icon(
              expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
              color: Colors.white38,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Horizon selector ──────────────────────────────────────────────────────────

class _HorizonSelector extends StatelessWidget {
  const _HorizonSelector({required this.selected, required this.onSelect});
  final String selected;
  final ValueChanged<String> onSelect;

  static const _horizons = ['1d', '5d', '10d', '30d'];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: _horizons.map((h) {
          final active = h == selected;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onTap: () => onSelect(h),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: active ? const Color(0xFF12A28C) : const Color(0xFF1A2232),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: active ? const Color(0xFF12A28C) : const Color(0xFF2A3444),
                  ),
                ),
                child: Text(
                  h,
                  style: TextStyle(
                    color: active ? Colors.black : Colors.white60,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

// ── Body ──────────────────────────────────────────────────────────────────────

class _Body extends StatelessWidget {
  const _Body({required this.report});
  final AccuracyReport report;

  @override
  Widget build(BuildContext context) {
    if (!report.hasData) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          'Not enough signals yet — accuracy tracking starts after 5 analyses.',
          style: TextStyle(color: Colors.white38, fontSize: 12),
          textAlign: TextAlign.center,
        ),
      );
    }

    final dir = report.directionalAccuracy;
    final trend = report.rolling7dDirectional;
    final trendDiff = (dir != null && trend != null) ? (trend - dir) * 100 : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Hero stat ─────────────────────────────────────────────────────
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                dir != null ? '${(dir * 100).toStringAsFixed(1)}%' : '—',
                style: TextStyle(
                  color: _dirColor(dir),
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'directional accuracy',
                      style: TextStyle(color: Colors.white38, fontSize: 11),
                    ),
                    Text(
                      '${report.signalsWithOutcome} signal${report.signalsWithOutcome == 1 ? '' : 's'} tracked',
                      style: const TextStyle(color: Colors.white24, fontSize: 10),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (trendDiff != null)
                _TrendBadge(diff: trendDiff),
            ],
          ),
          const SizedBox(height: 16),

          // ── Target hit rates ──────────────────────────────────────────────
          _RateRow(label: 'Bull target', value: report.bullTargetHitRate, color: const Color(0xFF26A69A)),
          const SizedBox(height: 8),
          _RateRow(label: 'Base target', value: report.baseTargetHitRate, color: const Color(0xFF12A28C)),
          const SizedBox(height: 8),
          _RateRow(label: 'Bear target', value: report.bearTargetHitRate, color: const Color(0xFFEF5350)),

          if (report.avgActualReturnPct != null) ...[
            const SizedBox(height: 14),
            const Divider(color: Color(0xFF1E2D3D)),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Avg return if followed',
                    style: TextStyle(color: Colors.white38, fontSize: 12)),
                Text(
                  '${report.avgActualReturnPct! >= 0 ? '+' : ''}${report.avgActualReturnPct!.toStringAsFixed(2)}%',
                  style: TextStyle(
                    color: report.avgActualReturnPct! >= 0
                        ? const Color(0xFF26A69A)
                        : const Color(0xFFEF5350),
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 8),
          Text(
            'Horizon: ${report.horizon} | Last ${report.daysBack} days',
            style: const TextStyle(color: Colors.white24, fontSize: 10),
          ),
        ],
      ),
    );
  }
}

class _RateRow extends StatelessWidget {
  const _RateRow({required this.label, required this.value, required this.color});
  final String label;
  final double? value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final pct = value ?? 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
            Text(
              value != null ? '${(pct * 100).toStringAsFixed(1)}%' : '—',
              style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: value ?? 0,
            backgroundColor: const Color(0xFF1A2232),
            valueColor: AlwaysStoppedAnimation<Color>(color),
            minHeight: 5,
          ),
        ),
      ],
    );
  }
}

class _TrendBadge extends StatelessWidget {
  const _TrendBadge({required this.diff});
  final double diff; // positive = improving, negative = declining

  @override
  Widget build(BuildContext context) {
    final up = diff >= 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: up ? const Color(0xFF26A69A).withAlpha(38) : const Color(0xFFEF5350).withAlpha(38),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            up ? Icons.trending_up_rounded : Icons.trending_down_rounded,
            size: 14,
            color: up ? const Color(0xFF26A69A) : const Color(0xFFEF5350),
          ),
          const SizedBox(width: 3),
          Text(
            '${up ? '+' : ''}${diff.toStringAsFixed(1)}%',
            style: TextStyle(
              color: up ? const Color(0xFF26A69A) : const Color(0xFFEF5350),
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 2),
          const Text('7d', style: TextStyle(color: Colors.white38, fontSize: 9)),
        ],
      ),
    );
  }
}

class _LoadingBody extends StatelessWidget {
  const _LoadingBody();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Color(0xFF12A28C),
          ),
        ),
      ),
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

Color _dirColor(double? acc) {
  if (acc == null) return Colors.white38;
  if (acc >= 0.60) return const Color(0xFF26A69A);  // green
  if (acc >= 0.50) return const Color(0xFFFFA726);  // amber
  return const Color(0xFFEF5350);                   // red
}
