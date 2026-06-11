import '../models/paper_trade_order.dart';

class PaperTradeEstimate {
  final double quantity;
  final double notional;
  final double grossPnl;
  final double pnlPercent;
  final double riskPerUnit;
  final double rewardPerUnit;
  final double maxRisk;
  final double maxReward;
  final double riskReward;
  final double entryFee;
  final double exitFee;
  final double totalFees;
  final double netPnl;
  final bool isValid;

  const PaperTradeEstimate({
    required this.quantity,
    required this.notional,
    required this.grossPnl,
    required this.pnlPercent,
    required this.riskPerUnit,
    required this.rewardPerUnit,
    required this.maxRisk,
    required this.maxReward,
    required this.riskReward,
    required this.entryFee,
    required this.exitFee,
    required this.totalFees,
    required this.netPnl,
    required this.isValid,
  });
}

class PaperTradeCalculator {
  static const double commissionRate = 0.003;

  static PaperTradeEstimate estimate({
    required bool isLong,
    required double entryPrice,
    required double currentPrice,
    required double takeProfit,
    required double stopLoss,
    required double quantity,
  }) {
    final notional = entryPrice > 0 && quantity > 0 ? entryPrice * quantity : 0.0;
    final exitNotional =
        currentPrice > 0 && quantity > 0 ? currentPrice * quantity : 0.0;
    final grossPnl = grossPnlFor(
      isLong: isLong,
      entryPrice: entryPrice,
      exitPrice: currentPrice,
      quantity: quantity,
    );
    final riskPerUnit = isLong ? entryPrice - stopLoss : stopLoss - entryPrice;
    final rewardPerUnit =
        isLong ? takeProfit - entryPrice : entryPrice - takeProfit;
    final maxRisk = riskPerUnit > 0 ? riskPerUnit * quantity : 0.0;
    final maxReward = rewardPerUnit > 0 ? rewardPerUnit * quantity : 0.0;
    final entryFee = fee(notional);
    final exitFee = fee(exitNotional);
    final totalFees = entryFee + exitFee;

    return PaperTradeEstimate(
      quantity: quantity,
      notional: notional,
      grossPnl: grossPnl,
      pnlPercent: notional > 0 ? grossPnl / notional * 100 : 0.0,
      riskPerUnit: riskPerUnit,
      rewardPerUnit: rewardPerUnit,
      maxRisk: maxRisk,
      maxReward: maxReward,
      riskReward: riskPerUnit > 0 ? rewardPerUnit / riskPerUnit : 0.0,
      entryFee: entryFee,
      exitFee: exitFee,
      totalFees: totalFees,
      netPnl: grossPnl - totalFees,
      isValid: entryPrice > 0 &&
          takeProfit > 0 &&
          stopLoss > 0 &&
          quantity > 0 &&
          riskPerUnit > 0 &&
          rewardPerUnit > 0,
    );
  }

  static PaperTradeEstimate forTrade(
    PaperTradeOrder trade,
    double currentPrice,
  ) {
    return estimate(
      isLong: trade.isLong,
      entryPrice: trade.entryPrice,
      currentPrice: currentPrice,
      takeProfit: trade.takeProfit,
      stopLoss: trade.stopLoss,
      quantity: trade.quantity,
    );
  }

  static double grossPnlFor({
    required bool isLong,
    required double entryPrice,
    required double exitPrice,
    required double quantity,
  }) {
    if (entryPrice <= 0 || exitPrice <= 0 || quantity <= 0) return 0.0;
    return isLong
        ? (exitPrice - entryPrice) * quantity
        : (entryPrice - exitPrice) * quantity;
  }

  static double fee(double notional) => notional > 0 ? notional * commissionRate : 0.0;
}
