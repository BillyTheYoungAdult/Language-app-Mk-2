// Where the session sends each grade. Behind an interface so the
// controller's tests can check what was graded without a database.

import '../data/card_store.dart';
import '../data/models.dart';
import '../scheduling/card_scheduler.dart';
import 'commands.dart';

abstract class ReviewRecorder {
  /// Records a grade and returns the card with its new schedule. [aiScore]
  /// is an automatic grader's score for this attempt, if there was one.
  Future<VocabCard> record(VocabCard card, Grade grade, DateTime reviewedAt,
      {double? aiScore});
}

/// The real recorder: works out the card's next schedule with FSRS, then
/// logs the review and saves the schedule in one transaction.
class ReviewService implements ReviewRecorder {
  ReviewService(this._store, this._scheduler);

  final CardStore _store;
  final CardScheduler _scheduler;

  @override
  Future<VocabCard> record(VocabCard card, Grade grade, DateTime reviewedAt,
      {double? aiScore}) async {
    final schedule = _scheduler.review(
      cardId: card.id,
      current: card.schedule,
      rating: grade.rating,
      at: reviewedAt,
    );
    await _store.recordReview(
      cardId: card.id,
      rating: grade.rating.value,
      reviewedAt: reviewedAt,
      inputMethod: grade.via.name,
      aiScore: aiScore,
      schedule: schedule,
    );
    return card.withSchedule(schedule);
  }
}
