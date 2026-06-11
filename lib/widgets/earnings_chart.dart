import 'package:flutter/material.dart';
import 'package:syncfusion_flutter_charts/charts.dart';

import '../models/fundamentals.dart';
import '../theme/app_tokens.dart';
import 'ui/app_card.dart';

class EarningsChart extends StatelessWidget {
  final List<QuarterlyEps> quarters;

  const EarningsChart({super.key, required this.quarters});

  @override
  Widget build(BuildContext context) {
    final epsQuarters = quarters.where((q) => q.eps != null).toList()
      ..sort((a, b) => _sortDate(a).compareTo(_sortDate(b)));
    final visible = epsQuarters.length > 8
        ? epsQuarters.sublist(epsQuarters.length - 8)
        : epsQuarters;
    if (visible.isEmpty) return const SizedBox.shrink();

    final points = [
      for (var i = 0; i < visible.length; i++)
        _EpsPoint(
          index: i,
          label: _epsDateLabel(visible[i]),
          quarter: visible[i],
        ),
    ];

    return AppCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: AppColors.accentSoft,
                  borderRadius: BorderRadius.circular(AppRadius.r1),
                  border: Border.all(color: AppColors.accentDeep),
                ),
                child: const Icon(
                  Icons.bar_chart_rounded,
                  color: AppColors.accentInk,
                  size: 16,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('EARNINGS', style: AppText.caps()),
                    const SizedBox(height: 3),
                    Text('Quarterly EPS', style: AppText.h4),
                  ],
                ),
              ),
              Text('${visible.length} qtrs', style: AppText.caption),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const slotWidth = 92.0;
              final chartWidth = visible.length <= 4
                  ? constraints.maxWidth
                  : visible.length * slotWidth;

              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: SizedBox(
                  width: chartWidth + 24,
                  child: Column(
                    children: [
                      SizedBox(
                        height: 178,
                        child: SfCartesianChart(
                          backgroundColor: Colors.transparent,
                          plotAreaBorderWidth: 0,
                          margin: const EdgeInsets.fromLTRB(4, 14, 28, 0),
                          primaryXAxis: NumericAxis(
                            isVisible: false,
                            minimum: -0.5,
                            maximum: points.length - 0.5,
                            interval: 1,
                            majorGridLines: const MajorGridLines(width: 0),
                            axisLine: const AxisLine(width: 0),
                            majorTickLines: const MajorTickLines(size: 0),
                          ),
                          primaryYAxis: NumericAxis(
                            labelStyle: const TextStyle(
                              color: AppColors.text3,
                              fontSize: 9,
                            ),
                            axisLine: const AxisLine(width: 0),
                            majorTickLines: const MajorTickLines(size: 0),
                            plotOffsetStart: 18,
                            plotOffsetEnd: 10,
                            majorGridLines: const MajorGridLines(
                              width: 0.3,
                              color: AppColors.line2,
                            ),
                            labelFormat: '\${value}',
                            rangePadding: ChartRangePadding.additional,
                          ),
                          series: [
                            ColumnSeries<_EpsPoint, double>(
                              dataSource: points,
                              xValueMapper: (point, _) =>
                                  point.index.toDouble(),
                              yValueMapper: (point, _) => point.quarter.eps,
                              pointColorMapper: (point, _) =>
                                  (point.quarter.eps ?? 0) >= 0
                                      ? AppColors.upInk
                                      : AppColors.downInk,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4),
                              ),
                              width: 0.52,
                              dataLabelMapper: (point, _) =>
                                  point.quarter.eps == null
                                      ? ''
                                      : '\$${point.quarter.eps!.toStringAsFixed(2)}',
                              dataLabelSettings: const DataLabelSettings(
                                isVisible: true,
                                textStyle: TextStyle(
                                  color: AppColors.text,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                                margin: EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 2,
                                ),
                                offset: Offset(0, -4),
                                labelAlignment: ChartDataLabelAlignment.outer,
                                overflowMode: OverflowMode.shift,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        width: chartWidth,
                        child: Row(
                          children: [
                            for (final point in points)
                              SizedBox(
                                width: visible.length <= 4
                                    ? chartWidth / visible.length
                                    : slotWidth,
                                child: Column(
                                  children: [
                                    Text(
                                      point.label,
                                      style: AppText.mono(
                                        10,
                                        color: AppColors.text2,
                                        weight: FontWeight.w600,
                                      ).copyWith(height: 1.25),
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '\$${point.quarter.eps!.toStringAsFixed(2)} EPS',
                                      style: AppText.mono(
                                        9,
                                        color: (point.quarter.eps ?? 0) >= 0
                                            ? AppColors.upInk
                                            : AppColors.downInk,
                                        weight: FontWeight.w700,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  String _epsDateLabel(QuarterlyEps q) {
    final reportDate = _parseDate(q.reportDate);
    if (reportDate != null) return _monthDayYear(reportDate);

    final periodDate = _parseDate(q.period);
    if (periodDate != null) return _monthDayYear(periodDate);

    final periodLabel = _periodQuarterLabel(q.period);
    if (periodLabel != null) return periodLabel;

    final raw = q.reportDate.isNotEmpty ? q.reportDate : q.period;
    return raw.isEmpty ? 'Date n/a' : raw;
  }

  String? _periodQuarterLabel(String period) {
    final trimmed = period.trim();
    if (trimmed.isEmpty) return null;

    final yearFirst =
        RegExp(r'^(20\d{2})[-\s]?Q([1-4])$', caseSensitive: false)
            .firstMatch(trimmed);
    if (yearFirst != null) {
      return 'Q${yearFirst.group(2)} ${yearFirst.group(1)}';
    }

    final quarterFirst =
        RegExp(r'^Q([1-4])[-\s]?(20\d{2})$', caseSensitive: false)
            .firstMatch(trimmed);
    if (quarterFirst != null) {
      return 'Q${quarterFirst.group(1)} ${quarterFirst.group(2)}';
    }

    return trimmed.length > 12 ? trimmed.substring(0, 12) : trimmed;
  }

  DateTime? _parseDate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final iso = DateTime.tryParse(trimmed);
    if (iso != null) return iso;

    final slash = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{2,4})$').firstMatch(trimmed);
    if (slash != null) {
      final month = int.tryParse(slash.group(1)!);
      final day = int.tryParse(slash.group(2)!);
      var year = int.tryParse(slash.group(3)!);
      if (month != null && day != null && year != null) {
        if (year < 100) year += 2000;
        return DateTime(year, month, day);
      }
    }

    final textDate = RegExp(
      r'^([A-Za-z]{3,9})\s+(\d{1,2}),?\s+(\d{2,4})$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (textDate != null) {
      final month = _monthNumber(textDate.group(1)!);
      final day = int.tryParse(textDate.group(2)!);
      var year = int.tryParse(textDate.group(3)!);
      if (month != null && day != null && year != null) {
        if (year < 100) year += 2000;
        return DateTime(year, month, day);
      }
    }

    return null;
  }

  int? _monthNumber(String raw) {
    const months = {
      'jan': 1,
      'january': 1,
      'feb': 2,
      'february': 2,
      'mar': 3,
      'march': 3,
      'apr': 4,
      'april': 4,
      'may': 5,
      'jun': 6,
      'june': 6,
      'jul': 7,
      'july': 7,
      'aug': 8,
      'august': 8,
      'sep': 9,
      'sept': 9,
      'september': 9,
      'oct': 10,
      'october': 10,
      'nov': 11,
      'november': 11,
      'dec': 12,
      'december': 12,
    };
    return months[raw.toLowerCase()];
  }

  String _monthDayYear(DateTime date) {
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
    return '${months[date.month - 1]} ${date.day}, ${date.year % 100}';
  }

  DateTime _sortDate(QuarterlyEps q) {
    final raw = q.reportDate.isNotEmpty ? q.reportDate : q.period;
    return _parseDate(raw) ??
        _periodSortDate(q.period) ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }

  DateTime? _periodSortDate(String period) {
    final trimmed = period.trim();
    if (trimmed.isEmpty) return null;

    final yearFirst =
        RegExp(r'^(20\d{2})[-\s]?Q([1-4])$', caseSensitive: false)
            .firstMatch(trimmed);
    if (yearFirst != null) {
      final year = int.tryParse(yearFirst.group(1)!);
      final quarter = int.tryParse(yearFirst.group(2)!);
      if (year != null && quarter != null) {
        return DateTime(year, ((quarter - 1) * 3) + 1);
      }
    }

    final quarterFirst =
        RegExp(r'^Q([1-4])[-\s]?(20\d{2})$', caseSensitive: false)
            .firstMatch(trimmed);
    if (quarterFirst != null) {
      final quarter = int.tryParse(quarterFirst.group(1)!);
      final year = int.tryParse(quarterFirst.group(2)!);
      if (year != null && quarter != null) {
        return DateTime(year, ((quarter - 1) * 3) + 1);
      }
    }

    return null;
  }
}

class _EpsPoint {
  final int index;
  final String label;
  final QuarterlyEps quarter;

  const _EpsPoint({
    required this.index,
    required this.label,
    required this.quarter,
  });
}
