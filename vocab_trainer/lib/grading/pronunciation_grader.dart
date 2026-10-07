// The pronunciation grader: grading's part in a session (a SessionAddOn).
//
// It watches the session (read-only) and acts only through commands, like
// any other command source:
//
//   Your turn starts      listen through the microphone ("Listening…").
//                         "Press a button" mode: HoldTurn, so the countdown
//                         doesn't play the answer while you think.
//   You start speaking    "Wait for silence" mode: HoldTurn (the countdown
//                         stops; it's now waiting for you to finish).
//   You go quiet          "Wait for silence" mode: EndTurn (plays the answer).
//   15 seconds            EndTurn, either mode: a safety net.
//   Your turn ends        (EndTurn, Done speaking, play, or the countdown
//                         running out before you spoke): stop listening and,
//                         if it heard you, send the recording to Azure.
//   The score arrives     AttemptScore (saved with the card's review, whoever
//                         grades it), and "Pronunciation 82 · correct".
//   The answer has played and a moment has passed: Grade(correct/wrong, ai).
//                         Press your own grade before then and yours counts.
//
// No answer text, no real language code, no microphone permission, no
// network: it says so on screen and grades nothing; the buttons still work.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:fsrs/fsrs.dart' show Rating;

import '../add_ons/add_on.dart';
import '../session/commands.dart';
import '../session/session_controller.dart';
import '../speech/azure_speech.dart' show speechLocale;
import '../support/service_exception.dart';
import 'grading_settings.dart';
import 'microphone.dart';
import 'speech_detector.dart';
import 'wav.dart';

/// The longest it listens for one answer: 15 seconds, or longer with a long
/// "silence before grading" (so a long pause can't be cut off).
Duration maxListening(int silenceMs) =>
    Duration(milliseconds: silenceMs + 10000 > 15000 ? silenceMs + 10000 : 15000);

/// Scores a recording ([wav]) of [text] in [locale], 0–100, or null if
/// there was no speech in it. Azure's `assess` in the app; a fake in tests.
typedef Assess =
    Future<double?> Function(Uint8List wav, String text, String locale);

enum GraderStage {
  /// Nothing to show (not your turn, or grading is off).
  idle,
  listening,
  hearing,
  checking,
  scored,
  noSpeech,
  failed,

  /// This card (or this setup) can't be graded.
  unavailable,
}

class PronunciationGrader extends ChangeNotifier implements SessionAddOn {
  PronunciationGrader({
    required this._session,
    required this._settings,
    required this._mic,
    required this._assess,
    this._grace = const Duration(milliseconds: 1500),
    this._timeout = const Duration(seconds: 10),
    this._maxLength,
  }) {
    _session.addListener(_onSession);
    unawaited(_startMicService());
  }

  /// Starts the microphone service (for the locked screen), only with
  /// permission: without it, Android may refuse the service.
  Future<void> _startMicService() async {
    if (!await _mic.hasPermission() || _closed) return;
    _serviceStarted = true;
    await _mic.sessionStarted();
  }

  bool _serviceStarted = false;

  final SessionController _session;
  final GradingSettings _settings;
  final Microphone _mic;

  /// Null without an Azure key: then every card says so.
  final Assess? _assess;

  /// The moment after the answer has played in which your own grade wins.
  final Duration _grace;

  /// How long to wait for Azure's score.
  final Duration _timeout;
  /// The longest it listens; null for [maxListening] at the current
  /// silence setting (tests pass their own).
  final Duration? _maxLength;

  final _commands = StreamController<Command>.broadcast();

  @override
  Stream<Command> get commands => _commands.stream;

  // What's on screen.
  GraderStage _stage = GraderStage.idle;
  String? _message;
  double? _score;
  bool? _correct;

  GraderStage get stage => _stage;

  // Where the session was last time it changed.
  SessionPhase? _lastPhase;
  int _lastCard = -1;

  /// Counts your turns. Anything started for an earlier turn checks this
  /// and gives up if it's moved on.
  int _turn = 0;

  /// The turn being listened to, or null.
  int? _listeningTurn;
  StreamSubscription<Uint8List>? _sound;
  SpeechDetector? _detector;
  BytesBuilder? _recording;
  bool _micOn = false;
  bool? _micAllowed;

