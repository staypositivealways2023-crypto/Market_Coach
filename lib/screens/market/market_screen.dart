import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../features/chart/screens/asset_chart_screen.dart';
import '../../models/stock_summary.dart';
import '../../services/backend_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/ui/app_card.dart';
import '../../widgets/ui/delta_badge.dart';
import '../../widgets/ui/section_header.dart';
import '../../widgets/ui/ticker_avatar.dart';
import 'market_view_all_screen.dart';

const _defaultStocks = [
  _AssetMeta('AAPL', 'Apple Inc.', 'Tech', false),
  _AssetMeta('MSFT', 'Microsoft Corp.', 'Tech', false),
  _AssetMeta('GOOGL', 'Alphabet Inc.', 'Tech', false),
  _AssetMeta('META', 'Meta Platforms', 'Tech', false),
  _AssetMeta('NVDA', 'NVIDIA Corp.', 'AI', false),
  _AssetMeta('AMD', 'Advanced Micro Dev.', 'AI', false),
  _AssetMeta('PLTR', 'Palantir Tech.', 'AI', false),
  _AssetMeta('TSLA', 'Tesla Inc.', 'EV', false),
  _AssetMeta('RIVN', 'Rivian Automotive', 'EV', false),
  _AssetMeta('XOM', 'Exxon Mobil Corp.', 'Energy', false),
  _AssetMeta('CVX', 'Chevron Corp.', 'Energy', false),
  _AssetMeta('BRK.B', 'Berkshire Hathaway', 'Finance', false),
  _AssetMeta('JPM', 'JPMorgan Chase', 'Finance', false),
  _AssetMeta('GS', 'Goldman Sachs', 'Finance', false),
  _AssetMeta('JNJ', 'Johnson & Johnson', 'Healthcare', false),
  _AssetMeta('PFE', 'Pfizer Inc.', 'Healthcare', false),
  _AssetMeta('SPY', 'S&P 500 ETF', 'ETF', false),
  _AssetMeta('QQQ', 'Nasdaq-100 ETF', 'ETF', false),
  _AssetMeta('ARKK', 'ARK Innovation ETF', 'ETF', false),
  _AssetMeta('AMZN', 'Amazon.com Inc.', 'Tech', false),
];

const _defaultCrypto = [
  _AssetMeta('BTC', 'Bitcoin', 'Crypto', true),
  _AssetMeta('ETH', 'Ethereum', 'Crypto', true),
  _AssetMeta('SOL', 'Solana', 'Crypto', true),
  _AssetMeta('ADA', 'Cardano', 'Crypto', true),
  _AssetMeta('XRP', 'Ripple', 'Crypto', true),
  _AssetMeta('DOGE', 'Dogecoin', 'Crypto', true),
];

class _Category {
  final String label;
  final String icon;
  final List<String> symbols;

  const _Category({
    required this.label,
    required this.icon,
    required this.symbols,
  });
}

const _allAssets = [..._defaultStocks, ..._defaultCrypto];

const _categories = [
  _Category(label: 'Tech', icon: 'T', symbols: ['AAPL', 'MSFT', 'GOOGL', 'META', 'AMZN']),
  _Category(label: 'AI', icon: 'AI', symbols: ['NVDA', 'AMD', 'PLTR', 'MSFT', 'GOOGL']),
  _Category(label: 'EV', icon: 'EV', symbols: ['TSLA', 'RIVN']),
  _Category(label: 'Energy', icon: 'EN', symbols: ['XOM', 'CVX']),
  _Category(label: 'Finance', icon: 'FI', symbols: ['BRK.B', 'JPM', 'GS']),
  _Category(label: 'Healthcare', icon: 'HC', symbols: ['JNJ', 'PFE']),
  _Category(label: 'Crypto', icon: 'CR', symbols: ['BTC', 'ETH', 'SOL', 'ADA', 'XRP', 'DOGE']),
  _Category(label: 'ETFs', icon: 'ETF', symbols: ['SPY', 'QQQ', 'ARKK']),
];

class _AssetMeta {
  final String ticker;
  final String name;
  final String sector;
  final bool isCrypto;

  const _AssetMeta(this.ticker, this.name, this.sector, this.isCrypto);
}

class MarketScreen extends StatefulWidget {
  const MarketScreen({super.key});

  @override
  State<MarketScreen> createState() => _MarketScreenState();
}

class _MarketScreenState extends State<MarketScreen> {
  final _backend = BackendService();

  Map<String, Map<String, dynamic>> _quotes = {};
  bool _loading = true;
  String? _selectedCategory;

  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _fetchQuotes();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _fetchQuotes(),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchQuotes() async {
    final allSymbols = _allAssets.map((s) => s.ticker).toList();
    var quotes = await _backend.getQuotes(allSymbols);

    final cryptoSymbols = _defaultCrypto.map((s) => s.ticker).toList();
    final missingCrypto = cryptoSymbols
        .where((s) => !quotes.containsKey(s.toUpperCase()))
        .toList();

    if (missingCrypto.isNotEmpty) {
      final binanceQuotes = await _fetchBinanceCrypto(missingCrypto);
      quotes = {...quotes, ...binanceQuotes};
    }

    if (!mounted) return;
    setState(() {
      _quotes = quotes;
      _loading = false;
    });
  }

