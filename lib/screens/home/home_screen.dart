import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/mock_data.dart';
import '../../models/market_index.dart';
import '../../models/quote.dart';
import '../../models/stock_summary.dart';
import '../../providers/candle_provider.dart';
import '../../providers/pulse_provider.dart';
import '../../providers/watchlist_service_provider.dart';
import '../../services/quote_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/common/mini_sparkline.dart';
import '../../widgets/ui/delta_badge.dart';
import '../../widgets/ui/iq_ring_card.dart';
import '../../widgets/ui/portfolio_hero_card.dart';
import '../../widgets/ui/section_header.dart';
import '../../widgets/ui/ticker_avatar.dart';
import '../learn/learn_screen.dart';
import '../../features/chart/screens/asset_chart_screen.dart';

// ── Ticker symbols used as live index proxies ──────────────────────────────────
const _indexStockSymbols = {'SPY', 'QQQ'};
const _indexCryptoSymbols = {'BTC', 'ETH'};

const _indexNames = {
  'SPY': 'S&P 500',
  'QQQ': 'NASDAQ',
  'BTC': 'Bitcoin',
  'ETH': 'Ethereum',
};

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  // 35s gives Yahoo Finance one full 30-second poll cycle to respond
  // before showing the "Quote unavailable" fallback.
  static const _watchlistQuoteTimeout = Duration(seconds: 35);

  // Backend-powered quote services — handles stocks + crypto uniformly.
  final _indexService = BackendQuoteService();
  final _watchlistService = BackendQuoteService();

  StreamSubscription<Map<String, Quote>>? _watchlistSubscription;
  StreamSubscription<Map<String, Quote>>? _indexSubscription;

  Set<String> _symbols = {};
  final Map<String, Quote> _quotes = {};
  final Map<String, Quote> _indexQuotes = {};
  final Map<String, String> _quoteFailures = {};
  final Map<String, Timer> _quoteTimeouts = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _initIndexQuotes();
    // Watchlist is loaded reactively from Firestore in build() via ref.listen
  }

  // ── Subscribe to live quotes for a given symbol set ──────────────────────────

  void _subscribeToWatchlistQuotes(Set<String> symbols) {
    // Cancel previous subscription.
    _watchlistSubscription?.cancel();
    _watchlistSubscription = null;

    // Stop the loading spinner immediately; skeleton cards fill in as quotes arrive.
    _syncWatchlistResolutionState(symbols);

    if (mounted) {
      setState(() {
        _symbols = symbols;
        _loading = false;
      });
    }

    if (symbols.isEmpty) return;

    // BackendQuoteService handles stocks + crypto uniformly in one batch call.
    _watchlistSubscription = _watchlistService.streamQuotes(symbols).listen(
      _handleResolvedQuotes,
      onError: (_) => _markSymbolsUnavailable(symbols, reason: 'Quote unavailable'),
    );
  }

  void _syncWatchlistResolutionState(Set<String> symbols) {
    final removedSymbols = {
      ..._quotes.keys.where((symbol) => !symbols.contains(symbol)),
      ..._quoteFailures.keys.where((symbol) => !symbols.contains(symbol)),
      ..._quoteTimeouts.keys.where((symbol) => !symbols.contains(symbol)),
    };

    for (final symbol in removedSymbols) {
      _quoteTimeouts.remove(symbol)?.cancel();
      _quotes.remove(symbol);
      _quoteFailures.remove(symbol);
    }

    for (final symbol in symbols) {
      if (_quotes.containsKey(symbol) || _quoteFailures.containsKey(symbol)) {
        continue;
      }
      _startQuoteTimeout(symbol);
    }
  }

  void _startQuoteTimeout(String symbol) {
    _quoteTimeouts.remove(symbol)?.cancel();
    _quoteTimeouts[symbol] = Timer(_watchlistQuoteTimeout, () {
      if (!mounted || !_symbols.contains(symbol) || _quotes.containsKey(symbol)) {
        return;
      }

      setState(() {
        _quoteFailures[symbol] = 'Quote unavailable';
      });
      _quoteTimeouts.remove(symbol)?.cancel();
    });
  }

  void _handleResolvedQuotes(Map<String, Quote> quotes) {
    if (!mounted || quotes.isEmpty) return;

    setState(() {
      _quotes.addAll(quotes);
      for (final symbol in quotes.keys) {
        _quoteFailures.remove(symbol);
        _quoteTimeouts.remove(symbol)?.cancel();
      }
    });
  }

  void _markSymbolsUnavailable(
    Iterable<String> symbols, {
    required String reason,
  }) {
    if (!mounted) return;

    setState(() {
      for (final symbol in symbols) {
        if (!_quotes.containsKey(symbol)) {
          _quoteFailures[symbol] = reason;
        }
        _quoteTimeouts.remove(symbol)?.cancel();
      }
    });
  }

  // ── Live index quotes (SPY, QQQ, BTC, ETH) ─────────────────────────────────

  void _initIndexQuotes() {
    // Fetch all 4 index proxies in a single backend batch call.
    const allIndexSymbols = {
      ..._indexStockSymbols,
      ..._indexCryptoSymbols,
    };
    _indexSubscription = _indexService.streamQuotes(allIndexSymbols).listen(
      (quotes) {
        if (mounted) setState(() => _indexQuotes.addAll(quotes));
      },
    );
  }

  @override
  void dispose() {
    _watchlistSubscription?.cancel();
    _indexSubscription?.cancel();
    for (final timer in _quoteTimeouts.values) {
      timer.cancel();
    }
    _indexService.dispose();
    _watchlistService.dispose();
    super.dispose();
  }

  // ── Build live MarketIndex list from index quotes ───────────────────────────

  List<MarketIndex> _buildIndexList() {
    const tickers = ['SPY', 'QQQ', 'BTC', 'ETH'];
    return tickers.map((t) {
      final q = _indexQuotes[t];
      if (q != null && q.price > 0) {
        // Live quote available — use it.
        return MarketIndex(
          name: _indexNames[t] ?? t,
          ticker: t,
          value: q.price,
          changePercent: q.changePercent,
        );
      }
      return MarketIndex(
        name: _indexNames[t] ?? t,
        ticker: t,
        value: 0,
        changePercent: 0,
      );
    }).toList();
  }

  // ── Derived sentiment from live index quotes ────────────────────────────────



  @override
  Widget build(BuildContext context) {
    // React to Firestore watchlist changes — re-subscribe to quote streams.
    ref.listen<AsyncValue<Set<String>>>(watchlistSymbolsProvider, (prev, next) {
      next.whenData((symbols) {
        if (symbols != _symbols) {
          _subscribeToWatchlistQuotes(symbols);
        }
      });
    });

    // Seed on first load when the stream emits before any listen fires.
    final watchlistAsync = ref.watch(watchlistSymbolsProvider);
    if (_symbols.isEmpty && watchlistAsync.valueOrNull != null) {
      final symbols = watchlistAsync.valueOrNull!;
      if (symbols.isNotEmpty &&
          _watchlistSubscription == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _subscribeToWatchlistQuotes(symbols);
        });
      } else if (symbols.isEmpty && _loading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _loading = false);
        });
      }
    }

    // Live index data; unresolved quotes render as unavailable.
    final liveMarkets = _buildIndexList();

    // Greeting — use Firebase auth display name
    final user = FirebaseAuth.instance.currentUser;
    final firstName = _extractFirstName(user);

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        // ── 1. Header: date + greeting + search/bell icons ─────────────────
        SliverToBoxAdapter(
          child: _HomeHeader(firstName: firstName),
        ),

        // ── 2. Portfolio hero card (paper account) ─────────────────────────
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: PortfolioHeroCard(),
          ),
        ),

        // ── 3. Market Pulse — live dot header + 2×2 grid ──────────────────
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: _MarketPulseSection(markets: liveMarkets),
          ),
        ),

        // ── 5. Watchlist header ────────────────────────────────────────────
        const SliverToBoxAdapter(
          child: SectionHeader(
            title: 'Watchlist',
            padding: EdgeInsets.fromLTRB(20, 14, 20, 4),
          ),
        ),
        if (_loading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (_symbols.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Column(
                children: [
                  Icon(Icons.bookmark_add_outlined, size: 40, color: AppColors.text4),
                  const SizedBox(height: 10),
                  Text(
                    'Your watchlist is empty',
                    style: AppText.label(15, color: AppColors.text2),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Tap the ♡ on any stock or crypto to add it here.',
                    textAlign: TextAlign.center,
                    style: AppText.body.copyWith(fontSize: 13),
                  ),
                ],
              ),
            ),
          )
        else
          SliverList.builder(
                itemCount: _symbols.length,
                itemBuilder: (context, index) {
                  final symbol = _symbols.elementAt(index);
                  final quote = _quotes[symbol];
                  final failure = _quoteFailures[symbol];

                  if (quote == null && failure == null) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                      child: _WatchlistSkeletonCard(symbol: symbol),
                    );
                  }

                  if (quote == null) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                      child: _WatchlistUnavailableCard(
                        symbol: symbol,
                        message: failure ?? 'Quote unavailable',
                      ),
                    );
                  }

                  final mockStock = mockWatchlist.firstWhere(
                    (s) => s.ticker == symbol,
                    orElse: () => StockSummary(
                      ticker: symbol,
                      name: symbol,
                      price: quote.price,
                      changePercent: quote.changePercent,
                    ),
                  );

                  final liveStock = StockSummary(
                    ticker: symbol,
                    name: mockStock.name,
                    price: quote.price,
                    changePercent: quote.changePercent,
                    isCrypto: mockStock.isCrypto,
                    sector: mockStock.sector,
                    industry: mockStock.industry,
                    fundamentals: mockStock.fundamentals,
                    technicalHighlights: mockStock.technicalHighlights,
                  );

                  // Swipe-to-remove wrapper
                  return Dismissible(
                    key: ValueKey(symbol),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.downSoft,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                      ),
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      child: const Icon(Icons.bookmark_remove_outlined,
                          color: AppColors.downInk, size: 22),
                    ),
                    confirmDismiss: (_) async {
                      final svc = ref.read(watchlistServiceProvider);
                      await svc.removeFromWatchlist(symbol);
                      return true;
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                      child: StockCard(stock: liveStock),
                    ),
                  );
                },
              ),
        // ── 6. Investor IQ ring card ──────────────────────────────────────
        const SliverToBoxAdapter(
          child: SectionHeader(
            title: 'Investor IQ',
            padding: EdgeInsets.fromLTRB(20, 14, 20, 8),
          ),
        ),
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: IQRingCard(),
          ),
        ),

        // ── 7. Today's Lesson card ─────────────────────────────────────────
        const SliverToBoxAdapter(
          child: SectionHeader(
            title: "Today's Lesson",
            padding: EdgeInsets.fromLTRB(20, 14, 20, 8),
          ),
        ),
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 120),
            child: TodayLessonCard(),
          ),
        ),
      ],
    );
  }
}

