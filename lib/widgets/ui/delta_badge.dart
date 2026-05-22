import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Green / red pill badge showing a price change percentage.
///
/// Usage:
///   DeltaBadge(changePercent: stock.changePercent)
///   DeltaBadge(changePercent: -1.43, fontSize: 11)
class DeltaBadge extends StatelessWidget {
  final double changePercent;

  /// Optional absolute dollar change shown before the %.
  final double? absChange;

  final double fontSize;

  /// When true, shows a ▲/▼ arrow prefix instead of +/-.
  final bool useArrow;

  const DeltaBadge({
    super.key,
    required this.changePercent,
    this.absChange,
    this.fontSize = 12,
    this.useArrow = false,
  });

  @override
  Widget build(BuildContext context) {
    final isUp = changePercent >= 0;
    final ink = isUp ? AppColors.upInk : AppColors.downInk;
    final bg  = isUp ? AppColors.upSoft : AppColors.downSoft;
    final borderColor = isUp
        ? AppColors.up.withValues(alpha: 0.3)
        : AppColors.down.withValues(alpha: 0.3);

    final prefix = useArrow
        ? (isUp ? '▲ ' : '▼ ')
        : (isUp ? '+' : '');

    final body = absChange != null
        ? '$prefix\$${absChange!.abs().toStringAsFixed(2)}  '
            '${isUp ? '+' : ''}${changePercent.toStringAsFixed(2)}%'
        : '$prefix${changePercent.toStringAsFixed(2)}%';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.r1),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Text(
        body,
        style: AppText.mono(
          fontSize,
          color: ink,
          weight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Compact inline version — just coloured text, no pill background.
/// Use inside tight spaces like watchlist rows.
class DeltaText extends StatelessWidget {
  final double changePercent;
  final double fontSize;

  const DeltaText({
    super.key,
    required this.changePercent,
    this.fontSize = 12,
  });

  @override
  Widget build(BuildContext context) {
    final isUp = changePercent >= 0;
    final color = isUp ? AppColors.upInk : AppColors.downInk;
    final sign = isUp ? '+' : '';
    return Text(
      '$sign${changePercent.toStringAsFixed(2)}%',
      style: AppText.mono(fontSize, color: color, weight: FontWeight.w600),
    );
  }
}
