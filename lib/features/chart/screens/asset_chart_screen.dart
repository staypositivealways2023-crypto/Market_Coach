// ignore_for_file: library_private_types_in_public_api
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/candle.dart';
import '../../../models/quote.dart';
import '../../../models/stock_summary.dart';
import '../../../models/enhanced_ai_analysis.dart';
import '../../../models/fundamentals.dart';
import '../../../models/market_detail.dart';
import '../../../models/holding.dart';
import '../../../models/paper_account.dart';
import '../../../models/signal_analysis.dart';
import '../../../services/candle_service.dart';
import '../../../services/quote_service.dart';
import '../../../services/technical_analysis_service.dart';
import '../../../services/backend_service.dart';
import '../../../services/paper_trade_calculator.dart';
import '../../../utils/crypto_helper.dart';
import '../../../widgets/coaching_nudge_card.dart';
import '../../../widgets/guest_gate.dart';
import '../../../providers/auth_provider.dart';
import '../../lesson_engine/lessons/lesson_registry.dart';
import '../../lesson_engine/screens/guided_lesson_screen.dart';
import '../../../widgets/glass_card.dart';
import '../../../widgets/chart/advanced_indicator_settings.dart';
import '../../../widgets/chart/chart_type_selector.dart';
import '../../../widgets/earnings_chart.dart';
import '../../../widgets/fundamentals_card.dart';
import '../../../providers/analysis_provider.dart';
import '../../../providers/portfolio_provider.dart';
import '../../../providers/paper_trading_provider.dart';
import '../../../providers/watchlist_service_provider.dart';
import '../../../screens/analysis/_enhanced_analysis_display.dart';
import '../controllers/chart_controller.dart';
import '../models/chart_overlay.dart';
import '../widgets/market_chart.dart';
import '../widgets/timeframe_selector.dart';
import '../widgets/chart_toolbar.dart';
import '../../../widgets/crew_analysis_sheet.dart';
import '../../../widgets/realtime/market_position_widget.dart';
import '../../../widgets/realtime/money_flow_widget.dart';
import '../../../widgets/realtime/order_book_widget.dart';
import '../../../widgets/realtime/options_card_widget.dart';
// Phase 5 — realtime Riverpod providers
import '../../../providers/realtime_providers.dart';
import '../../../models/market_flow.dart';
// Phase 8 — Analyst Graph integration
import '../../../models/analyst_response.dart';
import '../../../services/analyst_graph_service.dart';
import '../../../widgets/cot_thinking_card.dart';
import 'package:audioplayers/audioplayers.dart';
// Phase 4 — Probabilistic Engine
import '../../../models/probabilistic_data.dart';
import '../../../widgets/probabilistic_card.dart';
// Phase 8 — Subscription gating + usage analytics
import '../../../providers/usage_analytics_provider.dart';
import '../../../services/usage_analytics_service.dart';
import '../../../widgets/subscription_gate.dart';
import '../../../theme/app_tokens.dart';

class ChartIntervalConfig {
  final String uiInterval;
  final String backendInterval;
  final String cryptoInterval;
  final int fetchLimit;
  final int defaultVisibleBars;
  final bool scrollEnabled;
  final bool zoomEnabled;
  final bool supported;
  final String yahooRange;

  const ChartIntervalConfig({
    required this.uiInterval,
    required this.backendInterval,
    required this.cryptoInterval,
    required this.fetchLimit,
    required this.defaultVisibleBars,
    required this.scrollEnabled,
    required this.zoomEnabled,
    required this.supported,
    required this.yahooRange,
  });
}

class _CandleCacheEntry {
  final List<Candle> candles;
  final DateTime fetchedAt;

  const _CandleCacheEntry({
    required this.candles,
    required this.fetchedAt,
  });
}

const List<ChartIntervalConfig> _stockIntervalConfigs = [
  ChartIntervalConfig(
    uiInterval: '1m',
    backendInterval: '1m',
    cryptoInterval: '1m',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '7d',
  ),
  ChartIntervalConfig(
    uiInterval: '5m',
    backendInterval: '5m',
    cryptoInterval: '5m',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '10d',
  ),
  ChartIntervalConfig(
    uiInterval: '15m',
    backendInterval: '15m',
    cryptoInterval: '15m',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '60d',
  ),
  ChartIntervalConfig(
    uiInterval: '30m',
    backendInterval: '30m',
    cryptoInterval: '30m',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '60d',
  ),
  ChartIntervalConfig(
    uiInterval: '1h',
    backendInterval: '1h',
    cryptoInterval: '1h',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '3mo',
  ),
  ChartIntervalConfig(
    uiInterval: '2h',
    backendInterval: '2h',
    cryptoInterval: '2h',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '3mo',
  ),
  ChartIntervalConfig(
    uiInterval: '4h',
    backendInterval: '4h',
    cryptoInterval: '4h',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '6mo',
  ),
  ChartIntervalConfig(
    uiInterval: '12h',
    backendInterval: '12h',
    cryptoInterval: '12h',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '1y',
  ),
  ChartIntervalConfig(
    uiInterval: '1D',
    backendInterval: '1d',
    cryptoInterval: '1d',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '2y',
  ),
  ChartIntervalConfig(
    uiInterval: '1W',
    backendInterval: '1wk',
    cryptoInterval: '1wk',
    fetchLimit: 300,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '5y',
  ),
  ChartIntervalConfig(
    uiInterval: '4W',
    backendInterval: '1mo',
    cryptoInterval: '1mo',
    fetchLimit: 240,
    defaultVisibleBars: 80,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '10y',
  ),
  ChartIntervalConfig(
    uiInterval: '1M',
    backendInterval: '1d',
    cryptoInterval: '1d',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '2y',
  ),
  ChartIntervalConfig(
    uiInterval: '3M',
    backendInterval: '1d',
    cryptoInterval: '1d',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '2y',
  ),
  ChartIntervalConfig(
    uiInterval: '6M',
    backendInterval: '1d',
    cryptoInterval: '1d',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '2y',
  ),
  ChartIntervalConfig(
    uiInterval: '1Y',
    backendInterval: '1wk',
    cryptoInterval: '1d',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '5y',
  ),
  ChartIntervalConfig(
    uiInterval: '5Y',
    backendInterval: '1wk',
    cryptoInterval: '1w',
    fetchLimit: 500,
    defaultVisibleBars: 90,
    scrollEnabled: true,
    zoomEnabled: true,
    supported: true,
    yahooRange: '10y',
  ),
];

/// Drop-in replacement for StockDetailScreenEnhanced using native CustomPainter charts.
class AssetChartScreen extends ConsumerStatefulWidget {
  final StockSummary stock;
  final bool initialShowRSI;
  final bool initialShowMACD;

  const AssetChartScreen({
    super.key,
    required this.stock,
    this.initialShowRSI = true, // RSI visible by default
    this.initialShowMACD = true,
  });

  @override
  ConsumerState<AssetChartScreen> createState() => _AssetChartScreenState();
}