// ── Helpers ────────────────────────────────────────────────────────────────────

String _extractFirstName(User? user) {
  if (user == null) return 'there';
  if (user.displayName != null && user.displayName!.isNotEmpty) {
    return user.displayName!.split(' ').first;
  }
  if (user.email != null && user.email!.isNotEmpty) {
    return user.email!.split('@').first;
  }
  return 'there';
}

String _greeting() {
  final h = DateTime.now().hour;
  if (h < 12) return 'Good morning';
  if (h < 17) return 'Good afternoon';
  return 'Good evening';
}

String _dateLabel() {
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  const days = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
  ];
  final now = DateTime.now();
  final month = months[now.month - 1];
  final day = days[now.weekday - 1];
  return '${now.day} $month · $day';
}

// ── Widgets ────────────────────────────────────────────────────────────────────

// ── Home header ───────────────────────────────────────────────────────────────
// JSX: date + greeting + search icon + bell icon (top-right).

class _HomeHeader extends StatelessWidget {
  final String firstName;

  const _HomeHeader({required this.firstName});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 44, 20, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _dateLabel().toUpperCase(),
                  style: AppText.mono(11,
                          color: AppColors.text3, weight: FontWeight.w600)
                      .copyWith(letterSpacing: 1.5),
                ),
                const SizedBox(height: 4),
                RichText(
                  text: TextSpan(
                    children: [
                      TextSpan(
                        text: '${_greeting()}, ',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text,
                          letterSpacing: -0.6,
                          height: 1.2,
                        ),
                      ),
                      TextSpan(
                        text: firstName,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          color: AppColors.accentInk,
                          letterSpacing: -0.6,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // Search icon button
          _IconCircleButton(
            icon: Icons.search_rounded,
            onTap: () {},
          ),
          const SizedBox(width: 8),
          // Bell icon button with accent dot
          _BellButton(),
        ],
      ),
    );
  }
}

