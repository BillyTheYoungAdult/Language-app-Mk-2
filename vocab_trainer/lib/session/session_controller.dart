// The session player's state machine: the one place that owns the session
// state and decides what each command means. It's pure Dart (no Flutter
// widgets, no real audio), so test/session/session_controller_test.dart can
// check every row of the state table in CLAUDE.md on the laptop.
//
//   State                Play/pause            Prompt/answer ends
//   prompt playing       pause                 → your turn
//   prompt paused        resume
//   your turn            play the answer now   (countdown ends → answer)
//   answer playing       pause                 → answer played
//   answer paused        resume
//   answer played        replay the answer
//
// Replay restarts the card from its prompt. Next (temporary, step 3) moves to
// the next card; after the last card the session is finished.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models.dart';
import 'commands.dart';
import 'session_audio.dart';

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
    required List<VocabCard> cards,
    required this._audio,
    required this._resolvePath,
    this.countdownSeconds = 4,
    this.autoPlay = true,
    this._periodicTimer = Timer.periodic,
  }) : _cards = List.unmodifiable(cards) {
    _finishedSubscription = _audio.finished.listen((_) => _onAudioFinished());
  }

  final List<VocabCard> _cards;
  final SessionAudio _audio;
  final String Function(String relativePath) _resolvePath;
  final PeriodicTimerFactory _periodicTimer;
  late final StreamSubscription<void> _finishedSubscription;

  /// Length of the "your turn" countdown. A setting from step 5.
  final int countdownSeconds;

  /// When off, "your turn" waits for play instead of counting down. A
  /// setting from step 5.
  final bool autoPlay;

  SessionPhase _phase = SessionPhase.promptPlaying;
  int _cardIndex = 0;
  int? _countdownRemaining;
  Timer? _countdown;

  SessionPhase get phase => _phase;

  /// Zero-based position in the session.
  int get cardIndex => _cardIndex;
  int get cardCount => _cards.length;

  /// The card being played, or null once the session is finished.
  VocabCard? get currentCard =>
      _phase == SessionPhase.finished ? null : _cards[_cardIndex];

  /// Seconds left in the "your turn" countdown, or null when not counting.
  int? get countdownRemaining => _countdownRemaining;

  /// Starts the session with the first card's prompt.
  Future<void> start() async {
    if (_cards.isEmpty) {
      _setPhase(SessionPhase.finished);
      return;
    }
    await _playPrompt();
  }

  /// Applies one command. Every command from every source comes through here.
  Future<void> handle(Command command) async {
    // Exhaustive switch over the sealed Command class (see commands.dart).
    switch (command) {
      case PlayPause():
        await _playPause();
      case Replay():
        await _replayCard();
      case Next():
        await _next();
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

  Future<void> _next() async {
    if (_phase == SessionPhase.finished) return;
    if (_cardIndex + 1 < _cards.length) {
      _cardIndex++;
      await _playPrompt();
    } else {
      _cancelCountdown();
      _setPhase(SessionPhase.finished);
      await _audio.stop();
    }
  }

  /// Called when the current clip plays to its end.
  void _onAudioFinished() {
    switch (_phase) {
      case SessionPhase.promptPlaying:
        _startYourTurn();
      case SessionPhase.answerPlaying:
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
    await _audio.play(_resolvePath(_cards[_cardIndex].promptAudioPath));
  }

  Future<void> _playAnswer() async {
    _cancelCountdown();
    _setPhase(SessionPhase.answerPlaying);
    await _audio.play(_resolvePath(_cards[_cardIndex].answerAudioPath));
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
