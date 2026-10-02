// Builds the batch of cards a session will play, before it starts.
//
//   Review: cards already seen that are due now, most overdue first. One
//           deck, or all decks.
//   Learn:  never-seen cards from one deck, in import order.
//
// Either way, at most "cards per session" (a setting) at a time.

import '../data/card_store.dart';
import '../data/models.dart';
import '../data/settings.dart';

enum SessionKind { learn, review }

/// What a session is for: which kind, which deck (null = all decks for a
/// review), and the title to show.
class SessionPlan {
  const SessionPlan.review({this.deckId, required this.title})
      : kind = SessionKind.review;

  const SessionPlan.learn({required int this.deckId, required this.title})
      : kind = SessionKind.learn;

  final SessionKind kind;
  final int? deckId;
  final String title;
}

class StudyQueues {
  StudyQueues({
    required this._store,
    required this._settings,
    this._clock = DateTime.now,
  });

  final CardStore _store;
  final Settings _settings;
  final DateTime Function() _clock;

  /// The next batch for [plan]; empty when there's nothing left.
  Future<List<VocabCard>> batchFor(SessionPlan plan) => switch (plan.kind) {
        SessionKind.review => _store.dueCards(
            deckId: plan.deckId,
            now: _clock(),
            limit: _settings.cardsPerSession,
          ),
        SessionKind.learn => _store.newCards(
            deckId: plan.deckId!,
            limit: _settings.cardsPerSession,
          ),
      };

  /// How many cards are due for review (one deck, or all when null).
  Future<int> dueCount({int? deckId}) =>
      _store.countDue(deckId: deckId, now: _clock());

  /// How many cards in a deck haven't been learned yet.
  Future<int> newCount(int deckId) => _store.countNew(deckId);

  /// How many cards [plan] still has to offer (for "N more" buttons).
  Future<int> remainingFor(SessionPlan plan) => switch (plan.kind) {
        SessionKind.review => dueCount(deckId: plan.deckId),
        SessionKind.learn => newCount(plan.deckId!),
      };
}
