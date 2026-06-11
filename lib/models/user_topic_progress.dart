/// Models for topic progress and lesson suggestions from the analyst memory system.
library;

class TopicProgressEntry {
  final String topic;
  final int count;
  final String level; // new | familiar | proficient | advanced
  final String? lastSeenAt;

  const TopicProgressEntry({
    required this.topic,
    required this.count,
    required this.level,
    this.lastSeenAt,
  });

  factory TopicProgressEntry.fromJson(Map<String, dynamic> j) => TopicProgressEntry(
        topic: j['topic'] as String? ?? '',
        count: j['count'] as int? ?? 0,
        level: j['level'] as String? ?? 'new',
        lastSeenAt: j['last_seen_at'] as String?,
      );

  /// Display-friendly topic label.
  String get displayName {
    const labels = {
      'rsi': 'RSI',
      'macd': 'MACD',
      'bollinger_bands': 'Bollinger Bands',
      'support_resistance': 'Support & Resistance',
      'moving_averages': 'Moving Averages',
      'volume': 'Volume Analysis',
      'momentum': 'Momentum',
      'dcf': 'DCF Valuation',
      'fundamentals': 'Fundamentals',
      'options': 'Options',
      'risk_management': 'Risk Management',
      'candlestick': 'Candlesticks',
    };
    return labels[topic] ?? topic.replaceAll('_', ' ');
  }
}

class LessonSuggestion {
  final String topic;
  final String lessonId;
  final String? triggeredAt;

  const LessonSuggestion({
    required this.topic,
    required this.lessonId,
    this.triggeredAt,
  });

  factory LessonSuggestion.fromJson(Map<String, dynamic> j) => LessonSuggestion(
        topic: j['topic'] as String? ?? '',
        lessonId: j['lesson_id'] as String? ?? '',
        triggeredAt: j['triggered_at'] as String?,
      );
}
