import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Uppercase section header row matching the design handoff.
///
/// Usage:
///   SectionHeader(title: 'Your watchlist')
///   SectionHeader(title: 'Stocks', trailing: TextButton(...))
class SectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;

  /// Overrides default horizontal + top padding.
  final EdgeInsetsGeometry? padding;

  const SectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ??
          const EdgeInsets.fromLTRB(
            AppSpacing.screenPad,
            AppSpacing.xxl,
            AppSpacing.screenPad,
            AppSpacing.sm + 2,
          ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            title.toUpperCase(),
            style: AppText.caps(),
          ),
          const Spacer(),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Compact variant for use inside cards — no top padding, smaller gap.
class SectionLabel extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const SectionLabel({super.key, required this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(title.toUpperCase(), style: AppText.caps()),
        const Spacer(),
        if (trailing != null) trailing!,
      ],
    );
  }
}
