import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Handoff-spec card: layered shadow, gradient fill, hairline border.
///
/// [depth] 1 = subtle lift (standard cards)
///         2 = elevated hero cards (P&L, portfolio summary)
///
/// Drop-in alongside the existing [GlassCard].  New screens use [AppCard];
/// legacy screens keep [GlassCard] which auto-picks up the updated token
/// colours.
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Gradient? gradient;
  final Color? borderColor;
  final double radius;
  final int depth;
  final VoidCallback? onTap;
  final double? width;
  final double? height;

  const AppCard({
    super.key,
    required this.child,
    this.padding,
    this.gradient,
    this.borderColor,
    this.radius = AppRadius.card,
    this.depth = 1,
    this.onTap,
    this.width,
    this.height,
  });

  List<BoxShadow> get _shadows =>
      depth >= 2 ? AppShadow.depth2 : AppShadow.depth1;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: gradient ?? AppGradients.card,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: borderColor ?? AppColors.line,
          width: 1,
        ),
        boxShadow: _shadows,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Padding(
          padding: padding ?? const EdgeInsets.all(AppSpacing.lg),
          child: child,
        ),
      ),
    );

    if (onTap == null) return card;

    return GestureDetector(
      onTap: onTap,
      child: card,
    );
  }
}

/// Accent-tinted hero variant — used for P&L / portfolio summary cards.
class AppHeroCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;
  final VoidCallback? onTap;

  const AppHeroCard({
    super.key,
    required this.child,
    this.padding,
    this.radius = AppRadius.hero,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      gradient: AppGradients.accentHero,
      borderColor: AppColors.accentSoft,
      radius: radius,
      depth: 2,
      padding: padding,
      onTap: onTap,
      child: child,
    );
  }
}