class _AssetChartScreenState extends ConsumerState<AssetChartScreen>
    with TickerProviderStateMixin {
  static final Map<String, _CandleCacheEntry> _stockCandleCache = {};
  static const bool _logBuildLifecycle = false;

  late TabController _tabController;
  final _candleService = BinanceCandleService();
  final _quoteService = BinanceQuoteService();
  final _backendService = BackendService();
  final _chartController = ChartController();

  StreamSubscription<List<Candle>>? _candleSubscription;
  StreamSubscription<Map<String, Quote>>? _quoteSubscription;
  Timer? _stockQuoteTimer;
  // Phase 5 — backend WS price stream
  StreamSubscription<PriceTick>? _priceStreamSub;

  // ── Candles ────────────────────────────────────────────────────────────────
  // _candles is the full fetched dataset; the controller owns the visible range.
  // Indicators are computed once when candles change and cached here so
  // build() never recomputes them on every frame.
  List<Candle> _candles = [];
  List<double?> _rsiValues = [];
  Map<String, List<double?>> _macdData = {};

  Quote? _liveQuote;
  // Phase 5 — backend CMF / money flow data
  MoneyFlowData? _moneyFlowData;
  bool _hasError = false;
  bool _isLoading = false;
  String? _errorMessage;

  // Chart controls
  ChartType _chartType = ChartType.candlestick;
  String _timeframe = '1D';
  int _candleRequestSeq = 0;
  int _signalRequestSeq = 0;
  bool _isFetchingCandles = false;
  String? _activeFetchKey;
  String? _loadedCandleKey;
  String? _activeCryptoCandleKey;
  String? _lastAppliedCandleSignature;
  late bool _showRSI;
  late bool _showMACD;

  // Indicator settings
  MAType _maType = MAType.none;
  bool _showBollingerBands = false;
  bool _showVWAP = false;
  SRType _srType = SRType.none;
  bool _showTradeLevels = false;
  // Trade-zone drawing
  TradeDrawingMode _drawingMode = TradeDrawingMode.none;
  final List<TradeZone> _tradeZones = [];
  TradeZone? _ticketDraftZone;
  // Indicator control panel is collapsed by default — toggled by the
  // "Indicators" button in the chart toolbar.
  bool _showIndicatorPanel = false;

  // Backend data
  MarketRange? _marketRange;
  FundamentalData? _fundamentals;

  // Signal Engine
  SignalAnalysis? _signalAnalysis;
  bool _signalLoading = true;

  // AI Analysis
  bool _analysisRequested = false;

  // Portfolio
  bool _inPortfolio = false;

  // Chart gesture lock — prevents the parent CustomScrollView from stealing
  // horizontal pan events while the user is interacting with the chart.
  bool _chartInteracting = false;
  final ScrollController _technicalScrollController = ScrollController();

  // ── Phase 4: Probabilistic Engine ─────────────────────────────────────────
  ProbabilisticData? _probabilisticData;

  // ── Phase 8: Analyst Graph (DeepSeek-R1 + LangGraph) ──────────────────────
  final _analystService = AnalystGraphService();
  AnalystResponse? _analystResult;
  bool _analystLoading = false;
  String? _analystError;
  // Audio player for Cartesia TTS output
  final _audioPlayer = AudioPlayer();
  bool _audioPlaying = false;

  double get _chartHeight {
    if (_showRSI && _showMACD) return 500;
    if (_showRSI || _showMACD) return 430;
    return 340;
  }

  ChartIntervalConfig get _intervalConfig {
    return _stockIntervalConfigs.firstWhere(
      (config) => config.uiInterval == _timeframe && config.supported,
      orElse: () => _stockIntervalConfigs.firstWhere(
        (config) => config.uiInterval == '1D',
      ),
    );
  }

  String _stockCandleCacheKey(ChartIntervalConfig config) {
    return '${widget.stock.ticker.toUpperCase()}:${config.backendInterval}:${config.fetchLimit}';
  }

  Duration _cacheTtlFor(ChartIntervalConfig config) {
    switch (config.backendInterval) {
      case '1m':
      case '5m':
      case '15m':
      case '30m':
        return const Duration(seconds: 45);
      case '1h':
      case '2h':
      case '4h':
      case '12h':
        return const Duration(minutes: 3);
      default:
        return const Duration(minutes: 30);
    }
  }

  bool _isFresh(_CandleCacheEntry entry, ChartIntervalConfig config) {
    return DateTime.now().difference(entry.fetchedAt) <= _cacheTtlFor(config);
  }

  String _candleSignature(List<Candle> candles) {
    if (candles.isEmpty) return 'empty';
    final first = candles.first.time.millisecondsSinceEpoch;
    final last = candles.last.time.millisecondsSinceEpoch;
    final close = candles.last.close.toStringAsFixed(6);
    return '${candles.length}:$first:$last:$close';
  }

  void _applyCandles(
    List<Candle> candles,
    ChartIntervalConfig config, {
    required bool resetViewport,
    required String source,
    required int elapsedMs,
  }) {
    final cacheKey = _stockCandleCacheKey(config);
    final signature = '$cacheKey:${_candleSignature(candles)}';
    if (_lastAppliedCandleSignature == signature && !resetViewport) {
      if (kDebugMode) {
        debugPrint(
          '[ChartFetchTrigger] reason=duplicate_apply_skipped key=$cacheKey',
        );
      }
      return;
    }
    _lastAppliedCandleSignature = signature;
    _loadedCandleKey = cacheKey;
    _computeIndicators(candles);
    setState(() {
      _isLoading = false;
      _hasError = false;
      _errorMessage = null;
    });
    _chartController.setDefaultVisibleCandles(config.defaultVisibleBars);
    _chartController.setCandles(_candles, resetViewport: resetViewport);
    if (kDebugMode) {
      final rsiPoints = _rsiValues.whereType<double>().length;
      final macdPoints = (_macdData['macd'] ?? const <double?>[])
          .whereType<double>()
          .length;
      final vwapPoints = TechnicalAnalysisService.calculateVWAP(_candles)
          .whereType<double>()
          .length;
      debugPrint(
        '[CandleFetch] symbol=${widget.stock.ticker} interval=${config.backendInterval} '
        'requested=${config.fetchLimit} returned=${candles.length} source=$source elapsedMs=$elapsedMs',
      );
      debugPrint(
        '[ChartRender] fullCandles=${_candles.length} visibleBars=${config.defaultVisibleBars} '
        'canPanLeft=${_chartController.canPanLeft} '
        'rightPaddingBars=${_chartController.rightPaddingBarsForCurrentViewport().round()}',
      );
      debugPrint(
        '[IndicatorCalc] fullCandles=${_candles.length} rsiPoints=$rsiPoints '
        'macdPoints=$macdPoints vwapPoints=$vwapPoints',
      );
    }
  }

  @override
  void initState() {
    super.initState();
    if (kDebugMode) {
      debugPrint('[ChartLifecycle] initState symbol=${widget.stock.ticker}');
    }
    _tabController = TabController(length: 5, vsync: this);
    _showRSI = widget.initialShowRSI;
    _showMACD = widget.initialShowMACD;
    _loadData();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _fetchSignalAnalysis();
        _checkPortfolio();
        _fetchProbabilistic();
      }
    });
  }

  @override
  void didUpdateWidget(covariant AssetChartScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (kDebugMode) {
      debugPrint(
        '[ChartLifecycle] didUpdateWidget old=${oldWidget.stock.ticker} new=${widget.stock.ticker}',
      );
    }
    if (oldWidget.stock.ticker == widget.stock.ticker) return;

    _candleRequestSeq++;
    _signalRequestSeq++;
    _activeFetchKey = null;
    _loadedCandleKey = null;
    _activeCryptoCandleKey = null;
    _lastAppliedCandleSignature = null;
    _candleSubscription?.cancel();
    _quoteSubscription?.cancel();
    _priceStreamSub?.cancel();
    _stockQuoteTimer?.cancel();
    _loadData(reason: 'symbol_change');
  }

  void _loadData({String reason = 'init'}) {
    if (isCryptoSymbol(widget.stock.ticker)) {
      if (kDebugMode) {
        debugPrint('[FetchCallSite] source=$reason target=crypto_stream');
      }
      _subscribeToCandles(reason: reason);
      _subscribeToQuotes();
    } else {
      if (kDebugMode) {
        debugPrint('[FetchCallSite] source=$reason target=stock_candles');
      }
      unawaited(_fetchStockCandles(reason: reason));
    }
    _fetchMarketRange();
    if (!widget.stock.isCrypto) {
      _fetchFundamentals();
      _startStockQuotePolling();
    }
    // Phase 5 — backend WS price stream (stocks: replaces 30s poll;
    // crypto: supplements Binance candle stream with a lightweight tick).
    _subscribeToBackendPriceStream();
    // Phase 5 — fetch CMF / money flow from backend
    _fetchMoneyFlow();
  }

  void _subscribeToBackendPriceStream() {
    _priceStreamSub?.cancel();
    // Listen to the Riverpod StreamProvider's underlying stream.
    _priceStreamSub = ref
        // ignore: deprecated_member_use
        .read(priceStreamProvider(widget.stock.ticker).stream)
        .listen(
          (tick) {
            if (!mounted) return;
            // Only update if the tick represents a meaningful price change.
            if (tick.price > 0 &&
                (_liveQuote == null ||
                    (tick.price - _liveQuote!.price).abs() /
                            (_liveQuote!.price > 0 ? _liveQuote!.price : 1) >
                        0.00001)) {
              setState(
                () => _liveQuote = Quote(
                  symbol: widget.stock.ticker,
                  price: tick.price,
                  changePercent: tick.changePct,
                ),
              );
            }
          },
          onError: (_) {
            /* stream closed — degrade silently */
          },
        );
  }

  Future<void> _fetchMoneyFlow() async {
    final data = await ref.read(moneyFlowProvider(widget.stock.ticker).future);
    if (mounted && data != null) {
      setState(() => _moneyFlowData = data);
    }
  }

  Future<void> _fetchMarketRange() async {
    final range = await _backendService.getPriceRange(widget.stock.ticker);
    if (mounted && range != null) setState(() => _marketRange = range);
  }

  Future<void> _fetchFundamentals() async {
    final data = await _backendService.getFundamentals(widget.stock.ticker);
    if (mounted && data != null) setState(() => _fundamentals = data);
  }

  void _startStockQuotePolling() {
    _stockQuoteTimer?.cancel();
    _pollStockQuote(); // immediate first fetch
    _stockQuoteTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _pollStockQuote(),
    );
  }

  Future<void> _pollStockQuote() async {
    if (!mounted) return;
    try {
      final data = await _backendService.getQuote(widget.stock.ticker);
      if (mounted && data != null) {
        final price = (data['price'] as num?)?.toDouble();
        final changePct = (data['change_percent'] as num?)?.toDouble();
        if (price != null) {
          setState(
            () => _liveQuote = Quote(
              symbol: widget.stock.ticker,
              price: price,
              changePercent: changePct ?? 0.0,
            ),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _checkPortfolio() async {
    final service = ref.read(portfolioServiceProvider);
    if (service == null) return;
    final h = await service.getHolding(widget.stock.ticker);
    if (mounted) setState(() => _inPortfolio = h != null);
  }

  /// Maps the chart timeframe to a backend-compatible candle interval.
  /// The signal engine uses the same resolution the user is viewing so
  /// indicators and scenarios are never stale relative to the chart.
  String _backendInterval() {
    final config = _intervalConfig;
    return isCryptoSymbol(widget.stock.ticker)
        ? config.cryptoInterval
        : config.backendInterval;
  }

  bool get _stockSignalUnsupported => !_intervalConfig.supported;

  Future<void> _fetchSignalAnalysis({bool keepPrevious = false}) async {
    if (!mounted) return;
    final requestId = ++_signalRequestSeq;
    if (_stockSignalUnsupported) {
      setState(() {
        _signalLoading = false;
        if (!keepPrevious) _signalAnalysis = null;
      });
      if (kDebugMode) {
        debugPrint(
          '[AssetChart] signal analysis skipped: ${widget.stock.ticker} '
          'chart_tf=$_timeframe unsupported for stock signal overlays',
        );
      }
      return;
    }
    setState(() {
      _signalLoading = true;
      if (!keepPrevious) _signalAnalysis = null;
    });
    final interval = _backendInterval();
    if (kDebugMode) {
      debugPrint(
        '[AssetChart] fetchSignalAnalysis: ${widget.stock.ticker} '
        'chart_tf=$_timeframe backend_interval=$interval',
      );
    }
    final result = await _backendService.analyseStock(
      widget.stock.ticker,
      interval: interval,
    );
    if (mounted && requestId == _signalRequestSeq) {
      setState(() {
        _signalAnalysis = result;
        _signalLoading = false;
      });
    }
  }

  Future<void> _fetchProbabilistic() async {
    if (!mounted) return;
    try {
      final raw = await _backendService.getProbabilistic(widget.stock.ticker);
      if (raw != null && mounted) {
        setState(() => _probabilisticData = ProbabilisticData.fromJson(raw));
        ref
            .read(usageAnalyticsProvider)
            ?.logFeatureUsed(UsageFeature.probabilistic);
      }
    } catch (_) {
      // Non-fatal — card simply stays hidden
    }
  }

  // Returns (binanceInterval, fetchLimit, displayBars) for crypto timeframes.
  // ── Indicator computation ─────────────────────────────────────────────────
  /// Recompute RSI + MACD from the full fetched candle list.
  void _computeIndicators(List<Candle> candles) {
    if (candles.isEmpty) {
      _candles = [];
      _rsiValues = [];
      _macdData = {};
      return;
    }
    _candles = candles;
    _rsiValues = TechnicalAnalysisService.calculateRSIHistory(candles);
    _macdData = TechnicalAnalysisService.calculateMACDHistory(candles);
  }

  void _subscribeToCandles({String reason = 'timeframe_change'}) {
    final p = _intervalConfig;
    final streamKey =
        '${widget.stock.ticker.toUpperCase()}:${p.cryptoInterval}:${p.fetchLimit}';
    if (_activeCryptoCandleKey == streamKey) {
      if (kDebugMode) {
        debugPrint(
          '[ChartFetchTrigger] reason=crypto_stream_active_skip key=$streamKey',
        );
      }
      return;
    }

    _candleSubscription?.cancel();
    _activeCryptoCandleKey = streamKey;
    final requestId = ++_candleRequestSeq;
    if (kDebugMode) {
      debugPrint(
        '[ChartFetchTrigger] reason=$reason symbol=${widget.stock.ticker} interval=${p.cryptoInterval}',
      );
    }
    var hasRendered = false;
    _candleSubscription = _candleService
        .streamCandles(
          widget.stock.ticker,
          interval: p.cryptoInterval,
          limit: p.fetchLimit,
        )
        .listen(
          (candles) {
            if (!mounted || requestId != _candleRequestSeq) return;
            _applyCandles(
              candles,
              p,
              resetViewport: !hasRendered,
              source: 'binance',
              elapsedMs: 0,
            );
            if (!hasRendered) {
              hasRendered = true;
              unawaited(_fetchSignalAnalysis(keepPrevious: true));
            }
          },
          onError: (_) {
            if (mounted)
              setState(() {
                _hasError = true;
                _errorMessage = 'Failed to load chart data.';
              });
            if (_activeCryptoCandleKey == streamKey) {
              _activeCryptoCandleKey = null;
            }
          },
        );
  }

  void _subscribeToQuotes() {
    _quoteSubscription?.cancel();
    _quoteSubscription = _quoteService
        .streamQuotes({widget.stock.ticker})
        .listen((quotes) {
          if (!mounted) return;
          final next = quotes[widget.stock.ticker];
          if (next == null) return;
          final current = _liveQuote;
          if (current != null) {
            final priceBase = current.price > 0 ? current.price : 1;
            final priceChanged =
                (next.price - current.price).abs() / priceBase > 0.00001;
            final changePctChanged =
                (next.changePercent - current.changePercent).abs() > 0.001;
            if (!priceChanged && !changePctChanged) return;
          }
          setState(() => _liveQuote = next);
          // Auto-close any open LONG/SHORT paper trades that hit TP or SL.
          ref
              .read(paperTradingServiceProvider)
              ?.checkAndCloseTrades(widget.stock.ticker, next.price);
        }, onError: (e) => debugPrint('Quote stream error: $e'));
  }

  Future<void> _fetchStockCandles({String reason = 'timeframe_change'}) async {
    final p = _intervalConfig;
    final cacheKey = _stockCandleCacheKey(p);
    final loadedKey = _loadedCandleKey;
    final cached = _stockCandleCache[cacheKey];
    final cacheHit = cached != null;
    final cacheFresh = cached != null && _isFresh(cached, p);

    if (_isFetchingCandles && _activeFetchKey == cacheKey) {
      if (kDebugMode) {
        debugPrint(
          '[ChartFetchTrigger] reason=duplicate_fetch_skipped symbol=${widget.stock.ticker} interval=${p.backendInterval}',
        );
      }
      return;
    }

    if (loadedKey == cacheKey && cacheFresh) {
      if (kDebugMode) {
        debugPrint(
          '[ChartFetchTrigger] reason=cache_valid_skip symbol=${widget.stock.ticker} interval=${p.backendInterval}',
        );
      }
      return;
    }

    final requestId = ++_candleRequestSeq;
    _isFetchingCandles = true;
    _activeFetchKey = cacheKey;

    final triggerReason = loadedKey == cacheKey && cached != null && !cacheFresh
        ? 'cache_expired'
        : reason;

    if (kDebugMode) {
      debugPrint(
        '[ChartFetchTrigger] reason=$triggerReason symbol=${widget.stock.ticker} interval=${p.backendInterval}',
      );
      debugPrint(
        '[ChartTap] tf=$_timeframe interval=${p.backendInterval} cacheHit=$cacheHit',
      );
    }

    if (cached != null) {
      _applyCandles(
        cached.candles,
        p,
        resetViewport: true,
        source: 'cache',
        elapsedMs: 0,
      );
      unawaited(_fetchSignalAnalysis(keepPrevious: true));
      if (cacheFresh) {
        _isFetchingCandles = false;
        _activeFetchKey = null;
        return;
      }
    }

    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    if (kDebugMode) {
      debugPrint(
        '[AssetChart] ${widget.stock.ticker} tf=${_timeframe} '
        'interval=${p.backendInterval} visible=${p.defaultVisibleBars} fetch=${p.fetchLimit}',
      );
    }

    final stopwatch = Stopwatch()..start();
    List<Candle> all = [];
    var source = 'backend';
    try {
      final raw = await _backendService.getCandles(
        widget.stock.ticker,
        interval: p.backendInterval,
        limit: p.fetchLimit,
      );
      if (raw.isNotEmpty) {
        all = raw.map((r) => Candle.fromMap(r)).toList();
      } else {
        // Backend unavailable — fall back to Yahoo Finance directly.
        if (kDebugMode) {
          debugPrint(
            '[CandleFetch] symbol=${widget.stock.ticker} backend returned 0, '
            'trying Yahoo Finance fallback interval=${p.backendInterval} range=${p.yahooRange}',
          );
        }
        all = await YahooFinanceCandleService().fetchCandles(
          widget.stock.ticker,
          interval: p.backendInterval,
          range: p.yahooRange,
        );
        source = 'yahoo_fallback';
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          '[CandleFetch] symbol=${widget.stock.ticker} interval=${p.backendInterval} failed=$e',
        );
      }
    }
    stopwatch.stop();

    if (requestId != _candleRequestSeq || !mounted) {
      if (_activeFetchKey == cacheKey) {
        _isFetchingCandles = false;
        _activeFetchKey = null;
      }
      return;
    }

    if (kDebugMode) {
      debugPrint(
        '[AssetChart] ${widget.stock.ticker} fetched=${all.length} '
        'candles. default visible=${p.defaultVisibleBars}',
      );
    }

    if (all.isEmpty) {
      if (cached != null) {
        setState(() {
          _isLoading = false;
          _hasError = false;
          _errorMessage = 'Could not refresh chart data. Showing cached candles.';
        });
        _isFetchingCandles = false;
        _activeFetchKey = null;
        return;
      }
      if (_candles.isNotEmpty) {
        setState(() {
          _isLoading = false;
          _hasError = false;
          _errorMessage = 'Could not refresh chart data. Showing previous candles.';
        });
        _isFetchingCandles = false;
        _activeFetchKey = null;
        return;
      }
      setState(() {
        _isLoading = false;
        _hasError = true;
        _errorMessage = 'No chart data for ${widget.stock.ticker}';
      });
      _isFetchingCandles = false;
      _activeFetchKey = null;
      return;
    }

    _stockCandleCache[cacheKey] = _CandleCacheEntry(
      candles: all,
      fetchedAt: DateTime.now(),
    );
    _applyCandles(
      all,
      p,
      resetViewport: true,
      source: source,
      elapsedMs: stopwatch.elapsedMilliseconds,
    );
    unawaited(_fetchSignalAnalysis(keepPrevious: true));
    _isFetchingCandles = false;
    _activeFetchKey = null;
  }

  void _onTimeframeChanged(String tf) {
    if (tf == _timeframe) return;
    _signalRequestSeq++;
    setState(() => _timeframe = tf);
    if (isCryptoSymbol(widget.stock.ticker)) {
      if (kDebugMode) {
        debugPrint('[FetchCallSite] source=timeframe_change target=crypto_stream');
      }
      _subscribeToCandles(reason: 'timeframe_change');
    } else {
      if (kDebugMode) {
        debugPrint('[FetchCallSite] source=timeframe_change target=stock_candles');
      }
      unawaited(_fetchStockCandles(reason: 'timeframe_change'));
    }
    // Signal analysis is intentionally kicked off after candles render.
  }

  Future<void> _toggleWatchlist() async {
    final service = ref.read(watchlistServiceProvider);
    try {
      final nowInList = await service.toggleWatchlist(widget.stock.ticker);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              nowInList
                  ? '${widget.stock.ticker} added to watchlist'
                  : '${widget.stock.ticker} removed from watchlist',
            ),
            duration: const Duration(seconds: 1),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not update watchlist'),
            backgroundColor: Colors.redAccent,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  /// Detects RSI and MACD crossover events and returns a deduplicated list of
  /// [SignalMarker]s for the chart painter.  A minimum 5-candle cooldown prevents
  /// clustering when multiple signals fire close together.
  List<SignalMarker> _computeSignalMarkers(
    List<double?> rsiValues,
    List<double?> macdLine,
    List<double?> signalLine,
  ) {
    if (_candles.isEmpty) return const [];
    final markers = <SignalMarker>[];
    int lastBuyIdx = -99;
    int lastSellIdx = -99;
    const cooldown = 5;

    for (int i = 1; i < _candles.length; i++) {
      final rsiPrev = i - 1 < rsiValues.length ? rsiValues[i - 1] : null;
      final rsiCurr = i < rsiValues.length ? rsiValues[i] : null;
      final macdPrev = i - 1 < macdLine.length ? macdLine[i - 1] : null;
      final macdCurr = i < macdLine.length ? macdLine[i] : null;
      final sigPrev = i - 1 < signalLine.length ? signalLine[i - 1] : null;
      final sigCurr = i < signalLine.length ? signalLine[i] : null;

      // ── Buy triggers ──────────────────────────────────────────────
      // RSI cross up through 30 (oversold recovery)
      final rsiOversoldCross =
          rsiPrev != null && rsiCurr != null && rsiPrev < 30 && rsiCurr >= 30;
      // MACD bullish cross
      final macdBullCross =
          macdPrev != null &&
          macdCurr != null &&
          sigPrev != null &&
          sigCurr != null &&
          macdPrev < sigPrev &&
          macdCurr >= sigCurr;

      if ((rsiOversoldCross || macdBullCross) && i - lastBuyIdx >= cooldown) {
        final strength = rsiOversoldCross && macdBullCross ? 1.0 : 0.65;
        markers.add(
          SignalMarker(candleIndex: i, isBuy: true, strength: strength),
        );
        lastBuyIdx = i;
      }

      // ── Sell triggers ─────────────────────────────────────────────
      // RSI cross down through 70 (overbought reversal)
      final rsiOverboughtCross =
          rsiPrev != null && rsiCurr != null && rsiPrev > 70 && rsiCurr <= 70;
      // MACD bearish cross
      final macdBearCross =
          macdPrev != null &&
          macdCurr != null &&
          sigPrev != null &&
          sigCurr != null &&
          macdPrev > sigPrev &&
          macdCurr <= sigCurr;

      if ((rsiOverboughtCross || macdBearCross) &&
          i - lastSellIdx >= cooldown) {
        final strength = rsiOverboughtCross && macdBearCross ? 1.0 : 0.65;
        markers.add(
          SignalMarker(candleIndex: i, isBuy: false, strength: strength),
        );
        lastSellIdx = i;
      }
    }
    return markers;
  }

  OverlayData _buildOverlays({
    List<double?> rsiValues = const [],
    List<double?> macdLine = const [],
    List<double?> signalLine = const [],
  }) {
    if (_candles.isEmpty) return const OverlayData();

    final maLines = <MALine>[];
    if (_maType == MAType.sma || _maType == MAType.both) {
      maLines.add(
        MALine(
          values: TechnicalAnalysisService.calculateSMA(_candles, 20),
          color: const Color(0xFFFFEB3B),
          label: 'SMA20',
        ),
      );
      maLines.add(
        MALine(
          values: TechnicalAnalysisService.calculateSMA(_candles, 50),
          color: const Color(0xFFFF9800),
          label: 'SMA50',
        ),
      );
      maLines.add(
        MALine(
          values: TechnicalAnalysisService.calculateSMA(_candles, 200),
          color: const Color(0xFFE91E63),
          label: 'SMA200',
        ),
      );
    }
    if (_maType == MAType.ema || _maType == MAType.both) {
      maLines.add(
        MALine(
          values: TechnicalAnalysisService.calculateEMA(_candles, 12),
          color: const Color(0xFF00BCD4),
          label: 'EMA12',
        ),
      );
      maLines.add(
        MALine(
          values: TechnicalAnalysisService.calculateEMA(_candles, 26),
          color: const Color(0xFF9C27B0),
          label: 'EMA26',
        ),
      );
      maLines.add(
        MALine(
          values: TechnicalAnalysisService.calculateEMA(_candles, 50),
          color: const Color(0xFF4CAF50),
          label: 'EMA50',
        ),
      );
    }

    BollingerData? bollinger;
    if (_showBollingerBands) {
      final bb = TechnicalAnalysisService.calculateBollingerBands(
        _candles,
        period: 20,
        stdDev: 2.0,
      );
      bollinger = BollingerData(
        upper: bb['upper']!,
        lower: bb['lower']!,
        middle: bb['middle']!,
      );
    }

    final srLines = <SRLine>[];
    if (_srType == SRType.simple) {
      final support = TechnicalAnalysisService.calculateSupport(_candles);
      final resistance = TechnicalAnalysisService.calculateResistance(_candles);
      srLines.add(
        SRLine(price: support, color: Colors.green, label: 'Support'),
      );
      srLines.add(
        SRLine(price: resistance, color: Colors.red, label: 'Resist'),
      );
    } else if (_srType == SRType.pivot) {
      final pivots = TechnicalAnalysisService.calculatePivotPoints(_candles);
      pivots.forEach(
        (k, v) => srLines.add(SRLine(price: v, color: Colors.orange, label: k)),
      );
    } else if (_srType == SRType.fibonacci) {
      final fibs = TechnicalAnalysisService.calculateFibonacci(_candles);
      fibs.forEach(
        (k, v) => srLines.add(SRLine(price: v, color: Colors.purple, label: k)),
      );
    }

    final vwapLine = _showVWAP ? _validVwapLine() : null;

    final currentPriceLine = _liveQuote?.price ?? widget.stock.price;

    // ── AI trade-plan levels from RiskAgent ──────────────────────────────────
    final tradeLevels = <TradeLevel>[];
    final pred = _signalAnalysis?.prediction;
    if (pred != null && _showTradeLevels) {
      final crowded =
          _chartController.viewportWidth > 70 ||
          _timeframe == '1m' ||
          _timeframe == '5m';
      // Hide extra trade-plan labels on dense charts so candles stay readable.
      if (!crowded) {
        tradeLevels.add(
          TradeLevel(
            price: pred.stopLossSuggestion,
            color: const Color(0xFFFF4D6A),
            label: 'SL',
            alpha: 0.8,
          ),
        );
      }
      // Base target — primary AI projection
      tradeLevels.add(
        TradeLevel(
          price: pred.priceTargetBase,
          color: const Color(0xFF12A28C),
          label: 'Target',
          alpha: 1.0,
        ),
      );
      // Bull / Bear cases are dimmed and only shown when spacing allows.
      if (!crowded && pred.priceTargetHigh != pred.priceTargetBase) {
        tradeLevels.add(
          TradeLevel(
            price: pred.priceTargetHigh,
            color: const Color(0xFF00C896),
            label: 'Bull',
            alpha: 0.55,
          ),
        );
      }
      if (!crowded && pred.priceTargetLow != pred.priceTargetBase) {
        tradeLevels.add(
          TradeLevel(
            price: pred.priceTargetLow,
            color: const Color(0xFFFFB300),
            label: 'Bear',
            alpha: 0.55,
          ),
        );
      }
    }

    final activePaperZones = ref
        .watch(activeTradesForSymbolProvider(widget.stock.ticker))
        .valueOrNull
        ?.map(
          (trade) => TradeZone(
            id: 'paper_${trade.id}',
            type: trade.isLong ? TradeType.long : TradeType.short,
            entryPrice: trade.entryPrice,
            targetPrice: trade.takeProfit,
            stopPrice: trade.stopLoss,
          ),
        )
        .toList(growable: false) ??
        const <TradeZone>[];
    final tradeZones = <TradeZone>[
      ..._tradeZones,
      ...activePaperZones,
      if (_ticketDraftZone != null) _ticketDraftZone!,
    ];

    return OverlayData(
      maLines: maLines,
      bollinger: bollinger,
      srLines: srLines,
      patterns: _signalAnalysis?.patterns,
      vwapLine: vwapLine,
      currentPriceLine: currentPriceLine,
      signalMarkers: _computeSignalMarkers(rsiValues, macdLine, signalLine),
      tradeLevels: tradeLevels,
      tradeZones: List.unmodifiable(tradeZones),
    );
  }

  List<double?>? _validVwapLine() {
    if (_candles.where((c) => c.volume > 0).length < 2) return null;
    final line = TechnicalAnalysisService.calculateVWAP(_candles);
    if (line.whereType<double>().length < 2) return null;
    return line;
  }

  void _showChartPatternSheet(dynamic pat) {
    final type = pat.type as String;
    final signal = pat.signal as String;
    final signalColor = signal == 'BULLISH'
        ? const Color(0xFF12A28C)
        : signal == 'BEARISH'
        ? Colors.redAccent
        : Colors.white54;

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF111925),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  pat.displayName as String,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: signalColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: signalColor.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    signal,
                    style: TextStyle(
                      color: signalColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${((pat.confidence as double) * 100).toStringAsFixed(0)}% confidence',
              style: const TextStyle(color: Colors.white38, fontSize: 12),
            ),
            const SizedBox(height: 14),
            Text(
              _patternEducationText(type),
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 14,
                height: 1.55,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _patternEducationText(String type) {
    const map = <String, String>{
      'DOUBLE_TOP':
          'Two peaks at roughly the same price — sellers rejected the same level twice. Usually signals a bearish reversal.',
      'DOUBLE_BOTTOM':
          'Two troughs at roughly the same price — buyers defended the same level twice. Usually signals a bullish reversal.',
      'HEAD_SHOULDERS':
          'Three peaks where the middle is the highest. Classic bearish reversal. Break below the neckline is the signal.',
      'INV_HEAD_SHOULDERS':
          'Three troughs where the middle is lowest. Classic bullish reversal. Break above the neckline confirms.',
      'BULL_FLAG':
          'Strong upward move (pole) followed by tight consolidation. Breakout above the flag top with volume surge is the entry signal.',
      'BEAR_FLAG':
          'Sharp downward move followed by brief consolidation. Breakdown below flag low confirms continuation.',
      'DOJI':
          'Open and close are almost the same price — neither buyers nor sellers won. Signals indecision.',
      'HAMMER':
          'A small body at the top with a long lower shadow. Potential bullish reversal when found at the bottom of downtrends.',
      'BULLISH_ENGULFING':
          'A bearish candle followed by a larger bullish candle. Buyers overwhelmed sellers.',
      'BEARISH_ENGULFING':
          'A bullish candle followed by a larger bearish candle. Sellers took complete control.',
      'MORNING_STAR':
          'Three-candle bullish reversal at the bottom of a downtrend.',
      'EVENING_STAR': 'Three-candle bearish reversal at the top of an uptrend.',
    };
    return map[type] ?? 'Pattern detected based on price action analysis.';
  }

  void _showAddToPortfolioSheet() {
    final service = ref.read(portfolioServiceProvider);
    if (service == null) return;
    final sharesCtrl = TextEditingController();
    final costCtrl = TextEditingController(
      text: widget.stock.price > 0 ? widget.stock.price.toStringAsFixed(2) : '',
    );
    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111925),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            20,
            24,
            MediaQuery.of(ctx).viewInsets.bottom + 36,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Add ${widget.stock.ticker} to Portfolio',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: sharesCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Number of Shares',
                  labelStyle: TextStyle(color: Colors.white54),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.white24),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Color(0xFF12A28C)),
                  ),
                  filled: true,
                  fillColor: Color(0x08FFFFFF),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: costCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Avg Cost Per Share (\$)',
                  labelStyle: TextStyle(color: Colors.white54),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Colors.white24),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Color(0xFF12A28C)),
                  ),
                  filled: true,
                  fillColor: Color(0x08FFFFFF),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    backgroundColor: const Color(0xFF12A28C),
                  ),
                  onPressed: saving
                      ? null
                      : () async {
                          final shares = double.tryParse(
                            sharesCtrl.text.trim(),
                          );
                          final cost = double.tryParse(costCtrl.text.trim());
                          if (shares == null ||
                              shares <= 0 ||
                              cost == null ||
                              cost <= 0)
                            return;
                          setSheet(() => saving = true);
                          await service.upsert(
                            Holding(
                              symbol: widget.stock.ticker,
                              name: widget.stock.name,
                              shares: shares,
                              avgCost: cost,
                              addedAt: DateTime.now(),
                            ),
                          );
                          if (mounted) setState(() => _inPortfolio = true);
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                  child: saving
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Add to Portfolio',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Opens the paper trade LONG / SHORT bottom sheet.
  ///
  /// [startAsBuy] = true  → pre-selects LONG direction
  /// [startAsBuy] = false → pre-selects SHORT direction
  ///
  /// TODO: chart-tap entry price — tap on the chart to set entry price
  /// once the existing chart widget exposes a tap callback.
  void _showPaperTradeSheet({bool startAsBuy = true}) {
    final service = ref.read(paperTradingServiceProvider);
    if (service == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to use paper trading')),
      );
      return;
    }

    final livePrice = _liveQuote?.price ?? widget.stock.price;

    // Direction: true = LONG, false = SHORT
    bool isLong = startAsBuy;
    bool saving = false;
    String? error;

    // Controllers — entry pre-filled with current live price
    final entryCtrl =
        TextEditingController(text: livePrice.toStringAsFixed(2));
    final tpCtrl = TextEditingController(
      text: (livePrice * (isLong ? 1.02 : 0.98)).toStringAsFixed(2),
    );
    final slCtrl = TextEditingController(
      text: (livePrice * (isLong ? 0.99 : 1.01)).toStringAsFixed(2),
    );
    // Quantity — by dollars or by shares
    bool byDollars = true;
    final qtyCtrl = TextEditingController();
    // TP/SL input mode — false = absolute $, true = % from entry
    bool tpSlByPct = false;
    final tpPctCtrl = TextEditingController();
    final slPctCtrl = TextEditingController();
    bool plotOnChart = true;

    void setDefaultLevels() {
      final entry = double.tryParse(entryCtrl.text.trim()) ?? livePrice;
      if (entry <= 0) return;
      tpCtrl.text = (entry * (isLong ? 1.02 : 0.98)).toStringAsFixed(2);
      slCtrl.text = (entry * (isLong ? 0.99 : 1.01)).toStringAsFixed(2);
    }

    void updateTicketDraft() {
      if (!mounted) return;
      final entry = double.tryParse(entryCtrl.text.trim()) ?? 0;
      final tpP = double.tryParse(tpPctCtrl.text.trim()) ?? 0;
      final slP = double.tryParse(slPctCtrl.text.trim()) ?? 0;
      final tp = tpSlByPct
          ? (entry > 0 && tpP > 0
              ? entry * (isLong ? (1 + tpP / 100) : (1 - tpP / 100))
              : 0.0)
          : (double.tryParse(tpCtrl.text.trim()) ?? 0);
      final sl = tpSlByPct
          ? (entry > 0 && slP > 0
              ? entry * (isLong ? (1 - slP / 100) : (1 + slP / 100))
              : 0.0)
          : (double.tryParse(slCtrl.text.trim()) ?? 0);
      setState(() {
        _ticketDraftZone = plotOnChart && entry > 0 && tp > 0 && sl > 0
            ? TradeZone(
                id: '__ticket__',
                type: isLong ? TradeType.long : TradeType.short,
                entryPrice: entry,
                targetPrice: tp,
                stopPrice: sl,
              )
            : null;
      });
    }

    updateTicketDraft();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0D1520),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          // ── Derived values ──────────────────────────────────────────────────
          final entry = double.tryParse(entryCtrl.text.trim()) ?? 0;
          final tpPct = double.tryParse(tpPctCtrl.text.trim()) ?? 0;
          final slPct = double.tryParse(slPctCtrl.text.trim()) ?? 0;
          final tp = tpSlByPct
              ? (entry > 0 && tpPct > 0
                  ? entry * (isLong ? (1 + tpPct / 100) : (1 - tpPct / 100))
                  : 0.0)
              : (double.tryParse(tpCtrl.text.trim()) ?? 0);
          final sl = tpSlByPct
              ? (entry > 0 && slPct > 0
                  ? entry * (isLong ? (1 - slPct / 100) : (1 + slPct / 100))
                  : 0.0)
              : (double.tryParse(slCtrl.text.trim()) ?? 0);
          final rawQty = double.tryParse(qtyCtrl.text.trim()) ?? 0;
          final shares = byDollars ? (entry > 0 ? rawQty / entry : 0.0) : rawQty;
          final dollarValue = byDollars ? rawQty : rawQty * entry;

          final estimate = PaperTradeCalculator.estimate(
            isLong: isLong,
            entryPrice: entry,
            currentPrice: entry,
            takeProfit: tp,
            stopLoss: sl,
            quantity: shares,
          );
          final potentialProfit = estimate.isValid ? estimate.maxReward : null;
          final potentialLoss = estimate.isValid ? estimate.maxRisk : null;
          final rrRatio = estimate.isValid ? estimate.riskReward : null;
          final validationMessage = entry <= 0
              ? 'Enter a valid entry price.'
              : shares <= 0
                  ? 'Enter a position size.'
                  : tp <= 0
                      ? 'Enter a take profit price.'
                      : sl <= 0
                          ? 'Enter a stop loss price.'
                          : isLong && tp <= entry
                              ? 'Take profit must be above entry'
                              : isLong && sl >= entry
                                  ? 'Stop loss must be below entry'
                                  : !isLong && tp >= entry
                                      ? 'Take profit must be below entry'
                                      : !isLong && sl <= entry
                                          ? 'Stop loss must be above entry'
                                          : !estimate.isValid
                                              ? 'Risk/reward cannot be calculated.'
                                              : null;
          final setupCanOpen = !saving && validationMessage == null;

          final accent =
              isLong ? const Color(0xFF12A28C) : Colors.redAccent;

          return FutureBuilder<PaperAccount?>(
            future: service.streamAccount().first,
            builder: (ctx, snap) {
              final account = snap.data;
              final canOpen = setupCanOpen &&
                  account != null &&
                  estimate.notional + estimate.entryFee <= account.cashBalance;

              return Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  16,
                  20,
                  MediaQuery.of(ctx).viewInsets.bottom + 32,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ── Drag handle ─────────────────────────────────────
                      Center(
                        child: Container(
                          width: 36, height: 4,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // ── Header: symbol + price ─────────────────────────
                      Row(
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(widget.stock.ticker,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                  )),
                              Row(children: [
                                Text('\$${livePrice.toStringAsFixed(2)}',
                                    style: const TextStyle(
                                        color: Colors.white70, fontSize: 14,
                                        fontWeight: FontWeight.w600)),
                                const SizedBox(width: 6),
                                const Icon(Icons.circle,
                                    size: 7, color: Colors.greenAccent),
                                const SizedBox(width: 3),
                                const Text('LIVE',
                                    style: TextStyle(
                                        color: Colors.greenAccent,
                                        fontSize: 10, fontWeight: FontWeight.w700)),
                              ]),
                            ],
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text('PAPER',
                                style: TextStyle(
                                    color: Colors.white38,
                                    fontSize: 10, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),

                      if (account == null) ...[
                        const SizedBox(height: 24),
                        const Text(
                          'Activate Paper Trading first.\nGo to Trade → Paper Trade tab.',
                          style: TextStyle(
                              color: Colors.white54, fontSize: 14, height: 1.5),
                        ),
                      ] else ...[
                        const SizedBox(height: 16),

                        // ── Direction: LONG / SHORT ─────────────────────
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(children: [
                            _TradeTab(
                              'LONG',
                              isLong,
                              const Color(0xFF12A28C),
                              () => setSheet(() {
                                isLong = true;
                                setDefaultLevels();
                                updateTicketDraft();
                                error = null;
                              }),
                            ),
                            _TradeTab(
                              'SHORT',
                              !isLong,
                              Colors.redAccent,
                              () => setSheet(() {
                                isLong = false;
                                setDefaultLevels();
                                updateTicketDraft();
                                error = null;
                              }),
                            ),
                          ]),
                        ),

                        // ── Direction subtitle ──────────────────────────
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            isLong
                                ? 'LONG — I think price will go up'
                                : 'SHORT — I think price will go down',
                            style: TextStyle(
                                color: accent.withValues(alpha: 0.8),
                                fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),

                        // ── Cash available ──────────────────────────────
                        _ContextBar(
                          label: 'Cash available',
                          value: '\$${account.cashBalance.toStringAsFixed(2)}',
                          sub: isLong
                              ? 'Max ${(account.cashBalance / (entry > 0 ? entry : 1)).toStringAsFixed(4)} shares'
                              : 'Margin reserve = entry × qty',
                        ),
                        const SizedBox(height: 14),

                        // ── Entry Price ─────────────────────────────────
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: plotOnChart,
                          activeColor: accent,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text(
                            'Plot on chart',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: const Text(
                            'Entry, TP, SL, risk and reward zones',
                            style: TextStyle(color: Colors.white38, fontSize: 11),
                          ),
                          onChanged: (value) {
                            setSheet(() {
                              plotOnChart = value ?? true;
                              updateTicketDraft();
                            });
                          },
                        ),
                        const SizedBox(height: 8),
                        _SheetLabel('Entry Price'),
                        const SizedBox(height: 4),
                        _PriceField(
                          controller: entryCtrl,
                          accent: accent,
                          hint: '0.00',
                          onChange: () {
                            updateTicketDraft();
                            setSheet(() => error = null);
                          },
                        ),
                        const SizedBox(height: 10),

                        // ── TP / SL mode toggle ─────────────────────────
                        Row(children: [
                          _SheetLabel('Take Profit / Stop Loss'),
                          const Spacer(),
                          _ModeChip(
                            '\$ Price',
                            !tpSlByPct,
                            () => setSheet(() {
                              tpSlByPct = false;
                              updateTicketDraft();
                              error = null;
                            }),
                          ),
                          const SizedBox(width: 6),
                          _ModeChip(
                            '% Move',
                            tpSlByPct,
                            () => setSheet(() {
                              tpSlByPct = true;
                              updateTicketDraft();
                              error = null;
                            }),
                          ),
                        ]),
                        const SizedBox(height: 8),

                        // ── TP / SL inputs ──────────────────────────────
                        if (tpSlByPct) ...[
                          // % mode
                          Row(children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'TP +% (${isLong ? 'profit ↑' : 'profit ↓'})',
                                    style: const TextStyle(
                                        color: Color(0xFF12A28C),
                                        fontSize: 11, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 4),
                                  _PriceField(
                                    controller: tpPctCtrl,
                                    accent: const Color(0xFF12A28C),
                                    hint: 'e.g. 5',
                                    suffix: '%',
                                    onChange: () {
                                      updateTicketDraft();
                                      setSheet(() => error = null);
                                    },
                                  ),
                                  if (tp > 0 && entry > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '→ \$${tp.toStringAsFixed(2)}',
                                        style: const TextStyle(
                                            color: Color(0xFF12A28C),
                                            fontSize: 11),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'SL -% (${isLong ? 'risk ↓' : 'risk ↑'})',
                                    style: const TextStyle(
                                        color: Colors.redAccent,
                                        fontSize: 11, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 4),
                                  _PriceField(
                                    controller: slPctCtrl,
                                    accent: Colors.redAccent,
                                    hint: 'e.g. 2',
                                    suffix: '%',
                                    onChange: () {
                                      updateTicketDraft();
                                      setSheet(() => error = null);
                                    },
                                  ),
                                  if (sl > 0 && entry > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '→ \$${sl.toStringAsFixed(2)}',
                                        style: const TextStyle(
                                            color: Colors.redAccent,
                                            fontSize: 11),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ]),
                          // Quick % presets
                          const SizedBox(height: 8),
                          Row(children: [
                            const Text('TP:', style: TextStyle(color: Colors.white38, fontSize: 11)),
                            const SizedBox(width: 6),
                            for (final p in [1, 2, 3, 5, 10]) ...[
                              _QuickBtn(
                                '$p%',
                                () {
                                  tpPctCtrl.text = '$p';
                                  updateTicketDraft();
                                  setSheet(() => error = null);
                                },
                              ),
                              const SizedBox(width: 4),
                            ],
                          ]),
                          const SizedBox(height: 4),
                          Row(children: [
                            const Text('SL:', style: TextStyle(color: Colors.white38, fontSize: 11)),
                            const SizedBox(width: 6),
                            for (final p in [1, 2, 3, 5, 10]) ...[
                              _QuickBtn(
                                '$p%',
                                () {
                                  slPctCtrl.text = '$p';
                                  updateTicketDraft();
                                  setSheet(() => error = null);
                                },
                              ),
                              const SizedBox(width: 4),
                            ],
                          ]),
                        ] else ...[
                          // $ price mode
                          Row(children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _SheetLabel(
                                      'Take Profit (${isLong ? 'above entry' : 'below entry'})'),
                                  const SizedBox(height: 4),
                                  _PriceField(
                                    controller: tpCtrl,
                                    accent: const Color(0xFF12A28C),
                                    hint: '0.00',
                                    onChange: () {
                                      updateTicketDraft();
                                      setSheet(() => error = null);
                                    },
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _SheetLabel(
                                      'Stop Loss (${isLong ? 'below entry' : 'above entry'})'),
                                  const SizedBox(height: 4),
                                  _PriceField(
                                    controller: slCtrl,
                                    accent: Colors.redAccent,
                                    hint: '0.00',
                                    onChange: () {
                                      updateTicketDraft();
                                      setSheet(() => error = null);
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ]),
                        ],
                        const SizedBox(height: 10),

                        // ── Position size ───────────────────────────────
                        Row(children: [
                          _ModeChip(
                            'By \$',
                            byDollars,
                            () => setSheet(() {
                              byDollars = true;
                              qtyCtrl.clear();
                              error = null;
                            }),
                          ),
                          const SizedBox(width: 8),
                          _ModeChip(
                            'By Shares',
                            !byDollars,
                            () => setSheet(() {
                              byDollars = false;
                              qtyCtrl.clear();
                              error = null;
                            }),
                          ),
                          const Spacer(),
                          if (rawQty > 0 && entry > 0)
                            Text(
                              byDollars
                                  ? '≈ ${shares.toStringAsFixed(4)} shares'
                                  : '≈ \$${dollarValue.toStringAsFixed(2)}',
                              style: const TextStyle(
                                  color: Colors.white38, fontSize: 12),
                            ),
                        ]),
                        const SizedBox(height: 6),
                        _SheetLabel('Position Size'),
                        const SizedBox(height: 4),
                        TextField(
                          controller: qtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 18,
                              fontWeight: FontWeight.w600),
                          onChanged: (_) {
                            updateTicketDraft();
                            setSheet(() => error = null);
                          },
                          decoration: InputDecoration(
                            prefixText: byDollars ? '\$ ' : '',
                            prefixStyle: const TextStyle(
                                color: Colors.white54, fontSize: 18),
                            suffixText: byDollars ? '' : ' shares',
                            suffixStyle: const TextStyle(
                                color: Colors.white38, fontSize: 13),
                            hintText: '0.00',
                            hintStyle: const TextStyle(
                                color: Colors.white24, fontSize: 18),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                  color: accent.withValues(alpha: 0.3)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide:
                                  BorderSide(color: accent, width: 2),
                            ),
                            filled: true,
                            fillColor: Colors.white.withValues(alpha: 0.05),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 14),
                          ),
                        ),

                        // ── Quick-fill buttons ──────────────────────────
                        const SizedBox(height: 8),
                        Row(children: [
                          for (final amt in [100, 500, 1000, 5000]) ...[
                            _QuickBtn(
                              '\$$amt',
                              () {
                                qtyCtrl.text = byDollars
                                    ? '$amt'
                                    : (entry > 0
                                        ? (amt / entry).toStringAsFixed(4)
                                        : '');
                                updateTicketDraft();
                                setSheet(() => error = null);
                              },
                            ),
                            const SizedBox(width: 6),
                          ],
                          _QuickBtn('Max', () {
                            final max = account.cashBalance;
                            qtyCtrl.text = byDollars
                                ? max.toStringAsFixed(2)
                                : (entry > 0
                                    ? (max / entry).toStringAsFixed(4)
                                    : '');
                            updateTicketDraft();
                            setSheet(() => error = null);
                          }),
                        ]),

                        // ── Preview panel ───────────────────────────────
                        if (potentialProfit != null &&
                            potentialLoss != null) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.white12),
                            ),
                            child: Column(
                              children: [
                                _SheetTaxRow(
                                  'Potential Profit (at TP)',
                                  '+\$${potentialProfit.toStringAsFixed(2)}',
                                  const Color(0xFF12A28C),
                                ),
                                const SizedBox(height: 4),
                                _SheetTaxRow(
                                  'Potential Loss (at SL)',
                                  '-\$${potentialLoss.toStringAsFixed(2)}',
                                  Colors.redAccent,
                                ),
                                const Divider(height: 10, color: Colors.white12),
                                _SheetTaxRow(
                                  'Risk / Reward',
                                  rrRatio != null
                                      ? '1 : ${rrRatio.toStringAsFixed(2)}'
                                      : '—',
                                  rrRatio != null && rrRatio >= 1
                                      ? const Color(0xFF12A28C)
                                      : Colors.orange,
                                  bold: true,
                                ),
                                const SizedBox(height: 4),
                                _SheetTaxRow(
                                  'Commission (0.3%)',
                                  '≈ -\$${((entry > 0 ? shares * entry : 0) * 0.003).toStringAsFixed(2)}',
                                  Colors.orange,
                                ),
                              ],
                            ),
                          ),
                        ],

                        // ── Error message ───────────────────────────────
                        if (error != null) ...[
                          const SizedBox(height: 8),
                          Text(error!,
                              style: const TextStyle(
                                  color: Colors.redAccent, fontSize: 12)),
                        ] else if (validationMessage != null) ...[
                          const SizedBox(height: 8),
                          Text(validationMessage,
                              style: const TextStyle(
                                  color: Colors.redAccent, fontSize: 12)),
                        ] else if (!canOpen) ...[
                          const SizedBox(height: 8),
                          const Text('Insufficient simulated cash for notional plus entry fee.',
                              style: TextStyle(
                                  color: Colors.redAccent, fontSize: 12)),
                        ],

                        // ── Confirm button ──────────────────────────────
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              backgroundColor: accent,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14)),
                              elevation: 0,
                            ),
                            onPressed: !canOpen
                                ? null
                                : () async {
                                    // ── Validate ────────────────────────
                                    final entryVal = double.tryParse(
                                            entryCtrl.text.trim()) ??
                                        0;
                                    final double tpVal;
                                    final double slVal;
                                    if (tpSlByPct) {
                                      final tpP = double.tryParse(
                                              tpPctCtrl.text.trim()) ??
                                          0;
                                      final slP = double.tryParse(
                                              slPctCtrl.text.trim()) ??
                                          0;
                                      tpVal = entryVal > 0 && tpP > 0
                                          ? entryVal *
                                              (isLong
                                                  ? (1 + tpP / 100)
                                                  : (1 - tpP / 100))
                                          : 0;
                                      slVal = entryVal > 0 && slP > 0
                                          ? entryVal *
                                              (isLong
                                                  ? (1 - slP / 100)
                                                  : (1 + slP / 100))
                                          : 0;
                                    } else {
                                      tpVal = double.tryParse(
                                              tpCtrl.text.trim()) ??
                                          0;
                                      slVal = double.tryParse(
                                              slCtrl.text.trim()) ??
                                          0;
                                    }
                                    final sharesVal = byDollars
                                        ? (entryVal > 0
                                            ? (double.tryParse(qtyCtrl.text.trim()) ??
                                                    0) /
                                                entryVal
                                            : 0.0)
                                        : (double.tryParse(
                                                qtyCtrl.text.trim()) ??
                                            0);

                                    if (entryVal <= 0) {
                                      setSheet(
                                          () => error = 'Enter a valid entry price.');
                                      return;
                                    }
                                    if (sharesVal <= 0) {
                                      setSheet(() =>
                                          error = 'Enter a position size.');
                                      return;
                                    }
                                    if (tpVal <= 0) {
                                      setSheet(() =>
                                          error = 'Enter a take profit price.');
                                      return;
                                    }
                                    if (slVal <= 0) {
                                      setSheet(() =>
                                          error = 'Enter a stop loss price.');
                                      return;
                                    }
                                    if (isLong) {
                                      if (tpVal <= entryVal) {
                                        setSheet(() => error =
                                            'Take profit must be above entry');
                                        return;
                                      }
                                      if (slVal >= entryVal) {
                                        setSheet(() => error =
                                            'Stop loss must be below entry');
                                        return;
                                      }
                                    } else {
                                      if (tpVal >= entryVal) {
                                        setSheet(() => error =
                                            'Take profit must be below entry');
                                        return;
                                      }
                                      if (slVal <= entryVal) {
                                        setSheet(() => error =
                                            'Stop loss must be above entry');
                                        return;
                                      }
                                    }
                                    final required = entryVal * sharesVal +
                                        PaperTradeCalculator.fee(entryVal * sharesVal);
                                    if (account.cashBalance < required) {
                                      setSheet(() => error =
                                          'Insufficient funds. Need \$${required.toStringAsFixed(2)}, '
                                          'have \$${account.cashBalance.toStringAsFixed(2)}.');
                                      return;
                                    }

                                    setSheet(() {
                                      saving = true;
                                      error = null;
                                    });

                                    final svc = ref.read(
                                        paperTradingServiceProvider)!;
                                    final err =
                                        await svc.openDirectionalTrade(
                                      symbol: widget.stock.ticker,
                                      name: widget.stock.name,
                                      direction: isLong ? 'LONG' : 'SHORT',
                                      entryPrice: entryVal,
                                      takeProfit: tpVal,
                                      stopLoss: slVal,
                                      quantity: sharesVal,
                                      assetType: isCryptoSymbol(widget.stock.ticker)
                                          ? 'crypto'
                                          : 'stock',
                                    );

                                    if (err != null) {
                                      setSheet(() {
                                        saving = false;
                                        error = err;
                                      });
                                    } else {
                                      if (ctx.mounted) Navigator.pop(ctx);
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              '${isLong ? 'LONG' : 'SHORT'} paper trade opened: '
                                              '${sharesVal.toStringAsFixed(4)} ${widget.stock.ticker} '
                                              '@ \$${entryVal.toStringAsFixed(2)}',
                                            ),
                                            backgroundColor: accent,
                                          ),
                                        );
                                      }
                                    }
                                  },
                            child: saving
                                ? const SizedBox(
                                    height: 22, width: 22,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.white))
                                : Text(
                                    isLong
                                        ? 'Open Long Paper Trade'
                                        : 'Open Short Paper Trade',
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 16)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    ).then((_) {
      if (mounted) setState(() => _ticketDraftZone = null);
      entryCtrl.dispose();
      tpCtrl.dispose();
      slCtrl.dispose();
      qtyCtrl.dispose();
      tpPctCtrl.dispose();
      slPctCtrl.dispose();
    });
  }

  String _getChartCoachingTip() {
    switch (_chartType) {
      case ChartType.candlestick:
        return 'Candlestick charts show the battle between buyers and sellers. Green candles = buyers won, red = sellers won.';
      case ChartType.line:
        return 'Line charts connect closing prices to show the clean trend without noise. Great for seeing the big picture.';
      case ChartType.area:
        return 'Area charts emphasize trend direction visually. The filled area helps you quickly identify bull vs bear markets.';
      default:
        return 'Bar charts show OHLC data like candlesticks but without filled bodies.';
    }
  }

  @override
  void dispose() {
    if (kDebugMode) {
      debugPrint('[ChartLifecycle] dispose symbol=${widget.stock.ticker}');
    }
    _technicalScrollController.dispose();
    _tabController.dispose();
    _candleSubscription?.cancel();
    _quoteSubscription?.cancel();
    _priceStreamSub?.cancel();
    _stockQuoteTimer?.cancel();
    _candleService.dispose();
    _quoteService.dispose();
    _chartController.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  // ── Phase 8: Analyst Graph methods ────────────────────────────────────────

  Future<void> _runDeepAnalysis() async {
    if (_analystLoading) return;
    setState(() {
      _analystLoading = true;
      _analystError = null;
      _analystResult = null;
    });

    final query = AnalystGraphService.defaultQueryFor(
      widget.stock.ticker,
      'technical',
    );
    final userId = ref.read(userIdProvider);
    final result = await _analystService.analyze(
      message: query,
      userId: userId,
    );

    if (!mounted) return;
    if (result.error != null) {
      setState(() {
        _analystLoading = false;
        _analystError = result.error;
      });
    } else {
      setState(() {
        _analystLoading = false;
        _analystResult = result;
      });
    }
  }

  Future<void> _toggleAudio(String relativeUrl) async {
    final url = _analystService.resolveAudioUrl(relativeUrl);
    if (_audioPlaying) {
      await _audioPlayer.pause();
      if (mounted) setState(() => _audioPlaying = false);
    } else {
      await _audioPlayer.play(UrlSource(url));
      if (mounted) setState(() => _audioPlaying = true);
      _audioPlayer.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _audioPlaying = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kDebugMode && _logBuildLifecycle) {
      debugPrint('[ChartLifecycle] build symbol=${widget.stock.ticker}');
    }
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    AsyncValue<EnhancedAIAnalysis>? analysisAsync;
    if (_analysisRequested) {
      analysisAsync = ref.watch(aiAnalysisProvider(widget.stock.ticker));
    }

    final currentUser = ref.watch(currentUserProvider);
    final isGuest = currentUser == null || currentUser.isAnonymous;

    // Live watchlist state — streams from Firestore for guests it's always false.
    final isWatchlisted =
        ref.watch(isInWatchlistProvider(widget.stock.ticker)).valueOrNull ??
        false;

    final displayPrice = _liveQuote?.price ?? widget.stock.price;
    final displayChange =
        _liveQuote?.changePercent ?? widget.stock.changePercent;
    // Use cached indicator values (computed in _computeIndicators, not here).
    // This avoids expensive O(N) recomputation on every frame.
    final rsiValues = _rsiValues;
    final macdData = _macdData;

    return Scaffold(
      backgroundColor: AppColors.bg,
      extendBodyBehindAppBar: false,
      appBar: AppBar(
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.stock.ticker,
              style: AppText.mono(
                16,
                color: AppColors.text,
                weight: FontWeight.w800,
              ),
            ),
            Text(
              widget.stock.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: AppColors.text3),
            ),
          ],
        ),
        centerTitle: false,
        backgroundColor: AppColors.bg2,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: Icon(
              _inPortfolio ? Icons.pie_chart : Icons.pie_chart_outline,
              color: _inPortfolio ? colorScheme.primary : Colors.white70,
            ),
            onPressed: _showAddToPortfolioSheet,
            tooltip: _inPortfolio
                ? 'In portfolio — tap to edit'
                : 'Add to portfolio',
          ),
          IconButton(
            icon: Icon(
              isWatchlisted ? Icons.bookmark : Icons.bookmark_border,
              color: isWatchlisted ? colorScheme.primary : Colors.white70,
            ),
            onPressed: _toggleWatchlist,
            tooltip: isWatchlisted
                ? 'Remove from watchlist'
                : 'Add to watchlist',
          ),
          const SizedBox(width: 8),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xF00B0E14), AppColors.bg],
            ),
            border: Border(
              top: BorderSide(color: AppColors.line2),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => _showPaperTradeSheet(startAsBuy: true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF12A28C),
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'LONG',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '\$${(_liveQuote?.price ?? widget.stock.price).toStringAsFixed(2)}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => _showPaperTradeSheet(startAsBuy: false),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.redAccent,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'SHORT',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '\$${(_liveQuote?.price ?? widget.stock.price).toStringAsFixed(2)}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0A111B), AppColors.bg2, AppColors.bg],
          ),
        ),
        child: Column(
          children: [
          // ── Decision Strip (pinned — always visible) ─────────────────────
          _DecisionStrip(
            isCrypto: widget.stock.isCrypto,
            price: displayPrice,
            changePercent: displayChange,
            signalAnalysis: _signalAnalysis,
            signalLoading: _signalLoading,
          ),

          // ── Data latency badge (stocks only) ─────────────────────────────
          if (!widget.stock.isCrypto)
            Container(
              color: Colors.transparent,
              padding: const EdgeInsets.only(left: 16, bottom: 6),
              child: const Row(
                children: [
                  Icon(Icons.access_time, size: 10, color: Color(0xFF8A95A3)),
                  SizedBox(width: 3),
                  Text(
                    'Market data ~15 min delayed',
                    style: TextStyle(color: Color(0xFF8A95A3), fontSize: 9.5),
                  ),
                ],
              ),
            ),

          // ── Tab bar ───────────────────────────────────────────────────────
          Container(
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.bg.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.line2),
            ),
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: AppColors.accentInk,
              unselectedLabelColor: AppColors.text3,
              labelStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
              unselectedLabelStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
              labelPadding: const EdgeInsets.symmetric(horizontal: 12),
              padding: EdgeInsets.zero,
              indicator: BoxDecoration(
                gradient: AppGradients.card,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.line2),
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              tabs: const [
                Tab(text: 'Overview'),
                Tab(text: 'Technical'),
                Tab(text: 'Fundamental'),
                Tab(text: 'Flow'),
                Tab(text: 'Analyst'), // Phase 8 — DeepSeek-R1 deep analysis
              ],
            ),
          ),

          // ── Tab content ───────────────────────────────────────────────────
          Expanded(
            child: TabBarView(
              controller: _tabController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _buildOverviewTab(isGuest, theme, colorScheme, analysisAsync),
                _buildTechnicalTab(isGuest, rsiValues, macdData),
                _buildFundamentalTab(
                  isGuest,
                  theme,
                  colorScheme,
                  analysisAsync,
                ),
                _buildFlowTab(),
                _buildAnalystTab(isGuest), // Phase 8
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TAB BUILDERS
  // ═══════════════════════════════════════════════════════════════════════════

  // ── Tab 0: Overview ─────────────────────────────────────────────────────
  // Scenario cards, price targets, coaching nudge, correlation sentiment.
  Widget _buildOverviewTab(
    bool isGuest,
    ThemeData theme,
    ColorScheme colorScheme,
    AsyncValue<EnhancedAIAnalysis>? analysisAsync,
  ) {
    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 8)),

        // Price range bar (open/high/low/close).
        // Always rendered — PriceHeroWidget shows "—" placeholders while
        // _marketRange is loading, so the card never disappears mid-session.
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _OverviewStatsPanel(
              stock: widget.stock,
              liveQuote: _liveQuote,
              marketRange: _marketRange,
            ),
          ),
        ),

        // Signal score bar (compact)
        SliverToBoxAdapter(
          child: GuestGate(
            feature: 'AI signal analysis',
            message:
                'Create a free account to unlock AI-powered signal analysis, '
                'Bull/Base/Bear scenarios, price targets, and coaching nudges.',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _SignalBadge(
                signalAnalysis: _signalAnalysis,
                isLoading: _signalLoading,
                onRefresh: _fetchSignalAnalysis,
              ),
            ),
          ),
        ),

        // Scenario Card (Bull / Base / Bear)
        if (!isGuest && _signalAnalysis?.scenarios != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: _ScenarioCard(scenarios: _signalAnalysis!.scenarios!),
            ),
          ),

        // Price prediction targets
        if (!isGuest && _signalAnalysis?.prediction != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: _PredictionCard(prediction: _signalAnalysis!.prediction!),
            ),
          ),

        // Coaching nudge
        if (!isGuest &&
            _signalAnalysis?.coachingNudge != null &&
            _signalAnalysis!.coachingNudge!.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: CoachingNudgeCard(
                nudge: _signalAnalysis!.coachingNudge!,
                onLearnMore: _signalAnalysis?.coachingLessonId != null
                    ? () {
                        final lesson = LessonRegistry.byId(
                          _signalAnalysis!.coachingLessonId!,
                        );
                        if (lesson != null && context.mounted) {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  GuidedLessonScreen(lesson: lesson),
                              fullscreenDialog: true,
                            ),
                          );
                        }
                      }
                    : null,
              ),
            ),
          ),

        // Correlation / news sentiment
        if (!isGuest && _signalAnalysis?.correlation != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: _CorrelationCard(
                correlation: _signalAnalysis!.correlation!,
              ),
            ),
          ),

        // Probabilistic Engine card (Phase 4 / gated Phase 8)
        if (!isGuest && _probabilisticData != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: SubscriptionGate(
                feature: 'Probabilistic Engine',
                description:
                    'Monte Carlo price fan, Value-at-Risk, and Bayesian price targets.',
                child: ProbabilisticCard(data: _probabilisticData!),
              ), // SubscriptionGate
            ),
          ),

        const SliverToBoxAdapter(child: SizedBox(height: 16)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _EducationalDisclaimer(),
          ),
        ),
        // Bottom clearance so the pinned BUY/SELL bar never overlaps cards.
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ],
    );
  }

  // ── Tab 1: Technical ────────────────────────────────────────────────────
  // Chart, timeframe, type, indicators, pattern card, technical highlights.
  Widget _buildTechnicalTab(
    bool isGuest,
    List<double?> rsiValues,
    Map<String, List<double?>> macdData,
  ) {
    return CustomScrollView(
      controller: _technicalScrollController,
      physics: _chartInteracting
          ? const NeverScrollableScrollPhysics()
          : const BouncingScrollPhysics(),
      slivers: [
        // Chart toolbar row (timeframe + type + indicators button)
        SliverToBoxAdapter(
          child: Container(
            color: Colors.transparent,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                SizedBox(
                  width: 80,
                  child: TimeframeSelector(
                    selectedTimeframe: _timeframe,
                    onChanged: _onTimeframeChanged,
                    isCrypto: isCryptoSymbol(widget.stock.ticker),
                    supportedTimeframes: _stockIntervalConfigs
                        .where((config) => config.supported)
                        .map((config) => config.uiInterval)
                        .toList(growable: false),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: ChartToolbar(
                      chartType: _chartType,
                      onChartTypeChanged: (t) {
                        setState(() {
                          _chartType = t;
                          _chartController.setChartType(t);
                        });
                      },
                      onSettingsTap: () => setState(
                        () => _showIndicatorPanel = !_showIndicatorPanel,
                      ),
                      onZoomReset: () => _chartController.resetZoom(),
                      showVWAP: _showVWAP,
                      onVwapToggle: () => setState(() => _showVWAP = !_showVWAP),
                      drawingMode: TradeDrawingMode.none,
                      onDrawingModeChanged: (mode) {
                        if (mode == TradeDrawingMode.long) {
                          _showPaperTradeSheet(startAsBuy: true);
                        } else if (mode == TradeDrawingMode.short) {
                          _showPaperTradeSheet(startAsBuy: false);
                        }
                      },
                      onDeepAiTap: isGuest
                          ? null
                          : () async {
                              final result = await showCrewAnalysisSheet(
                                context,
                                symbol: widget.stock.ticker,
                                userLevel: 'intermediate',
                              );
                              if (result != null && mounted) _fetchSignalAnalysis();
                            },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Indicator control panel — collapsed by default. Appears only when
        // the user taps the "Indicators" button in the toolbar above.
        if (_candles.isNotEmpty && _showIndicatorPanel)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: _IndicatorControlPanel(
                maType: _maType,
                showRSI: _showRSI,
                showMACD: _showMACD,
                showBollingerBands: _showBollingerBands,
                showVWAP: _showVWAP,
                srType: _srType,
                onRsi: () => setState(() => _showRSI = !_showRSI),
                onMacd: () => setState(() => _showMACD = !_showMACD),
                onSma: () => setState(() {
                  _maType = switch (_maType) {
                    MAType.sma => MAType.none,
                    MAType.both => MAType.ema,
                    MAType.ema => MAType.both,
                    MAType.none => MAType.sma,
                  };
                }),
                onEma: () => setState(() {
                  _maType = switch (_maType) {
                    MAType.ema => MAType.none,
                    MAType.both => MAType.sma,
                    MAType.sma => MAType.both,
                    MAType.none => MAType.ema,
                  };
                }),
                onBollinger: () => setState(
                  () => _showBollingerBands = !_showBollingerBands,
                ),
                onVwap: () => setState(() => _showVWAP = !_showVWAP),
                onSimpleSr: () => setState(
                  () => _srType =
                      _srType == SRType.simple ? SRType.none : SRType.simple,
                ),
                onPivot: () => setState(
                  () => _srType =
                      _srType == SRType.pivot ? SRType.none : SRType.pivot,
                ),
                onFib: () => setState(
                  () => _srType = _srType == SRType.fibonacci
                      ? SRType.none
                      : SRType.fibonacci,
                ),
              ),
            ),
          ),

        // Main chart
        SliverToBoxAdapter(
          child: Container(
            color: Colors.transparent,
            child: _hasError
                ? _buildErrorChart()
                : (_isLoading && _candles.isEmpty) || _candles.isEmpty
                ? _buildLoadingChart()
                : MarketChart(
                    key: ValueKey('${widget.stock.ticker}_$_timeframe'),
                    controller: _chartController,
                    overlays: _buildOverlays(
                      rsiValues: rsiValues,
                      macdLine: macdData['macd'] ?? const [],
                      signalLine: macdData['signal'] ?? const [],
                    ),
                    height: _chartHeight,
                    onPatternTap: _showChartPatternSheet,
                    rsiValues: rsiValues,
                    macdLine: macdData['macd'] ?? [],
                    signalLine: macdData['signal'] ?? [],
                    histogram: macdData['histogram'] ?? [],
                    showRSI: _showRSI,
                    showMACD: _showMACD,
                    onInteractionChanged: (active) =>
                        setState(() => _chartInteracting = active),
                    drawingMode: _drawingMode,
                    onTradeZonePlaced: (zone) {
                      setState(() {
                        _tradeZones.add(zone);
                        _drawingMode = TradeDrawingMode.none; // auto-exit after draw
                      });
                    },
                    onZoneHandleDrag: (id, handle, price) {
                      final idx = _tradeZones.indexWhere((z) => z.id == id);
                      if (idx == -1) return;
                      setState(() {
                        final z = _tradeZones[idx];
                        _tradeZones[idx] = z.copyWith(
                          entryPrice:  handle == 'entry'  ? price : null,
                          targetPrice: handle == 'target' ? price : null,
                          stopPrice:   handle == 'stop'   ? price : null,
                        );
                      });
                    },
                  ),
          ),
        ),

        const SliverToBoxAdapter(child: SizedBox(height: 16)),

        // Chart coaching tip
        if (_candles.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: CoachingTip(
                message: _getChartCoachingTip(),
                icon: Icons.lightbulb_outline,
              ),
            ),
          ),

        // Pattern card
        if (!isGuest && _signalAnalysis?.patterns != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: _PatternCard(patterns: _signalAnalysis!.patterns!),
            ),
          ),

        // Technical highlights
        if (widget.stock.technicalHighlights != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: _TechnicalHighlightsSection(
                highlights: widget.stock.technicalHighlights!,
              ),
            ),
          ),

        // Bottom clearance so the pinned BUY/SELL bar never overlaps cards.
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ],
    );
  }

  // ── Tab 2: Fundamental ──────────────────────────────────────────────────
  // Quick stat chips, full ratios, earnings chart, AI Claude analysis.
  Widget _buildFundamentalTab(
    bool isGuest,
    ThemeData theme,
    ColorScheme colorScheme,
    AsyncValue<EnhancedAIAnalysis>? analysisAsync,
  ) {
    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 12)),

        // Quick stat chips (P/E, EPS, ROE …)
        if (_fundamentals != null &&
            !widget.stock.isCrypto &&
            _fundamentals!.hasRatios)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _FundamentalQuickStats(fundamentals: _fundamentals!),
            ),
          ),

        // Full fundamentals card
        if (_fundamentals != null && _fundamentals!.hasRatios) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: FundamentalsCard(data: _fundamentals!),
            ),
          ),
        ],

        // Earnings chart
        if (_fundamentals != null && _fundamentals!.quarterlyEps.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: EarningsChart(quarters: _fundamentals!.quarterlyEps),
            ),
          ),

        // Claude AI analysis (gated CTA → result)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: !_analysisRequested
                ? _AnalyseCTACard(
                    onTap: () => setState(() => _analysisRequested = true),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.auto_awesome,
                            color: colorScheme.primary,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'AI Analysis',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.refresh, size: 18),
                            color: colorScheme.primary,
                            onPressed: () => ref.invalidate(
                              aiAnalysisProvider(widget.stock.ticker),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            color: Colors.white54,
                            onPressed: () =>
                                setState(() => _analysisRequested = false),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (analysisAsync != null)
                        analysisAsync.when(
                          loading: () => GlassCard(
                            padding: const EdgeInsets.symmetric(vertical: 36),
                            child: Column(
                              children: [
                                CircularProgressIndicator(
                                  color: colorScheme.primary,
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  'Claude is analysing ${widget.stock.ticker}…',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          error: (err, _) => GlassCard(
                            color: Colors.red.withValues(alpha: 0.08),
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              children: [
                                const Icon(
                                  Icons.error_outline,
                                  color: Colors.redAccent,
                                  size: 36,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  err.toString().replaceFirst(
                                    'Exception: ',
                                    '',
                                  ),
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: Colors.white70,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('Retry'),
                                  onPressed: () => ref.invalidate(
                                    aiAnalysisProvider(widget.stock.ticker),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          data: (analysis) => EnhancedAnalysisDisplay(
                            analysis: analysis,
                            onRefresh: () => ref.invalidate(
                              aiAnalysisProvider(widget.stock.ticker),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),

        // Bottom clearance so the pinned BUY/SELL bar never overlaps cards.
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ],
    );
  }

  // ── Tab 3: Flow ─────────────────────────────────────────────────────────
  // Market position gauge, money flow bars, order book depth.
  Widget _buildFlowTab() {
    return ColoredBox(
      color: AppColors.bg2,
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          const SliverToBoxAdapter(child: SizedBox(height: 12)),

          // Market position sentiment gauge
          if (_signalAnalysis != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: MarketPositionWidget(
                  signal: _signalAnalysis!,
                  currentPrice: _liveQuote?.price ?? widget.stock.price,
                ),
              ),
            ),

          // Money flow — candle-computed bars + optional backend CMF section
          if (_candles.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: MoneyFlowWidget(
                  candles: _candles,
                  isCrypto: widget.stock.isCrypto,
                  backendData: _moneyFlowData,
                ),
              ),
            ),

          // Order book depth
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: OrderBookWidget(
                symbol: widget.stock.ticker,
                isCrypto: widget.stock.isCrypto,
                currentPrice: _liveQuote?.price ?? widget.stock.price,
              ),
            ),
          ),

          // Options summary card (Phase 5) — graceful "unavailable" for crypto
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: OptionsCardWidget(
                symbol: widget.stock.ticker,
                isCrypto: widget.stock.isCrypto,
              ),
            ),
          ),

          // Bottom clearance so the pinned BUY/SELL bar never overlaps cards.
          const SliverToBoxAdapter(child: SizedBox(height: 140)),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildLoadingChart() => Container(
    height: 320,
    alignment: Alignment.center,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(
          'Loading chart data...',
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: Colors.white70),
        ),
      ],
    ),
  );

  Widget _buildErrorChart() => Container(
    height: 320,
    alignment: Alignment.center,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.error_outline,
          size: 64,
          color: Colors.redAccent.withValues(alpha: 0.7),
        ),
        const SizedBox(height: 16),
        Text(
          _errorMessage ?? 'Failed to load chart',
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: Colors.white70),
        ),
        const SizedBox(height: 16),
        ElevatedButton.icon(
          icon: const Icon(Icons.refresh),
          label: const Text('Retry'),
          onPressed: () {
            setState(() {
              _hasError = false;
              _errorMessage = null;
            });
            if (isCryptoSymbol(widget.stock.ticker)) {
              if (kDebugMode) {
                debugPrint('[FetchCallSite] source=manual_refresh target=crypto_stream');
              }
              _activeCryptoCandleKey = null;
              _subscribeToCandles(reason: 'manual_refresh');
            } else {
              if (kDebugMode) {
                debugPrint('[FetchCallSite] source=manual_refresh target=stock_candles');
              }
              unawaited(_fetchStockCandles(reason: 'manual_refresh'));
            }
          },
        ),
      ],
    ),
  );

  // ── Tab 5: Analyst — Phase 8 ──────────────────────────────────────────────
  // Full LangGraph pipeline: DeepSeek-R1 reasoning + Claude verification +
  // Cartesia TTS. Triggered by the "Run Deep Analysis" button.
  Widget _buildAnalystTab(bool isGuest) {
    if (isGuest) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline, color: Colors.white24, size: 48),
              SizedBox(height: 16),
              Text(
                'Deep Analysis requires an account',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 8),
              Text(
                'Sign up for free to run the full\nDeepSeek-R1 + Claude analyst pipeline.',
                style: TextStyle(
                  color: Colors.white38,
                  fontSize: 13,
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 16)),

        // ── CTA button (always shown until analysis runs) ─────────────────
        if (_analystResult == null && !_analystLoading)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _AnalystCtaCard(
                symbol: widget.stock.ticker,
                onTap: _runDeepAnalysis,
              ),
            ),
          ),

        // ── Loading state ─────────────────────────────────────────────────
        if (_analystLoading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: _AnalystLoadingIndicator(),
            ),
          ),

        // ── Error state ───────────────────────────────────────────────────
        if (_analystError != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _AnalystErrorCard(
                error: _analystError!,
                onRetry: _runDeepAnalysis,
              ),
            ),
          ),

        // ── Results ───────────────────────────────────────────────────────
        if (_analystResult != null) ...[
          // Verification warning banner
          if (_analystResult!.isVerificationWarning)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                child: _VerificationWarningBanner(
                  claims: _analystResult!.flaggedClaims,
                ),
              ),
            ),

          // Dean's Coach Response
          if (_analystResult!.hasCoachResponse)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: _DeanCoachCard(
                  coachText: _analystResult!.coachResponse!,
                  audioUrl: _analystResult!.audioUrl,
                  audioPlaying: _audioPlaying,
                  onAudioTap: _analystResult!.audioUrl != null
                      ? () => _toggleAudio(_analystResult!.audioUrl!)
                      : null,
                  analystService: _analystService,
                ),
              ),
            ),

          const SliverToBoxAdapter(child: SizedBox(height: 10)),

          // CoT Thinking card (collapsed by default)
          if (_analystResult!.hasThinking)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: CotThinkingCard(thinking: _analystResult!.cotThinking!),
              ),
            ),

          const SliverToBoxAdapter(child: SizedBox(height: 10)),

          // Scenario cards
          if (_analystResult!.scenarioCards != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _AnalystScenarioSection(
                  scenarios: _analystResult!.scenarioCards!,
                ),
              ),
            ),

          const SliverToBoxAdapter(child: SizedBox(height: 10)),

          // Run again button
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextButton.icon(
                icon: const Icon(
                  Icons.refresh,
                  size: 16,
                  color: Color(0xFF12A28C),
                ),
                label: const Text(
                  'Run again',
                  style: TextStyle(color: Color(0xFF12A28C), fontSize: 13),
                ),
                onPressed: _runDeepAnalysis,
              ),
            ),
          ),
        ],

        // Bottom clearance so the pinned BUY/SELL bar never overlaps cards.
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ],
    );
  }
}