  /// The score's verdict, waiting for the answer to finish playing.
  ({int cardId, bool correct})? _result;
  Timer? _graceTimer;
  bool _graded = false;
  bool _closed = false;

  bool get _waitForSilence => _settings.finishMode == FinishMode.silence;

  void _show(GraderStage stage, [String? message]) {
    _stage = stage;
    _message = message;
    notifyListeners();
  }

  /// Runs whenever the session changes.
  void _onSession() {
    if (_closed) return;
    final phase = _session.phase;
    final card = _session.cardsPlayed; // Counts up with every card started.
    final previous = _lastPhase;
    final newCard = card != _lastCard;
    _lastPhase = phase;
    _lastCard = card;

    if (newCard) _forgetCard();
    if (phase == SessionPhase.yourTurn &&
        (previous != SessionPhase.yourTurn || newCard)) {
      unawaited(_startListening());
    } else if (previous == SessionPhase.yourTurn &&
        phase != SessionPhase.yourTurn &&
        !newCard) {
      unawaited(_stopListening(abandoned: phase == SessionPhase.promptPlaying));
    }

    if (phase == SessionPhase.answerPlayed) {
      _gradeSoon();
    } else {
      _graceTimer?.cancel();
    }
  }

  /// A new card: drop everything about the last one.
  void _forgetCard() {
    _turn++;
    _listeningTurn = null;
    unawaited(_micOff());
    _graceTimer?.cancel();
    _result = null;
    _graded = false;
    _show(GraderStage.idle);
  }

  Future<void> _startListening() async {
    final turn = ++_turn;
    _result = null;
    _graded = false;
    if (!_settings.grading) return _show(GraderStage.idle);
    final card = _session.currentCard;
    if (card == null) return;
    final assess = _assess;
    if (assess == null) {
      return _show(
        GraderStage.unavailable,
        'Add your Azure key to ai_keys.json to grade pronunciation.',
      );
    }
    if ((card.answerText ?? '').trim().isEmpty) {
      return _show(
        GraderStage.unavailable,
        'No answer text on this card, so it can\'t be graded.',
      );
    }
    if (speechLocale(card.languageCode) == null) {
      return _show(
        GraderStage.unavailable,
        'Grading needs the deck\'s language to have a real code.',
      );
    }
    final allowed = _micAllowed ??= await _mic.hasPermission();
    if (turn != _turn) return;
    if (!allowed) {
      return _show(
        GraderStage.unavailable,
        'The microphone isn\'t allowed. Turn grading off and on again in '
        'Settings to allow it.',
      );
    }

    _listeningTurn = turn;
    _detector = SpeechDetector(
      silenceToFinish: Duration(milliseconds: _settings.silenceMs),
      maxLength: _maxLength ?? maxListening(_settings.silenceMs),
    );
    _recording = BytesBuilder(copy: false);
    _show(GraderStage.listening);
    // "Press a button" mode: the countdown mustn't play the answer.
    if (!_waitForSilence) _commands.add(const HoldTurn());
    try {
      final sound = await _mic.start();
      _micOn = true;
      // Your turn may have ended while the microphone was starting.
      if (_listeningTurn != turn) return _micOff();
      _sound = sound.listen((chunk) => _heard(turn, chunk));
    } on Object catch (e) {
      _listeningTurn = null;
      _show(GraderStage.failed, 'Couldn\'t start the microphone ($e).');
    }
  }

  void _heard(int turn, Uint8List chunk) {
    if (_listeningTurn != turn) return;
    _recording!.add(chunk);
    for (final event in _detector!.add(chunk)) {
      switch (event) {
        case SpeechEvent.started:
          _show(GraderStage.hearing);
          if (_waitForSilence) _commands.add(const HoldTurn());
        case SpeechEvent.finished:
          if (_waitForSilence) _commands.add(const EndTurn());
        case SpeechEvent.tooLong:
          _commands.add(const EndTurn());
      }
    }
  }

