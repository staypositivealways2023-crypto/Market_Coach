import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/paper_account.dart';
import '../models/paper_trade_order.dart';
import 'paper_trade_calculator.dart';

/// Manages all paper trading operations in Firestore.
///
/// Firestore layout (all under users/{uid}):
///   paper/account               — one doc: cash_balance, is_active
///   paper_holdings/{symbol}     — one doc per BUY/SELL position
///   paper_transactions/{id}     — one doc per BUY/SELL trade
///   paper_trade_orders/{id}     — one doc per LONG/SHORT directional trade
///
/// Commission model (replaces capital gains tax):
///   Commission = 0.3% of exit transaction value on every SELL / close.
///   Applied regardless of profit or loss.
class PaperTradingService {
  static const double commissionRate = PaperTradeCalculator.commissionRate;

  final FirebaseFirestore _db;
  final String _userId;

  PaperTradingService(this._db, this._userId);

  // ── References ──────────────────────────────────────────────────────────────

  DocumentReference _accountDoc() =>
      _db.collection('users').doc(_userId).collection('paper').doc('account');

  CollectionReference _holdingsCol() =>
      _db.collection('users').doc(_userId).collection('paper_holdings');

  CollectionReference _txCol() =>
      _db.collection('users').doc(_userId).collection('paper_transactions');

  CollectionReference _ordersCol() =>
      _db.collection('users').doc(_userId).collection('paper_trade_orders');

  // ── Account ─────────────────────────────────────────────────────────────────

  Stream<PaperAccount?> streamAccount() {
    return _accountDoc().snapshots().map((snap) {
      if (!snap.exists) return null;
      return PaperAccount.fromMap(snap.data() as Map<String, dynamic>);
    });
  }

