import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/api_config.dart';
import '../models/quote.dart';
import '../utils/backend_http.dart';

abstract class QuoteService {
  Stream<Map<String, Quote>> streamQuotes(Set<String> symbols);
  void dispose();
}

class MockQuoteService implements QuoteService {
  final _random = Random();
  final Map<String, Quote> _baseQuotes = {
    'AAPL': const Quote(symbol: 'AAPL', price: 187.97, changePercent: 0.60),
    'BHP': const Quote(symbol: 'BHP', price: 45.84, changePercent: -0.49),
    'BTC': const Quote(symbol: 'BTC', price: 42148.47, changePercent: -0.39),
  };

  @override
  Stream<Map<String, Quote>> streamQuotes(Set<String> symbols) async* {
    while (true) {
      final quotes = <String, Quote>{};
      for (final symbol in symbols) {
        final base = _baseQuotes[symbol];
        if (base != null) {
          final priceFluctuation = (_random.nextDouble() - 0.5) * 2.0;
          final changeFluctuation = (_random.nextDouble() - 0.5) * 0.5;
          quotes[symbol] = Quote(
            symbol: symbol,
            price: base.price + priceFluctuation,
            changePercent: base.changePercent + changeFluctuation,
          );
        }
      }
      yield quotes;
      await Future.delayed(const Duration(seconds: 2));
    }
  }

  @override
  void dispose() {}
}

/// Polls Yahoo Finance for real stock quotes every 30 seconds.
class YahooQuoteService implements QuoteService {
  static const _baseUrl = 'https://query1.finance.yahoo.com/v7/finance/quote';
  static const _pollInterval = Duration(seconds: 30);
  static const _symbolOverrides = {
    'BRK.B': 'BRK-B',
    'BF.B': 'BF-B',
  };

  StreamController<Map<String, Quote>>? _controller;
  Timer? _timer;
  Set<String> _symbols = {};

  @override
  Stream<Map<String, Quote>> streamQuotes(Set<String> symbols) {
    _symbols = symbols.map(_normalizeSymbol).toSet();
    _controller = StreamController<Map<String, Quote>>.broadcast(
      onListen: () {
        _fetchAndEmit();
        _timer = Timer.periodic(_pollInterval, (_) => _fetchAndEmit());
      },
      onCancel: () {
        _timer?.cancel();
        _timer = null;
      },
    );
    return _controller!.stream;
  }

  Future<void> _fetchAndEmit() async {
    if (_symbols.isEmpty) return;
    try {
      final requestedSymbols = _symbols.toList()..sort();
      final yahooSymbols = requestedSymbols.map(_toYahooSymbol).toSet().toList()
        ..sort();
      dev.log(
        '[YahooQuote] requested=${requestedSymbols.join(',')} '
        'mapped=${yahooSymbols.join(',')}',
        name: 'Quotes',
      );

      final symbolList = yahooSymbols.join(',');
      final uri = Uri.parse(
          '$_baseUrl?symbols=$symbolList&fields=regularMarketPrice,regularMarketChangePercent');
      final response = await http
          .get(uri, headers: {'User-Agent': 'Mozilla/5.0'})
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return;

      final body = jsonDecode(response.body);
      final results = body['quoteResponse']?['result'] as List<dynamic>?;
      if (results == null) return;

      final quotes = <String, Quote>{};
      for (final r in results) {
        final yahooSymbol = _normalizeSymbol(r['symbol'] as String? ?? '');
        final price = (r['regularMarketPrice'] as num?)?.toDouble() ?? 0.0;
        final change =
            (r['regularMarketChangePercent'] as num?)?.toDouble() ?? 0.0;
        final appSymbol = _fromYahooSymbol(yahooSymbol);
        if (appSymbol.isNotEmpty && price > 0) {
          quotes[appSymbol] =
              Quote(symbol: appSymbol, price: price, changePercent: change);
        }
      }
      if (quotes.isNotEmpty) {
        dev.log(
          '[YahooQuote] payload=${quotes.entries.map((e) => '${e.key}:${e.value.price.toStringAsFixed(2)}').join(', ')}',
          name: 'Quotes',
        );
        _controller?.add(quotes);
      }
    } catch (_) {
      // Network errors are non-fatal; next poll will retry
    }
  }

  String _normalizeSymbol(String symbol) => symbol.trim().toUpperCase();

  String _toYahooSymbol(String symbol) {
    final normalized = _normalizeSymbol(symbol);
    return _symbolOverrides[normalized] ?? normalized;
  }

  String _fromYahooSymbol(String symbol) {
    final normalized = _normalizeSymbol(symbol);
    for (final entry in _symbolOverrides.entries) {
      if (entry.value == normalized) return entry.key;
    }
    return normalized;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller?.close();
  }
}

