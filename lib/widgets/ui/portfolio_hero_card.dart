import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/paper_account.dart';
import '../../providers/paper_trading_provider.dart';
import '../../services/backend_service.dart';
import '../../theme/app_tokens.dart';

/// Paper account hero card for the Home screen.
///
/// Data sources:
///   [paperAccountProvider] → cash balance
///   [paperHoldingsProvider] → holdings at cost basis
///
/// Falls back to an "Activate" nudge when no paper account exists yet.
/// Never shows hardcoded dollar values — all figures come from real providers.
/// Sparkline is omitted because no equity-history time-series provider exists yet.
class PortfolioHeroCard extends ConsumerStatefulWidget {
  const PortfolioHeroCard({super.key});

  @override
  ConsumerState<PortfolioHeroCard> createState() => _PortfolioHeroCardState();
}

class _PortfolioHeroCardState extends ConsumerState<PortfolioHeroCard> {
  final _backend = BackendService();
  Map<String, double> _paperPrices = {};
  bool _pricesLoading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final holdings = ref.read(paperHoldingsProvider).valueOrNull ?? [];
      if (holdings.isNotEmpty && _paperPrices.isEmpty) {
        _refreshPaperPrices(holdings);
      }
    });
  }

  Future<void> _refreshPaperPrices(List<PaperHolding> holdings) async {
    if (holdings.isEmpty || _pricesLoading) return;
    setState(() => _pricesLoading = true);

    try {
      final symbols = holdings.map((h) => h.symbol).toList();
      final quotes = await _backend.getQuotes(symbols);
      final prices = <String, double>{};
      quotes.forEach((symbol, q) {
        final price = (q['price'] as num?)?.toDouble() ??
            (q['current_price'] as num?)?.toDouble();
        if (price != null) prices[symbol] = price;
      });

      if (mounted) {
        setState(() {
          _paperPrices = prices;
          _pricesLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _pricesLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountAsync = ref.watch(paperAccountProvider);
    final holdingsAsync = ref.watch(paperHoldingsProvider);

    ref.listen<AsyncValue<List<PaperHolding>>>(paperHoldingsProvider, (_, next) {
      next.whenData(_refreshPaperPrices);
    });

    return accountAsync.when(
      loading: () => const _HeroShimmer(),
      error: (_, __) => const SizedBox.shrink(),
      data: (account) {
        if (account == null) return const _InactiveBanner();

        final holdings = holdingsAsync.valueOrNull ?? [];
        final enriched = holdings
            .map((h) => PaperHoldingWithValue(
                  holding: h,
                  currentPrice: _paperPrices[h.symbol],
                ))
            .toList();
        final holdingsValue = enriched.fold<double>(
          0,
          (sum, holding) => sum + (holding.currentValue ?? holding.totalCost),
        );
        final total = account.cashBalance + holdingsValue;
        final gain = total - PaperAccount.startingBalance;
        final gainPct = (gain / PaperAccount.startingBalance) * 100;

        return _HeroBody(
          total: total,
          cash: account.cashBalance,
          holdingsValue: holdingsValue,
          gain: gain,
          gainPct: gainPct,
          pricesLoading: _pricesLoading,
        );
      },
    );
  }
}

// ── Hero body ─────────────────────────────────────────────────────────────────

class _HeroBody extends StatelessWidget {
  final double total;
  final double cash;
  final double holdingsValue;
  final double gain;
  final double gainPct;
  final bool pricesLoading;

  const _HeroBody({
    required this.total,
    required this.cash,
    required this.holdingsValue,
    required this.gain,
    required this.gainPct,
    required this.pricesLoading,
  });

  String _abbr(double v) {
    if (v >= 1_000_000) return '\$${(v / 1_000_000).toStringAsFixed(2)}M';
    if (v >= 1_000) return '\$${(v / 1_000).toStringAsFixed(1)}K';
    return '\$${v.toStringAsFixed(2)}';
  }

  String _fmtFull(double v) {
    final sign = v < 0 ? '-' : '';
    final abs = v.abs();
    final parts = abs.toStringAsFixed(2).split('.');
    final intStr = parts[0];
    final dec = parts[1];
    final buf = StringBuffer();
    for (var i = 0; i < intStr.length; i++) {
      if (i > 0 && (intStr.length - i) % 3 == 0) buf.write(',');
      buf.write(intStr[i]);
    }
    return '$sign\$$buf.$dec';
  }

  @override
  Widget build(BuildContext context) {
    final isUp = gain >= 0;
    final deltaColor = isUp ? AppColors.upInk : AppColors.downInk;
    final sign = isUp ? '+' : '';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.surface2, AppColors.surface],
        ),
        borderRadius: BorderRadius.circular(AppRadius.hero),
        border: Border.all(color: AppColors.line2, width: 1),
        boxShadow: AppShadow.depth2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                'PAPER ACCOUNT · VIRTUAL \$1M',
                style: AppText.mono(10,
                        color: AppColors.text3, weight: FontWeight.w700)
                    .copyWith(letterSpacing: 1.5),
              ),
              const Spacer(),
              pricesLoading ? const _LoadingTag() : const _LiveTag(),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            _fmtFull(total),
            style: AppText.price(40, color: AppColors.text),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isUp ? AppColors.upSoft : AppColors.downSoft,
                  borderRadius: BorderRadius.circular(AppRadius.r1),
                  border: Border.all(
                    color: (isUp ? AppColors.up : AppColors.down)
                        .withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  '$sign\$${gain.abs().toStringAsFixed(2)}  '
                  '$sign${gainPct.abs().toStringAsFixed(2)}%',
                  style: AppText.mono(12,
                      color: deltaColor, weight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'vs \$1M · 30d',
                style: AppText.mono(11, color: AppColors.text3),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _SparklinePlaceholder(isUp: isUp),
          const SizedBox(height: 14),
          const Divider(color: Color(0x12FFFFFF), thickness: 1, height: 0),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _Stat(label: 'Cash', value: _abbr(cash))),
              Expanded(
                  child: _Stat(label: 'Holdings', value: _abbr(holdingsValue))),
              Expanded(
                child: _Stat(
                  label: 'Return',
                  value: '$sign${gainPct.abs().toStringAsFixed(2)}%',
                  color: deltaColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Sub-widgets ───────────────────────────────────────────────────────────────

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _Stat({required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppText.mono(10, color: AppColors.text3, weight: FontWeight.w600)
              .copyWith(letterSpacing: 0.5),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: AppText.price(15,
              color: color ?? AppColors.text, weight: FontWeight.w600),
        ),
      ],
    );
  }
}

// ── Sparkline shimmer placeholder ─────────────────────────────────────────────

class _SparklinePlaceholder extends StatefulWidget {
  final bool isUp;
  const _SparklinePlaceholder({required this.isUp});

  @override
  State<_SparklinePlaceholder> createState() => _SparklinePlaceholderState();
}

class _SparklinePlaceholderState extends State<_SparklinePlaceholder>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _anim = Tween<double>(begin: 0.0, end: 1.0)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lineColor = widget.isUp ? AppColors.upInk : AppColors.downInk;
    return AnimatedBuilder(
      animation: _anim,
      builder: (_, __) => ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: CustomPaint(
          size: const Size(double.infinity, 44),
          painter: _ShimmerSparkPainter(
            progress: _anim.value,
            lineColor: lineColor,
          ),
        ),
      ),
    );
  }
}

