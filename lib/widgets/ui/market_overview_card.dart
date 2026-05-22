import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// "Today's Overview" card for the Home screen.
///
/// This card intentionally avoids fabricated macro values. It can be wired to
/// a live VIX/DXY/10Y provider later without changing the Home screen layout.
class MarketOverviewCard extends StatelessWidget {
  const MarketOverviewCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.line),
        boxShadow: AppShadow.depth1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text('MACRO', style: AppText.caps(color: AppColors.text3)),
              const SizedBox(width: 8),
              Expanded(
                child: Container(height: 1, color: AppColors.line),
              ),
              const SizedBox(width: 8),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: AppColors.text4,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                'Connecting',
                style: AppText.mono(10, color: AppColors.text4, weight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Row(
            children: [
              Expanded(child: _MacroStat(label: 'VIX', value: '--')),
              Expanded(child: _MacroStat(label: 'DXY', value: '--')),
              Expanded(child: _MacroStat(label: '10Y Yield', value: '--')),
            ],
          ),
        ],
      ),
    );
  }
}

class _MacroStat extends StatelessWidget {
  final String label;
  final String value;

  const _MacroStat({
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppText.mono(10, color: AppColors.text4, weight: FontWeight.w600)
              .copyWith(letterSpacing: 0.5),
        ),
        const SizedBox(height: 5),
        Text(
          value,
          style: AppText.price(
            18,
            color: AppColors.text3,
            weight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
