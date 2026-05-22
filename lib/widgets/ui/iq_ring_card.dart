import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/iq_score_provider.dart';
import '../../theme/app_tokens.dart';

/// Redesigned Investor IQ card — circular ring with breakdown bars.
///
/// Data source: [iqScoreProvider] — same backend data as the legacy IQScoreCard.
/// Visual layout matches the JSX design handoff.
class IQRingCard extends ConsumerWidget {
  const IQRingCard({super.key});

  static String _level(int total) {
    if (total >= 800) return 'Expert';
    if (total >= 600) return 'Advanced';
    if (total >= 400) return 'Intermediate';
    if (total >= 200) return 'Growing';
    return 'Beginner';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final iqAsync = ref.watch(iqScoreProvider);

    return iqAsync.when(
      loading: () => Container(
        height: 110,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: AppColors.line),
        ),
        child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      error: (_, __) => const SizedBox.shrink(),
      data: (data) {
        final level = _level(data.total);
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(color: AppColors.line),
            boxShadow: AppShadow.depth1,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // ── Circular ring ─────────────────────────────────────────────
              _IQRing(score: data.total),
              const SizedBox(width: 16),
              // ── Score + breakdown ─────────────────────────────────────────
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Score / max
                    RichText(
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: '${data.total}',
                            style: AppText.price(30, color: AppColors.text),
                          ),
                          TextSpan(
                            text: ' / 1000',
                            style: AppText.body.copyWith(
                              fontSize: 13,
                              color: AppColors.text3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$level · keep learning',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.accentInk,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Breakdown bars (3 matching JSX colours)
                    _IQBar(
                      label: 'Lessons',
                      value: data.lessonPts,
                      max: 300,
                      color: const Color(0xFFA78BFA), // violet
                    ),
                    const SizedBox(height: 6),
                    _IQBar(
                      label: 'Quizzes',
                      value: data.quizPts,
                      max: 250,
                      color: const Color(0xFF7DD3FC), // ice
                    ),
                    const SizedBox(height: 6),
                    _IQBar(
                      label: 'Trades',
                      value: data.tradePts,
                      max: 300,
                      color: const Color(0xFFFBBF24), // amber
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ── Ring widget ───────────────────────────────────────────────────────────────

class _IQRing extends StatelessWidget {
  final int score;

  const _IQRing({required this.score});

  @override
  Widget build(BuildContext context) {
    final fraction = (score / 1000.0).clamp(0.0, 1.0);
    return SizedBox(
      width: 78,
      height: 78,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: const Size(78, 78),
            painter: _RingPainter(fraction),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$score',
                style: AppText.price(20, color: AppColors.accentInk),
              ),
              Text(
                'IQ',
                style: AppText.mono(8,
                        color: AppColors.text3, weight: FontWeight.w600)
                    .copyWith(letterSpacing: 1.0),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double fraction;

  const _RingPainter(this.fraction);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - 4;

    // Background track
    final bgPaint = Paint()
      ..color = const Color(0x1AFFFFFF) // line2
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, radius, bgPaint);

    // Accent arc
    if (fraction > 0) {
      final accentPaint = Paint()
        ..color = AppColors.accent
        ..strokeWidth = 4
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;

      // Drop-shadow via a blurred arc beneath
      final glowPaint = Paint()
        ..color = AppColors.accent.withValues(alpha: 0.35)
        ..strokeWidth = 6
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        fraction * 2 * math.pi,
        false,
        glowPaint,
      );

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        fraction * 2 * math.pi,
        false,
        accentPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.fraction != fraction;
}

// ── Breakdown bar ─────────────────────────────────────────────────────────────

class _IQBar extends StatelessWidget {
  final String label;
  final int value;
  final int max;
  final Color color;

  const _IQBar({
    required this.label,
    required this.value,
    required this.max,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = max > 0 ? (value / max).clamp(0.0, 1.0) : 0.0;

    return Row(
      children: [
        SizedBox(
          width: 60,
          child: Text(
            label,
            style: AppText.body.copyWith(fontSize: 11, color: AppColors.text2),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: ratio,
              backgroundColor: const Color(0x1AFFFFFF),
              valueColor: AlwaysStoppedAnimation<Color>(color),
              minHeight: 3,
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 30,
          child: Text(
            '$value',
            textAlign: TextAlign.right,
            style: AppText.mono(10,
                color: AppColors.text, weight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
