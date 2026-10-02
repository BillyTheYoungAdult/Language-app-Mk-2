// Checks our wrapper drives FSRS as CLAUDE.md describes: learning steps of
// 1 min and 10 min.

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:vocab_trainer/scheduling/card_scheduler.dart';

void main() {
  final scheduler = CardScheduler(enableFuzzing: false);
  final t0 = DateTime.utc(2026, 10, 1, 12);

  test('debug steps are off (the real 1 min / 10 min)', () {
    expect(debugShortSteps, isFalse);
  });

  test('a new card graded wrong comes back after the first step', () {
    final s = scheduler.review(
        cardId: 1, current: null, rating: Rating.again, at: t0);

    expect(s.due, t0.add(const Duration(minutes: 1)));
    expect(s.state, 1); // Learning.
    expect(s.lastReview, t0);
  });

  test('a new card graded correct moves to the second step', () {
    final s =
        scheduler.review(cardId: 1, current: null, rating: Rating.good, at: t0);

    expect(s.due, t0.add(const Duration(minutes: 10)));
    expect(s.step, 1);
  });

  test('correct twice graduates the card to days away', () {
    final first =
        scheduler.review(cardId: 1, current: null, rating: Rating.good, at: t0);
    final t1 = t0.add(const Duration(minutes: 10));
    final second = scheduler.review(
        cardId: 1, current: first, rating: Rating.good, at: t1);

    expect(second.state, 2); // Review.
    expect(second.due.difference(t1), greaterThanOrEqualTo(const Duration(days: 1)));
  });
}
