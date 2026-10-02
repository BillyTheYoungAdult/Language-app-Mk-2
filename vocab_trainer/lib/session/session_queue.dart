// Picks the next card during a session. Pure Dart, tested with a fake clock.
//
// The session starts with today's queue (due cards, then new cards). After
// each grade, FSRS gives the card a new due time. If that's soon (a wrong
// answer, or a new card's learning steps), the card comes back in this same
// session:
//
//   - a returning card that is due now goes ahead of the remaining queue;
//   - when the queue runs out, returning cards play early (earliest due
//     first) rather than leaving you in silence waiting for them;
//   - cards due more than [learnAhead] from now wait for a later session.

import '../data/models.dart';

class SessionQueue {
  SessionQueue(
    List<VocabCard> todaysCards, {
    DateTime Function()? clock,
    this.learnAhead = const Duration(minutes: 20),
  })  : _upcoming = List.of(todaysCards),
        _clock = clock ?? DateTime.now;

  final List<VocabCard> _upcoming;
  final DateTime Function() _clock;

  /// Cards graded this session that come back later in it, earliest due
  /// first.
  final List<VocabCard> _returning = [];

  /// How far ahead a card can be due and still come back this session.
  final Duration learnAhead;

  /// Cards still to play (not counting the one playing now).
  int get remaining => _upcoming.length + _returning.length;

  /// The next card to play, or null when the session is done.
  VocabCard? next() {
    if (_returning.isNotEmpty && !_dueOf(_returning.first).isAfter(_clock())) {
      return _returning.removeAt(0);
    }
    if (_upcoming.isNotEmpty) return _upcoming.removeAt(0);
    if (_returning.isNotEmpty) return _returning.removeAt(0); // Early.
    return null;
  }

  /// Tells the queue a card was graded; [card] carries its new schedule.
  void graded(VocabCard card) {
    if (_dueOf(card).isAfter(_clock().add(learnAhead))) return;
    _returning
      ..add(card)
      ..sort((a, b) => _dueOf(a).compareTo(_dueOf(b)));
  }

  static DateTime _dueOf(VocabCard card) => card.schedule!.due;
}
