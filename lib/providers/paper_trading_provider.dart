import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/paper_account.dart';
import '../models/paper_trade_order.dart';
import '../services/paper_trading_service.dart';
import 'auth_provider.dart';
import 'firebase_provider.dart';

final paperTradingServiceProvider = Provider<PaperTradingService?>((ref) {
  final userId = ref.watch(userIdProvider);
  if (userId == 'guest_user') return null;
  final db = ref.watch(firebaseProvider);
  return PaperTradingService(db, userId);
});

/// Real-time paper account stream (null = not activated yet).
final paperAccountProvider = StreamProvider<PaperAccount?>((ref) {
  final service = ref.watch(paperTradingServiceProvider);
  if (service == null) return Stream.value(null);
  return service.streamAccount();
});

/// Real-time paper holdings stream.
final paperHoldingsProvider = StreamProvider<List<PaperHolding>>((ref) {
  final service = ref.watch(paperTradingServiceProvider);
  if (service == null) return Stream.value([]);
  return service.streamHoldings();
});

/// Real-time transaction history stream.
final paperTransactionsProvider = StreamProvider<List<PaperTransaction>>((ref) {
  final service = ref.watch(paperTradingServiceProvider);
  if (service == null) return Stream.value([]);
  return service.streamTransactions();
});

/// Real-time stream of all open LONG/SHORT directional trades.
final activeTradesProvider = StreamProvider<List<PaperTradeOrder>>((ref) {
  final service = ref.watch(paperTradingServiceProvider);
  if (service == null) return Stream.value([]);
  return service.streamActiveTrades();
});

final activeTradesForSymbolProvider =
    StreamProvider.family<List<PaperTradeOrder>, String>((ref, symbol) {
  final service = ref.watch(paperTradingServiceProvider);
  if (service == null) return Stream.value([]);
  return service.streamActiveTradesForSymbol(symbol);
});

/// Real-time stream of closed directional trades.
final closedTradesProvider = StreamProvider<List<PaperTradeOrder>>((ref) {
  final service = ref.watch(paperTradingServiceProvider);
  if (service == null) return Stream.value([]);
  return service.streamClosedTrades();
});
