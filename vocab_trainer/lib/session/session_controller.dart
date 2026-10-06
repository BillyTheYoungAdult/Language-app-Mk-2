// The session player's state machine: the one place that owns the session
// state and decides what each command means. It's pure Dart (no Flutter
// widgets, no real audio, no database), so
// test/session/session_controller_test.dart can check every row of the
// state table in CLAUDE.md on the laptop.
//
//   State                Play/pause            Grade          Prompt/answer ends
//   prompt playing       pause                 ignored*       → your turn
//   prompt paused        resume                ignored*
//   your turn            play the answer now   ignored*       (countdown ends → answer)
//   answer playing       pause                 ignored*       → answer played
//   answer paused        resume                ignored*
//   answer played        replay the answer     log it, next card
//
// * A grade counts once the card's answer has played to the end at least
//   once, so it also counts while you replay the answer (or the card). Before
//   that, stray presses do nothing, unless the "grade at any time" setting
//   is on ([allowEarlyGrades]), when a grade counts at any point in the card.
//
// Replay restarts the card from its prompt. Which card comes next is up to
// the SessionQueue (wrong cards come back); when it has nothing left, the
// session is finished.
//
// For an automatic grader (the AI app's pronunciation grader): HoldTurn
// stops the countdown while you're still answering, EndTurn plays the answer
// (like play during "your turn"), and AttemptScore attaches a score to the
// card's review, whoever grades it.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:fsrs/fsrs.dart' show Rating;

import '../data/models.dart';
import 'commands.dart';
import 'review_recorder.dart';
import 'session_audio.dart';
import 'session_queue.dart';

enum SessionPhase {
  promptPlaying,
  promptPaused,
  yourTurn,
  answerPlaying,
  answerPaused,
  answerPlayed,
  finished,
}

/// Creates a repeating timer. The app uses the real `Timer.periodic`; tests
/// pass a fake they can tick by hand, so they don't have to wait 4 seconds.
typedef PeriodicTimerFactory = Timer Function(
    Duration period, void Function(Timer timer) onTick);

/// Extends ChangeNotifier so the session screen redraws on every change.
class SessionController extends ChangeNotifier {
  // `this._audio` fills the private field `_audio`, while callers still
  // write `audio:` (Dart drops the underscore from the parameter's name).
  SessionController({
    required this._queue,
    required this._audio,
    required this._recorder,
    required this._resolvePath,
    this.countdownSeconds = 4,
    this.autoPlay = true,
    this._allowEarlyGrades = false,
    this._periodicTimer = Timer.periodic,
    this._clock = DateTime.now,
  }) {
    _finishedSubscription = _audio.finished.listen((_) => _onAudioFinished());
  }

  final SessionQueue _queue;
  final SessionAudio _audio;
  final ReviewRecorder _recorder;
  final String Function(String relativePath) _resolvePath;
  final PeriodicTimerFactory _periodicTimer;
  final DateTime Function() _clock;
  late final StreamSubscription<void> _finishedSubscription;

  /// Length of the "your turn" countdown. A setting from step 5.
  final int countdownSeconds;

  /// When off, "your turn" waits for play instead of counting down. A
  /// setting from step 5.
  final bool autoPlay;

  SessionPhase _phase = SessionPhase.promptPlaying;
  VocabCard? _current;
  int _cardsPlayed = 0;
  int? _countdownRemaining;
  Timer? _countdown;

  /// Whether the current card's answer has played to the end at least once.
  bool _answerHeard = false;

  /// True from a grade until the next card has started, so a quick second
  /// press can't grade the next card by accident.
  bool _grading = false;

  /// An automatic grader's score for the current card (see [AttemptScore]),
  /// saved with its review.
  double? _attemptScore;

  bool _allowEarlyGrades;

  /// The "grade at any time" setting. Can change mid-session (the session
  /// screen offers to turn it on).
  bool get allowEarlyGrades => _allowEarlyGrades;
  set allowEarlyGrades(bool value) {
    _allowEarlyGrades = value;
    notifyListeners();
  }

  int _correctCount = 0;
  int _wrongCount = 0;
  int _skippedCount = 0;

  /// Cards graded this session that were new (never graded before), and
  /// ones that weren't. Sets, so a card that comes back counts once.
  final _learnedIds = <int>{};
  final _reviewedIds = <int>{};

  SessionPhase get phase => _phase;

  /// How many cards have been started so far, counting a returning card each
  /// time it comes back. The current card is number [cardsPlayed].
  int get cardsPlayed => _cardsPlayed;

  /// Cards still waiting after the current one (including ones coming back).
  int get remaining => _queue.remaining;

  /// The card being played, or null once the session is finished.
  VocabCard? get currentCard =>
      _phase == SessionPhase.finished ? null : _current;

  /// Seconds left in the "your turn" countdown, or null when not counting.
  int? get countdownRemaining => _countdownRemaining;

  /// Whether a grade would count right now.
  bool get canGrade =>
      (_answerHeard || _allowEarlyGrades) &&
      !_grading &&
      _phase != SessionPhase.finished;

  int get correctCount => _correctCount;
  int get wrongCount => _wrongCount;

  /// Cards skipped because their audio couldn't be played (e.g. a damaged
  /// file). Nothing is graded for them. The screen shows a note each time
  /// this goes up.
  int get skippedCount => _skippedCount;

  /// New words learned this session: never-seen cards that got a grade
  /// (right or wrong), each counted once.
  int get learnedCount => _learnedIds.length;