  static const _binanceMap = {
    'BTC': 'BTCUSDT',
    'ETH': 'ETHUSDT',
    'ADA': 'ADAUSDT',
    'SOL': 'SOLUSDT',
    'XRP': 'XRPUSDT',
    'DOGE': 'DOGEUSDT',
  };

  Future<Map<String, Map<String, dynamic>>> _fetchBinanceCrypto(
    List<String> symbols,
  ) async {
    try {
      final pairs = symbols
          .where((s) => _binanceMap.containsKey(s))
          .map((s) => '"${_binanceMap[s]!}"')
          .join(',');
      final uri = Uri.parse(
        'https://api.binance.com/api/v3/ticker/24hr?symbols=[$pairs]',
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return {};

      final list = jsonDecode(resp.body) as List<dynamic>;
      final reverseMap = {for (final e in _binanceMap.entries) e.value: e.key};
      final quotes = <String, Map<String, dynamic>>{};

      for (final t in list) {
        final pair = t['symbol'] as String;
        final symbol = reverseMap[pair];
        if (symbol == null) continue;

        final price = double.tryParse(t['lastPrice'] as String? ?? '') ?? 0.0;
        final change =
            double.tryParse(t['priceChangePercent'] as String? ?? '') ?? 0.0;
        final volume =
            double.tryParse(t['quoteVolume'] as String? ?? '') ??
            double.tryParse(t['volume'] as String? ?? '');

        if (price > 0) {
          quotes[symbol] = {
            'symbol': symbol,
            'price': price,
            'change_percent': change,
            'volume': volume,
          };
        }
      }
      return quotes;
    } catch (_) {
      return {};
    }
  }

  StockSummary _toSummary(_AssetMeta meta) {
    final q = _quotes[meta.ticker];
    return StockSummary(
      ticker: meta.ticker,
      name: meta.name,
      price: (q?['price'] as num?)?.toDouble() ?? 0.0,
      changePercent: (q?['change_percent'] as num?)?.toDouble() ?? 0.0,
      isCrypto: meta.isCrypto,
      volume: (q?['volume'] as num?)?.toDouble(),
      marketCap: (q?['market_cap'] as num?)?.toDouble(),
      sector: meta.sector,
    );
  }

  List<_AssetMeta> get _categoryAssets {
    if (_selectedCategory == null) return _allAssets.toList();
    final cat = _categories.firstWhere(
      (c) => c.label == _selectedCategory,
      orElse: () => const _Category(label: '', icon: '', symbols: []),
    );
    return _allAssets.where((a) => cat.symbols.contains(a.ticker)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final showCarousels = _selectedCategory == null;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xs)),
            SliverToBoxAdapter(
              child: _CategoryChips(
                selected: _selectedCategory,
                onSelected: (cat) => setState(() {
                  _selectedCategory = (_selectedCategory == cat) ? null : cat;
                }),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
            if (!showCarousels) ...[
              SliverToBoxAdapter(
                child: _FilteredHeader(
                  title: _selectedCategory ?? '',
                  count: _categoryAssets.length,
                ),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate((context, i) {
                  final asset = _categoryAssets[i];
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.screenPad,
                      0,
                      AppSpacing.screenPad,
                      AppSpacing.sm,
                    ),
                    child: _AssetRow(
                      asset: _toSummary(asset),
                      loading: _loading,
                    ),
                  );
                }, childCount: _categoryAssets.length),
              ),
            ] else ...[
              SliverToBoxAdapter(
                child: SectionHeader(
                  title: 'Stocks',
                  trailing: _SeeAllButton(
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MarketViewAllScreen(
                          assets: _defaultStocks.map(_toSummary).toList(),
                          isCrypto: false,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: _AssetCarousel(
                  assets: _defaultStocks.take(5).map(_toSummary).toList(),
                  loading: _loading,
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
              SliverToBoxAdapter(
                child: SectionHeader(
                  title: 'Crypto',
                  trailing: _SeeAllButton(
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MarketViewAllScreen(
                          assets: _defaultCrypto.map(_toSummary).toList(),
                          isCrypto: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: _AssetCarousel(
                  assets: _defaultCrypto.map(_toSummary).toList(),
                  loading: _loading,
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.screenPad,
                  ),
                  child: _QuickMarketInsights(),
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 120)),
          ],
        ),
      ),
    );
  }
}

class _FilteredHeader extends StatelessWidget {
  final String title;
  final int count;

  const _FilteredHeader({required this.title, required this.count});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPad,
        0,
        AppSpacing.screenPad,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          Text(
            title,
            style: AppText.label(
              15,
              color: AppColors.text,
              weight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.accentSoft,
              borderRadius: BorderRadius.circular(AppRadius.r1),
              border: Border.all(color: AppColors.accentDeep),
            ),
            child: Text(
              '$count assets',
              style: AppText.label(
                11,
                color: AppColors.accentInk,
                weight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SeeAllButton extends StatelessWidget {
  final VoidCallback onTap;

  const _SeeAllButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Text(
        'See all',
        style: AppText.label(13, color: AppColors.accentInk),
      ),
    );
  }
}

class _CategoryChips extends StatelessWidget {
  final String? selected;
  final ValueChanged<String> onSelected;

  const _CategoryChips({required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPad),
        physics: const BouncingScrollPhysics(),
        itemCount: _categories.length,
        itemBuilder: (context, i) {
          final cat = _categories[i];
          final isSelected = selected == cat.label;
          return Padding(
            padding: const EdgeInsets.only(right: 7),
            child: GestureDetector(
              onTap: () => onSelected(cat.label),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: isSelected ? AppColors.accentSoft : AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadius.chip),
                  border: Border.all(
                    color: isSelected ? AppColors.accentDeep : AppColors.line,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      cat.icon,
                      style: AppText.mono(
                        10,
                        color:
                            isSelected ? AppColors.accentInk : AppColors.text4,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      cat.label,
                      style: AppText.label(
                        11,
                        color:
                            isSelected ? AppColors.accentInk : AppColors.text3,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AssetRow extends StatelessWidget {
  final StockSummary asset;
  final bool loading;

  const _AssetRow({required this.asset, required this.loading});

  @override
  Widget build(BuildContext context) {
    final priceStr = _formatPrice(asset.price);

    return AppCard(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => AssetChartScreen(stock: asset)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      radius: AppRadius.r1,
      child: Row(
        children: [
          TickerAvatar(ticker: asset.ticker, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  asset.ticker,
                  style: AppText.mono(
                    14,
                    color: AppColors.text,
                    weight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  asset.name,
                  style: AppText.caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              loading
                  ? const _Skeleton(width: 64, height: 14)
                  : Text(priceStr, style: AppText.price(14)),
              const SizedBox(height: 4),
              loading
                  ? const _Skeleton(width: 48, height: 12)
                  : DeltaBadge(changePercent: asset.changePercent, fontSize: 10),
            ],
          ),
        ],
      ),
    );
  }
}

class _AssetCarousel extends StatelessWidget {
  final List<StockSummary> assets;
  final bool loading;

  const _AssetCarousel({required this.assets, required this.loading});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 156,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPad),
        itemCount: assets.length,
        itemBuilder: (context, i) =>
            _AssetCard(asset: assets[i], loading: loading),
      ),
    );
  }
}

class _AssetCard extends StatelessWidget {
  final StockSummary asset;
  final bool loading;

  const _AssetCard({required this.asset, required this.loading});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.md),
      child: AppCard(
        width: 168,
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => AssetChartScreen(stock: asset)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TickerAvatar(ticker: asset.ticker, size: 30),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    asset.ticker,
                    style: AppText.mono(
                      14,
                      color: AppColors.text,
                      weight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!loading && asset.price > 0) const _LiveDot(),
              ],
            ),
            const SizedBox(height: 9),
            Text(
              asset.name,
              style: AppText.caption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const Spacer(),
            loading
                ? const _Skeleton(width: 82, height: 18)
                : Text(_formatPrice(asset.price), style: AppText.price(18)),
            const SizedBox(height: 7),
            loading
                ? const _Skeleton(width: 64, height: 16)
                : DeltaBadge(changePercent: asset.changePercent, fontSize: 10),
          ],
        ),
      ),
    );
  }
}

class _QuickMarketInsights extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.lightbulb_outline,
                color: AppColors.accentInk,
                size: 21,
              ),
              const SizedBox(width: 10),
              Text(
                'Quick Market Insights',
                style: AppText.label(
                  14,
                  color: AppColors.text,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _bullet('Tap any asset card to view live chart, indicators and AI analysis.'),
          const SizedBox(height: AppSpacing.sm),
          _bullet('Prices update automatically while this screen is open.'),
          const SizedBox(height: AppSpacing.sm),
          _bullet('Use See all for search, sorting, and the full asset list.'),
        ],
      ),
    );
  }

  Widget _bullet(String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 5,
          height: 5,
          margin: const EdgeInsets.only(top: 8),
          decoration: const BoxDecoration(
            color: AppColors.accentInk,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: AppText.body)),
      ],
    );
  }
}

class _Skeleton extends StatelessWidget {
  final double width;
  final double height;

  const _Skeleton({required this.width, required this.height});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.line,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}

class _LiveDot extends StatelessWidget {
  const _LiveDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 6,
      height: 6,
      decoration: const BoxDecoration(
        color: AppColors.accent,
        shape: BoxShape.circle,
      ),
    );
  }
}

String _formatPrice(double value) {
  if (value <= 0) return '--';
  return '\$${value.toStringAsFixed(value < 1 ? 4 : 2)}';
}
