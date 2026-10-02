// Builds today's queue: the cards a session will play, before it starts.
//
//   1. Due cards (already graded at least once, due now), earliest due first.
//      For "Review all decks" that's across every deck, in due order.
//   2. Then new cards, up to each deck's daily allowance: the new-cards-per-
//      day setting minus the new cards that deck has already introduced
//      today.

import 'dart:math';

import '../data/card_store.dart';
import '../data/models.dart';
import '../data/settings.dart';

/// Counts for showing before a session: "Due 3 · New 10".
class QueueSummary {
  QueueSummary({required this.due, required this.newCards});

  final int due;
  final int newCards;

  int get total => due + newCards;
}

class DailyQueueBuilder {
  DailyQueueBuilder({
    required this._store,
    required this._settings,
    this._clock = DateTime.now,
  });

  final CardStore _store;
  final Settings _settings;
  final DateTime Function() _clock;

  /// Today's queue for one deck, or for every deck when [deckId] is null.
  Future<List<VocabCard>> build({int? deckId}) async {
    final now = _clock();
    final due = await _store.dueCards(deckId: deckId, now: now);

    // Oldest deck first, so new cards come in a stable order.
    final deckIds = deckId != null
        ? [deckId]
        : [for (final deck in await _store.decks()) deck.id]..sort();
    final fresh = <VocabCard>[];
    for (final id in deckIds) {
      final introducedToday = await _store.cardsFirstReviewedSince(
          deckId: id, since: startOfDay(now));
      final allowance = max(0, _settings.newCardsPerDay - introducedToday);
      if (allowance > 0) {
        fresh.addAll(await _store.newCards(deckId: id, limit: allowance));
      }
    }
    return [...due, ...fresh];
  }

  Future<QueueSummary> summary({int? deckId}) async {
    final queue = await build(deckId: deckId);
    final newCards = queue.where((card) => card.isNew).length;
    return QueueSummary(due: queue.length - newCards, newCards: newCards);
  }
}

/// Midnight at the start of [now]'s day, in the phone's own time zone.
DateTime startOfDay(DateTime now) {
  final local = now.toLocal();
  return DateTime(local.year, local.month, local.day);
}
