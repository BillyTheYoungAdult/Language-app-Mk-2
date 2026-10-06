// Tests every row of the session state table (see session_controller.dart),
// using a fake player, a fake recorder, a fixed clock and a countdown timer
// the test ticks by hand.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/session/commands.dart';
import 'package:vocab_trainer/session/review_recorder.dart';
import 'package:vocab_trainer/session/session_audio.dart';
import 'package:vocab_trainer/session/session_controller.dart';
import 'package:vocab_trainer/session/session_queue.dart';

final now = DateTime.utc(2026, 10, 1, 12);

/// Remembers every review instead of writing to a database. Like FSRS, a
/// wrong card is due again soon (10 s here, so it comes back this session)
/// and a correct one in a day (so it doesn't).
class FakeRecorder implements ReviewRecorder {
  final reviews = <String>[];

  /// The AI score passed with each review (null when there wasn't one).
  final aiScores = <double?>[];

  @override
  Future<VocabCard> record(VocabCard card, Grade grade, DateTime reviewedAt,
      {double? aiScore}) async {
    reviews.add('card ${card.id}: ${grade.rating.name} via '
        '${grade.via.name} at ${reviewedAt.toIso8601String()}');
    aiScores.add(aiScore);
    final wait = grade.rating == Rating.again
        ? const Duration(seconds: 10)
        : const Duration(days: 1);
    return card.withSchedule(CardSchedule(
      state: 1,
      step: 0,
      stability: 1,
      difficulty: 5,
      due: reviewedAt.add(wait),
      lastReview: reviewedAt,
    ));
  }
}

const correct = Grade(Rating.good, InputMethod.button);
const wrong = Grade(Rating.again, InputMethod.button);

/// Records what the controller asked it to do, and lets the test say "the
/// clip just finished" with [finish].
class FakeAudio implements SessionAudio {
  final calls = <String>[];

  /// Paths that fail to play, like an unsupported or damaged file.
  final broken = <String>{};
  // sync: true delivers events immediately, so tests don't need to wait.
  final _finished = StreamController<void>.broadcast(sync: true);

  void finish() => _finished.add(null);

  @override
  Stream<void> get finished => _finished.stream;

  @override
  Future<void> play(String path) async {
    calls.add('play $path');
    if (broken.contains(path)) throw Exception('Cannot play $path');
  }

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> resume() async => calls.add('resume');

  @override
  Future<void> stop() async => calls.add('stop');
}

/// A repeating timer that only ticks when the test calls [fire].
class FakeTimer implements Timer {
  FakeTimer(this._onTick);

  final void Function(Timer) _onTick;
  bool _active = true;
  int _ticks = 0;

