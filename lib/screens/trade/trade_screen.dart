import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import '../../widgets/ui/app_card.dart';
import '../earnings/earnings_calendar_screen.dart';
import '../market/macro_dashboard_screen.dart';
import '../market/market_screen.dart';
import '../paper_trading/paper_trading_screen.dart';
import '../screener/screener_screen.dart';

/// Trade tab wraps Market and Paper Trading while preserving their logic.
class TradeScreen extends StatelessWidget {
  const TradeScreen({super.key});

  static const _tabs = [
    Tab(text: 'Markets'),
    Tab(text: 'Paper Trade'),
  ];

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _TradeHeader(),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.screenPad,
            ),
            child: Row(
              children: [
                Expanded(
                  child: _TradeFeatureCard(
                    icon: Icons.event_note_outlined,
                    label: 'Earnings',
                    sub: 'Calendar',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const EarningsCalendarScreen(),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _TradeFeatureCard(
                    icon: Icons.manage_search_rounded,
                    label: 'Screener',
                    sub: 'Smart filter',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ScreenerScreen()),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _TradeFeatureCard(
                    icon: Icons.public_rounded,
                    label: 'Macro',
                    sub: 'Dashboard',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const MacroDashboardScreen(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.screenPad,
            ),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.bg2,
                borderRadius: BorderRadius.circular(AppRadius.r1 + 4),
                border: Border.all(color: AppColors.line),
              ),
              child: const TabBar(
                tabs: _tabs,
                indicator: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.all(Radius.circular(AppRadius.r1)),
                  border: Border.fromBorderSide(
                    BorderSide(color: AppColors.line2),
                  ),
                ),
                indicatorSize: TabBarIndicatorSize.tab,
                dividerColor: Colors.transparent,
                labelColor: AppColors.accentInk,
                unselectedLabelColor: AppColors.text3,
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
                unselectedLabelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          const Expanded(
            child: TabBarView(
              children: [
                MarketScreen(),
                PaperTradingScreen(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TradeHeader extends StatelessWidget {
  const _TradeHeader();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.screenPad,
        AppSpacing.lg,
        AppSpacing.screenPad,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'TRADE',
            style: TextStyle(
              color: AppColors.text3,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Markets',
            style: TextStyle(
              color: AppColors.text,
              fontSize: 30,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.8,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _TradeFeatureCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String sub;
  final VoidCallback onTap;

  const _TradeFeatureCard({
    required this.icon,
    required this.label,
    required this.sub,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      depth: 2,
      padding: const EdgeInsets.all(11),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [AppColors.surface2, AppColors.bg],
      ),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppColors.accentInk, size: 19),
          const SizedBox(height: 6),
          Text(label, style: AppText.label(11, weight: FontWeight.w700)),
          const SizedBox(height: 1),
          Text(
            sub,
            style: AppText.micro.copyWith(color: AppColors.text3),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
