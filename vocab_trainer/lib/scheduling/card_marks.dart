// I know this / To practise / To learn, on one card.
//
//   I know this   never drilled (Learn and Review leave it out), shown
//                 greyed out, and counts as learned. Can be undone.
//   To practise   a word you've probably met before. It comes up when you
//                 learn the deck it's in, like any other; answered right
//                 the first time, it's learned there and then (it skips the
//                 learning steps: see ReviewService). It counts as learned
//                 once you've gone over it.
//   To learn      an ordinary new card (the default).
//
// To practise and To learn only make sense before you've answered a card in
// a session; after that, FSRS has your real answers. "I know this" works on
// any card.

import '../data/card_store.dart';
import '../data/models.dart';

class CardMarks {
  CardMarks(this._store, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final CardStore _store;
  final DateTime Function() _clock;

  /// Marks [card] (null: To learn). [answered] says whether you've answered
  /// it in a session; if so, only I know this (and undoing it) changes
  /// anything.
  Future<void> set(VocabCard card, CardMark? mark,
      {required bool answered}) async {
    if (mark == card.mark) return;
    final now = _clock();
    if (answered) {
      // FSRS has real answers for it: just stop or restart drilling it.
      final keep = mark == CardMark.known ? CardMark.known : null;
      await _store.setMark(card.id, keep, now);
      return;
    }
    await _store.setMark(card.id, mark, now);
  }
}
