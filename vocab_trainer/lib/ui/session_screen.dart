// The session screen: shows where you are in the card and offers on-screen
// controls. It wires everything together but decides nothing itself: every
// button press becomes a command, and SessionController.handle does the rest.

import 'dart:async';

import 'package:async/async.dart';
import 'package:flutter/material.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:volume_controller/volume_controller.dart';

import '../audio/app_audio_handler.dart';
import '../data/deck_library.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../session/command_sources.dart';
import '../session/commands.dart';
import '../session/review_recorder.dart';
import '../session/session_audio.dart';
import '../session/session_controller.dart';
import '../session/session_queue.dart';

class SessionScreen extends StatefulWidget {
  const SessionScreen({
    super.key,
    required this.title,
    required this.cards,
    required this.library,
    required this.handler,
    required this.settings,
    required this.recorder,
  });

  /// The deck's name, or "All decks".
  final String title;

  /// Today's queue, built before the session starts.
  final List<VocabCard> cards;
  final DeckLibrary library;
  final AppAudioHandler handler;
  final Settings settings;
  final ReviewRecorder recorder;

  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen> {
  final _screenSource = ScreenCommandSource();
  late final SessionController _controller;
  late final StreamSubscription<Command> _commands;
  int? _shownCardNumber;

  /// The phone's media volume (0 to 1), for the slider. Null until read.
  double? _volume;

  @override
  void initState() {
    super.initState();
    final handler = widget.handler;

    // Claim the media session so headphone buttons come to us and the
    // session survives the screen locking. Volume keys are captured, because
    // volume up/down are the grade buttons; the slider below sets loudness.
    handler.activate(title: widget.title, captureVolumeKeys: true);
    VolumeController.instance.showSystemUI = false;
    VolumeController.instance.getVolume().then((volume) {
      if (mounted) setState(() => _volume = volume);
    });

    final settings = widget.settings;
    _controller = SessionController(
      queue: SessionQueue(widget.cards),
      audio: HandlerSessionAudio(handler),
      recorder: widget.recorder,
      resolvePath: (relative) => widget.library.audioFile(relative).path,
      countdownSeconds: settings.countdownSeconds,
      autoPlay: settings.autoPlay,
    );
    _controller.addListener(_updateLockScreen);

    // All command sources merged into one stream, all feeding the one
    // handler. Adding voice commands later means adding one more source here.
    _commands = StreamGroup.merge([
      _screenSource.commands,
      MediaButtonCommandSource(handler.inputs).commands,
    ]).listen(_controller.handle);

    _controller.start();
  }

  @override
  void dispose() {
    _commands.cancel();
    _controller.removeListener(_updateLockScreen);
    _controller.close();
    _controller.dispose();
    _screenSource.close();
    // Releasing the session also gives the volume keys back to Android.
    widget.handler.deactivate();
    VolumeController.instance.showSystemUI = true;
    super.dispose();
  }

  void _setVolume(double volume) {
    setState(() => _volume = volume);
    VolumeController.instance.setVolume(volume);
  }

  /// Shows the current card in the notification and on the lock screen.
  /// Only updates when the card changes, not on every countdown tick.
  void _updateLockScreen() {
    final c = _controller;
    final finished = c.phase == SessionPhase.finished;
    final number = finished ? -1 : c.cardsPlayed;
    if (number == _shownCardNumber) return;
    _shownCardNumber = number;
    widget.handler.setNowPlaying(
      title: widget.title,
      subtitle: finished ? 'Session finished' : _progress(c),
    );
  }

  static String _progress(SessionController c) =>
      'Card ${c.cardsPlayed} · ${c.remaining} left';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => _controller.phase == SessionPhase.finished
            ? _buildFinished(context)
            : _buildPlaying(context),
      ),
    );
  }

  Widget _buildPlaying(BuildContext context) {
    final theme = Theme.of(context);
    final c = _controller;
    final card = c.currentCard!;
    final phase = c.phase;
    final answerStage = phase == SessionPhase.answerPlaying ||
        phase == SessionPhase.answerPaused ||
        phase == SessionPhase.answerPlayed;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_progress(c), style: theme.textTheme.labelLarge),
          const SizedBox(height: 16),
          Text(
            _phaseLabel(phase, c.countdownRemaining),
            style: theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          // The card's text, when the import had any. The answer only
          // appears once the answer stage starts.
          if (card.promptText != null)
            Text(card.promptText!,
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center),
          if (answerStage && card.answerText != null)
            Text(card.answerText!,
                style: theme.textTheme.titleLarge
                    ?.copyWith(color: theme.colorScheme.primary),
                textAlign: TextAlign.center),
          const Spacer(),
          Center(
            child: IconButton.filled(
              iconSize: 56,
              tooltip: 'Play/pause',
              icon: Icon(_isPlaying(phase) ? Icons.pause : Icons.play_arrow),
              onPressed: () => _screenSource.press(const PlayPause()),
            ),
          ),
          const SizedBox(height: 16),
          // The grade buttons only work once the answer has played; until
          // then they are greyed out (onPressed: null disables a button).
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.close),
                  label: const Text('Wrong'),
                  onPressed: c.canGrade
                      ? () => _screenSource
                          .press(const Grade(Rating.again, InputMethod.button))
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.check),
                  label: const Text('Correct'),
                  onPressed: c.canGrade
                      ? () => _screenSource
                          .press(const Grade(Rating.good, InputMethod.button))
                      : null,
                ),
              ),
            ],
          ),
          TextButton.icon(
            icon: const Icon(Icons.replay),
            label: const Text('Replay card'),
            onPressed: () => _screenSource.press(const Replay()),
          ),
          if (_volume != null)
            Row(
              children: [
                const Icon(Icons.volume_down),
                Expanded(
                  child: Slider(value: _volume!, onChanged: _setVolume),
                ),
                const Icon(Icons.volume_up),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildFinished(BuildContext context) {
    final c = _controller;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Session finished',
              style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text('${c.correctCount} correct, ${c.wrongCount} wrong'),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Back to deck'),
          ),
        ],
      ),
    );
  }

  static bool _isPlaying(SessionPhase phase) =>
      phase == SessionPhase.promptPlaying ||
      phase == SessionPhase.answerPlaying;

  static String _phaseLabel(SessionPhase phase, int? countdown) =>
      switch (phase) {
        SessionPhase.promptPlaying => 'Listen…',
        SessionPhase.promptPaused || SessionPhase.answerPaused => 'Paused',
        SessionPhase.yourTurn =>
          countdown == null ? 'Your turn' : 'Your turn… $countdown',
        SessionPhase.answerPlaying => 'Answer',
        SessionPhase.answerPlayed => 'Correct or wrong?',
        SessionPhase.finished => 'Session finished',
      };
}
