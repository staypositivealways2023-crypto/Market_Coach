import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/candle.dart';

class BinanceCandleService {
  static const _wsBaseUrl = 'wss://stream.binance.com:9443/stream';
  static const _restBaseUrl = 'https://api.binance.com/api/v3/klines';

  static const _symbolMapping = {
    'BTC': 'BTCUSDT',
    'ETH': 'ETHUSDT',
    'SOL': 'SOLUSDT',
    'BNB': 'BNBUSDT',
    'ADA': 'ADAUSDT',
    'XRP': 'XRPUSDT',
    'XLM': 'XLMUSDT',
  };

  static const _maxCandles = 500; // raised to handle 1Y+ crypto requests

  WebSocketChannel? _channel;

  final Map<String, StreamController<List<Candle>>> _controllers = {};
  final Map<String, List<Candle>> _candleHistory = {};

  // Track active streams as keys: "BTC-1m", "BTC-5m", etc.
  final Set<String> _activeKeys = {};

  // Prevent duplicate REST seed calls for same key
  final Set<String> _seedingKeys = {};

  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;

  // Set true before an intentional disconnect so that the WS onDone handler
  // does not schedule a spurious reconnect while a controlled resubscription
  // is already in flight.
  bool _intentionalClose = false;

  // Set true permanently once dispose() is called. Guards every async callback
  // so nothing can schedule a reconnect or add to a controller after teardown.
  bool _disposed = false;

  String _toBinanceInterval(String interval) {
    switch (interval) {
      case '1wk':
        return '1w';
      case '1mo':
        return '1M';
      default:
        return interval;
    }
  }

  Stream<List<Candle>> streamCandles(
    String symbol, {
    String interval = '1m',
    int limit = 365,
  }) {
    final providerInterval = _toBinanceInterval(interval);
    final key = '$symbol-$providerInterval';

    if (!_controllers.containsKey(key)) {
      _controllers[key] = StreamController<List<Candle>>.broadcast(
        onListen: () async {
          _activeKeys.add(key);

          // Seed history immediately (REST) so chart renders instantly
          await _seedHistoryIfNeeded(symbol, providerInterval, limit: limit);

          // Then connect websocket for live updates
          _reconnect();
        },
        onCancel: () {
          _activeKeys.remove(key);
          _controllers.remove(key);
          _candleHistory.remove(key);
          _seedingKeys.remove(key);

          if (_activeKeys.isEmpty) {
            // Cancel any pending reconnect before closing — prevents a stale
            // timer from reopening the socket after the caller resubscribes.
            _intentionalClose = true;
            _reconnectTimer?.cancel();
            _reconnectTimer = null;
            _disconnect();
            _intentionalClose = false;
          } else {
            _reconnect();
          }
        },
      );

      _candleHistory[key] = <Candle>[];
    }

    return _controllers[key]!.stream;
  }

