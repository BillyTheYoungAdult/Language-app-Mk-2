// I know this / Practise this / Don't know, on one card.
//
//   I know this     never drilled (Learn and Review leave it out), shown
//                   greyed out, and counts as learned. Can be undone.
//   Practise this   for a word you've met before: its first answer is
//                   recorded as Hard (input "marked"), so it skips the
//                   learning steps and comes back in a day or two. A card
//                   with no audio yet gets that answer when its audio is made.
//   Don't know      an ordinary new card (the default).
//
// Practise and Don't know only make sense before you've answered a card in a
// session; after that, FSRS has your real answers. "I know this" works on
// any card.

import 'package:fsrs/fsrs.dart' show Rating;

import '../data/card_store.dart';
import '../data/models.dart';
import 'card_scheduler.dart';

class CardMarks {
  CardMarks(this._store, this._scheduler, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final CardStore _store;
  final CardScheduler _scheduler;
  final DateTime Function() _clock;

  /// Marks [card] (null: Don't know). [answered] says whether you've
  /// answered it in a session; if so, only I know this (and undoing it)
  /// changes anything.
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
    if (card.mark == CardMark.practise) {
      // No longer "practise": take back its recorded answer.
      await _store.clearMarkedReviews(card.id);
    }
    await _store.setMark(card.id, mark, now);
    if (mark == CardMark.practise && card.hasAudio) {
      final fresh = await _store.card(card.id);
      if (fresh != null) await applyPractise(fresh);
    }
  }

  /// A "Practise this" card's first answer, graded Hard, unless it has one.
  /// Called when it's marked (if it has audio) or when its audio is made.
  Future<void> applyPractise(VocabCard card) async {
    if (card.mark != CardMark.practise || card.schedule != null) return;
    final now = _clock();
    await _store.recordReview(
      cardId: card.id,
      rating: Rating.hard.value,
      reviewedAt: now,
      inputMethod: CardStore.markedInput,
      schedule: _scheduler.review(
          cardId: card.id, current: null, rating: Rating.hard, at: now),
    );
  }
}
