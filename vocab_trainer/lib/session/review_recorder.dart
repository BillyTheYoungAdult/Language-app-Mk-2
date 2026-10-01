// Where the session logs graded attempts. Behind an interface so the
// controller's tests can check what was logged without a database.

import '../data/card_store.dart';
import '../data/models.dart';
import 'commands.dart';

abstract class ReviewRecorder {
  Future<void> record(VocabCard card, Grade grade, DateTime reviewedAt);
}

/// The real recorder: one row in the `reviews` table per grade.
class StoreReviewRecorder implements ReviewRecorder {
  StoreReviewRecorder(this._store);

  final CardStore _store;

  @override
  Future<void> record(VocabCard card, Grade grade, DateTime reviewedAt) =>
      _store.insertReview(
        cardId: card.id,
        rating: grade.rating.value,
        reviewedAt: reviewedAt,
        inputMethod: grade.via.name,
      );
}