class BinanceQuoteService implements QuoteService {
  static const _baseUrl = 'wss://stream.binance.com:9443/stream';
  static const _symbolMapping = {
    'BTC': 'BTCUSDT',
    'ETH': 'ETHUSDT',
    'SOL': 'SOLUSDT',
    'BNB': 'BNBUSDT',
    'ADA': 'ADAUSDT',
    'XRP': 'XRPUSDT',
    'XLM': 'XLMUSDT',
    'DOGE': 'DOGEUSDT',
  };

  WebSocketChannel? _channel;
  StreamController<Map<String, Quote>>? _controller;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  Set<String> _activeSymbols = {};
  final Map<String, Quote> _quoteCache = {};
  bool _disposed = false;

  @override
  Stream<Map<String, Quote>> streamQuotes(Set<String> symbols) {
    _activeSymbols = symbols;
    _controller = StreamController<Map<String, Quote>>.broadcast(
      onListen: () => _connect(),
      onCancel: () => _disconnect(),
    );
    return _controller!.stream;
  }

  void _connect() {
    try {
      final binanceSymbols = _activeSymbols
          .where((s) => _symbolMapping.containsKey(s))
          .map((s) => _symbolMapping[s]!.toLowerCase())
          .toList();

      if (binanceSymbols.isEmpty) return;

      final streams = binanceSymbols.map((s) => '$s@ticker').join('/');
      final uri = Uri.parse('$_baseUrl?streams=$streams');

      _channel = WebSocketChannel.connect(uri);
      _reconnectAttempts = 0;

      // Catch DNS / TCP handshake errors surfaced on the ready future
      // (web_socket_channel ≥ 3.x) before they become unhandled exceptions.
      _channel!.ready.then((_) {}, onError: (Object e) {
        if (_disposed) return;
        _scheduleReconnect();
      });

      _channel!.stream.listen(
        (message) {
          if (_disposed) return;
          try {
            _handleMessage(message);
          } catch (e) {
            // Ignore parse errors
          }
        },
        onError: (_) { if (!_disposed) _scheduleReconnect(); },
        onDone: ()  { if (!_disposed) _scheduleReconnect(); },
        cancelOnError: false,
      );
    } catch (e) {
      if (!_disposed) _scheduleReconnect();
    }
  }

