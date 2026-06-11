import 'package:cloud_firestore/cloud_firestore.dart';

/// A directional paper trade with TP / SL auto-close.
///
/// Firestore path: users/{uid}/paper_trade_orders/{id}
class PaperTradeOrder {
  final String id;
  final String direction; // 'LONG' | 'SHORT'
  final String symbol;
  final String name;
  final String assetType;
  final double entryPrice;
  final double? currentPrice;
  final double takeProfit;
  final double stopLoss;
  final double quantity;
  final double notional;
  final String status; // 'OPEN' | 'CLOSED'
  final String? closeReason; // 'TP_HIT' | 'SL_HIT' | 'MANUAL_CLOSE'
  final double? closePrice;
  final double entryFee;
  final double? exitFee;
  final double? grossPnl;
  final double? commission;
  final double? netPnl;
  final double? pnlPercent;
  final double riskReward;
  final bool isPaperTrade;
  final double cashAfter;
  final DateTime openedAt;
  final DateTime? closedAt;

  const PaperTradeOrder({
    required this.id,
    required this.direction,
    required this.symbol,
    required this.name,
    required this.assetType,
    required this.entryPrice,
    this.currentPrice,
    required this.takeProfit,
    required this.stopLoss,
    required this.quantity,
    required this.notional,
    required this.status,
    this.closeReason,
    this.closePrice,
    required this.entryFee,
    this.exitFee,
    this.grossPnl,
    this.commission,
    this.netPnl,
    this.pnlPercent,
    required this.riskReward,
    this.isPaperTrade = true,
    required this.cashAfter,
    required this.openedAt,
    this.closedAt,
  });

  bool get isLong => direction == 'LONG';
  bool get isOpen => status == 'OPEN';
  String get side => isLong ? 'long' : 'short';
  double get exitCommission => exitFee ?? commission ?? 0;
  double get totalFees => entryFee + exitCommission;

  double get potentialProfit => isLong
      ? (takeProfit - entryPrice) * quantity
      : (entryPrice - takeProfit) * quantity;

  double get potentialLoss => isLong
      ? (entryPrice - stopLoss) * quantity
      : (stopLoss - entryPrice) * quantity;

  double get riskRewardRatio =>
      riskReward > 0 ? riskReward : (potentialLoss > 0 ? potentialProfit / potentialLoss : 0);

  double get positionValue => notional > 0 ? notional : entryPrice * quantity;

  double unrealizedPnl(double currentPrice) => isLong
      ? (currentPrice - entryPrice) * quantity
      : (entryPrice - currentPrice) * quantity;

  double pnlPercentAt(double price) =>
      positionValue > 0 ? unrealizedPnl(price) / positionValue * 100 : 0;

  factory PaperTradeOrder.fromDoc(DocumentSnapshot doc) {
    final map = doc.data() as Map<String, dynamic>;
    final side = map['side'] as String?;
    final direction =
        (map['direction'] as String? ?? side?.toUpperCase() ?? 'LONG').toUpperCase();
    final quantity = _num(map['quantity']);
    final entryPrice = _num(map['entry_price'] ?? map['entryPrice']);
    final notional = _num(map['notional']);

    return PaperTradeOrder(
      id: doc.id,
      direction: direction,
      symbol: map['symbol'] as String? ?? '',
      name: map['name'] as String? ?? map['symbol'] as String? ?? '',
      assetType: map['asset_type'] as String? ?? map['assetType'] as String? ?? 'stock',
      entryPrice: entryPrice,
      currentPrice: _numOrNull(map['current_price'] ?? map['currentPrice']),
      takeProfit: _num(map['take_profit'] ?? map['takeProfit']),
      stopLoss: _num(map['stop_loss'] ?? map['stopLoss']),
      quantity: quantity,
      notional: notional > 0 ? notional : entryPrice * quantity,
      status: (map['status'] as String? ?? 'OPEN').toUpperCase(),
      closeReason: map['close_reason'] as String?,
      closePrice: _numOrNull(map['close_price'] ?? map['exit_price']),
      entryFee: _num(map['entry_fee']),
      exitFee: _numOrNull(map['exit_fee']),
      grossPnl: _numOrNull(map['gross_pnl']),
      commission: _numOrNull(map['commission']),
      netPnl: _numOrNull(map['net_pnl']),
      pnlPercent: _numOrNull(map['pnl_percent']),
      riskReward: _num(map['risk_reward']),
      isPaperTrade: map['is_paper_trade'] as bool? ?? true,
      cashAfter: _num(map['cash_after']),
      openedAt: _ts(map['opened_at']),
      closedAt: map['closed_at'] != null ? _ts(map['closed_at']) : null,
    );
  }

  static double _num(dynamic value) {
    if (value is num) return value.toDouble();
    return 0;
  }

  static double? _numOrNull(dynamic value) {
    if (value is num) return value.toDouble();
    return null;
  }

  static DateTime _ts(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String) return DateTime.tryParse(value) ?? DateTime.now();
    return DateTime.now();
  }
}
