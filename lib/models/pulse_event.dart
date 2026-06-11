import 'package:cloud_firestore/cloud_firestore.dart';

/// A single pulse event written by the backend watchlist_pulse_worker.
class PulseEvent {
  final String eventId;
  final String eventType; // price_move | signal_flip | rsi_extreme | macd_cross | pattern
  final String severity; // critical | high | medium | low
  final String title;
  final String body;
  final String? fromValue;
  final String? toValue;
  final double price;
  final DateTime createdAt;
  final bool seen;

  const PulseEvent({
    required this.eventId,
    required this.eventType,
    required this.severity,
    required this.title,
    required this.body,
    this.fromValue,
    this.toValue,
    required this.price,
    required this.createdAt,
    required this.seen,
  });

  factory PulseEvent.fromMap(Map<String, dynamic> map) {
    return PulseEvent(
      eventId: map['event_id'] as String? ?? '',
      eventType: map['event_type'] as String? ?? '',
      severity: map['severity'] as String? ?? 'low',
      title: map['title'] as String? ?? '',
      body: map['body'] as String? ?? '',
      fromValue: map['from_value'] as String?,
      toValue: map['to_value'] as String?,
      price: _toDouble(map['price']),
      createdAt: _parseTs(map['created_at']) ?? DateTime.now(),
      seen: map['seen'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toMap() => {
        'event_id': eventId,
        'event_type': eventType,
        'severity': severity,
        'title': title,
        'body': body,
        'from_value': fromValue,
        'to_value': toValue,
        'price': price,
        'created_at': createdAt.toIso8601String(),
        'seen': seen,
      };

  PulseEvent copyWith({bool? seen}) => PulseEvent(
        eventId: eventId,
        eventType: eventType,
        severity: severity,
        title: title,
        body: body,
        fromValue: fromValue,
        toValue: toValue,
        price: price,
        createdAt: createdAt,
        seen: seen ?? this.seen,
      );

  static double _toDouble(dynamic v) =>
      v == null ? 0.0 : double.tryParse(v.toString()) ?? 0.0;

  static DateTime? _parseTs(dynamic v) {
    if (v == null) return null;
    if (v is Timestamp) return v.toDate();
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
    if (v is String) return DateTime.tryParse(v);
    return null;
  }
}

/// Aggregated pulse data for one watchlist symbol.
class WatchlistPulse {
  final String symbol;
  final List<PulseEvent> events; // newest-first ring buffer, max 10
  final DateTime? lastEventAt;

  const WatchlistPulse({
    required this.symbol,
    required this.events,
    this.lastEventAt,
  });

  int get unseenCount => events.where((e) => !e.seen).length;
  bool get hasUnseen => unseenCount > 0;

  /// Most recent unseen event (for badge tooltip / summary chip).
  PulseEvent? get latestUnseen =>
      events.where((e) => !e.seen).isNotEmpty
          ? events.firstWhere((e) => !e.seen)
          : null;

  factory WatchlistPulse.fromDoc(String symbol, Map<String, dynamic> pulseMap) {
    final rawEvents = pulseMap['events'] as List<dynamic>? ?? [];
    final events = rawEvents
        .map((e) => PulseEvent.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
    return WatchlistPulse(
      symbol: symbol,
      events: events,
      lastEventAt: _parseTs(pulseMap['last_event_at']),
    );
  }

  static DateTime? _parseTs(dynamic v) {
    if (v == null) return null;
    if (v is Timestamp) return v.toDate();
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
    if (v is String) return DateTime.tryParse(v);
    return null;
  }
}
