import 'package:flutter/material.dart';

import '../models/fundamentals.dart';
import '../theme/app_tokens.dart';
import 'ui/app_card.dart';
import 'ui/section_header.dart';

class FundamentalsCard extends StatelessWidget {
  final FundamentalData data;

  const FundamentalsCard({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    if (data.isCrypto) return _buildCryptoCard(context);
    if (!data.hasRatios) return const SizedBox.shrink();

    final valuation = _valuationMetrics();
    final profitability = _profitabilityMetrics();
    final balanceSheet = _balanceSheetMetrics();

    return AppCard(
      padding: const EdgeInsets.all(14),
      borderColor: AppColors.line2,
      // Flat, uniform dark card — no layered three-colour gradient.
      gradient: const LinearGradient(
        colors: [AppColors.surface, AppColors.surface],
      ),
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
                  Icons.analytics_outlined,
                  color: AppColors.accentInk,
                  size: 16,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('FUNDAMENTALS', style: AppText.caps()),
                    const SizedBox(height: 3),
                    Text(data.symbol, style: AppText.h4),
                  ],
                ),
              ),
              if (data.latestQuarterDate != null)
                _Tag(label: _quarterLabel(data.latestQuarterDate!)),
              if (_hasMetadata) ...[
                const SizedBox(width: 6),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                  icon: const Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: AppColors.text3,
                  ),
                  onPressed: () => _showDataSource(context),
                ),
              ],
            ],
          ),
          if (data.ttmRevenue != null ||
              data.ttmNetIncome != null ||
              data.ttmEps != null ||
              data.marketCap != null) ...[
            const SizedBox(height: 8),
            _FinancialStrip(data: data),
          ],
          if (valuation.isNotEmpty) ...[
            const SectionLabel(title: 'Valuation'),
            const SizedBox(height: 8),
            _MetricGrid(metrics: valuation),
          ],
          if (profitability.isNotEmpty) ...[
            const SizedBox(height: 8),
            const SectionLabel(title: 'Profitability'),
            const SizedBox(height: 8),
            _MetricGrid(metrics: profitability),
          ],
          if (balanceSheet.isNotEmpty) ...[
            const SizedBox(height: 8),
            const SectionLabel(title: 'Balance Sheet'),
            const SizedBox(height: 8),
            _MetricGrid(metrics: balanceSheet),
          ],
        ],
      ),
    );
  }

  List<_Metric> _valuationMetrics() {
    return [
      _Metric(
        'P/E',
        data.pe != null && data.pe! > 0 ? '${data.pe!.toStringAsFixed(1)}x' : '--',
        data.pe != null && data.pe! > 0 ? _peColor(data.pe!) : AppColors.text3,
        definition:
            'Price-to-earnings ratio compares the stock price with earnings per share. Lower can mean cheaper, but only if earnings quality is strong.',
      ),
      _Metric(
        'P/S',
        data.ps != null && data.ps! > 0 ? '${data.ps!.toStringAsFixed(1)}x' : '--',
        AppColors.text2,
        definition:
            'Price-to-sales ratio compares market value with revenue. It is useful when earnings are weak, negative, or cyclical.',
      ),
    ];
  }

  List<_Metric> _profitabilityMetrics() {
    return [
      _Metric(
        'Gross Margin',
        data.grossMargin != null ? '${data.grossMargin!.toStringAsFixed(1)}%' : '--',
        data.grossMargin != null ? _marginColor(data.grossMargin!) : AppColors.text3,
        definition:
            'Gross margin is revenue left after direct production costs. Higher margins usually mean stronger pricing power.',
      ),
      _Metric(
        'Op. Margin',
        data.operatingMargin != null ? '${data.operatingMargin!.toStringAsFixed(1)}%' : '--',
        data.operatingMargin != null ? _marginColor(data.operatingMargin!) : AppColors.text3,
        definition:
            'Operating margin is profit after operating costs but before interest and taxes. It shows core business efficiency.',
      ),
      _Metric(
        'Net Margin',
        data.netMargin != null ? '${data.netMargin!.toStringAsFixed(1)}%' : '--',
        data.netMargin != null ? _marginColor(data.netMargin!) : AppColors.text3,
        definition:
            'Net margin is final profit as a percentage of revenue after all costs. Higher is usually better.',
      ),
      _Metric(
        'ROE',
        data.roe != null ? '${data.roe!.toStringAsFixed(1)}%' : '--',
        data.roe != null ? _marginColor(data.roe!) : AppColors.text3,
        definition:
            'Return on equity measures profit generated from shareholder equity. Very high or negative values need context.',
      ),
    ];
  }

  List<_Metric> _balanceSheetMetrics() {
    return [
      _Metric(
        'Debt/Equity',
        data.debtEquity != null ? data.debtEquity!.toStringAsFixed(2) : '--',
        data.debtEquity != null ? _deColor(data.debtEquity!) : AppColors.text3,
        definition:
            'Debt-to-equity compares company debt with shareholder equity. Higher values can mean more financial risk.',
      ),
      _Metric(
        'Current Ratio',
        data.currentRatio != null ? data.currentRatio!.toStringAsFixed(2) : '--',
        data.currentRatio != null ? _crColor(data.currentRatio!) : AppColors.text3,
        definition:
            'Current ratio compares short-term assets with short-term liabilities. Around or above 1 means better liquidity.',
      ),
    ];
  }

  bool get _hasMetadata =>
      data.source != null ||
      data.period != null ||
      data.fetchedAt != null ||
      data.formulaNote != null;

  void _showDataSource(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.r3)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.line2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text('Data source', style: AppText.h3),
            const SizedBox(height: 14),
            if (data.source != null) _MetaLine('Source', data.source!),
            if (data.period != null) _MetaLine('Period', data.period!),
            if (data.fetchedAt != null) _MetaLine('Last updated', _dateLabel(data.fetchedAt!)),
            if (data.formulaNote != null) _MetaLine('Formula', data.formulaNote!),
          ],
        ),
      ),
    );
  }

  String _dateLabel(String raw) {
    try {
      final d = DateTime.parse(raw).toLocal();
      return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    } catch (_) {
      return raw;
    }
  }

  String _quarterLabel(String date) {
    try {
      final d = DateTime.parse(date);
      final q = (d.month - 1) ~/ 3 + 1;
      return 'Q$q ${d.year}';
    } catch (_) {
      return date.length > 7 ? date.substring(0, 7) : date;
    }
  }

  Color _peColor(double pe) {
    if (pe < 15) return AppColors.upInk;
    if (pe < 30) return AppColors.text2;
    return AppColors.downInk;
  }

  Color _marginColor(double value) {
    if (value >= 20) return AppColors.upInk;
    if (value >= 5) return AppColors.text2;
    return AppColors.downInk;
  }

  Color _deColor(double value) {
    if (value < 1) return AppColors.upInk;
    if (value < 2) return AppColors.text2;
    return AppColors.downInk;
  }

  Color _crColor(double value) {
    if (value >= 2) return AppColors.upInk;
    if (value >= 1) return AppColors.text2;
    return AppColors.downInk;
  }

  Widget _buildCryptoCard(BuildContext context) {
    final cap = data.marketCap;
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      borderColor: AppColors.line2,
      // Flat, uniform dark card — no layered three-colour gradient.
      gradient: const LinearGradient(
        colors: [AppColors.surface, AppColors.surface],
      ),
      child: Row(
        children: [
          const Icon(Icons.currency_bitcoin, color: AppColors.accentInk, size: 18),
          const SizedBox(width: 10),
          Text('Market Cap', style: AppText.body),
          const Spacer(),
          Text(
            cap != null && cap > 0 ? _formatMoney(cap) : '--',
            style: AppText.price(14),
          ),
        ],
      ),
    );
  }
}

