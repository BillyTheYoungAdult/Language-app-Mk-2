// Builds the batch of cards a session will play, before it starts.
//
//   Review: cards already seen that are due now, in the "review order"
//           setting. One deck, one course's decks, or the home screen's
//           Review: every deck in the chosen language that's included in
//           Review.
//   Learn:  never-seen cards from one deck, in import order, or from a
//           course, in course order (its decks in turn).
//
// Cards without audio yet, and cards marked "I know this", are never played.
// At most "cards per session" (a setting) at a time, except Review in
// continuous mode, which takes everything due.

import '../data/card_store.dart';
import '../data/models.dart';
import '../data/settings.dart';

enum SessionKind { learn, review }

/// What a session is for: which kind, which deck or language, and the title
/// to show.
class SessionPlan {
  /// Review one deck ([deckId]), one course ([courseId]), or the home
  /// screen's Review: every included deck in [language] (a base language
  /// such as `fr`).
  const SessionPlan.review({
    this.deckId,
    this.courseId,
    this.language,
    required this.title,
  }) : kind = SessionKind.review;

  /// Learn one deck ([deckId]) or the next words of a course ([courseId]).
  /// [language] is its base language, for the workload warning.
  const SessionPlan.learn({
    this.deckId,
    this.courseId,
    required String this.language,
    required this.title,
  })  : assert(deckId != null || courseId != null),
        kind = SessionKind.learn;

  final SessionKind kind;
  final int? deckId;
  final int? courseId;

  /// A base language such as `fr`. For a Review without a deck, which
  /// language's decks to cover; for Learn, the deck's language.
  final String? language;
  final String title;

  /// The home screen's Review over a whole language, rather than one deck
  /// or course. These count towards the continuous-mode offer.
  bool get isReviewAll =>
      kind == SessionKind.review && deckId == null && courseId == null;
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
            courseId: plan.courseId,
            language: plan.language,
            now: _clock(),
            order: _settings.reviewOrder,
            limit: _settings.continuousReview
                ? null // Continuous mode: everything due.
                : _settings.cardsPerSession,
          ),
        SessionKind.learn => plan.courseId != null
            ? _store.newCardsInCourse(
                courseId: plan.courseId!,
                limit: _settings.cardsPerSession,
              )
            : _store.newCards(
                deckId: plan.deckId!,
                limit: _settings.cardsPerSession,
              ),
      };

  /// How many cards are due for review: one deck, one course, or (without
  /// either) the included decks in [language].
  Future<int> dueCount({int? deckId, int? courseId, String? language}) =>
      _store.countDue(
          deckId: deckId, courseId: courseId, language: language, now: _clock());

  /// How many cards in a deck can be learned now (they have audio, and
  /// aren't marked "I know this").
  Future<int> newCount(int deckId) => _store.countNew(deckId);

  /// The same, for a whole course.
  Future<int> newCountInCourse(int courseId) =>
      _store.countNewInCourse(courseId);

  /// How many cards [plan] still has to offer (for "N more" buttons).
  Future<int> remainingFor(SessionPlan plan) => switch (plan.kind) {
        SessionKind.review => dueCount(
            deckId: plan.deckId,
            courseId: plan.courseId,
            language: plan.language),
        SessionKind.learn => plan.courseId != null
            ? newCountInCourse(plan.courseId!)
            : newCount(plan.deckId!),
      };
}