  /// Your turn is over: stop listening and, unless [abandoned] (you replayed
  /// the card), have the attempt scored.
  Future<void> _stopListening({required bool abandoned}) async {
    final turn = _listeningTurn;
    if (turn == null || turn != _turn) return; // Wasn't listening.
    _listeningTurn = null;
    final detector = _detector!;
    final sound = _recording!.takeBytes();
    await _micOff();
    if (abandoned) return _show(GraderStage.idle);
    final start = detector.speechStart;
    if (start == null) return _show(GraderStage.noSpeech, 'Didn\'t hear you.');

    final card = _session.currentCard!;
    _show(GraderStage.checking);
    // Send from a moment (0.3 s) before you started speaking.
    final from = ((start - 4800) * 2).clamp(0, sound.length);
    double? score;
    try {
      score = await _assess!(
        wavFromPcm16(Uint8List.sublistView(sound, from)),
        card.answerText!.trim(),
        speechLocale(card.languageCode)!,
      ).timeout(_timeout);
    } on TimeoutException {
      if (turn == _turn) {
        _show(GraderStage.failed, 'No score from Azure in time.');
      }
      return;
    } on ServiceException catch (e) {
      if (turn == _turn) _show(GraderStage.failed, e.message);
      return;
    } on Object catch (e) {
      if (turn == _turn) _show(GraderStage.failed, '$e');
      return;
    }
    if (turn != _turn || _closed) return; // Moved on meanwhile.
    if (score == null) return _show(GraderStage.noSpeech, 'Didn\'t hear you.');

    final correct = score >= _settings.passMark;
    _commands.add(AttemptScore(card.id, score));
    _result = (cardId: card.id, correct: correct);
    _score = score;
    _correct = correct;
    _show(GraderStage.scored);
    _gradeSoon();
  }

  /// Once the answer has played (and stays played for a moment), grade.
  void _gradeSoon() {
    final result = _result;
    if (result == null ||
        _graded ||
        (_graceTimer?.isActive ?? false) ||
        _session.phase != SessionPhase.answerPlayed) {
      return;
    }
    _graceTimer = Timer(_grace, () {
      if (_closed ||
          _graded ||
          _session.phase != SessionPhase.answerPlayed ||
          _session.currentCard?.id != result.cardId) {
        return;
      }
      _graded = true;
      _commands.add(
        Grade(
          result.correct ? Rating.good : Rating.again,
          InputMethod.ai,
          forCard: result.cardId,
        ),
      );
    });
  }

  Future<void> _micOff() async {
    await _sound?.cancel();
    _sound = null;
    if (!_micOn) return;
    _micOn = false;
    try {
      await _mic.stop();
    } on Object {
      // Already stopped.
    }
  }

  @override
  Future<void> close() async {
    // Before any `await`, so it runs while the session still exists.
    _closed = true;
    _session.removeListener(_onSession);
    _graceTimer?.cancel();
    _turn++;
    _listeningTurn = null;
    await _micOff();
    if (_serviceStarted) await _mic.sessionEnded();
    await _commands.close();
  }

  @override
  Widget buildStatus(BuildContext context) => ListenableBuilder(
    listenable: this,
    builder: (context, _) => _status(context),
  );

  Widget _status(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final listening =
        _stage == GraderStage.listening || _stage == GraderStage.hearing;
    final (icon, text, color) = switch (_stage) {
      GraderStage.idle => (null, null, null),
      GraderStage.listening => (Icons.mic, 'Listening…', colors.primary),
      GraderStage.hearing => (Icons.mic, 'Hearing you…', colors.primary),
      GraderStage.checking => (
        Icons.hourglass_top,
        'Checking your pronunciation…',
        null,
      ),
      GraderStage.scored => (
        _correct! ? Icons.check_circle : Icons.cancel,
        'Pronunciation ${_score!.round()} · counts as '
            '${_correct! ? 'correct' : 'wrong'}',
        _correct! ? colors.primary : colors.error,
      ),
      GraderStage.noSpeech ||
      GraderStage.failed ||
      GraderStage.unavailable => (Icons.mic_off, _message, colors.outline),
    };
    if (text == null) return const SizedBox.shrink();
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                style: theme.textTheme.bodyLarge?.copyWith(color: color),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
        // "Press a button" mode: an on-screen Done as well.
        if (listening && !_waitForSilence) ...[
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: () => _commands.add(const EndTurn()),
            child: const Text('Done speaking'),
          ),
        ],
      ],
    );
  }
}