  /// Creates the paper trading account with \$1,000,000 starting balance.
  Future<void> activate() async {
    await _accountDoc().set({
      'cash_balance': PaperAccount.startingBalance,
      'is_active': true,
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  // ── Holdings ─────────────────────────────────────────────────────────────────

  Stream<List<PaperHolding>> streamHoldings() {
    return _holdingsCol().snapshots().map((snap) => snap.docs
        .map((d) => PaperHolding.fromMap(d.data() as Map<String, dynamic>))
        .where((h) => h.shares > 0)
        .toList());
  }

  Future<PaperHolding?> getHolding(String symbol) async {
    final doc = await _holdingsCol().doc(symbol.toUpperCase()).get();
    if (!doc.exists) return null;
    return PaperHolding.fromMap(doc.data() as Map<String, dynamic>);
  }

  // ── Transactions ─────────────────────────────────────────────────────────────

  Stream<List<PaperTransaction>> streamTransactions({int limit = 50}) {
    return _txCol()
        .orderBy('created_at', descending: true)
        .limit(limit)
        .snapshots()
        .map((snap) => snap.docs.map(PaperTransaction.fromDoc).toList());
  }

  // ── BUY / SELL (existing system) ──────────────────────────────────────────────

  /// Buy [shares] of [symbol] at [price].
  /// Returns null on success, or an error message string.
  Future<String?> buy(
      String symbol, String name, double shares, double price) async {
    symbol = symbol.toUpperCase();
    final totalCost = shares * price;

    final accountSnap = await _accountDoc().get();
    if (!accountSnap.exists) return 'Paper trading account not activated.';
    final account =
        PaperAccount.fromMap(accountSnap.data() as Map<String, dynamic>);

    if (account.cashBalance < totalCost) {
      return 'Insufficient funds. Available: \$${account.cashBalance.toStringAsFixed(2)}, '
          'Required: \$${totalCost.toStringAsFixed(2)}';
    }

    final newCash = account.cashBalance - totalCost;

    final holdingSnap = await _holdingsCol().doc(symbol).get();
    double newShares = shares;
    double newAvgCost = price;
    bool isNewPosition = !holdingSnap.exists;

    if (!isNewPosition) {
      final existing =
          PaperHolding.fromMap(holdingSnap.data() as Map<String, dynamic>);
      final totalShares = existing.shares + shares;
      newAvgCost =
          ((existing.shares * existing.avgCost) + (shares * price)) /
          totalShares;
      newShares = totalShares;
    }

    final batch = _db.batch();

    batch.update(_accountDoc(), {'cash_balance': newCash});

    if (isNewPosition) {
      batch.set(_holdingsCol().doc(symbol), {
        'symbol': symbol,
        'name': name,
        'shares': newShares,
        'avg_cost': newAvgCost,
        'first_purchased_at': FieldValue.serverTimestamp(),
        'updated_at': FieldValue.serverTimestamp(),
      });
    } else {
      batch.update(_holdingsCol().doc(symbol), {
        'shares': newShares,
        'avg_cost': newAvgCost,
        'updated_at': FieldValue.serverTimestamp(),
      });
    }

    batch.set(_txCol().doc(), {
      'type': 'BUY',
      'symbol': symbol,
      'name': name,
      'shares': shares,
      'price': price,
      'total_value': totalCost,
      'realized_pnl': null,
      'commission': null,
      'after_commission_pnl': null,
      'cash_after': newCash,
      'created_at': FieldValue.serverTimestamp(),
    });

    await batch.commit();
    return null;
  }

  /// Sell [shares] of [symbol] at [price].
  /// Commission = 0.3% of total exit value.
  /// Returns null on success, or an error message string.
  Future<String?> sell(
      String symbol, String name, double shares, double price) async {
    symbol = symbol.toUpperCase();
    final totalValue = shares * price;

    final accountSnap = await _accountDoc().get();
    if (!accountSnap.exists) return 'Paper trading account not activated.';
    final account =
        PaperAccount.fromMap(accountSnap.data() as Map<String, dynamic>);

    final holdingSnap = await _holdingsCol().doc(symbol).get();
    if (!holdingSnap.exists) return 'You do not hold any $symbol shares.';

    final holding =
        PaperHolding.fromMap(holdingSnap.data() as Map<String, dynamic>);
    if (holding.shares < shares) {
      return 'Insufficient shares. You own ${holding.shares.toStringAsFixed(4)} $symbol.';
    }

    // ── Commission ──────────────────────────────────────────────────────────
    final grossPnl = (price - holding.avgCost) * shares;
    final commission = totalValue * commissionRate;
    final afterCommissionPnl = grossPnl - commission;

    // Cash received = sale proceeds minus commission
    final newCash = account.cashBalance + totalValue - commission;
    final remainingShares = holding.shares - shares;

    final batch = _db.batch();

    batch.update(_accountDoc(), {'cash_balance': newCash});

    if (remainingShares <= 0.0001) {
      batch.delete(_holdingsCol().doc(symbol));
    } else {
      batch.update(_holdingsCol().doc(symbol), {
        'shares': remainingShares,
        'updated_at': FieldValue.serverTimestamp(),
      });
    }

    batch.set(_txCol().doc(), {
      'type': 'SELL',
      'symbol': symbol,
      'name': name,
      'shares': shares,
      'price': price,
      'total_value': totalValue,
      'realized_pnl': grossPnl,
      'commission': commission,
      'after_commission_pnl': afterCommissionPnl,
      'cash_after': newCash,
      'created_at': FieldValue.serverTimestamp(),
    });

    await batch.commit();
    return null;
  }

  // ── LONG / SHORT Directional Trades ──────────────────────────────────────────

  /// Stream of open directional trades (any symbol).
  Stream<List<PaperTradeOrder>> streamActiveTrades() {
    return _ordersCol()
        .where('status', isEqualTo: 'OPEN')
        .orderBy('opened_at', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(PaperTradeOrder.fromDoc).toList());
  }

  /// Stream of open trades for a specific symbol.
  Stream<List<PaperTradeOrder>> streamActiveTradesForSymbol(String symbol) {
    return _ordersCol()
        .where('status', isEqualTo: 'OPEN')
        .where('symbol', isEqualTo: symbol.toUpperCase())
        .snapshots()
        .map((snap) => snap.docs.map(PaperTradeOrder.fromDoc).toList());
  }

  /// Stream of closed trades (most recent first).
  Stream<List<PaperTradeOrder>> streamClosedTrades({int limit = 50}) {
    return _ordersCol()
        .where('status', isEqualTo: 'CLOSED')
        .orderBy('closed_at', descending: true)
        .limit(limit)
        .snapshots()
        .map((snap) => snap.docs.map(PaperTradeOrder.fromDoc).toList());
  }

  /// Open a LONG or SHORT directional paper trade.
  ///
  /// Deducts entryPrice × quantity from cash immediately.
  /// Returns null on success, or an error message string.
  Future<String?> openDirectionalTrade({
    required String symbol,
    required String name,
    required String direction, // 'LONG' | 'SHORT'
    required double entryPrice,
    required double takeProfit,
    required double stopLoss,
    required double quantity,
    String assetType = 'stock',
  }) async {
    symbol = symbol.toUpperCase();
    direction = direction.toUpperCase();
    final isLong = direction == 'LONG';
    final estimate = PaperTradeCalculator.estimate(
      isLong: isLong,
      entryPrice: entryPrice,
      currentPrice: entryPrice,
      takeProfit: takeProfit,
      stopLoss: stopLoss,
      quantity: quantity,
    );
    if (!estimate.isValid) return 'Invalid paper trade setup.';
    final requiredCash = estimate.notional + estimate.entryFee;

    final accountSnap = await _accountDoc().get();
    if (!accountSnap.exists) return 'Paper trading account not activated.';
    final account =
        PaperAccount.fromMap(accountSnap.data() as Map<String, dynamic>);

    if (account.cashBalance < requiredCash) {
      return 'Insufficient funds. Available: \$${account.cashBalance.toStringAsFixed(2)}, '
          'Required: \$${requiredCash.toStringAsFixed(2)}';
    }

    final newCash = account.cashBalance - requiredCash;

    final batch = _db.batch();
    batch.update(_accountDoc(), {'cash_balance': newCash});
    batch.set(_ordersCol().doc(), {
      'direction': direction,
      'side': isLong ? 'long' : 'short',
      'symbol': symbol,
      'name': name,
      'asset_type': assetType,
      'entry_price': entryPrice,
      'current_price': entryPrice,
      'take_profit': takeProfit,
      'stop_loss': stopLoss,
      'quantity': quantity,
      'notional': estimate.notional,
      'entry_fee': estimate.entryFee,
      'exit_fee': null,
      'status': 'OPEN',
      'close_reason': null,
      'close_price': null,
      'exit_price': null,
      'gross_pnl': null,
      'commission': null,
      'net_pnl': null,
      'pnl_percent': 0,
      'risk_reward': estimate.riskReward,
      'is_paper_trade': true,
      'cash_after': newCash,
      'opened_at': FieldValue.serverTimestamp(),
      'closed_at': null,
    });

    await batch.commit();
    return null;
  }

  /// Close a directional trade at [closePrice] with a given [reason].
  ///
  /// Commission = 0.3% of exit value (closePrice × quantity).
  Future<void> closeDirectionalTrade({
    required String tradeId,
    required PaperTradeOrder trade,
    required double closePrice,
    required String reason, // 'TP_HIT' | 'SL_HIT' | 'MANUAL_CLOSE'
  }) async {
    final accountSnap = await _accountDoc().get();
    if (!accountSnap.exists) return;
    final account =
        PaperAccount.fromMap(accountSnap.data() as Map<String, dynamic>);

    final estimate = PaperTradeCalculator.forTrade(trade, closePrice);

    // Return reserved notional plus gross P/L, less the exit fee.
    // Entry fee was already deducted when the trade opened.
    final cashReturn = trade.positionValue + estimate.grossPnl - estimate.exitFee;
    final newCash = account.cashBalance + cashReturn;

    final batch = _db.batch();
    batch.update(_accountDoc(), {'cash_balance': newCash});
    batch.update(_ordersCol().doc(tradeId), {
      'status': 'CLOSED',
      'close_reason': reason,
      'close_price': closePrice,
      'exit_price': closePrice,
      'current_price': closePrice,
      'gross_pnl': estimate.grossPnl,
      'exit_fee': estimate.exitFee,
      'commission': estimate.exitFee,
      'net_pnl': estimate.netPnl,
      'pnl_percent': estimate.pnlPercent,
      'cash_after': newCash,
      'closed_at': FieldValue.serverTimestamp(),
    });

    await batch.commit();
  }

  /// Check open trades for [symbol] against [currentPrice] and auto-close
  /// any that have hit their TP or SL.
  ///
  /// Call this whenever a live price update is received for [symbol].
  Future<void> checkAndCloseTrades(String symbol, double currentPrice) async {
    final snap = await _ordersCol()
        .where('status', isEqualTo: 'OPEN')
        .where('symbol', isEqualTo: symbol.toUpperCase())
        .get();

    if (snap.docs.isEmpty) return;

    for (final doc in snap.docs) {
      final trade = PaperTradeOrder.fromDoc(doc);
      String? reason;

      if (trade.isLong) {
        if (currentPrice >= trade.takeProfit) reason = 'TP_HIT';
        if (currentPrice <= trade.stopLoss) reason = 'SL_HIT';
      } else {
        if (currentPrice <= trade.takeProfit) reason = 'TP_HIT';
        if (currentPrice >= trade.stopLoss) reason = 'SL_HIT';
      }

      if (reason != null) {
        await closeDirectionalTrade(
          tradeId: doc.id,
          trade: trade,
          closePrice: currentPrice,
          reason: reason,
        );
      } else {
        final estimate = PaperTradeCalculator.forTrade(trade, currentPrice);
        await doc.reference.update({
          'current_price': currentPrice,
          'gross_pnl': estimate.grossPnl,
          'net_pnl': estimate.netPnl,
          'pnl_percent': estimate.pnlPercent,
        });
      }
    }
  }

  // ── Account Reset ─────────────────────────────────────────────────────────────

  /// Reset account back to \$1M and wipe all holdings / transactions / orders.
  Future<void> resetAccount() async {
    final holdingsSnap = await _holdingsCol().get();
    final txSnap = await _txCol().get();
    final ordersSnap = await _ordersCol().get();

    final batch = _db.batch();
    for (final doc in holdingsSnap.docs) {
      batch.delete(doc.reference);
    }
    for (final doc in txSnap.docs) {
      batch.delete(doc.reference);
    }
    for (final doc in ordersSnap.docs) {
      batch.delete(doc.reference);
    }
    batch.set(_accountDoc(), {
      'cash_balance': PaperAccount.startingBalance,
      'is_active': true,
      'created_at': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }
}
