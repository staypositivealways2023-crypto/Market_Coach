import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/chart/screens/asset_chart_screen.dart';
import '../../models/stock_summary.dart';
import '../../providers/usage_analytics_provider.dart';
import '../../services/backend_service.dart';
import '../../services/usage_analytics_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/subscription_gate.dart';
import '../../widgets/ui/app_card.dart';
import '../../widgets/ui/delta_badge.dart';
import '../../widgets/ui/section_header.dart';
import '../../widgets/ui/ticker_avatar.dart';

class ScreenerScreen extends ConsumerStatefulWidget {
  const ScreenerScreen({super.key});

  @override
  ConsumerState<ScreenerScreen> createState() => _ScreenerScreenState();
}

class _ScreenerCacheEntry {
  final List<Map<String, dynamic>> results;
  final DateTime savedAt;

  const _ScreenerCacheEntry({required this.results, required this.savedAt});

  bool get isFresh => DateTime.now().difference(savedAt) < const Duration(minutes: 5);
}

class _ScreenerScreenState extends ConsumerState<ScreenerScreen> {
  final _backend = BackendService();

  static final Map<String, _ScreenerCacheEntry> _memoryCache = {};

  String _assetType = 'all';
  String? _sector;
  String? _signal;
  String _sortBy = 'change_percent';

  List<Map<String, dynamic>> _results = [];
  bool _loading = false;
  bool _showingCache = false;
  String? _error;
  int _requestVersion = 0;

  static const _sectors = [
    'Tech',
    'Finance',
    'Healthcare',
    'Energy',
    'Consumer',
    'ETF',
    'Crypto',
  ];

  @override
  void initState() {
    super.initState();
    _runScreener();
  }

  String get _cacheKey =>
      '$_assetType|${_sector ?? "all"}|${_signal ?? "all"}|$_sortBy';

  Future<void> _runScreener() async {
    final myVersion = ++_requestVersion;
    final cacheKey = _cacheKey;
    final cached = _memoryCache[cacheKey];

    setState(() {
      if (cached != null) {
        _results = cached.results;
        _showingCache = true;
        _loading = !cached.isFresh;
      } else {
        _loading = true;
        _showingCache = false;
      }
      _error = null;
    });

    if (cached?.isFresh == true) return;

    ref.read(usageAnalyticsProvider)?.logFeatureUsed(UsageFeature.screener);

    try {
      final results = await _backend.getScreenerResults(
        assetType: _assetType,
        sector: _sector,
        signal: _signal,
        sortBy: _sortBy,
        limit: 30,
      );
      if (!mounted || myVersion != _requestVersion) return;
      if (results.isNotEmpty) {
        _memoryCache[cacheKey] = _ScreenerCacheEntry(
          results: results,
          savedAt: DateTime.now(),
        );
      }
      setState(() {
        if (results.isNotEmpty || cached == null) {
          _results = results;
        }
        _loading = false;
        _showingCache = results.isEmpty && cached != null;
      });
    } catch (_) {
      if (!mounted || myVersion != _requestVersion) return;
      setState(() {
        _error = _results.isEmpty ? 'Failed to load screener results.' : null;
        _loading = false;
      });
    }
  }

