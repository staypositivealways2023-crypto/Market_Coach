import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/pulse_event.dart';
import 'watchlist_service_provider.dart';

/// Streams the pulse data for a single watchlist symbol.
/// Emits null until the backend worker has written a pulse field.
final symbolPulseProvider =
    StreamProvider.family<WatchlistPulse?, String>((ref, symbol) {
  final svc = ref.watch(watchlistServiceProvider);
  return svc.streamPulse(symbol);
});

/// Total unseen pulse event count across ALL watchlist symbols.
/// Used to drive the Home tab badge in the bottom nav.
final unseenPulseCountProvider = Provider<int>((ref) {
  final symbols =
      ref.watch(watchlistSymbolsProvider).valueOrNull ?? const <String>{};
  var total = 0;
  for (final symbol in symbols) {
    final pulse = ref.watch(symbolPulseProvider(symbol)).valueOrNull;
    if (pulse != null) total += pulse.unseenCount;
  }
  return total;
});
