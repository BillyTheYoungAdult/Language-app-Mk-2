// Where the session sends each grade. Behind an interface so the
// controller's tests can check what was graded without a database.

import 'package:fsrs/fsrs.dart' show Rating;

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
///
/// A "to practise" word (one you've met before) answered correctly the
/// first time is learned there and then: it skips the learning steps, so it
/// doesn't come back that session. Answered wrong, it's learned like any
/// new word.
class ReviewService implements ReviewRecorder {
  ReviewService(this._store, this._scheduler, {CardScheduler? graduating})
      : _graduating = graduating ?? CardScheduler(graduating: true);

  final CardStore _store;
  final CardScheduler _scheduler;
  final CardScheduler _graduating;

  @override
  Future<VocabCard> record(VocabCard card, Grade grade, DateTime reviewedAt,
      {double? aiScore}) async {
    final practisedFirstTime = card.mark == CardMark.practise &&
        card.schedule == null &&
        grade.rating != Rating.again;
    final scheduler = practisedFirstTime ? _graduating : _scheduler;
    final schedule = scheduler.review(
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