// ─── Private helper widgets ──────────────────────────────────────────────────

/// Hero price display — large whole part, muted smaller decimal.
class _IndicatorToggle extends StatelessWidget {
  final String label;
  final bool active;
  final Color color;
  final VoidCallback onTap;
  const _IndicatorToggle({
    required this.label,
    required this.active,
    required this.color,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: active ? color.withValues(alpha: 0.15) : Colors.white10,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: active ? color.withValues(alpha: 0.5) : Colors.white12,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: active ? color : Colors.white38,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class _TradeTab extends StatelessWidget {
  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  const _TradeTab(this.label, this.selected, this.color, this.onTap);
  @override
  Widget build(BuildContext context) => Expanded(
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: selected ? color : Colors.white38,
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
      ),
    ),
  );
}

class _SheetTaxRow extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;
  final bool bold;
  const _SheetTaxRow(
    this.label,
    this.value,
    this.valueColor, {
    this.bold = false,
  });
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: TextStyle(
            color: Colors.white54,
            fontSize: 12,
            fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
          ),
        ),
      ),
      Text(
        value,
        style: TextStyle(
          color: valueColor,
          fontSize: 12,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
        ),
      ),
    ],
  );
}

class _ContextBar extends StatelessWidget {
  final String label;
  final String value;
  final String sub;
  const _ContextBar({
    required this.label,
    required this.value,
    required this.sub,
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        Text(
          '$label  ',
          style: const TextStyle(color: Colors.white38, fontSize: 12),
        ),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const Spacer(),
        Text(sub, style: const TextStyle(color: Colors.white38, fontSize: 11)),
      ],
    ),
  );
}

