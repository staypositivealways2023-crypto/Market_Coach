import 'package:flutter/material.dart';

// ─────────────────────────────────────────────────────────────────────────────
// MarketCoach Design Tokens  v2  (May 2026 redesign)
//
// All existing identifiers are preserved for zero-breakage backward compat.
// New tokens from the design handoff are added alongside old ones.
//
// Usage:
//   Container(color: AppColors.bg)
//   DeltaBadge uses AppColors.upInk / AppColors.downInk
//   AppText.price(32) — tabular numeral TextStyle
// ─────────────────────────────────────────────────────────────────────────────

class AppColors {
  AppColors._();

  // Canvas
  static const Color bg         = Color(0xFF07090D);
  static const Color bg2        = Color(0xFF0B0E14);
  static const Color bgElevated = Color(0xFF0B0E14);

  // Surfaces
  static const Color surface  = Color(0xFF10141C);
  static const Color surface2 = Color(0xFF161B26);
  static const Color surface3 = Color(0xFF1C2330);

  // Backward-compat aliases
  static const Color card      = surface;
  static const Color cardInner = surface2;

  // Borders
  static const Color line  = Color(0x0FFFFFFF); // 6% white
  static const Color line2 = Color(0x1AFFFFFF); // 10% white

  // Backward-compat aliases
  static const Color border  = Color(0xFF1C2732);
  static const Color divider = Color(0xFF1F2A36);

  // Accent (teal)
  static const Color accent     = Color(0xFF2DD4BF);
  static const Color accentInk  = Color(0xFF5EEAD4);
  static const Color accentSoft = Color(0xFF0F3A38);
  static const Color accentDeep = Color(0xFF134E4A);
  static const Color accentGlow = Color(0x2E2DD4BF);

  // Backward-compat aliases
  static const Color accentBright = accentInk;
  static const Color accentWash   = accentSoft;

  // Semantic — bull/bear
  static const Color up      = Color(0xFF22C55E);
  static const Color upInk   = Color(0xFF4ADE80);
  static const Color upSoft  = Color(0x1F22C55E);
  static const Color down    = Color(0xFFEF4444);
  static const Color downInk = Color(0xFFF87171);
  static const Color downSoft = Color(0x1FEF4444);
  static const Color warn    = Color(0xFFF59E0B);

  // Backward-compat aliases
  static const Color bullish   = up;
  static const Color bullishBg = upSoft;
  static const Color bearish   = down;
  static const Color bearishBg = downSoft;
  static const Color neutral   = Color(0xFF8A97A8);
  static const Color neutralBg = Color(0x268A97A8);
  static const Color caution   = Color(0xFFF5A623);
  static const Color cautionBg = Color(0x26F5A623);

  // Text
  static const Color text  = Color(0xFFEEF0F5);
  static const Color text2 = Color(0xFFA8B0BC);
  static const Color text3 = Color(0xFF6B7280);
  static const Color text4 = Color(0xFF4A5260);

  // Backward-compat aliases
  static const Color textPrimary   = text;
  static const Color textSecondary = text2;
  static const Color textMuted     = text3;
  static const Color textFaint     = text4;
}

// Gradients

class AppGradients {
  AppGradients._();

  static const LinearGradient card = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [AppColors.surface, AppColors.bg2],
  );

  static const LinearGradient accentHero = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [AppColors.accentSoft, AppColors.surface],
  );

  static const LinearGradient shellBg = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [AppColors.bg2, AppColors.bg],
  );

  static const LinearGradient headerGlow = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [AppColors.accentGlow, Colors.transparent],
  );
}

// Shadows

class AppShadow {
  AppShadow._();

  static const List<BoxShadow> depth1 = [
    BoxShadow(color: Color(0x28000000), blurRadius: 8, offset: Offset(0, 2)),
  ];