  Future<void> _seedHistoryIfNeeded(
    String symbol,
    String interval, {
    int limit = 365,
  }) async {
    final key = '$symbol-$interval';
    if (_seedingKeys.contains(key)) return;
    _seedingKeys.add(key);

    final fetchLimit = limit.clamp(1, _maxCandles);

    try {
      final mapped = _symbolMapping[symbol];
      if (mapped == null) return;

      final uri = Uri.parse(
        '$_restBaseUrl?symbol=$mapped&interval=$interval&limit=$fetchLimit',
      );
      if (kDebugMode) {
        debugPrint(
          '[FetchCallSite] source=binance_rest_seed symbol=$symbol interval=$interval limit=$fetchLimit',
        );
      }
      _log('Seeding candles symbol=$symbol interval=$interval via REST: $uri');

      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) {
        _log('REST seed failed (${res.statusCode}): ${res.body}');
        return;
      }

      final decoded = jsonDecode(res.body);
      if (decoded is! List) return;

      final candles = <Candle>[];
      for (final row in decoded) {
        // Binance kline REST row format:
        // [ openTime, open, high, low, close, volume, closeTime, ... ]
        if (row is List && row.length >= 6) {
          final openTime = row[0] as int;
          final open = double.tryParse('${row[1]}') ?? 0.0;
          final high = double.tryParse('${row[2]}') ?? 0.0;
          final low = double.tryParse('${row[3]}') ?? 0.0;
          final close = double.tryParse('${row[4]}') ?? 0.0;
          final volume = double.tryParse('${row[5]}') ?? 0.0;

          candles.add(
            Candle(
              time: DateTime.fromMillisecondsSinceEpoch(openTime),
              open: open,
              high: high,
              low: low,
              close: close,
              volume: volume,
            ),
          );
        }
      }

      if (candles.isEmpty) return;

      // Save + emit immediately
      _candleHistory[key] = candles.take(fetchLimit).toList();
      _controllers[key]?.add(List<Candle>.from(_candleHistory[key]!));

      _log('Seeded ${candles.length} candles for $symbol $interval');
    } catch (e) {
      _log('REST seed error: $e');
    } finally {
      // keep _seedingKeys entry to avoid reseeding repeatedly
    }
  }

  void _reconnect() {
    _intentionalClose = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _disconnect();
    _intentionalClose = false;
    _connect();
  }

  void _connect() {
    try {
      if (_activeKeys.isEmpty) return;

      final streams = _activeKeys
          .map((key) {
            final parts = key.split('-'); // ["BTC", "1m"]
            if (parts.length != 2) return null;

            final symbol = parts[0];
            final interval = parts[1];

            final mapped = _symbolMapping[symbol];
            if (mapped == null) return null;

            return '${mapped.toLowerCase()}@kline_$interval';
          })
          .whereType<String>()
          .join('/');

      if (streams.isEmpty) return;

      _log('Connecting to Binance WS...');
      final uri = Uri.parse('$_wsBaseUrl?streams=$streams');
      _channel = WebSocketChannel.connect(uri);

      _reconnectAttempts = 0;
      _reconnectTimer?.cancel();
      _reconnectTimer = null;

      _log('Connected. Streaming: $streams');

      // In web_socket_channel ≥ 3.x the TCP/DNS handshake error surfaces on
      // the `ready` Future rather than the stream. We must handle it here to
      // prevent an unhandled exception crash when Binance is unreachable.
      // Guard on _disposed so a late-firing future can't revive a dead service.
      _channel!.ready.then((_) {}, onError: (Object e) {
        if (_disposed || _intentionalClose) return;
        _log('WS ready error (connection failed): $e');
        _scheduleReconnect();
      });

      _channel!.stream.listen(
        (message) {
          if (_disposed) return;
          try {
            _handleMessage(message);
          } catch (e) {
            _log('WS parse error: $e');
          }
        },
        onError: (Object e) {
          if (_disposed || _intentionalClose) return;
          _log('WS stream error: $e');
          _scheduleReconnect();
        },
        onDone: () {
          if (_disposed || _intentionalClose) return;
          _scheduleReconnect();
        },
        cancelOnError: false,
      );
    } catch (e) {
      _log('WS connection error: $e');
      _scheduleReconnect();
    }
  }

  void _handleMessage(dynamic message) {
    final data = jsonDecode(message as String);
    if (data is! Map || data['data'] == null) return;

    final klineData = data['data'];
    final k = klineData['k'];
    if (k == null) return;

    final binanceSymbol = (k['s'] as String).toUpperCase();
    final interval = k['i'] as String;

    final displaySymbol = _symbolMapping.entries
        .firstWhere(
          (e) => e.value == binanceSymbol,
          orElse: () => const MapEntry('', ''),
        )
        .key;

    if (displaySymbol.isEmpty) return;

    final key = '$displaySymbol-$interval';
    if (!_controllers.containsKey(key)) return;

    final candle = Candle(
      time: DateTime.fromMillisecondsSinceEpoch(k['t'] as int),
      open: double.tryParse('${k['o']}') ?? 0.0,
      high: double.tryParse('${k['h']}') ?? 0.0,
      low: double.tryParse('${k['l']}') ?? 0.0,
      close: double.tryParse('${k['c']}') ?? 0.0,
      volume: double.tryParse('${k['v']}') ?? 0.0,
    );

    final history = _candleHistory[key] ?? <Candle>[];
    final isClosed = k['x'] as bool;

    var appendedNewCandle = false;

    // Update last candle if same openTime, else append
    if (history.isNotEmpty &&
        history.last.time.millisecondsSinceEpoch ==
            candle.time.millisecondsSinceEpoch) {
      history[history.length - 1] = candle;
    } else {
      appendedNewCandle = true;
      history.add(candle);
      if (history.length > _maxCandles) history.removeAt(0);
    }

    if (isClosed) {
      _log(
        '$displaySymbol ($interval) candle closed: ${candle.close.toStringAsFixed(2)}',
      );
    }

    _candleHistory[key] = history;
    if (appendedNewCandle || isClosed) {
      _controllers[key]?.add(List<Candle>.from(history));
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _intentionalClose) return;
    _reconnectTimer?.cancel();

    final delaySeconds = min(pow(2, _reconnectAttempts).toInt(), 30);
    _reconnectAttempts++;

    _log('Reconnecting in ${delaySeconds}s (attempt $_reconnectAttempts)');
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      if (_disposed) return;
      _disconnect();
      _connect();
    });
  }

  void _disconnect() {
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  void dispose() {
    _log('Disposing candle service');
    // Set flags FIRST so any in-flight async callbacks (ready.then, onError,
    // onDone, timer callbacks) see _disposed = true and bail immediately,
    // preventing spurious reconnects or adds to closed StreamControllers.
    _disposed = true;
    _intentionalClose = true;

    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _disconnect();

    for (final controller in _controllers.values) {
      controller.close();
    }
    _controllers.clear();
    _candleHistory.clear();
    _activeKeys.clear();
    _seedingKeys.clear();
  }

  void _log(String msg) {
    if (kDebugMode) debugPrint('[BinanceCandleService] $msg');
  }
}