class _IconCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _IconCircleButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: AppColors.surface,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.line2),
        ),
        child: Icon(icon, color: AppColors.text2, size: 18),
      ),
    );
  }
}

class _BellButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: AppColors.surface,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.line2),
          ),
          child: const Icon(Icons.notifications_outlined,
              color: AppColors.text2, size: 18),
        ),
        // Accent dot
        Positioned(
          top: 7,
          right: 7,
          child: Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: AppColors.accent,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppColors.accent.withValues(alpha: 0.6),
                  blurRadius: 4,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ── Market Pulse section ──────────────────────────────────────────────────────
// Full section: live-dot header row + 2×2 grid.

class _MarketPulseSection extends StatelessWidget {
  final List<MarketIndex> markets;

  const _MarketPulseSection({required this.markets});

  String _marketTime() {
    final now = DateTime.now();
    final h = now.hour.toString().padLeft(2, '0');
    final m = now.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header row: live dot + label + divider line + time
        Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: AppColors.upInk,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppColors.upInk.withValues(alpha: 0.6),
                    blurRadius: 5,
                    spreadRadius: 1,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 7),
            Text(
              'MARKET PULSE',
              style: AppText.caps(color: AppColors.text2),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(height: 1, color: AppColors.line),
            ),
            const SizedBox(width: 8),
            Text(
              _marketTime(),
              style: AppText.mono(10, color: AppColors.text3),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // 2×2 grid
        _MarketPulseGrid(markets: markets),
      ],
    );
  }
}

