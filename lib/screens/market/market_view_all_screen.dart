import 'dart:async';

import 'package:flutter/material.dart';

import '../../features/chart/screens/asset_chart_screen.dart';
import '../../models/quote.dart';
import '../../models/stock_summary.dart';
import '../../services/quote_service.dart';
import '../../theme/app_tokens.dart';
import '../../utils/crypto_helper.dart';
import '../../widgets/ui/delta_badge.dart';
import '../../widgets/ui/ticker_avatar.dart';

enum SortCriteria { price, changePercent, volume, marketCap, name }

class MarketViewAllScreen extends StatefulWidget {
  final List<StockSummary> assets;
  final bool isCrypto;

  const MarketViewAllScreen({
    super.key,
    required this.assets,
    required this.isCrypto,
  });

  @override
  State<MarketViewAllScreen> createState() => _MarketViewAllScreenState();
}

class _MarketViewAllScreenState extends State<MarketViewAllScreen> {
  final _searchController = TextEditingController();
  final _binanceService = BinanceQuoteService();
  StreamSubscription<Map<String, Quote>>? _cryptoSubscription;
  Map<String, Quote> _cryptoQuotes = {};

  SortCriteria _sortBy = SortCriteria.changePercent;
  bool _ascending = false;
  String _searchQuery = '';
  List<StockSummary> _filteredAssets = [];

  @override
  void initState() {
    super.initState();
    _filteredAssets = widget.assets;

    if (widget.isCrypto) {
      final cryptoSymbols = widget.assets
          .map((a) => a.ticker)
          .where((symbol) => isCryptoSymbol(symbol))
          .toSet();

      if (cryptoSymbols.isNotEmpty) {
        _cryptoSubscription = _binanceService.streamQuotes(cryptoSymbols).listen((quotes) {
          if (mounted) {
            setState(() {
              _cryptoQuotes = quotes;
              _applyFilters();
            });
          }
        });
      }
    }

    _applyFilters();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _cryptoSubscription?.cancel();
    _binanceService.dispose();
    super.dispose();
  }

  void _applyFilters() {
    setState(() {
      _filteredAssets = widget.assets.where((asset) {
        if (_searchQuery.isEmpty) return true;
        final query = _searchQuery.toLowerCase();
        return asset.ticker.toLowerCase().contains(query) ||
            asset.name.toLowerCase().contains(query);
      }).toList();

      _filteredAssets.sort((a, b) {
        final aPrice = _cryptoQuotes[a.ticker]?.price ?? a.price;
        final bPrice = _cryptoQuotes[b.ticker]?.price ?? b.price;
        final aChange = _cryptoQuotes[a.ticker]?.changePercent ?? a.changePercent;
        final bChange = _cryptoQuotes[b.ticker]?.changePercent ?? b.changePercent;

        int comparison = 0;
        switch (_sortBy) {
          case SortCriteria.price:
            comparison = aPrice.compareTo(bPrice);
            break;
          case SortCriteria.changePercent:
            comparison = aChange.compareTo(bChange);
            break;
          case SortCriteria.name:
            comparison = a.name.compareTo(b.name);
            break;
          case SortCriteria.volume:
            return _compareNullableNumber(a.volume, b.volume);
          case SortCriteria.marketCap:
            return _compareNullableNumber(a.marketCap, b.marketCap);
        }

        return _ascending ? comparison : -comparison;
      });
    });
  }

  int _compareNullableNumber(double? a, double? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    final comparison = a.compareTo(b);
    return _ascending ? comparison : -comparison;
  }

  String _sortLabel(SortCriteria criteria) {
    switch (criteria) {
      case SortCriteria.changePercent:
        return 'Change %';
      case SortCriteria.price:
        return 'Price';
      case SortCriteria.volume:
        return 'Volume';
      case SortCriteria.marketCap:
        return 'Market Cap';
      case SortCriteria.name:
        return 'Name';
    }
  }