  /// Words reviewed this session: already-seen cards that got a grade, each
  /// counted once.
  int get reviewedCount => _reviewedIds.difference(_learnedIds).length;

  /// Starts the session with the first card's prompt.
  Future<void> start() => _nextCard();

  /// Applies one command. Every command from every source comes through here.
  Future<void> handle(Command command) async {
    // Exhaustive switch over the sealed Command class (see commands.dart).
    switch (command) {
      case PlayPause():
        await _playPause();
      case Replay():
        await _replayCard();
      case Grade():
        await _grade(command);
      case HoldTurn():
        if (_phase == SessionPhase.yourTurn && _countdown != null) {
          _cancelCountdown();
          notifyListeners();
        }
      case EndTurn():
        if (_phase == SessionPhase.yourTurn) await _playAnswer();
      case AttemptScore(:final cardId, :final score):
        if (cardId == _current?.id) _attemptScore = score;
    }
  }

  Future<void> _playPause() async {
    // Each branch sets the new phase *before* awaiting the audio, so a second
    // quick press already sees the new state.
    switch (_phase) {
      case SessionPhase.promptPlaying:
        _setPhase(SessionPhase.promptPaused);
        await _audio.pause();
      case SessionPhase.promptPaused:
        _setPhase(SessionPhase.promptPlaying);
        await _audio.resume();
      case SessionPhase.yourTurn:
        await _playAnswer(); // Skip the rest of the countdown.
      case SessionPhase.answerPlaying:
        _setPhase(SessionPhase.answerPaused);
        await _audio.pause();
      case SessionPhase.answerPaused:
        _setPhase(SessionPhase.answerPlaying);
        await _audio.resume();
      case SessionPhase.answerPlayed:
        await _playAnswer(); // Replay the answer.
      case SessionPhase.finished:
        break;
    }
  }

  Future<void> _replayCard() async {
    if (_phase == SessionPhase.finished) return;
    await _playPrompt();
  }

  Future<void> _grade(Grade grade) async {
    if (!canGrade) return; // Too early (a stray press), or already grading.
    final card = _current!;
    if (grade.forCard != null && grade.forCard != card.id) return; // Too late.
    // Close the gate at once, so a second quick press can't grade twice.
    _grading = true;
    _answerHeard = false;
    if (grade.rating == Rating.again) {
      _wrongCount++;
    } else {
      _correctCount++;
    }
    // A new card that comes back later in the session isn't new any more,
    // but it was learned this session, so it stays in _learnedIds only.
    (card.isNew ? _learnedIds : _reviewedIds).add(card.id);
    try {
      final updated = await _recorder.record(card, grade, _clock(),
          aiScore: _attemptScore);
      _queue.graded(updated); // It may come back later this session.
      await _nextCard();
    } finally {
      // `finally` runs even if saving failed, like Python's try/finally, so
      // grading can never stay switched off.
      _grading = false;
      notifyListeners();
    }
  }

  Future<void> _nextCard() async {
    final next = _queue.next();
    if (next == null) {
      _cancelCountdown();
      _setPhase(SessionPhase.finished);
      await _audio.stop();
      return;
    }
    _current = next;
    _cardsPlayed++;
    _attemptScore = null;
    await _playPrompt();
  }

  /// Called when the current clip plays to its end.
  void _onAudioFinished() {
    switch (_phase) {
      case SessionPhase.promptPlaying:
        _startYourTurn();
      case SessionPhase.answerPlaying:
        _answerHeard = true;
        _setPhase(SessionPhase.answerPlayed);
      default:
        // A late "finished" from a clip we've already moved past: ignore it.
        break;
    }
  }

  void _startYourTurn() {
    _setPhase(SessionPhase.yourTurn);
    if (!autoPlay) return; // Wait for play.
    _countdownRemaining = countdownSeconds;
    notifyListeners();
    _countdown = _periodicTimer(const Duration(seconds: 1), (_) {
      final remaining = _countdownRemaining! - 1;
      if (remaining > 0) {
        _countdownRemaining = remaining;
        notifyListeners();
      } else {
        // A timer callback can't await; `unawaited` marks that on purpose.
        unawaited(_playAnswer());
      }
    });
  }

  Future<void> _playPrompt() async {
    _cancelCountdown();
    _setPhase(SessionPhase.promptPlaying);
    await _playOrSkip(_current!.promptAudioPath);
  }

  Future<void> _playAnswer() async {
    _cancelCountdown();
    _setPhase(SessionPhase.answerPlaying);
    await _playOrSkip(_current!.answerAudioPath);
  }

  /// Plays a clip; if it can't be played (an unsupported or damaged file),
  /// skips the card instead of waiting forever for a clip that never ends.
  /// The card isn't graded, so it stays due and comes up again next time.
  Future<void> _playOrSkip(String relativePath) async {
    try {
      await _audio.play(_resolvePath(relativePath));
    } catch (_) {
      _skippedCount++;
      _answerHeard = false;
      await _nextCard();
    }
  }

  void _cancelCountdown() {
    _countdown?.cancel();
    _countdown = null;
    _countdownRemaining = null;
  }

  void _setPhase(SessionPhase phase) {
    _phase = phase;
    notifyListeners();
  }

  /// Stops everything. Call when leaving the session.
  Future<void> close() async {
    _cancelCountdown();
    await _finishedSubscription.cancel();
    await _audio.stop();
  }
}