  void fire() {
    if (!_active) return;
    _ticks++;
    _onTick(this);
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => _ticks;
}

VocabCard card(int n) => VocabCard(
      id: n,
      deckId: 1,
      promptAudioPath: 'p$n',
      answerAudioPath: 'a$n',
      promptText: null,
      answerText: null,
      languageCode: 'fr-FR',
      origin: CardOrigin.imported,
      createdAt: DateTime(2026),
    );

void main() {
  late FakeAudio audio;
  late FakeRecorder recorder;
  FakeTimer? timer;

  setUp(() {
    audio = FakeAudio();
    recorder = FakeRecorder();
    timer = null;
  });

  SessionController make({
    int cards = 2,
    bool autoPlay = true,
    bool earlyGrades = false,
  }) =>
      SessionController(
        queue: SessionQueue(
          [for (var n = 1; n <= cards; n++) card(n)],
          clock: () => now,
        ),
        audio: audio,
        recorder: recorder,
        resolvePath: (relative) => relative,
        autoPlay: autoPlay,
        allowEarlyGrades: earlyGrades,
        periodicTimer: (_, onTick) => timer = FakeTimer(onTick),
        clock: () => now,
      );

  /// Starts a session and plays card 1's prompt to its end.
  Future<SessionController> atYourTurn({int cards = 2}) async {
    final c = make(cards: cards);
    await c.start();
    audio.finish();
    return c;
  }

  /// ...then skips to the answer and plays it to its end.
  Future<SessionController> atAnswerPlayed({int cards = 2}) async {
    final c = await atYourTurn(cards: cards);
    await c.handle(const PlayPause());
    audio.finish();
    return c;
  }

  /// Plays the current card's prompt and answer to the end, then grades it.
  Future<void> playAndGrade(SessionController c, Grade grade) async {
    audio.finish(); // Prompt ends.
    await c.handle(const PlayPause()); // Skip the countdown.
    audio.finish(); // Answer ends.
    await c.handle(grade);
  }

  test('start plays the first prompt', () async {
    final c = make();
    await c.start();

    expect(c.phase, SessionPhase.promptPlaying);
    expect(c.currentCard!.id, 1);
    expect(c.cardsPlayed, 1);
    expect(c.remaining, 1);
    expect(audio.calls, ['play p1']);
  });

  test('prompt playing: play/pause pauses, then resumes', () async {
    final c = make();
    await c.start();

    await c.handle(const PlayPause());
    expect(c.phase, SessionPhase.promptPaused);

    await c.handle(const PlayPause());
    expect(c.phase, SessionPhase.promptPlaying);
    expect(audio.calls, ['play p1', 'pause', 'resume']);
  });

  test('prompt ends: your turn counts down, then the answer plays', () async {
    final c = await atYourTurn();
    expect(c.phase, SessionPhase.yourTurn);
    expect(c.countdownRemaining, 4);

    timer!.fire();
    timer!.fire();
    timer!.fire();
    expect(c.countdownRemaining, 1);
    expect(c.phase, SessionPhase.yourTurn);

    timer!.fire();
    expect(c.phase, SessionPhase.answerPlaying);
    expect(c.countdownRemaining, isNull);
    expect(audio.calls.last, 'play a1');
  });

  test('your turn: play/pause plays the answer at once', () async {
    final c = await atYourTurn();

    await c.handle(const PlayPause());

    expect(c.phase, SessionPhase.answerPlaying);
    expect(audio.calls.last, 'play a1');
    expect(timer!.isActive, isFalse); // The countdown was cancelled.
  });

  test('answer playing: play/pause pauses, then resumes', () async {
    final c = await atYourTurn();
    await c.handle(const PlayPause());

    await c.handle(const PlayPause());
    expect(c.phase, SessionPhase.answerPaused);

    await c.handle(const PlayPause());
    expect(c.phase, SessionPhase.answerPlaying);
    expect(audio.calls.sublist(audio.calls.length - 2), ['pause', 'resume']);
  });

  test('answer played: play/pause replays the answer', () async {
    final c = await atAnswerPlayed();
    expect(c.phase, SessionPhase.answerPlayed);

    await c.handle(const PlayPause());

    expect(c.phase, SessionPhase.answerPlaying);
    expect(audio.calls.last, 'play a1');
  });

  test('replay restarts the card from its prompt', () async {
    final c = await atYourTurn();

    await c.handle(const Replay());

    expect(c.phase, SessionPhase.promptPlaying);
    expect(c.currentCard!.id, 1);
    expect(audio.calls.last, 'play p1');
    expect(timer!.isActive, isFalse);
  });

  test('answer played: a grade logs a review and moves on', () async {
    final c = await atAnswerPlayed();
    expect(c.canGrade, isTrue);

    await c.handle(correct);

    expect(recorder.reviews,
        ['card 1: good via button at 2026-10-01T12:00:00.000Z']);
    expect(c.currentCard!.id, 2);
    expect(c.phase, SessionPhase.promptPlaying);
    expect(audio.calls.last, 'play p2');
  });

  test('grades before the answer has played are ignored', () async {
    final c = make();
    await c.start();
    await c.handle(correct); // Prompt playing.
    audio.finish();
    await c.handle(wrong); // Your turn.
    await c.handle(const PlayPause());
    await c.handle(correct); // Answer playing for the first time.

    expect(recorder.reviews, isEmpty);
    expect(c.canGrade, isFalse);
    expect(c.currentCard!.id, 1);
  });

  test('a grade still counts while replaying the answer', () async {
    final c = await atAnswerPlayed();
    await c.handle(const PlayPause()); // Replay the answer.
    expect(c.phase, SessionPhase.answerPlaying);

    await c.handle(wrong);

    expect(recorder.reviews.single, startsWith('card 1: again'));
    expect(c.currentCard!.id, 2);
  });

  test('a quick double grade only counts once', () async {
    final c = await atAnswerPlayed();

    // Both presses arrive before the first has finished being handled.
    await Future.wait([c.handle(correct), c.handle(correct)]);

    expect(recorder.reviews, hasLength(1));
    expect(c.currentCard!.id, 2);
  });

  group('grade at any time', () {
    test('a grade during the prompt counts and moves on', () async {
      final c = make(earlyGrades: true);
      await c.start();
      expect(c.canGrade, isTrue);

      await c.handle(correct);

      expect(recorder.reviews.single, startsWith('card 1: good'));
      expect(c.currentCard!.id, 2);
      expect(audio.calls.last, 'play p2');
    });

    test('a grade during your turn cancels the countdown', () async {
      final c = make(earlyGrades: true);
      await c.start();
      audio.finish();

      await c.handle(wrong);

      expect(timer!.isActive, isFalse);
      expect(c.currentCard!.id, 2);
    });

    test('a quick double press still grades only one card', () async {
      final c = make(earlyGrades: true);
      await c.start();

      await Future.wait([c.handle(correct), c.handle(correct)]);

      expect(recorder.reviews, hasLength(1));
      expect(c.currentCard!.id, 2);
    });

    test('can be switched on mid-session', () async {
      final c = make();
      await c.start();
      expect(c.canGrade, isFalse);

      c.allowEarlyGrades = true;

      expect(c.canGrade, isTrue);
    });
  });

  test('a wrong card comes back after the others', () async {
    final c = await atAnswerPlayed();
    await c.handle(wrong); // Card 1: due again in 10 s.
    expect(c.currentCard!.id, 2);
    expect(c.remaining, 1); // Card 1 is waiting to come back.

    await playAndGrade(c, correct); // Card 2: due tomorrow, so it's done.

    expect(c.currentCard!.id, 1); // Back early rather than waiting.
    expect(c.cardsPlayed, 3);
    await playAndGrade(c, correct);
    expect(c.phase, SessionPhase.finished);
    expect((c.correctCount, c.wrongCount), (2, 1));
  });

  test('grading the last card finishes the session', () async {
    final c = await atAnswerPlayed(cards: 1);

    await c.handle(correct);

    expect(c.phase, SessionPhase.finished);
    expect(c.currentCard, isNull);
    expect(audio.calls.last, 'stop');
  });

  test('a finished session ignores commands', () async {
    final c = await atAnswerPlayed(cards: 1);
    await c.handle(correct);
    final callsBefore = List.of(audio.calls);

    await c.handle(const PlayPause());
    await c.handle(const Replay());
    await c.handle(correct);

    expect(c.phase, SessionPhase.finished);
    expect(audio.calls, callsBefore);
    expect(recorder.reviews, hasLength(1));
  });

  test('with auto-play off, your turn waits for play', () async {
    final c = make(autoPlay: false);
    await c.start();
    audio.finish();

    expect(c.phase, SessionPhase.yourTurn);
    expect(c.countdownRemaining, isNull);
    expect(timer, isNull);

    await c.handle(const PlayPause());
    expect(c.phase, SessionPhase.answerPlaying);
  });

  test('a late "finished" from an old clip is ignored', () async {
    final c = await atYourTurn();

    audio.finish();

    expect(c.phase, SessionPhase.yourTurn);
  });

  group('commands for an automatic grader', () {
    test('HoldTurn stops the countdown; EndTurn plays the answer', () async {
      final c = await atYourTurn();
      expect(c.countdownRemaining, 4);
      await c.handle(const HoldTurn());
      expect(c.countdownRemaining, isNull);
      timer!.fire(); // The cancelled countdown does nothing.
      expect(c.phase, SessionPhase.yourTurn);
      await c.handle(const EndTurn());
      expect(c.phase, SessionPhase.answerPlaying);
      expect(audio.calls.last, 'play a1');
    });

    test('HoldTurn and EndTurn do nothing outside your turn', () async {
      final c = make();
      await c.start();
      await c.handle(const EndTurn());
      await c.handle(const HoldTurn());
      expect(c.phase, SessionPhase.promptPlaying);
      expect(audio.calls, ['play p1']);
    });

    test('an AttemptScore is saved with the card\'s review, whoever grades',
        () async {
      final c = await atAnswerPlayed();
      await c.handle(const AttemptScore(1, 72));
      await c.handle(const AttemptScore(2, 10)); // Another card's: ignored.
      await c.handle(correct);
      expect(recorder.aiScores, [72]);
      // The next card starts without one.
      await playAndGrade(c, correct);
      expect(recorder.aiScores, [72, null]);
    });

    test('a grade for another card is ignored', () async {
      final c = await atAnswerPlayed();
      await c.handle(const Grade(Rating.good, InputMethod.ai, forCard: 2));
      expect(recorder.reviews, isEmpty);
      await c.handle(const Grade(Rating.good, InputMethod.ai, forCard: 1));
      expect(recorder.reviews.single, startsWith('card 1: good via ai'));
    });
  });

  group('end-of-session counts', () {
    test('new words learned count once, even if they come back', () async {
      final c = await atAnswerPlayed();
      await c.handle(wrong); // Card 1 (new): comes back.
      await playAndGrade(c, correct); // Card 2 (new).
      await playAndGrade(c, correct); // Card 1 again.

      expect(c.phase, SessionPhase.finished);
      expect(c.learnedCount, 2);
      expect(c.reviewedCount, 0);
      expect((c.correctCount, c.wrongCount), (2, 1)); // 3 answers.
    });

    test('cards seen before count as reviewed', () async {
      final seen = card(1).withSchedule(CardSchedule(
        state: 2,
        step: null,
        stability: 5,
        difficulty: 5,
        due: now,
        lastReview: now.subtract(const Duration(days: 5)),
      ));
      final c = SessionController(
        queue: SessionQueue([seen], clock: () => now),
        audio: audio,
        recorder: recorder,
        resolvePath: (relative) => relative,
        clock: () => now,
      );
      await c.start();
      await playAndGrade(c, correct);

      expect(c.reviewedCount, 1);
      expect(c.learnedCount, 0);
    });
  });

  group('audio that can\'t be played', () {
    test('a broken prompt skips the card without grading it', () async {
      audio.broken.add('p1');
      final c = make();

      await c.start();

      expect(c.currentCard!.id, 2);
      expect(c.phase, SessionPhase.promptPlaying);
      expect(c.skippedCount, 1);
      expect(recorder.reviews, isEmpty);
    });

    test('a broken answer skips the card too', () async {
      audio.broken.add('a1');
      final c = await atYourTurn();

      await c.handle(const PlayPause()); // Plays the (broken) answer.

      expect(c.currentCard!.id, 2);
      expect(c.skippedCount, 1);
      expect(c.canGrade, isFalse); // The next card's answer isn't heard yet.
    });

    test('if every card is broken, the session just finishes', () async {
      audio.broken.addAll(['p1', 'p2']);
      final c = make();

      await c.start();

      expect(c.phase, SessionPhase.finished);
      expect(c.skippedCount, 2);
    });
  });

  test('an empty queue finishes straight away', () async {
    final c = make(cards: 0);
    await c.start();

    expect(c.phase, SessionPhase.finished);
  });
}