  void _selectSort(SortCriteria criteria) {
    if (_sortBy == criteria) {
      _ascending = !_ascending;
    } else {
      _sortBy = criteria;
      _ascending = criteria == SortCriteria.name;
    }
    _applyFilters();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.isCrypto ? 'DIGITAL ASSETS' : 'MARKETS LIST', style: AppText.caps()),
            const SizedBox(height: 3),
            Text(widget.isCrypto ? 'All Crypto' : 'All Stocks', style: AppText.h3),
          ],
        ),
      ),
      body: Column(
        children: [
          _searchBox(),
          _sortChips(),
          _columnHeader(),
          Expanded(
            child: _filteredAssets.isEmpty
                ? const _EmptyMarketList()
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.screenPad,
                      0,
                      AppSpacing.screenPad,
                      120,
                    ),
                    itemCount: _filteredAssets.length,
                    itemBuilder: (context, index) {
                      final asset = _filteredAssets[index];
                      final quote = _cryptoQuotes[asset.ticker];
                      final price = quote?.price ?? asset.price;
                      final changePercent =
                          quote?.changePercent ?? asset.changePercent;

                      return _AssetListTile(
                        asset: asset,
                        price: price,
                        changePercent: changePercent,
                        isCrypto: widget.isCrypto,
                        isLive: quote != null,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _searchBox() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPad,
        AppSpacing.sm,
        AppSpacing.screenPad,
        AppSpacing.sm,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.r1),
          border: Border.all(color: AppColors.line),
          boxShadow: AppShadow.depth1,
        ),
        child: TextField(
          controller: _searchController,
          cursorColor: AppColors.accent,
          style: AppText.bodyStrong,
          decoration: InputDecoration(
            hintText: 'Search by ticker or name...',
            hintStyle: AppText.body.copyWith(color: AppColors.text4),
            prefixIcon: const Icon(
              Icons.search_rounded,
              color: AppColors.accentInk,
              size: 18,
            ),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: AppColors.text3,
                      size: 18,
                    ),
                    onPressed: () {
                      _searchController.clear();
                      _searchQuery = '';
                      _applyFilters();
                    },
                  )
                : null,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
          ),
          onChanged: (value) {
            _searchQuery = value;
            _applyFilters();
          },
        ),
      ),
    );
  }

  Widget _sortChips() {
    const options = [
      SortCriteria.changePercent,
      SortCriteria.price,
      SortCriteria.volume,
      SortCriteria.marketCap,
      SortCriteria.name,
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPad,
        0,
        AppSpacing.screenPad,
        AppSpacing.md,
      ),
      child: Row(
        children: [
          Text('SORT', style: AppText.caps(color: AppColors.text4)),
          const SizedBox(width: 10),
          for (final criteria in options) ...[
            _SortChip(
              label: _sortLabel(criteria),
              active: _sortBy == criteria,
              ascending: _ascending,
              onTap: () => _selectSort(criteria),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  Widget _columnHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPad,
        0,
        AppSpacing.screenPad,
        6,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${_filteredAssets.length} ${_filteredAssets.length == 1 ? "ASSET" : "ASSETS"}',
              style: AppText.caps(color: AppColors.text4),
            ),
          ),
          SizedBox(
            width: 86,
            child: Text(
              'PRICE',
              textAlign: TextAlign.right,
              style: AppText.caps(color: AppColors.text4),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 74,
            child: Text(
              'CHANGE',
              textAlign: TextAlign.right,
              style: AppText.caps(color: AppColors.text4),
            ),
          ),
        ],
      ),
    );
  }
}

class _AssetListTile extends StatelessWidget {
  final StockSummary asset;
  final double price;
  final double changePercent;
  final bool isCrypto;
  final bool isLive;

  const _AssetListTile({
    required this.asset,
    required this.price,
    required this.changePercent,
    required this.isCrypto,
    required this.isLive,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AssetChartScreen(
              stock: asset.copyWith(
                price: price,
                changePercent: changePercent,
              ),
            ),
          ),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.r1),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          children: [
            TickerAvatar(ticker: asset.ticker, size: 36),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        asset.ticker,
                        style: AppText.mono(
                          13,
                          color: AppColors.text,
                          weight: FontWeight.w700,
                        ),
                      ),
                      if (isLive) ...[
                        const SizedBox(width: 6),
                        const _LiveDot(),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    asset.name,
                    style: AppText.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 86,
              child: Text(
                _formatPrice(price),
                textAlign: TextAlign.right,
                style: AppText.price(13, weight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 74,
              child: Align(
                alignment: Alignment.centerRight,
                child: DeltaBadge(changePercent: changePercent, fontSize: 10),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SortChip extends StatelessWidget {
  final String label;
  final bool active;
  final bool ascending;
  final VoidCallback onTap;

  const _SortChip({
    required this.label,
    required this.active,
    required this.ascending,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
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
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: AppText.label(
                11,
                color: active ? AppColors.accentInk : AppColors.text2,
                weight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            if (active) ...[
              const SizedBox(width: 5),
              Icon(
                ascending
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded,
                color: AppColors.accentInk,
                size: 12,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyMarketList extends StatelessWidget {
  const _EmptyMarketList();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.search_off_rounded,
              size: 48,
              color: AppColors.text4,
            ),
            const SizedBox(height: 14),
            Text('No assets found', style: AppText.h3),
            const SizedBox(height: 8),
            Text(
              'Try a different search term or sort option.',
              style: AppText.caption,
              textAlign: TextAlign.center,
            ),
          ],
        ),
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
        color: AppColors.upInk,
        shape: BoxShape.circle,
      ),
    );
  }
}

String _formatPrice(double value) {
  if (value <= 0) return '--';
  return '\$${value.toStringAsFixed(value < 1 ? 4 : 2)}';
}