class _ModeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _ModeChip(this.label, this.selected, this.onTap);
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: selected
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: selected ? Colors.white38 : Colors.white12),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: selected ? Colors.white : Colors.white38,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class _QuickBtn extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _QuickBtn(this.label, this.onTap);
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

/// Small label text above a price field in the trade sheet.
class _SheetLabel extends StatelessWidget {
  final String text;
  const _SheetLabel(this.text);
  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
            color: Colors.white38, fontSize: 11, fontWeight: FontWeight.w600),
      );
}

/// A compact price input field used in the LONG/SHORT trade sheet.
/// Pass [suffix] (e.g. '%') to replace the default '\$' prefix with a suffix.
class _PriceField extends StatelessWidget {
  final TextEditingController controller;
  final Color accent;
  final String hint;
  final VoidCallback onChange;
  final String? suffix;
  const _PriceField({
    required this.controller,
    required this.accent,
    required this.hint,
    required this.onChange,
    this.suffix,
  });
  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: const TextStyle(
            color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
        onChanged: (_) => onChange(),
        decoration: InputDecoration(
          prefixText: suffix != null ? null : '\$ ',
          prefixStyle: const TextStyle(color: Colors.white54, fontSize: 15),
          suffixText: suffix,
          suffixStyle: const TextStyle(color: Colors.white54, fontSize: 15),
          hintText: hint,
          hintStyle: const TextStyle(color: Colors.white24, fontSize: 15),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: accent.withValues(alpha: 0.3)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: accent, width: 1.5),
          ),
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.05),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        ),
      );
}