class _FinancialStrip extends StatelessWidget {
  final FundamentalData data;

  const _FinancialStrip({required this.data});

  @override
  Widget build(BuildContext context) {
    final stats = <_StripStat>[
      if (data.marketCap != null) _StripStat('Market Cap', _formatMoney(data.marketCap!)),
      if (data.ttmRevenue != null) _StripStat('TTM Revenue', _formatMoney(data.ttmRevenue!)),
      if (data.ttmNetIncome != null) _StripStat('TTM Net Income', _formatMoney(data.ttmNetIncome!)),
      if (data.ttmEps != null) _StripStat('TTM EPS', '\$${data.ttmEps!.toStringAsFixed(2)}'),
      if (data.volume != null) _StripStat('Volume', _formatNumber(data.volume!)),
      if (data.turnover != null) _StripStat('Turnover', _formatMoney(data.turnover!)),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          for (final stat in stats)
            Container(
              width: 124,
              margin: const EdgeInsets.only(right: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.bg2,
                borderRadius: BorderRadius.circular(AppRadius.r1),
                border: Border.all(color: AppColors.line2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(stat.label, style: AppText.caps(color: AppColors.text4)),
                  const SizedBox(height: 7),
                  Text(
                    stat.value,
                    style: AppText.mono(14, color: AppColors.text, weight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _MetricGrid extends StatelessWidget {
  final List<_Metric> metrics;

  const _MetricGrid({required this.metrics});

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 2.75,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: metrics.map((metric) => _MetricTile(metric: metric)).toList(),
    );
  }
}

class _MetricTile extends StatelessWidget {
  final _Metric metric;

  const _MetricTile({required this.metric});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.bg2,
        borderRadius: BorderRadius.circular(AppRadius.r1),
        border: Border.all(color: AppColors.line2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  metric.label,
                  style: AppText.caps(color: AppColors.text4),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (metric.definition != null) ...[
                const SizedBox(width: 4),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _showMetricDefinition(
                    context,
                    metric.label,
                    metric.definition!,
                  ),
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(
                      Icons.info_outline_rounded,
                      size: 14,
                      color: AppColors.text3,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Text(
            metric.value,
            style: AppText.mono(15, color: metric.color, weight: FontWeight.w700),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _Metric {
  final String label;
  final String value;
  final Color color;
  final String? definition;

  const _Metric(
    this.label,
    this.value,
    this.color, {
    this.definition,
  });
}

void _showMetricDefinition(
  BuildContext context,
  String title,
  String definition,
) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface2,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.r3)),
    ),
    builder: (_) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.line2,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(title, style: AppText.h3),
          const SizedBox(height: 10),
          Text(definition, style: AppText.body),
        ],
      ),
    ),
  );
}

class _StripStat {
  final String label;
  final String value;

  const _StripStat(this.label, this.value);
}

class _Tag extends StatelessWidget {
  final String label;

  const _Tag({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.accentSoft,
        borderRadius: BorderRadius.circular(AppRadius.r1),
        border: Border.all(color: AppColors.accentDeep),
      ),
      child: Text(
        label,
        style: AppText.mono(10, color: AppColors.accentInk, weight: FontWeight.w700),
      ),
    );
  }
}

class _MetaLine extends StatelessWidget {
  final String label;
  final String value;

  const _MetaLine(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.caps(color: AppColors.text4)),
          const SizedBox(height: 4),
          Text(value, style: AppText.body),
        ],
      ),
    );
  }
}

String _formatMoney(double value) {
  if (value.abs() >= 1e12) return '\$${(value / 1e12).toStringAsFixed(2)}T';
  if (value.abs() >= 1e9) return '\$${(value / 1e9).toStringAsFixed(1)}B';
  if (value.abs() >= 1e6) return '\$${(value / 1e6).toStringAsFixed(1)}M';
  return '\$${value.toStringAsFixed(0)}';
}

String _formatNumber(double value) {
  if (value.abs() >= 1e9) return '${(value / 1e9).toStringAsFixed(1)}B';
  if (value.abs() >= 1e6) return '${(value / 1e6).toStringAsFixed(1)}M';
  if (value.abs() >= 1e3) return '${(value / 1e3).toStringAsFixed(1)}K';
  return value.toStringAsFixed(0);
}