  static const List<BoxShadow> depth2 = [
    BoxShadow(color: Color(0x3C000000), blurRadius: 16, offset: Offset(0, 4)),
  ];

  static const List<BoxShadow> accentGlow = [
    BoxShadow(color: AppColors.accentGlow, blurRadius: 12, offset: Offset(0, 4)),
  ];

  // Backward-compat aliases
  static const List<BoxShadow> navFloat = depth2;
  static const List<BoxShadow> card = depth1;
}

// Radius

class AppRadius {
  AppRadius._();

  static const double r1 = 10;
  static const double r2 = 16;
  static const double r3 = 22;
  static const double r4 = 28;

  static const double card  = r2;
  static const double chip  = 20;
  static const double inner = 10;
  static const double hero  = r3;
  static const double nav   = r4;
  static const double tile  = r1;
}

// Spacing

class AppSpacing {
  AppSpacing._();

  static const double xs  = 4;
  static const double sm  = 8;
  static const double md  = 12;
  static const double lg  = 16;
  static const double xl  = 20;
  static const double xxl = 24;
  static const double xxxl = 32;

  static const double screenPad = 20;
  static const double pad  = 20;
  static const double gap  = 8;
  static const double gap2 = 14;
}

// Typography

class AppText {
  AppText._();

  static const TextStyle h1 = TextStyle(
    fontSize: 28, fontWeight: FontWeight.w700,
    color: AppColors.text, letterSpacing: -0.5, height: 1.2,
  );

  static const TextStyle h2 = TextStyle(
    fontSize: 22, fontWeight: FontWeight.w700,
    color: AppColors.text, letterSpacing: -0.3,
  );

  static const TextStyle h3 = TextStyle(
    fontSize: 17, fontWeight: FontWeight.w600,
    color: AppColors.text, letterSpacing: -0.2,
  );

  static const TextStyle h4 = TextStyle(
    fontSize: 14, fontWeight: FontWeight.w600,
    color: AppColors.text,
  );

  static const TextStyle body = TextStyle(
    fontSize: 14, fontWeight: FontWeight.w400,
    color: AppColors.text2, height: 1.5,
  );

  static const TextStyle bodyStrong = TextStyle(
    fontSize: 14, fontWeight: FontWeight.w600,
    color: AppColors.text, height: 1.5,
  );

  static const TextStyle caption = TextStyle(
    fontSize: 12, fontWeight: FontWeight.w400,
    color: AppColors.text3, height: 1.4,
  );

  static const TextStyle display = TextStyle(
    fontSize: 32, fontWeight: FontWeight.w700,
    color: AppColors.text, letterSpacing: -0.8, height: 1.1,
  );

  static const TextStyle micro = TextStyle(
    fontSize: 10, fontWeight: FontWeight.w400,
    color: AppColors.text3, height: 1.3,
  );

  static const TextStyle overline = TextStyle(
    fontSize: 10, fontWeight: FontWeight.w700,
    color: AppColors.text3, letterSpacing: 0.8, height: 1,
  );

  static TextStyle caps({Color color = AppColors.text3}) => TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w700,
    color: color,
    letterSpacing: 0.8,
    height: 1,
  );

  static TextStyle label(
    double size, {
    Color color = AppColors.text,
    FontWeight weight = FontWeight.w500,
  }) =>
      TextStyle(fontSize: size, fontWeight: weight, color: color);

  static TextStyle price(
    double size, {
    Color color = AppColors.text,
    FontWeight weight = FontWeight.w700,
  }) =>
      TextStyle(
        fontSize: size,
        fontWeight: weight,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
        letterSpacing: -0.3,
      );

  static TextStyle mono(
    double size, {
    Color color = AppColors.text2,
    FontWeight weight = FontWeight.w500,
  }) =>
      TextStyle(
        fontSize: size,
        fontWeight: weight,
        color: color,
        fontFamily: 'RobotoMono',
        fontFamilyFallback: const ['monospace'],
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}
