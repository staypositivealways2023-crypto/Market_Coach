import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Tiny "?" pill that opens a plain-English definition bottom sheet.
///
/// Designed for financial jargon (VIX, DXY, RSI, P/E etc.) so beginners
/// can tap to learn without leaving the screen.
///
/// Usage:
///   Row(children: [
///     Text('VIX'),
///     HelpChip(
///       term: 'VIX',
///       definition: 'The "fear index" — measures expected S&P 500 volatility...',
///     ),
///   ])
class HelpChip extends StatelessWidget {
  final String term;
  final String definition;

  /// Optional subtitle shown under the term name in the sheet.
  final String? subtitle;

  const HelpChip({
    super.key,
    required this.term,
    required this.definition,
    this.subtitle,
  });

  void _open(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface2,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.r4)),
      ),
      builder: (_) => _HelpSheet(
        term: term,
        definition: definition,
        subtitle: subtitle,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _open(context),
      child: Container(
        width: 15,
        height: 15,
        margin: const EdgeInsets.only(left: 5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppColors.line2,
          border: Border.all(color: AppColors.text4, width: 1),
        ),
        child: const Center(
          child: Text(
            '?',
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              color: AppColors.text3,
              height: 1,
            ),
          ),
        ),
      ),
    );
  }
}

class _HelpSheet extends StatelessWidget {
  final String term;
  final String definition;
  final String? subtitle;

  const _HelpSheet({
    required this.term,
    required this.definition,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.line2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),

            // Label row
            Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.accentSoft,
                    border: Border.all(color: AppColors.accentDeep),
                  ),
                  child: const Center(
                    child: Text(
                      '?',
                      style: TextStyle(
                        color: AppColors.accentInk,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        height: 1,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'BEGINNER EXPLAINER',
                  style: AppText.caps(color: AppColors.accentInk),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Term
            Text(
              term,
              style: AppText.h2.copyWith(letterSpacing: -0.5),
            ),

            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle!, style: AppText.caption),
            ],

            const SizedBox(height: 10),

            // Definition
            Text(
              definition,
              style: AppText.body.copyWith(height: 1.6),
            ),

            const SizedBox(height: 22),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Got it'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
