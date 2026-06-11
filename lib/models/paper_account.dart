import 'package:cloud_firestore/cloud_firestore.dart';

// ── Paper Trading Account ─────────────────────────────────────────────────────

class PaperAccount {
  final double cashBalance;
  final bool isActive;
  final DateTime? createdAt;

  static const double startingBalance = 1_000_000.0;

  const PaperAccount({
    required this.cashBalance,
    required this.isActive,
    this.createdAt,
  });

  factory PaperAccount.fromMap(Map<String, dynamic> map) {
    return PaperAccount(
      cashBalance: (map['cash_balance'] as num).toDouble(),
      isActive: map['is_active'] as bool? ?? false,
      createdAt: _ts(map['created_at']),
    );
  }

  static DateTime? _ts(dynamic v) {
    if (v is Timestamp) return v.toDate();
    return null;
  }
}

// ── Paper Holding ─────────────────────────────────────────────────────────────

class PaperHolding {
  final String symbol;
  final String name;
  final double shares;
  final double avgCost; // weighted average cost per share
  final DateTime? firstPurchasedAt; // when position was first opened
  final DateTime? updatedAt;

  const PaperHolding({
    required this.symbol,
    required this.name,
    required this.shares,
    required this.avgCost,
    this.firstPurchasedAt,
    this.updatedAt,
  });

  double get totalCost => shares * avgCost;

  /// Days held since first purchase (null if unknown).
  int? get holdingDays => firstPurchasedAt != null
      ? DateTime.now().difference(firstPurchasedAt!).inDays
      : null;

  factory PaperHolding.fromMap(Map<String, dynamic> map) {
    return PaperHolding(
      symbol: map['symbol'] as String,
      name: map['name'] as String? ?? map['symbol'] as String,
      shares: (map['shares'] as num).toDouble(),
      avgCost: (map['avg_cost'] as num).toDouble(),
      firstPurchasedAt: _ts(map['first_purchased_at']),
      updatedAt: _ts(map['updated_at']),
    );
  }

  static DateTime? _ts(dynamic v) {
    if (v is Timestamp) return v.toDate();
    return null;
  }
}

/// Paper holding enriched with live price.
class PaperHoldingWithValue {
  final PaperHolding holding;
  final double? currentPrice;

  const PaperHoldingWithValue({required this.holding, this.currentPrice});

  String get symbol => holding.symbol;
  String get name => holding.name;
  double get shares => holding.shares;
  double get avgCost => holding.avgCost;
  double get totalCost => holding.totalCost;
  int? get holdingDays => holding.holdingDays;

  double? get currentValue => currentPrice != null ? shares * currentPrice! : null;
  double? get unrealizedPnl => currentValue != null ? currentValue! - totalCost : null;
  double? get unrealizedPnlPct =>
      unrealizedPnl != null && totalCost > 0 ? (unrealizedPnl! / totalCost) * 100 : null;
  bool get isPositive => (unrealizedPnl ?? 0) >= 0;

  /// Short-term if held ≤365 days (or purchase date unknown).
  bool get isShortTerm => (holdingDays ?? 0) <= 365;

  /// Estimated commission if sold now at currentPrice (0.3% of current value).
  double? get estimatedCommission =>
      currentValue != null ? currentValue! * 0.003 : null;

  /// After-commission P&L if sold now.
  double? get afterCommissionPnl {
    final pnl = unrealizedPnl;
    if (pnl == null) return null;
    return pnl - (estimatedCommission ?? 0);
  }

  /// Profit margin = after-commission P&L / current value × 100.
  double? get profitMarginPct {
    final cv = currentValue;
    final acp = afterCommissionPnl;
    if (cv == null || acp == null || cv == 0) return null;
    return (acp / cv) * 100;
  }
}

// ── Paper Transaction ─────────────────────────────────────────────────────────

class PaperTransaction {
  final String id;
  final String type; // 'BUY' | 'SELL'
  final String symbol;
  final String name;
  final double shares;
  final double price; // execution price
  final double totalValue; // shares × price
  final double? realizedPnl; // gross P&L on SELL (before commission)
  final double? commission; // 0.3% of totalValue on SELL
  final double? afterCommissionPnl; // realizedPnl - commission
  final double cashAfter;
  final DateTime timestamp;

  const PaperTransaction({
    required this.id,
    required this.type,
    required this.symbol,
    required this.name,
    required this.shares,
    required this.price,
    required this.totalValue,
    this.realizedPnl,
    this.commission,
    this.afterCommissionPnl,
    required this.cashAfter,
    required this.timestamp,
  });

  bool get isBuy => type == 'BUY';

  /// Net profit as a % of total sale value (after commission).
  double? get profitMarginPct {
    if (realizedPnl == null || totalValue == 0) return null;
    final net = afterCommissionPnl ?? realizedPnl!;
    return (net / totalValue) * 100;
  }

  factory PaperTransaction.fromDoc(DocumentSnapshot doc) {
    final map = doc.data() as Map<String, dynamic>;
    // Read commission — falls back to legacy tax_paid field for old records.
    final commission =
        (map['commission'] as num?)?.toDouble() ??
        (map['tax_paid'] as num?)?.toDouble();
    final realizedPnl = (map['realized_pnl'] as num?)?.toDouble();
    final afterCommissionPnl =
        (map['after_commission_pnl'] as num?)?.toDouble() ??
        (map['after_tax_pnl'] as num?)?.toDouble();

    return PaperTransaction(
      id: doc.id,
      type: map['type'] as String,
      symbol: map['symbol'] as String,
      name: map['name'] as String? ?? map['symbol'] as String,
      shares: (map['shares'] as num).toDouble(),
      price: (map['price'] as num).toDouble(),
      totalValue: (map['total_value'] as num).toDouble(),
      realizedPnl: realizedPnl,
      commission: commission,
      afterCommissionPnl: afterCommissionPnl,
      cashAfter: (map['cash_after'] as num).toDouble(),
      timestamp: _ts(map['created_at']),
    );
  }

  static DateTime _ts(dynamic v) {
    if (v is Timestamp) return v.toDate();
    return DateTime.now();
  }
}