  void _handleMessage(dynamic message) {
    final data = jsonDecode(message as String);

    if (data is Map && data['data'] != null) {
      final ticker = data['data'];
      final binanceSymbol = (ticker['s'] as String).toUpperCase();

      final displaySymbol = _symbolMapping.entries
          .firstWhere(
            (e) => e.value == binanceSymbol,
            orElse: () => const MapEntry('', ''),
          )
          .key;

      if (displaySymbol.isEmpty) return;

      final price = double.tryParse(ticker['c'] ?? '0') ?? 0.0;
      final changePercent = double.tryParse(ticker['P'] ?? '0') ?? 0.0;

      final quote = Quote(
        symbol: displaySymbol,
        price: price,
        changePercent: changePercent,
      );

      _quoteCache[displaySymbol] = quote;
      _controller?.add(Map.from(_quoteCache));
    }
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _reconnectTimer?.cancel();

    final delaySeconds = min(pow(2, _reconnectAttempts).toInt(), 30);
    _reconnectAttempts++;

    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      if (_disposed) return;
      _disconnect();
      _connect();
    });
  }

  void _disconnect() {
    try { _channel?.sink.close(); } catch (_) {}
    _channel = null;
    _quoteCache.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _disconnect();
    _controller?.close();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// BackendQuoteService — primary data source for all market quotes.
//
// Routes ALL symbols (stocks + crypto) through the Python backend's batch
// endpoint.  The backend fans out to the best available provider:
//   Crypto  → Binance REST (free, reliable)
//   Stocks  → Polygon → Finnhub → Alpha Vantage → yfinance
//
// Client-side fallback: any crypto symbol the backend misses is fetched
// directly from Binance REST so BTC/ETH never show "Quote unavailable".
//
// No Firebase auth required — /api/market/quotes is a public endpoint.
// Response: [{"symbol":"AAPL","price":175.43,"change_percent":1.24}, ...]
// ─────────────────────────────────────────────────────────────────────────────
class BackendQuoteService implements QuoteService {
  // Reduced from 30 s → 20 s so prices refresh faster.
  static const _pollInterval = Duration(seconds: 20);

  static const _cryptoBases = {
    'BTC', 'ETH', 'SOL', 'BNB', 'ADA', 'XRP', 'DOGE',
    'DOT', 'MATIC', 'AVAX', 'LINK', 'LTC', 'XLM',
  };

  StreamController<Map<String, Quote>>? _controller;
  Timer? _timer;
  Set<String> _symbols = {};

  static bool _isCrypto(String s) =>
      _cryptoBases.contains(s.trim().toUpperCase());

  @override
  Stream<Map<String, Quote>> streamQuotes(Set<String> symbols) {
    _symbols = Set.unmodifiable(symbols);
    _timer?.cancel();
    _controller?.close();
    _controller = StreamController<Map<String, Quote>>.broadcast(
      onListen: () {
        _fetchAndEmit(); // immediate first fetch
        _timer = Timer.periodic(_pollInterval, (_) => _fetchAndEmit());
      },
      onCancel: () {
        _timer?.cancel();
        _timer = null;
      },
    );
    return _controller!.stream;
  }

  Future<void> _fetchAndEmit() async {
    if (_symbols.isEmpty) return;
    try {
      final symbolList = _symbols.join(',');
      dev.log('[BackendQuote] fetching: $symbolList', name: 'Quotes');

      final response = await BackendHttp.get(
        '/api/market/quotes?symbols=$symbolList',
        timeout: const Duration(seconds: 12),
      );

      final quotes = <String, Quote>{};

      if (response != null && response.statusCode == 200) {
        final body = jsonDecode(response.body) as List<dynamic>;
        for (final item in body) {
          final symbol =
              ((item['symbol'] as String?) ?? '').trim().toUpperCase();
          final price = (item['price'] as num?)?.toDouble() ?? 0.0;
          final changePct =
              (item['change_percent'] as num?)?.toDouble() ?? 0.0;
          if (symbol.isNotEmpty && price > 0) {
            quotes[symbol] =
                Quote(symbol: symbol, price: price, changePercent: changePct);
          }
        }
        dev.log(
          '[BackendQuote] ${quotes.length} quotes from backend',
          name: 'Quotes',
        );
      } else {
        dev.log('[BackendQuote] HTTP ${response?.statusCode ?? 'null'} — trying Binance fallback',
            name: 'Quotes');
      }

      // ── Client-side Binance fallback for any unresolved crypto ──────────
      final missingCrypto = _symbols
          .where((s) => _isCrypto(s) && !quotes.containsKey(s.toUpperCase()))
          .toList();
      if (missingCrypto.isNotEmpty) {
        dev.log('[BackendQuote] Binance fallback for: $missingCrypto',
            name: 'Quotes');
        final binanceQuotes = await _fetchBinanceDirect(missingCrypto);
        quotes.addAll(binanceQuotes);
      }

      if (quotes.isNotEmpty) {
        dev.log(
          '[BackendQuote] emitting ${quotes.length}: '
          '${quotes.entries.map((e) => '${e.key}:\$${e.value.price.toStringAsFixed(2)}').join(', ')}',
          name: 'Quotes',
        );
        _controller?.add(quotes);
      } else {
        dev.log('[BackendQuote] no quotes resolved for: $symbolList',
            name: 'Quotes');
      }
    } catch (e) {
      dev.log('[BackendQuote] error: $e', name: 'Quotes');
      // Non-fatal — try Binance fallback for crypto at minimum
      try {
        final cryptoSymbols =
            _symbols.where(_isCrypto).toList();
        if (cryptoSymbols.isNotEmpty) {
          final binanceQuotes = await _fetchBinanceDirect(cryptoSymbols);
          if (binanceQuotes.isNotEmpty) _controller?.add(binanceQuotes);
        }
      } catch (_) {}
    }
  }

  /// Direct Binance REST call for crypto symbols — no backend required.
  /// Returns results typically within 1–2 seconds.
  static const _binanceMap = {
    'BTC': 'BTCUSDT', 'ETH': 'ETHUSDT', 'SOL': 'SOLUSDT',
    'BNB': 'BNBUSDT', 'ADA': 'ADAUSDT', 'XRP': 'XRPUSDT',
    'DOGE': 'DOGEUSDT', 'DOT': 'DOTUSDT', 'MATIC': 'MATICUSDT',
    'AVAX': 'AVAXUSDT', 'LINK': 'LINKUSDT', 'LTC': 'LTCUSDT',
    'XLM': 'XLMUSDT',
  };

  Future<Map<String, Quote>> _fetchBinanceDirect(
      List<String> symbols) async {
    try {
      final pairs = symbols
          .where((s) => _binanceMap.containsKey(s.toUpperCase()))
          .map((s) => '"${_binanceMap[s.toUpperCase()]!}"')
          .join(',');
      if (pairs.isEmpty) return {};

      final uri = Uri.parse(
        'https://api.binance.com/api/v3/ticker/24hr?symbols=[$pairs]',
      );
      final resp = await http
          .get(uri)
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return {};

      final list = jsonDecode(resp.body) as List<dynamic>;
      final reverseMap = {
        for (final e in _binanceMap.entries) e.value: e.key
      };
      final quotes = <String, Quote>{};
      for (final t in list) {
        final pair = t['symbol'] as String? ?? '';
        final symbol = reverseMap[pair];
        if (symbol == null) continue;
        final price =
            double.tryParse(t['lastPrice'] as String? ?? '') ?? 0.0;
        final change =
            double.tryParse(t['priceChangePercent'] as String? ?? '') ?? 0.0;
        if (price > 0) {
          quotes[symbol] =
              Quote(symbol: symbol, price: price, changePercent: change);
        }
      }
      return quotes;
    } catch (_) {
      return {};
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller?.close();
  }
}