  void _openChart(Map<String, dynamic> row) {
    final sym = row['symbol'] as String? ?? '';
    final isCrypto = (row['asset_type'] as String?) == 'crypto';
    final stock = StockSummary(
      ticker: sym,
      name: sym,
      price: (row['price'] as num?)?.toDouble() ?? 0.0,
      changePercent: (row['change_percent'] as num?)?.toDouble() ?? 0.0,
      volume: (row['volume'] as num?)?.toDouble(),
      isCrypto: isCrypto,
    );
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AssetChartScreen(stock: stock)),
    );
  }

  Color _signalColor(String? signal) {
    switch (signal) {
      case 'OVERSOLD':
        return AppColors.upInk;
      case 'OVERBOUGHT':
        return AppColors.downInk;
      default:
        return AppColors.text3;
    }
  }

  Color _rsiColor(double? rsi) {
    if (rsi == null) return AppColors.text3;
    if (rsi <= 35) return AppColors.upInk;
    if (rsi >= 65) return AppColors.downInk;
    return AppColors.text3;
  }

  void _setFilter(VoidCallback update) {
    setState(update);
    _runScreener();
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: AppCard(
        depth: 2,
        padding: const EdgeInsets.all(18),
        gradient: AppGradients.accentHero,
        borderColor: AppColors.accentDeep,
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
                Icons.manage_search_rounded,
                color: AppColors.accentInk,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('SMART SCREENER', style: AppText.caps()),
                  const SizedBox(height: 5),
                  Text('Find trade setups faster', style: AppText.h3),
                ],
              ),
            ),
            _StatusPill(
              label: _loading
                  ? (_showingCache ? 'Refreshing' : 'Scanning')
                  : '${_results.length} found',
              active: _loading,
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterRow() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Row(
        children: [
          _chip('All', _assetType == 'all', () => _setFilter(() => _assetType = 'all')),
          _chip('Stocks', _assetType == 'stock', () => _setFilter(() => _assetType = 'stock')),
          _chip('Crypto', _assetType == 'crypto', () => _setFilter(() => _assetType = 'crypto')),
          const SizedBox(width: 8),
          _chip('Oversold', _signal == 'OVERSOLD',
              () => _setFilter(() => _signal = _signal == 'OVERSOLD' ? null : 'OVERSOLD')),
          _chip('Overbought', _signal == 'OVERBOUGHT',
              () => _setFilter(() => _signal = _signal == 'OVERBOUGHT' ? null : 'OVERBOUGHT')),
          const SizedBox(width: 8),
          _chip('Top movers', _sortBy == 'change_percent',
              () => _setFilter(() => _sortBy = 'change_percent')),
          _chip('Volume', _sortBy == 'volume', () => _setFilter(() => _sortBy = 'volume')),
          _chip('RSI', _sortBy == 'rsi', () => _setFilter(() => _sortBy = 'rsi')),
        ],
      ),
    );
  }

  Widget _sectorRow() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Row(
        children: [
          _chip('All sectors', _sector == null, () => _setFilter(() => _sector = null)),
          for (final sector in _sectors)
            _chip(
              sector,
              _sector == sector,
              () => _setFilter(() => _sector = _sector == sector ? null : sector),
            ),
        ],
      ),
    );
  }

  Widget _chip(String label, bool active, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: active ? AppColors.accentSoft : AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.chip),
            border: Border.all(
              color: active ? AppColors.accentDeep : AppColors.line,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: AppText.label(
              11,
              color: active ? AppColors.accentInk : AppColors.text2,
              weight: active ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _resultCard(Map<String, dynamic> row) {
    final sym = row['symbol'] as String? ?? '';
    final sector = row['sector'] as String? ?? row['asset_type'] as String? ?? '';
    final price = (row['price'] as num?)?.toDouble();
    final chgPct = (row['change_percent'] as num?)?.toDouble() ?? 0.0;
    final vol = row['volume'] as num?;
    final rsi = (row['rsi'] as num?)?.toDouble();
    final signal = row['signal'] as String?;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: AppCard(
        onTap: () => _openChart(row),
        padding: const EdgeInsets.all(14),
        radius: AppRadius.r1,
        child: Row(
          children: [
            TickerAvatar(ticker: sym, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(sym, style: AppText.mono(14, color: AppColors.text, weight: FontWeight.w700)),
                      const SizedBox(width: 8),
                      _MiniTag(label: signal ?? 'NEUTRAL', color: _signalColor(signal)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(sector, style: AppText.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_formatPrice(price), style: AppText.price(14, weight: FontWeight.w600)),
                const SizedBox(height: 5),
                DeltaBadge(changePercent: chgPct, fontSize: 10),
              ],
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _MiniTag(
                  label: rsi == null ? 'RSI --' : 'RSI ${rsi.toStringAsFixed(0)}',
                  color: _rsiColor(rsi),
                ),
                const SizedBox(height: 5),
                Text('Vol ${_formatCompact(vol)}', style: AppText.micro),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search_off_rounded, size: 46, color: AppColors.text4),
            const SizedBox(height: 12),
            Text('No matching setups', style: AppText.h3),
            const SizedBox(height: 8),
            Text(
              'Try removing the sector or signal filter.',
              style: AppText.caption,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _loadingState() {
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 120),
      itemCount: 6,
      itemBuilder: (_, index) => const Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: _ResultSkeleton(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SubscriptionGateScreen(
      feature: 'Smart Screener',
      description:
          'Filter thousands of stocks and crypto by signal, sector, RSI, and more.',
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
          title: Text('Smart Screener', style: AppText.h4),
        ),
        body: Column(
          children: [
            _header(),
            _filterRow(),
            _sectorRow(),
            SectionHeader(
              title: 'Results',
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              trailing: Text(
                _showingCache ? 'Cached results' : (_loading ? 'Refreshing...' : 'Live scan'),
                style: AppText.caption,
              ),
            ),
            Expanded(
              child: _error != null
                  ? Center(child: Text(_error!, style: AppText.body.copyWith(color: AppColors.downInk)))
                  : _results.isEmpty && _loading
                      ? _loadingState()
                  : _results.isEmpty && !_loading
                      ? _emptyState()
                      : ListView.builder(
                          padding: const EdgeInsets.only(bottom: 120),
                          itemCount: _results.length,
                          itemBuilder: (_, i) => _resultCard(_results[i]),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultSkeleton extends StatelessWidget {
  const _ResultSkeleton();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(14),
      radius: AppRadius.r1,
      child: Row(
        children: [
          const _SkeletonCircle(size: 40),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SkeletonBar(width: 86, height: 13),
                SizedBox(height: 7),
                _SkeletonBar(width: 132, height: 10),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: const [
              _SkeletonBar(width: 64, height: 13),
              SizedBox(height: 7),
              _SkeletonBar(width: 52, height: 18),
            ],
          ),
        ],
      ),
    );
  }
}

class _SkeletonCircle extends StatelessWidget {
  final double size;

  const _SkeletonCircle({required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: AppColors.surface3,
        shape: BoxShape.circle,
      ),
    );
  }
}

class _SkeletonBar extends StatelessWidget {
  final double width;
  final double height;

  const _SkeletonBar({required this.width, required this.height});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surface3,
        borderRadius: BorderRadius.circular(99),
      ),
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

class _MiniTag extends StatelessWidget {
  final String label;
  final Color color;

  const _MiniTag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Text(
        label,
        style: AppText.mono(9, color: color, weight: FontWeight.w700),
      ),
    );
  }
}

String _formatPrice(double? value) {
  if (value == null || value <= 0) return '--';
  return '\$${value.toStringAsFixed(value >= 1000 ? 0 : value < 1 ? 4 : 2)}';
}

String _formatCompact(num? value) {
  if (value == null) return '--';
  final v = value.toDouble();
  if (v >= 1e9) return '${(v / 1e9).toStringAsFixed(1)}B';
  if (v >= 1e6) return '${(v / 1e6).toStringAsFixed(1)}M';
  if (v >= 1e3) return '${(v / 1e3).toStringAsFixed(0)}K';
  return v.toStringAsFixed(0);
}