class _AnalyseCTACard extends StatelessWidget {
  final VoidCallback onTap;
  const _AnalyseCTACard({required this.onTap});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return GlassCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.auto_awesome,
                  color: colorScheme.primary,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Analyse This Chart with AI',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Get Claude\'s take on sentiment, price targets, risk & key factors',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white60,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    colorScheme.primary,
                    colorScheme.primary.withValues(alpha: 0.75),
                  ],
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: onTap,
                icon: const Icon(Icons.psychology_outlined, size: 20),
                label: const Text(
                  'Analyse Now',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Forward-declarations for widgets that exist in the old screen and are reused as-is
// These are imported from private sections we copy here (they depend on nothing external)

class CoachingTip extends StatelessWidget {
  final String message;
  final IconData icon;
  const CoachingTip({super.key, required this.message, required this.icon});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassCard(
      color: theme.colorScheme.primary.withValues(alpha: 0.08),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(icon, color: theme.colorScheme.primary, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: Colors.white.withValues(alpha: 0.9),
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EducationalDisclaimer extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassCard(
      color: Colors.orange.withValues(alpha: 0.1),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          const Icon(
            Icons.school_outlined,
            color: Colors.orangeAccent,
            size: 24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Educational Resource',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Colors.orangeAccent,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'This information is for learning purposes only. Not financial advice.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TechnicalHighlightsSection extends StatelessWidget {
  final List<String> highlights;
  const _TechnicalHighlightsSection({required this.highlights});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.lightbulb_outline,
                color: theme.colorScheme.primary,
                size: 24,
              ),
              const SizedBox(width: 12),
              Text(
                'Technical Insights',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          ...highlights.map(
            (h) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      h,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.9),
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OverviewStatsPanel extends StatelessWidget {
  final StockSummary stock;
  final Quote? liveQuote;
  final MarketRange? marketRange;

  const _OverviewStatsPanel({
    required this.stock,
    required this.liveQuote,
    required this.marketRange,
  });

  @override
  Widget build(BuildContext context) {
    final r = marketRange;
    final currentPrice = liveQuote?.price ?? r?.currentPrice ?? stock.price;
    final open = r?.open;
    final dayHigh = r?.dayHigh;
    final dayLow = r?.dayLow;
    final volume = r?.volume?.toDouble();
    final week52Low = r?.yearLow;
    final week52High = r?.yearHigh;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF10151D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _OverviewValueColumn(
                  label: 'OPEN',
                  value: _money(open),
                ),
              ),
              Expanded(
                child: _OverviewValueColumn(
                  label: 'DAY HIGH',
                  value: _money(dayHigh),
                  valueColor: AppColors.upInk,
                  align: TextAlign.center,
                ),
              ),
              Expanded(
                child: _OverviewValueColumn(
                  label: 'DAY LOW',
                  value: _money(dayLow),
                  valueColor: AppColors.downInk,
                  align: TextAlign.right,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Daily range bar — day low → day high with a current-price marker.
          _RangeBar(
            label: 'DAY RANGE',
            low: dayLow,
            high: dayHigh,
            current: currentPrice,
          ),
          const SizedBox(height: 14),
          // 52-week range bar — year low → year high with a marker.
          _RangeBar(
            label: '52-WEEK RANGE',
            low: week52Low,
            high: week52High,
            current: currentPrice,
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: AppColors.line2),
          const SizedBox(height: 12),
          // Supporting stats — real fetched values only ("--" when missing).
          Row(
            children: [
              Expanded(
                child: _OverviewValueColumn(
                  label: '52W LOW',
                  value: _money(week52Low),
                ),
              ),
              Expanded(
                child: _OverviewValueColumn(
                  label: '52W HIGH',
                  value: _money(week52High),
                  align: TextAlign.center,
                ),
              ),
              Expanded(
                child: _OverviewValueColumn(
                  label: 'VOLUME',
                  value: _compact(volume),
                  align: TextAlign.right,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _money(double? value) {
    if (value == null || value <= 0) return '--';
    if (value >= 1000) return '\$${value.toStringAsFixed(2)}';
    if (value >= 1) return '\$${value.toStringAsFixed(2)}';
    return '\$${value.toStringAsFixed(4)}';
  }

  static String _compact(double? value) {
    if (value == null || value <= 0) return '--';
    if (value >= 1e12) return '${(value / 1e12).toStringAsFixed(2)}T';
    if (value >= 1e9) return '${(value / 1e9).toStringAsFixed(2)}B';
    if (value >= 1e6) return '${(value / 1e6).toStringAsFixed(2)}M';
    if (value >= 1e3) return '${(value / 1e3).toStringAsFixed(1)}K';
    return value.toStringAsFixed(0);
  }
}

class _OverviewValueColumn extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;
  final TextAlign align;

  const _OverviewValueColumn({
    required this.label,
    required this.value,
    this.valueColor = AppColors.text,
    this.align = TextAlign.left,
  });

  @override
  Widget build(BuildContext context) {
    final alignment = align == TextAlign.center
        ? Alignment.center
        : align == TextAlign.right
            ? Alignment.centerRight
            : Alignment.centerLeft;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          textAlign: align,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: AppColors.text4,
            letterSpacing: 0.5,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 7),
        Align(
          alignment: alignment,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              textAlign: align,
              style: AppText.mono(
                14,
                color: valueColor,
                weight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Horizontal range bar — renders [low] → [high] with a marker at [current].
/// Shows an inert empty track and "--" labels when values are missing.
class _RangeBar extends StatelessWidget {
  final String label;
  final double? low;
  final double? high;
  final double? current;

  const _RangeBar({
    required this.label,
    required this.low,
    required this.high,
    required this.current,
  });

  @override
  Widget build(BuildContext context) {
    final lo = low;
    final hi = high;
    final cur = current;
    final double? ratio = (lo != null &&
            hi != null &&
            lo > 0 &&
            hi > lo &&
            cur != null &&
            cur > 0)
        ? ((cur - lo) / (hi - lo)).clamp(0.0, 1.0)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: AppColors.text4,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 7),
        SizedBox(
          height: 12,
          child: LayoutBuilder(
            builder: (context, c) {
              final w = c.maxWidth;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    top: 4,
                    bottom: 4,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: const ColoredBox(
                        color: Color(0xFF2A3341),
                      ),
                    ),
                  ),
                  if (ratio != null)
                    Positioned(
                      left: 0,
                      top: 4,
                      bottom: 4,
                      width: (ratio * w).clamp(0.0, w),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: const ColoredBox(color: AppColors.upInk),
                      ),
                    ),
                  if (ratio != null)
                    Positioned(
                      left: (ratio * w - 4).clamp(0.0, w - 8),
                      top: 2,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0xFF10151D),
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Text(
              lo != null && lo > 0 ? _OverviewStatsPanel._money(lo) : '--',
              style: AppText.mono(
                11,
                color: AppColors.text2,
                weight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Text(
              hi != null && hi > 0 ? _OverviewStatsPanel._money(hi) : '--',
              style: AppText.mono(
                11,
                color: AppColors.text2,
                weight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _LiveStatePill extends StatelessWidget {
  final bool isCrypto;

  const _LiveStatePill({required this.isCrypto});

  @override
  Widget build(BuildContext context) {
    final label = isCrypto ? 'LIVE' : 'DELAYED';
    final color = isCrypto ? AppColors.upInk : AppColors.warn;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: AppText.mono(10, color: color, weight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _IndicatorControlPanel extends StatelessWidget {
  final MAType maType;
  final bool showRSI;
  final bool showMACD;
  final bool showBollingerBands;
  final bool showVWAP;
  final SRType srType;
  final VoidCallback onRsi;
  final VoidCallback onMacd;
  final VoidCallback onSma;
  final VoidCallback onEma;
  final VoidCallback onBollinger;
  final VoidCallback onVwap;
  final VoidCallback onSimpleSr;
  final VoidCallback onPivot;
  final VoidCallback onFib;

  const _IndicatorControlPanel({
    required this.maType,
    required this.showRSI,
    required this.showMACD,
    required this.showBollingerBands,
    required this.showVWAP,
    required this.srType,
    required this.onRsi,
    required this.onMacd,
    required this.onSma,
    required this.onEma,
    required this.onBollinger,
    required this.onVwap,
    required this.onSimpleSr,
    required this.onPivot,
    required this.onFib,
  });

  @override
  Widget build(BuildContext context) {
    final smaActive = maType == MAType.sma || maType == MAType.both;
    final emaActive = maType == MAType.ema || maType == MAType.both;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        gradient: AppGradients.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _IndicatorGroup(
            title: 'Subcharts',
            children: [
              _IndicatorToggle(
                label: 'RSI',
                active: showRSI,
                color: const Color(0xFF4CAF50),
                onTap: onRsi,
              ),
              _IndicatorToggle(
                label: 'MACD',
                active: showMACD,
                color: const Color(0xFFFFEB3B),
                onTap: onMacd,
              ),
            ],
          ),
          _IndicatorGroup(
            title: 'Moving averages',
            children: [
              _IndicatorToggle(label: 'SMA 20', active: smaActive, color: const Color(0xFFFFEB3B), onTap: onSma),
              _IndicatorToggle(label: 'SMA 50', active: smaActive, color: const Color(0xFFFF9800), onTap: onSma),
              _IndicatorToggle(label: 'SMA 200', active: smaActive, color: const Color(0xFFE91E63), onTap: onSma),
              _IndicatorToggle(label: 'EMA 12', active: emaActive, color: const Color(0xFF00BCD4), onTap: onEma),
              _IndicatorToggle(label: 'EMA 26', active: emaActive, color: const Color(0xFF9C27B0), onTap: onEma),
              _IndicatorToggle(label: 'EMA 50', active: emaActive, color: const Color(0xFF4CAF50), onTap: onEma),
            ],
          ),
          _IndicatorGroup(
            title: 'Volatility',
            children: [
              _IndicatorToggle(label: 'Bollinger Bands', active: showBollingerBands, color: const Color(0xFF64B5F6), onTap: onBollinger),
              _IndicatorToggle(label: 'VWAP', active: showVWAP, color: const Color(0xFF2196F3), onTap: onVwap),
            ],
          ),
          _IndicatorGroup(
            title: 'Support / resistance',
            bottom: false,
            children: [
              _IndicatorToggle(label: 'Support', active: srType == SRType.simple, color: AppColors.upInk, onTap: onSimpleSr),
              _IndicatorToggle(label: 'Resistance', active: srType == SRType.simple, color: AppColors.downInk, onTap: onSimpleSr),
              _IndicatorToggle(label: 'Pivot Points', active: srType == SRType.pivot, color: AppColors.warn, onTap: onPivot),
              _IndicatorToggle(label: 'Fibonacci', active: srType == SRType.fibonacci, color: const Color(0xFFC084FC), onTap: onFib),
            ],
          ),
        ],
      ),
    );
  }
}

class _IndicatorGroup extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final bool bottom;

  const _IndicatorGroup({
    required this.title,
    required this.children,
    this.bottom = true,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: bottom ? 9 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title.toUpperCase(), style: AppText.caps(color: AppColors.text4)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: children),
        ],
      ),
    );
  }
}

class _DecisionStrip extends StatelessWidget {
  final bool isCrypto;
  final double price;
  final double changePercent;
  final SignalAnalysis? signalAnalysis;
  final bool signalLoading;

  const _DecisionStrip({
    required this.isCrypto,
    required this.price,
    required this.changePercent,
    required this.signalAnalysis,
    required this.signalLoading,
  });

  @override
  Widget build(BuildContext context) {
    final isPositive = changePercent >= 0;
    final changeColor = isPositive
        ? const Color(0xFF2ECC9A)
        : const Color(0xFFFF5C5C);
    final changeSign = isPositive ? '+' : '';

    // Derive signal display values
    final label = signalAnalysis?.signalLabel ?? '';
    final score = signalAnalysis?.compositeScore ?? 0.0;
    final (pillText, pillFg, pillBg) = _pillStyle(label, signalLoading);

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 20,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Row 1: price + signal pill ──────────────────────────────────
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Price
              Text(
                '\$${price.toStringAsFixed(price >= 1000
                    ? 2
                    : price >= 10
                    ? 2
                    : 4)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(width: 10),
              _LiveStatePill(isCrypto: isCrypto),
              const SizedBox(width: 8),
              // % change badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: changeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '$changeSign${changePercent.toStringAsFixed(2)}%',
                  style: TextStyle(
                    color: changeColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Spacer(),
              // AI signal pill
              if (signalLoading)
                Container(
                  width: 88,
                  height: 26,
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(20),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: pillBg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: pillFg,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        pillText,
                        style: TextStyle(
                          color: pillFg,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),

          // ── Row 2: score bar (only when loaded) ─────────────────────────
          if (!signalLoading && signalAnalysis != null) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: (score.clamp(-1.0, 1.0) + 1.0) / 2.0,
                minHeight: 2,
                backgroundColor: Colors.white10,
                valueColor: AlwaysStoppedAnimation(
                  score >= 0
                      ? const Color(0xFF2ECC9A)
                      : const Color(0xFFFF5C5C),
                ),
              ),
            ),
          ],

          if (signalLoading) ...[
            const SizedBox(height: 8),
            Container(
              height: 10,
              width: 220,
              decoration: BoxDecoration(
                color: Colors.white10,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Returns (pillText, foreground color, background color) for the signal label.
  static (String, Color, Color) _pillStyle(String label, bool loading) {
    if (loading) return ('…', Colors.white38, Colors.white10);
    final u = label.toUpperCase();
    if (u == 'STRONG_BUY') {
      return ('STRONG BUY', const Color(0xFF12A28C), const Color(0x2012A28C));
    }
    if (u == 'BUY') {
      return ('BUY', const Color(0xFF2ECC9A), const Color(0x2000E676));
    }
    if (u == 'STRONG_SELL') {
      return ('STRONG SELL', const Color(0xFFFF5C5C), const Color(0x20F44336));
    }
    if (u == 'SELL') {
      return ('SELL', const Color(0xFFFF7070), const Color(0x20EF5350));
    }
    return ('NEUTRAL', const Color(0xFFF5A623), const Color(0x26F5A623));
  }
}

// ── Signal Engine Badge & skeleton ───────────────────────────────────────────

class _SignalBadge extends StatelessWidget {
  final SignalAnalysis? signalAnalysis;
  final bool isLoading;
  final VoidCallback onRefresh;
  const _SignalBadge({
    required this.signalAnalysis,
    required this.isLoading,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    if (isLoading) return const _SignalSkeleton();
    if (signalAnalysis == null) {
      return GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.wifi_off, color: Colors.white24, size: 16),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Signal Engine unavailable',
                style: TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
            GestureDetector(
              onTap: onRefresh,
              child: const Text(
                'Retry',
                style: TextStyle(
                  color: Color(0xFF12A28C),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final sa = signalAnalysis!;
    final label = sa.signalLabel;
    final score = sa.compositeScore;
    final (labelColor, labelBg) = _labelColors(label);
    final scoreBarColor = score >= 0
        ? const Color(0xFF12A28C)
        : Colors.redAccent;

    return GlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: labelBg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  signalDisplayLabel(label),
                  style: TextStyle(
                    color: labelColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Score: ${score >= 0 ? "+" : ""}${score.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: (score + 1.0) / 2.0,
                        backgroundColor: Colors.white12,
                        valueColor: AlwaysStoppedAnimation(scoreBarColor),
                        minHeight: 5,
                      ),
                    ),
                  ],
                ),
              ),
              GestureDetector(
                onTap: onRefresh,
                child: const Icon(
                  Icons.refresh,
                  size: 16,
                  color: Colors.white24,
                ),
              ),
            ],
          ),
          if (sa.signals.candlestick.pattern != null ||
              sa.signals.indicators.rsiValue != null) ...[
            const SizedBox(height: 10),
            const Divider(height: 1, color: Colors.white12),
            const SizedBox(height: 8),
            Row(
              children: [
                if (sa.signals.candlestick.pattern != null) ...[
                  const Text('🕯', style: TextStyle(fontSize: 12)),
                  const SizedBox(width: 4),
                  Text(
                    sa.signals.candlestick.pattern!,
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                  const SizedBox(width: 12),
                ],
                Text(
                  'RSI ${sa.signals.indicators.rsiValue?.toStringAsFixed(1) ?? '--'}',
                  style: const TextStyle(color: Colors.white38, fontSize: 11),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  (Color, Color) _labelColors(String label) {
    final lower = label.toLowerCase();
    if (lower.contains('strong_buy') || lower.contains('strong buy')) {
      return (const Color(0xFF12A28C), const Color(0x2012A28C));
    }
    if (lower.contains('buy'))
      return (Colors.greenAccent, const Color(0x2000E676));
    if (lower.contains('strong_sell') || lower.contains('strong sell')) {
      return (Colors.red, const Color(0x20F44336));
    }
    if (lower.contains('sell'))
      return (Colors.redAccent, const Color(0x20EF5350));
    if (lower.contains('neutral'))
      return (const Color(0xFFF5A623), const Color(0x26F5A623));
    return (Colors.white70, Colors.white10);
  }
}

class _SignalSkeleton extends StatelessWidget {
  const _SignalSkeleton();
  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 80,
            height: 24,
            decoration: BoxDecoration(
              color: Colors.white12,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 8,
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Prediction + Correlation + Pattern cards (delegated from signal analysis) ─

class _ScenarioCard extends StatelessWidget {
  final Scenarios scenarios;
  const _ScenarioCard({required this.scenarios});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.bar_chart, color: cs.primary, size: 18),
              const SizedBox(width: 8),
              Text(
                'Scenarios',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Simulated signal scenarios - not financial advice',
            style: TextStyle(color: Colors.white38, fontSize: 10.5),
          ),
          const SizedBox(height: 12),
          _ScenarioRow(
            label: 'Bull',
            color: const Color(0xFF26A69A),
            scenario: scenarios.bull,
          ),
          const SizedBox(height: 8),
          _ScenarioRow(
            label: 'Base',
            color: cs.primary,
            scenario: scenarios.base,
          ),
          const SizedBox(height: 8),
          _ScenarioRow(
            label: 'Bear',
            color: const Color(0xFFEF5350),
            scenario: scenarios.bear,
          ),
        ],
      ),
    );
  }
}

class _ScenarioRow extends StatelessWidget {
  final String label;
  final Color color;
  final ScenarioCase scenario;

  const _ScenarioRow({
    required this.label,
    required this.color,
    required this.scenario,
  });

  @override
  Widget build(BuildContext context) {
    final pct = scenario.probability.clamp(0, 100);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: 36,
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: pct / 100.0,
                  backgroundColor: color.withValues(alpha: 0.12),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    color.withValues(alpha: 0.75),
                  ),
                  minHeight: 6,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$pct%',
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '\$${scenario.priceTarget.toStringAsFixed(2)}',
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Padding(
          padding: const EdgeInsets.only(left: 44),
          child: Text(
            scenario.thesis,
            style: const TextStyle(color: Colors.white38, fontSize: 10),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _PredictionCard extends StatelessWidget {
  final PredictionResult prediction;
  const _PredictionCard({required this.prediction});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.track_changes, color: cs.primary, size: 18),
              const SizedBox(width: 8),
              Text(
                'Price Target',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${(prediction.probability * 100).toStringAsFixed(0)}% confidence',
                  style: TextStyle(
                    color: cs.primary,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _PriceColumn('Low', prediction.priceTargetLow, Colors.redAccent),
              _PriceColumn('Target', prediction.priceTargetBase, cs.primary),
              _PriceColumn(
                'High',
                prediction.priceTargetHigh,
                Colors.greenAccent,
              ),
            ],
          ),
          ...[
            const SizedBox(height: 10),
            const Divider(height: 1, color: Colors.white12),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(
                  Icons.shield_outlined,
                  size: 14,
                  color: Colors.orange,
                ),
                const SizedBox(width: 6),
                Text(
                  'Stop Loss: \$${prediction.stopLossSuggestion.toStringAsFixed(2)}',
                  style: const TextStyle(color: Colors.orange, fontSize: 12),
                ),
                const SizedBox(width: 12),
                Text(
                  'R/R: ${prediction.riskRewardRatio.toStringAsFixed(1)}x',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ],
          // Backtest row (Phase B) — shown only when data is available
          if (prediction.backtestWinRate != null) ...[
            const SizedBox(height: 8),
            const Divider(height: 1, color: Colors.white12),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.history, size: 13, color: Colors.white38),
                const SizedBox(width: 6),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: 'Historical: ',
                          style: const TextStyle(
                            color: Colors.white38,
                            fontSize: 11,
                          ),
                        ),
                        TextSpan(
                          text:
                              '${(prediction.backtestWinRate! * 100).toStringAsFixed(0)}% win rate',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (prediction.backtestAvgGainPct != null)
                          TextSpan(
                            text:
                                ', avg ${prediction.backtestAvgGainPct!.toStringAsFixed(1)}% move',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                            ),
                          ),
                        if (prediction.backtestSampleCount != null)
                          TextSpan(
                            text:
                                ' (${prediction.backtestSampleCount} instances)',
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 10,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PriceColumn extends StatelessWidget {
  final String label;
  final double price;
  final Color color;
  const _PriceColumn(this.label, this.price, this.color);
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white38, fontSize: 11),
        ),
        const SizedBox(height: 4),
        Text(
          '\$${price.toStringAsFixed(2)}',
          style: TextStyle(
            color: color,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _CorrelationCard extends StatelessWidget {
  final CorrelationResult correlation;
  const _CorrelationCard({required this.correlation});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sentimentColor = correlation.newsSentimentScore > 0.2
        ? Colors.greenAccent
        : correlation.newsSentimentScore < -0.2
        ? Colors.redAccent
        : Colors.white70;
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.bubble_chart,
                color: theme.colorScheme.primary,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                'Correlation Analysis',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: sentimentColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  correlation.sentimentLabel,
                  style: TextStyle(
                    color: sentimentColor,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            correlation.scenarioDescription,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              height: 1.5,
            ),
          ),
          if (correlation.topHeadlines.isNotEmpty) ...[
            const SizedBox(height: 8),
            ...correlation.topHeadlines
                .take(2)
                .map(
                  (h) => Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '• ',
                          style: TextStyle(color: Colors.white38, fontSize: 11),
                        ),
                        Expanded(
                          child: Text(
                            h,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          ],
        ],
      ),
    );
  }
}

class _PatternCard extends StatelessWidget {
  final PatternScanResult patterns;
  const _PatternCard({required this.patterns});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (patterns.patterns.isEmpty && patterns.supportResistance.isEmpty)
      return const SizedBox.shrink();
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.pattern, color: theme.colorScheme.primary, size: 18),
              const SizedBox(width: 8),
              Text(
                'Detected Patterns',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                '${patterns.patterns.length} pattern${patterns.patterns.length == 1 ? '' : 's'}',
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ],
          ),
          if (patterns.patterns.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: patterns.patterns.take(4).map((p) {
                final color = p.signal == 'BULLISH'
                    ? Colors.greenAccent
                    : p.signal == 'BEARISH'
                    ? Colors.redAccent
                    : Colors.white54;
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: color.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    p.displayName,
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          if (patterns.supportResistance.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Divider(height: 1, color: Colors.white12),
            const SizedBox(height: 8),
            Text(
              'S/R Levels',
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: patterns.supportResistance.take(4).map((sr) {
                final isSupport = sr.type == 'SUPPORT';
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: (isSupport ? Colors.green : Colors.red).withValues(
                      alpha: 0.1,
                    ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '\$${sr.price.toStringAsFixed(2)}',
                    style: TextStyle(
                      color: isSupport ? Colors.greenAccent : Colors.redAccent,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }
}

class _FundamentalQuickStats extends StatelessWidget {
  final FundamentalData fundamentals;
  const _FundamentalQuickStats({required this.fundamentals});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ratios = <String, String>{};
    if (fundamentals.pe != null)
      ratios['P/E'] = fundamentals.pe!.toStringAsFixed(1);
    if (fundamentals.ps != null)
      ratios['P/S'] = fundamentals.ps!.toStringAsFixed(2);
    if (fundamentals.ttmEps != null)
      ratios['EPS'] = '\$${fundamentals.ttmEps!.toStringAsFixed(2)}';
    if (fundamentals.roe != null)
      ratios['ROE'] = '${fundamentals.roe!.toStringAsFixed(1)}%';
    if (ratios.isEmpty) return const SizedBox.shrink();
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: ratios.entries
            .map(
              (e) => Column(
                children: [
                  Text(
                    e.key,
                    style: const TextStyle(color: Colors.white38, fontSize: 10),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    e.value,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            )
            .toList(),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Phase 8 — Analyst Graph private widgets
// ═══════════════════════════════════════════════════════════════════════════

/// CTA card shown before the user has run deep analysis.
class _AnalystCtaCard extends StatelessWidget {
  final String symbol;
  final VoidCallback onTap;
  const _AnalystCtaCard({required this.symbol, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFF12A28C).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.biotech,
                  color: Color(0xFF12A28C),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Deep Analysis',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'DeepSeek-R1 · Claude Sonnet · Cartesia TTS',
                      style: TextStyle(color: Colors.white38, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'Runs the full 5-node LangGraph pipeline:\n'
            '• Intent classification (Mistral 7B)\n'
            '• Real-time market data & technicals\n'
            '• Deep reasoning (DeepSeek-R1 14B)\n'
            '• Fact verification (Claude Sonnet)\n'
            '• Voice synthesis (Cartesia TTS)',
            style: TextStyle(
              color: Colors.white54,
              fontSize: 12.5,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '⏱  ~60–90 seconds',
            style: TextStyle(color: Colors.white38, fontSize: 11),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              icon: const Icon(
                Icons.play_arrow_rounded,
                size: 20,
                color: Colors.white,
              ),
              label: Text(
                'Run Deep Analysis on $symbol',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF12A28C),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 0,
              ),
              onPressed: onTap,
            ),
          ),
        ],
      ),
    );
  }
}

/// Animated loading indicator shown during the ~90 s analysis window.
class _AnalystLoadingIndicator extends StatefulWidget {
  const _AnalystLoadingIndicator();
  @override
  State<_AnalystLoadingIndicator> createState() =>
      _AnalystLoadingIndicatorState();
}

class _AnalystLoadingIndicatorState extends State<_AnalystLoadingIndicator> {
  static const _steps = [
    'Classifying intent…',
    'Fetching market data…',
    'DeepSeek-R1 reasoning…',
    'Verifying with Claude…',
    'Synthesising response…',
  ];
  int _step = 0;

  @override
  void initState() {
    super.initState();
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 14));
      if (!mounted) return false;
      setState(() => _step = (_step + 1).clamp(0, _steps.length - 1));
      return _step < _steps.length - 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(
          width: 44,
          height: 44,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF12A28C)),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          _steps[_step],
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Step ${_step + 1} of ${_steps.length}',
          style: const TextStyle(color: Colors.white38, fontSize: 12),
        ),
      ],
    );
  }
}

/// Error card shown when the analyst pipeline fails.
class _AnalystErrorCard extends StatelessWidget {
  final String error;
  final VoidCallback onRetry;
  const _AnalystErrorCard({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.error_outline, color: Colors.redAccent, size: 18),
              SizedBox(width: 8),
              Text(
                'Analysis Failed',
                style: TextStyle(
                  color: Colors.redAccent,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            error,
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 12,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          TextButton.icon(
            icon: const Icon(Icons.refresh, size: 16, color: Color(0xFF12A28C)),
            label: const Text(
              'Try again',
              style: TextStyle(color: Color(0xFF12A28C)),
            ),
            onPressed: onRetry,
          ),
        ],
      ),
    );
  }
}

/// Yellow warning banner shown when Claude's verification flagged the analysis.
class _VerificationWarningBanner extends StatelessWidget {
  final List<String> claims;
  const _VerificationWarningBanner({required this.claims});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 16),
              SizedBox(width: 6),
              Text(
                '⚠️ Analysis flagged for review',
                style: TextStyle(
                  color: Colors.orange,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (claims.isNotEmpty) ...[
            const SizedBox(height: 6),
            ...claims.map(
              (c) => Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '• $c',
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 11,
                    height: 1.4,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Dean's coach response card — 3–4 sentence verdict with optional audio button.
class _DeanCoachCard extends StatelessWidget {
  final String coachText;
  final String? audioUrl;
  final bool audioPlaying;
  final VoidCallback? onAudioTap;
  final AnalystGraphService analystService;

  const _DeanCoachCard({
    required this.coachText,
    this.audioUrl,
    required this.audioPlaying,
    required this.analystService,
    this.onAudioTap,
  });

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFF12A28C).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.record_voice_over,
                  color: Color(0xFF12A28C),
                  size: 16,
                ),
              ),
              const SizedBox(width: 10),
              const Text(
                'Dean',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF12A28C).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'AI Coach',
                  style: TextStyle(
                    color: Color(0xFF12A28C),
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Coach text inside AI block
          Container(
            decoration: const BoxDecoration(
              border: Border(
                left: BorderSide(color: Color(0xFF12A28C), width: 2),
              ),
            ),
            padding: const EdgeInsets.only(left: 12),
            child: Text(
              coachText,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                height: 1.6,
              ),
            ),
          ),
          // Audio button (shown only when Cartesia URL is present)
          if (audioUrl != null) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: Colors.white10),
            const SizedBox(height: 10),
            GestureDetector(
              onTap: onAudioTap,
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFF12A28C).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(17),
                    ),
                    child: Icon(
                      audioPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: const Color(0xFF12A28C),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    audioPlaying ? 'Playing…' : 'Play voice summary',
                    style: const TextStyle(
                      color: Color(0xFF12A28C),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Bull / Base / Bear scenario cards from the analyst synthesis node.
class _AnalystScenarioSection extends StatelessWidget {
  final AnalystScenarios scenarios;
  const _AnalystScenarioSection({required this.scenarios});

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.bar_chart, color: Color(0xFF12A28C), size: 18),
              SizedBox(width: 8),
              Text(
                'Scenarios',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Simulated signal scenarios - not financial advice',
            style: TextStyle(color: Colors.white38, fontSize: 10.5),
          ),
          const SizedBox(height: 14),
          _AnalystScenarioRow(
            label: 'BULL',
            color: const Color(0xFF26A69A),
            card: scenarios.bull,
          ),
          const SizedBox(height: 10),
          _AnalystScenarioRow(
            label: 'BASE',
            color: const Color(0xFF12A28C),
            card: scenarios.base,
          ),
          const SizedBox(height: 10),
          _AnalystScenarioRow(
            label: 'BEAR',
            color: const Color(0xFFEF5350),
            card: scenarios.bear,
          ),
        ],
      ),
    );
  }
}

class _AnalystScenarioRow extends StatelessWidget {
  final String label;
  final Color color;
  final AnalystScenarioCard card;

  const _AnalystScenarioRow({
    required this.label,
    required this.color,
    required this.card,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Spacer(),
              if (card.probability.isNotEmpty)
                Text(
                  card.probability,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (card.target.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  card.target,
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
            ],
          ),
          if (card.trigger.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              card.trigger,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