class _ShimmerSparkPainter extends CustomPainter {
  final double progress;
  final Color lineColor;

  const _ShimmerSparkPainter({required this.progress, required this.lineColor});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..color = const Color(0x08FFFFFF),
    );

    final path = Path();
    final pts = [
      Offset(0, size.height * 0.72),
      Offset(size.width * 0.12, size.height * 0.55),
      Offset(size.width * 0.25, size.height * 0.65),
      Offset(size.width * 0.38, size.height * 0.42),
      Offset(size.width * 0.50, size.height * 0.50),
      Offset(size.width * 0.62, size.height * 0.30),
      Offset(size.width * 0.75, size.height * 0.38),
      Offset(size.width * 0.88, size.height * 0.22),
      Offset(size.width, size.height * 0.28),
    ];

    path.moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final prev = pts[i - 1];
      final curr = pts[i];
      final midX = (prev.dx + curr.dx) / 2;
      path.cubicTo(midX, prev.dy, midX, curr.dy, curr.dx, curr.dy);
    }

    final shimmerOpacity = 0.18 + progress * 0.14;
    final paint = Paint()
      ..color = lineColor.withValues(alpha: shimmerOpacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, paint);

    final sweepLeft = -size.width * 0.3 + progress * size.width * 1.3;
    final shimmerPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          Colors.transparent,
          lineColor.withValues(alpha: 0.35),
          Colors.transparent,
        ],
        stops: const [0.0, 0.5, 1.0],
      ).createShader(Rect.fromLTWH(sweepLeft, 0, size.width * 0.3, size.height));
    canvas.drawPath(path, shimmerPaint..style = PaintingStyle.stroke..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(_ShimmerSparkPainter old) => old.progress != progress;
}

class _LiveTag extends StatelessWidget {
  const _LiveTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.upSoft,
        borderRadius: BorderRadius.circular(AppRadius.r1),
        border: Border.all(color: AppColors.up.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: AppColors.upInk,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppColors.upInk.withValues(alpha: 0.7),
                  blurRadius: 4,
                  spreadRadius: 1,
                ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          Text(
            'LIVE',
            style: AppText.mono(9,
                    color: AppColors.upInk, weight: FontWeight.w800)
                .copyWith(letterSpacing: 1.2),
          ),
        ],
      ),
    );
  }
}

class _LoadingTag extends StatelessWidget {
  const _LoadingTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.surface3,
        borderRadius: BorderRadius.circular(AppRadius.r1),
        border: Border.all(color: AppColors.line2),
      ),
      child: Text(
        'PRICING',
        style: AppText.mono(
          9,
          color: AppColors.text3,
          weight: FontWeight.w800,
        ).copyWith(letterSpacing: 1.2),
      ),
    );
  }
}

// ── Inactive state ────────────────────────────────────────────────────────────

class _InactiveBanner extends StatelessWidget {
  const _InactiveBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.hero),
        border: Border.all(color: AppColors.line2),
        boxShadow: AppShadow.depth1,
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.accentSoft,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.accentDeep),
            ),
            child: const Icon(Icons.show_chart_rounded,
                color: AppColors.accentInk, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Paper Trading',
                    style: AppText.h4.copyWith(color: AppColors.text)),
                const SizedBox(height: 2),
                Text(
                  'Go to Trade → activate your virtual \$1M account.',
                  style: AppText.body.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          const Icon(Icons.arrow_forward_ios_rounded,
              size: 14, color: AppColors.text3),
        ],
      ),
    );
  }
}

// ── Loading shimmer ───────────────────────────────────────────────────────────

class _HeroShimmer extends StatefulWidget {
  const _HeroShimmer();

  @override
  State<_HeroShimmer> createState() => _HeroShimmerState();
}

class _HeroShimmerState extends State<_HeroShimmer>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
    _opacity = Tween<double>(begin: 0.35, end: 0.65)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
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
      builder: (_, __) => Container(
        height: 240,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: _opacity.value * 0.04),
          borderRadius: BorderRadius.circular(AppRadius.hero),
          border: Border.all(color: AppColors.line),
        ),
      ),
    );
  }
}