// ── Market Pulse 2×2 grid ─────────────────────────────────────────────────────
// Matches design: each index card has ticker + name + inline sparkline + price + delta.

class _MarketPulseGrid extends StatelessWidget {
  final List<MarketIndex> markets;

  const _MarketPulseGrid({required this.markets});

  @override
  Widget build(BuildContext context) {
    // Always show exactly 4 slots. Missing live quotes render as unavailable.
    final slots = ['SPY', 'QQQ', 'BTC', 'ETH'];
    final byTicker = {for (final m in markets) m.ticker: m};

    final items = slots.map((t) {
      return byTicker[t] ??
          MarketIndex(
            ticker: t,
            name: t == 'BTC' ? 'Bitcoin' : t == 'ETH' ? 'Ethereum' : t,
            value: 0,
            changePercent: 0,
          );
    }).toList();

    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 9,
      mainAxisSpacing: 9,
      childAspectRatio: 1.7,
      children: items.map((m) => _PulseTile(market: m)).toList(),
    );
  }
}

class _PulseTile extends ConsumerWidget {
  final MarketIndex market;

  const _PulseTile({required this.market});

  String _fmtPrice(double v) {
    if (v <= 0) return '--';
    if (v == 0) return '—';
    if (v >= 10000) return '\$${(v / 1000).toStringAsFixed(1)}K';
    if (v >= 1000) return '\$${v.toStringAsFixed(0)}';
    if (v < 10) return '\$${v.toStringAsFixed(4)}';
    return '\$${v.toStringAsFixed(2)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isUp = market.changePercent >= 0;
    final deltaColor = isUp ? AppColors.upInk : AppColors.downInk;

    // Use real candle closes from Firestore. If unavailable, hide sparkline.
    final candlesAsync = ref.watch(
      candleStreamProvider((symbol: market.ticker, limit: 20)),
    );
    final realSpark = candlesAsync.valueOrNull
        ?.where((c) => c.close > 0)
        .map((c) => c.close)
        .toList();
    final hasSpark = realSpark != null && realSpark.length >= 2;

    return GlassCard(
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: ticker + name | sparkline (only when real data available)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      market.ticker,
                      style: AppText.mono(11,
                          color: AppColors.text, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      market.name,
                      style: AppText.micro,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (hasSpark)
                MiniSparkline(
                  values: realSpark!,
                  color: deltaColor,
                  filled: true,
                  size: const Size(44, 20),
                  strokeWidth: 1.4,
                ),
            ],
          ),
          const Spacer(),
          // Bottom row: price | delta
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(_fmtPrice(market.value), style: AppText.price(15)),
              if (market.value > 0)
                DeltaBadge(changePercent: market.changePercent, fontSize: 10)
              else
                Text(
                  'Unavailable',
                  style: AppText.mono(
                    10,
                    color: AppColors.text4,
                    weight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Stock watchlist card ───────────────────────────────────────────────────────

class StockCard extends ConsumerWidget {
  final StockSummary stock;

  const StockCard({super.key, required this.stock});

  String _sentimentLabel(double change) {
    if (change > 1.5) return 'Bullish';
    if (change > 0.3) return 'Mild Up';
    if (change < -1.5) return 'Bearish';
    if (change < -0.3) return 'Mild Down';
    return 'Neutral';
  }

  Color _sentimentColor(double change) {
    if (change > 0.3) return const Color(0xFF22C55E);
    if (change < -0.3) return const Color(0xFFEF4444);
    return const Color(0xFFF59E0B);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sentiment = _sentimentLabel(stock.changePercent);
    final sentimentColor = _sentimentColor(stock.changePercent);
    final candlesAsync = ref.watch(
      candleStreamProvider((symbol: stock.ticker, limit: 24)),
    );
    final sparkValues = candlesAsync.valueOrNull
        ?.where((c) => c.close > 0)
        .map((c) => c.close)
        .toList();
    final hasSpark = sparkValues != null && sparkValues.length >= 2;

    final pulseAsync = ref.watch(symbolPulseProvider(stock.ticker));
    final unseenCount = pulseAsync.valueOrNull?.unseenCount ?? 0;

    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      onTap: () {
        // Mark pulse events seen when user navigates to the detail screen.
        if (unseenCount > 0) {
          ref.read(watchlistServiceProvider).markAllSeen(stock.ticker);
        }
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AssetChartScreen(stock: stock),
          ),
        );
      },
      child: Row(
        children: [
          // Ticker avatar with pulse badge overlay
          Stack(
            clipBehavior: Clip.none,
            children: [
              TickerAvatar(ticker: stock.ticker, size: 40),
              if (unseenCount > 0)
                Positioned(
                  top: -3,
                  right: -3,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 16,
                      minHeight: 16,
                    ),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 4, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.accentBright,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: const Color(0xFF10141C),
                        width: 1.5,
                      ),
                    ),
                    child: Text(
                      unseenCount > 9 ? '9+' : '$unseenCount',
                      style: const TextStyle(
                        color: Color(0xFF07090D),
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        height: 1,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          // Name + ticker
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(stock.ticker, style: AppText.label(14)),
                    const SizedBox(width: 7),
                    // Sentiment chip
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: sentimentColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppRadius.r1),
                        border: Border.all(color: sentimentColor.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        sentiment,
                        style: TextStyle(
                          color: sentimentColor,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(stock.name, style: AppText.body.copyWith(fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (hasSpark) ...[
            MiniSparkline(
              values: sparkValues!,
              color: sentimentColor,
              filled: true,
              size: const Size(60, 30),
              strokeWidth: 1.5,
            ),
            const SizedBox(width: 10),
          ],
          // Price + delta
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '\$${stock.price.toStringAsFixed(stock.price < 1 ? 4 : 2)}',
                style: AppText.price(15),
              ),
              const SizedBox(height: 5),
              DeltaBadge(changePercent: stock.changePercent, fontSize: 11),
            ],
          ),
        ],
      ),
    );
  }
}

class TodayLessonCard extends StatelessWidget {
  const TodayLessonCard({super.key});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const LearnScreen())),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          gradient: AppGradients.accentHero,
          borderRadius: BorderRadius.circular(AppRadius.hero),
          border: Border.all(color: AppColors.accentDeep, width: 1),
          boxShadow: AppShadow.accentGlow,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('LEARNING CENTRE', style: AppText.caps(color: AppColors.accentInk)),
                  const SizedBox(height: 6),
                  Text(
                    'Browse lessons & build your edge',
                    style: AppText.h3.copyWith(color: AppColors.text),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.accentGlow,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppColors.accentDeep),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.school_outlined,
                            size: 14, color: AppColors.accentInk),
                        const SizedBox(width: 6),
                        Text(
                          'Beginner · Intermediate · Advanced',
                          style: AppText.mono(11, color: AppColors.accentInk),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.accentSoft,
                border: Border.all(color: AppColors.accentDeep),
              ),
              child: const Icon(Icons.arrow_forward, color: AppColors.accentInk, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Watchlist skeleton card ────────────────────────────────────────────────────

class _WatchlistUnavailableCard extends StatelessWidget {
  final String symbol;
  final String message;

  const _WatchlistUnavailableCard({
    required this.symbol,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.warn.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadius.r1),
              border: Border.all(color: AppColors.warn.withValues(alpha: 0.28)),
            ),
            child: const Icon(Icons.error_outline_rounded,
                color: AppColors.warn, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(symbol, style: AppText.label(14)),
                const SizedBox(height: 2),
                Text(message, style: AppText.body.copyWith(fontSize: 12)),
              ],
            ),
          ),
          Text('Unavailable',
              style: AppText.mono(11, color: AppColors.warn, weight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _WatchlistSkeletonCard extends StatefulWidget {
  final String symbol;
  const _WatchlistSkeletonCard({required this.symbol});

  @override
  State<_WatchlistSkeletonCard> createState() => _WatchlistSkeletonCardState();
}

class _WatchlistSkeletonCardState extends State<_WatchlistSkeletonCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _opacity = Tween<double>(begin: 0.35, end: 0.65).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _opacity,
      builder: (_, _) => Container(
        height: 68,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: _opacity.value * 0.05),
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          children: [
            // Ticker shimmer
            Container(
              width: 48,
              height: 14,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: _opacity.value * 0.4),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(width: 12),
            // Name shimmer
            Expanded(
              child: Container(
                height: 12,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: _opacity.value * 0.2),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(width: 16),
            // Price shimmer
            Container(
              width: 56,
              height: 14,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: _opacity.value * 0.25),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
