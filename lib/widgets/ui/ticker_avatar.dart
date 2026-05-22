import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Circular branded avatar for a ticker symbol.
///
/// Shows up to 3 characters with a colour-coded ring derived from a fixed
/// palette, falling back to the app accent for unknown tickers.
///
/// Usage:
///   TickerAvatar(ticker: 'AAPL')
///   TickerAvatar(ticker: 'BTC', size: 44)
class TickerAvatar extends StatelessWidget {
  final String ticker;
  final double size;

  const TickerAvatar({super.key, required this.ticker, this.size = 38});

  // Curated brand colours — extend as needed.
  static const _palette = <String, Color>{
    'AAPL': Color(0xFFA3A3A3),
    'AMZN': Color(0xFFFF9900),
    'BRK.B': Color(0xFF7C3AED),
    'MSFT': Color(0xFF00A4EF),
    'GOOGL': Color(0xFF4285F4),
    'GOOG': Color(0xFF4285F4),
    'META': Color(0xFF1877F2),
    'NVDA': Color(0xFF76B900),
    'AMD':  Color(0xFFED1C24),
    'TSLA': Color(0xFFE31937),
    'PLTR': Color(0xFF532D8E),
    'RIVN': Color(0xFF7AC9E2),
    'XOM':  Color(0xFFDF3430),
    'CVX':  Color(0xFF007AC9),
    'JPM':  Color(0xFF1A5276),
    'GS':   Color(0xFF6DB8E0),
    'JNJ':  Color(0xFFEB1701),
    'PFE':  Color(0xFF003594),
    'SPY':  Color(0xFF00A36C),
    'QQQ':  Color(0xFF6C5CE7),
    'ARKK': Color(0xFF2563EB),
    'BTC':  Color(0xFFF7931A),
    'ETH':  Color(0xFF627EEA),
    'SOL':  Color(0xFF9945FF),
    'ADA':  Color(0xFF0033AD),
    'XRP':  Color(0xFF00AAE4),
    'DOGE': Color(0xFFC3A634),
    'BNB':  Color(0xFFF3BA2F),
  };

  Color get _color => _palette[ticker.toUpperCase()] ?? AppColors.accent;

  String get _label {
    final t = ticker.toUpperCase();
    if (t.length <= 3) return t;
    return t.substring(0, 2);
  }

  @override
  Widget build(BuildContext context) {
    final c = _color;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: c.withValues(alpha: 0.15),
        border: Border.all(color: c.withValues(alpha: 0.35), width: 1.5),
      ),
      child: Center(
        child: Text(
          _label,
          style: TextStyle(
            fontSize: size * 0.32,
            fontWeight: FontWeight.w700,
            color: c,
            height: 1,
          ),
        ),
      ),
    );
  }
}