/// Fetches historical OHLCV candles from Yahoo Finance for stocks.
/// Returns a one-shot Future (no live streaming — stocks use polling if needed).
class YahooFinanceCandleService {
  static const _base = 'https://query2.finance.yahoo.com/v8/finance/chart';

  /// [interval]: 1d, 1wk, 1mo   [range]: 1mo, 3mo, 6mo, 1y, 2y
  Future<List<Candle>> fetchCandles(
    String symbol, {
    String interval = '1d',
    String range = '3mo',
  }) async {
    try {
      const baseIntervalMap = {'2h': '1h', '4h': '1h', '12h': '1h'};
      const aggregateHours = {'2h': 2, '4h': 4, '12h': 12};
      final yahooInterval = baseIntervalMap[interval] ?? interval;
      final uri = Uri.parse(
        '$_base/$symbol?interval=$yahooInterval&range=$range&includePrePost=false',
      );

      final res = await http
          .get(
            uri,
            headers: {
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
              'Accept': 'application/json',
              'Accept-Language': 'en-US,en;q=0.9',
              'Origin': 'https://finance.yahoo.com',
              'Referer': 'https://finance.yahoo.com/',
            },
          )
          .timeout(const Duration(seconds: 6));

      if (res.statusCode != 200) {
        if (kDebugMode) {
          debugPrint('[YahooCandle] HTTP ${res.statusCode} for $symbol');
          debugPrint(
            '[YahooCandle] Body: ${res.body.substring(0, min(200, res.body.length))}',
          );
        }
        return [];
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final result =
          (data['chart']['result'] as List?)?.first as Map<String, dynamic>?;
      if (result == null) return [];

      final timestamps = (result['timestamp'] as List?)?.cast<int>() ?? [];
      final quote =
          (result['indicators']['quote'] as List?)?.first
              as Map<String, dynamic>?;
      if (quote == null || timestamps.isEmpty) return [];

      final opens = (quote['open'] as List?)?.cast<num?>() ?? [];
      final highs = (quote['high'] as List?)?.cast<num?>() ?? [];
      final lows = (quote['low'] as List?)?.cast<num?>() ?? [];
      final closes = (quote['close'] as List?)?.cast<num?>() ?? [];
      final volumes = (quote['volume'] as List?)?.cast<num?>() ?? [];

      final candles = <Candle>[];
      for (var i = 0; i < timestamps.length; i++) {
        final c = closes.length > i ? closes[i] : null;
        if (c == null) continue; // skip null rows
        candles.add(
          Candle(
            time: DateTime.fromMillisecondsSinceEpoch(timestamps[i] * 1000),
            open:
                (opens.length > i ? opens[i]?.toDouble() : null) ??
                c.toDouble(),
            high:
                (highs.length > i ? highs[i]?.toDouble() : null) ??
                c.toDouble(),
            low: (lows.length > i ? lows[i]?.toDouble() : null) ?? c.toDouble(),
            close: c.toDouble(),
            volume: (volumes.length > i ? volumes[i]?.toDouble() : null) ?? 0,
          ),
        );
      }

      if (kDebugMode) {
        debugPrint('[YahooCandle] $symbol: ${candles.length} candles');
      }
      final hours = aggregateHours[interval];
      if (hours != null) {
        return _aggregateHourly(candles, hours);
      }
      return candles;
    } catch (e) {
      if (kDebugMode) debugPrint('[YahooCandle] error: $e');
      return [];
    }
  }

  List<Candle> _aggregateHourly(List<Candle> candles, int hours) {
    if (hours <= 1 || candles.isEmpty) return candles;

    final buckets = <DateTime, List<Candle>>{};
    for (final candle in candles) {
      final time = DateTime(
        candle.time.year,
        candle.time.month,
        candle.time.day,
        (candle.time.hour ~/ hours) * hours,
      );
      buckets.putIfAbsent(time, () => <Candle>[]).add(candle);
    }

    final starts = buckets.keys.toList()..sort();
    return starts.map((start) {
      final bucket = buckets[start]!..sort((a, b) => a.time.compareTo(b.time));
      return Candle(
        time: start,
        open: bucket.first.open,
        high: bucket.map((c) => c.high).reduce(max),
        low: bucket.map((c) => c.low).reduce(min),
        close: bucket.last.close,
        volume: bucket.fold<double>(0, (sum, c) => sum + c.volume),
      );
    }).toList();
  }
}
