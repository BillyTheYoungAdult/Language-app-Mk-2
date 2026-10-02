// A thin wrapper around the fsrs package: given a card's schedule and a
// rating, work out its next schedule. Everything else in the app deals in
// our own CardSchedule; only this file knows the fsrs package's classes.

// `as fsrs` puts the package's names behind a prefix (fsrs.Card, fsrs.State),
// so they can't clash with Flutter's Card and State.
import 'package:fsrs/fsrs.dart' as fsrs;

import '../data/models.dart';

/// DEBUG: when true, learning steps shrink to 10 s / 30 s (relearning 30 s)
/// so cards come back within seconds while testing. Off for real use:
/// CLAUDE.md's agreed values are 1 min and 10 min for learning and 10 min
/// for relearning.
const debugShortSteps = false;

const _learningSteps = debugShortSteps
    ? [Duration(seconds: 10), Duration(seconds: 30)]
    : [Duration(minutes: 1), Duration(minutes: 10)];
const _relearningSteps = debugShortSteps
    ? [Duration(seconds: 30)]
    : [Duration(minutes: 10)];

class CardScheduler {
  /// [enableFuzzing] adds a little randomness to long intervals so cards
  /// learned together don't stay clumped together forever. Tests turn it off
  /// to get exact, repeatable dates.
  CardScheduler({bool enableFuzzing = true})
      : _fsrs = fsrs.Scheduler(
          desiredRetention: 0.9,
          learningSteps: _learningSteps,
          relearningSteps: _relearningSteps,
          enableFuzzing: enableFuzzing,
        );

  final fsrs.Scheduler _fsrs;

  /// The schedule after grading a card [rating] at time [at]. [current] is
  /// null for a card that has never been graded.
  CardSchedule review({
    required int cardId,
    required CardSchedule? current,
    required fsrs.Rating rating,
    required DateTime at,
  }) {
    final before = current == null
        ? fsrs.Card(cardId: cardId, due: at.toUtc())
        : fsrs.Card(
            cardId: cardId,
            state: fsrs.State.fromValue(current.state),
            step: current.step,
            stability: current.stability,
            difficulty: current.difficulty,
            due: current.due.toUtc(),
            lastReview: current.lastReview?.toUtc(),
          );
    // fsrs insists on UTC times.
    final after =
        _fsrs.reviewCard(before, rating, reviewDateTime: at.toUtc()).card;
    return CardSchedule(
      state: after.state.value,
      step: after.step,
      stability: after.stability,
      difficulty: after.difficulty,
      due: after.due,
      lastReview: after.lastReview,
    );
  }
}
