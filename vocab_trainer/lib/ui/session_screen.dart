// The session screen: shows where you are in the card and offers on-screen
// controls. It wires everything together but decides nothing itself: every
// button press becomes a command, and SessionController.handle does the rest.

import 'dart:async';

import 'package:async/async.dart';
import 'package:flutter/material.dart';
import 'package:fsrs/fsrs.dart' show Rating;

import '../add_ons/add_on.dart';
import '../audio/app_audio_handler.dart';
import '../data/deck_library.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../scheduling/study_queues.dart';
import '../session/command_sources.dart';
import '../session/commands.dart';
import '../session/review_recorder.dart';
import '../session/session_audio.dart';
import '../session/session_controller.dart';
import '../session/session_queue.dart';
import 'start_session.dart';
import 'workload_warning.dart';

class SessionScreen extends StatefulWidget {
  const SessionScreen({
    super.key,
    required this.plan,
    required this.cards,
    required this.library,
    required this.handler,
    required this.settings,
    required this.recorder,
    required this.queues,
    required this.guard,
    this.addOns = const [],
  });

  /// Learn or Review, which deck, and the title.
  final SessionPlan plan;

  /// This session's batch, fetched before it starts.
  final List<VocabCard> cards;
  final DeckLibrary library;
  final AppAudioHandler handler;
  final Settings settings;
  final ReviewRecorder recorder;
  final StudyQueues queues;
  final WorkloadGuard guard;

  /// Add-ons that may join the session (e.g. the pronunciation grader).
  final List<AddOn> addOns;

  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen> {
  final _screenSource = ScreenCommandSource();
  late final SessionController _controller;
  late final StreamSubscription<Command> _commands;

  /// The add-ons that joined this session.
  late final List<SessionAddOn> _sessionAddOns;
  int? _shownCardNumber;

  /// Once finished: how many cards the plan still has (for "N more"), or
  /// null while that's being counted.
  int? _remaining;
  bool _finishHandled = false;

  /// True once you've answered the workload warning at the end of this
  /// session, so "Learn N more" doesn't ask again.
  bool _warningAnswered = false;

  /// True once the session has let go of the audio player and media session.
  bool _shutDown = false;

  /// Our lease on the media session (see AppAudioHandler.activate).
  late final int _lease;

  /// Whether your mapping uses the volume keys as buttons this session (so
  /// they don't change the loudness, and the volume button is shown).
  late final bool _volumeKeysCaptured;

  /// True after tapping the volume button: the keys are normal volume keys
  /// for the rest of this session.
  bool _volumeKeysAsVolume = false;

  /// Lets the code show the volume button's bubble on demand. A GlobalKey is
  /// a handle on one particular widget, like keeping a reference to it.
  final _volumeBubble = GlobalKey<TooltipState>();

  @override
  void initState() {
    super.initState();
    final handler = widget.handler;
    final mapping = widget.settings.buttonMapping;
    // "On-screen buttons only": headphone and phone buttons do nothing.
    final useButtons = !widget.settings.onScreenOnly;

    // Claim the media session so the session survives the screen locking
    // (and headphone buttons come to us). Volume keys are captured only if
    // your button mapping uses them; then the volume button sets loudness.
    _volumeKeysCaptured = useButtons && mapping.usesVolumeKeys;
    _lease = handler.activate(
      title: widget.plan.title,
      captureVolumeKeys: _volumeKeysCaptured,
    );

    final settings = widget.settings;
    // `late final` fields like _controller are set once, here, before first
    // use; the `..` cascade below calls several methods on the same object.
    _controller = SessionController(
      queue: SessionQueue(widget.cards),
      audio: HandlerSessionAudio(handler),
      recorder: widget.recorder,
      resolvePath: (relative) => widget.library.audioFile(relative).path,
      countdownSeconds: settings.countdownSeconds,
      autoPlay: settings.autoPlay,
      allowEarlyGrades: settings.gradeAnytime,
    );
    _controller
      ..addListener(_updateLockScreen)
      ..addListener(_onChange);

    _sessionAddOns = [
      for (final addOn in widget.addOns) ?addOn.joinSession(_controller),
    ];

    // All command sources merged into one stream, all feeding the one
    // handler. Adding voice commands later means adding one more source here.
    _commands = StreamGroup.merge([
      _screenSource.commands,
      if (useButtons) MediaButtonCommandSource(handler.inputs, mapping).commands,
      for (final addOn in _sessionAddOns) addOn.commands,
    ]).listen(_controller.handle);

    _controller.start();
  }

  @override
  void dispose() {
    _shutDownSession();
    _controller
      ..removeListener(_updateLockScreen)
      ..removeListener(_onChange)
      ..dispose();
    super.dispose();
  }

  /// Lets go of the audio player, the media session and the volume keys.
  /// Safe to call twice: it only acts the first time.
  Future<void> _shutDownSession() async {
    if (_shutDown) return;
    _shutDown = true;
    await _commands.cancel();
    for (final addOn in _sessionAddOns) {
      await addOn.close();
    }
    await _controller.close();
    await _screenSource.close();
    // Releasing the session also gives the volume keys back to Android.
    await widget.handler.deactivate(_lease);
  }

  /// How many skipped cards have already been reported on screen.
  int _skipsShown = 0;

  /// Runs on every change: reports a skipped card, and once the session
  /// finishes, counts what's left and (after a Learn session) checks the
  /// workload.
  void _onChange() {
    if (_controller.skippedCount > _skipsShown) {
      _skipsShown = _controller.skippedCount;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Skipped a card: its audio couldn\'t be played.'),
      ));
    }
    if (_controller.phase != SessionPhase.finished || _finishHandled) return;
    _finishHandled = true;
    _handleFinish();
  }

  Future<void> _handleFinish() async {
    final remaining = await widget.queues.remainingFor(widget.plan);
    if (!mounted) return;
    setState(() => _remaining = remaining);
    if (widget.plan.kind != SessionKind.learn || remaining == 0) return;
    final goAhead = await widget.guard
        .confirm(context, language: widget.plan.language!);
    if (!mounted) return;
    if (goAhead) {
      _warningAnswered = true;
    } else {
      Navigator.of(context).pop(); // "I'll learn some more later".
    }
  }

  /// "Learn N more" / "Review N more": swap this screen for a fresh session.
  Future<void> _more() async {
    final plan = widget.plan;
    if (plan.kind == SessionKind.learn &&
        !_warningAnswered &&
        !await widget.guard.confirm(context, language: plan.language!)) {
      return;
    }
    // A 3rd Review in a row: offer continuous mode.
    if (widget.settings.noteSessionStart(isReviewAll: plan.isReviewAll) &&
        mounted) {
      await offerContinuousMode(context, widget.settings);
    }
    final cards = await widget.queues.batchFor(plan);
    if (cards.isEmpty || !mounted) return;
    // Hand back the shared player first: this screen's clean-up would
    // otherwise run after the new session has started, and stop its audio.
    await _shutDownSession();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => SessionScreen(
        plan: plan,
        cards: cards,
        library: widget.library,
        handler: widget.handler,
        settings: widget.settings,
        recorder: widget.recorder,
        queues: widget.queues,
        guard: widget.guard,
        addOns: widget.addOns,
      ),
    ));
  }

  /// Tapped a greyed-out grade button: offer to allow grading at any time.
  Future<void> _offerEarlyGrading() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Grade before the answer?'),
        content: const Text(
            'Right now Correct and Wrong (on screen and on your headphones) '
            'only work once the answer has played to the end, so stray '
            'presses can\'t grade a card. Would you like to be able to grade '
            'at any time?'),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('No, keep it as it is'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Yes, let me grade at any time'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await widget.settings.setGradeAnytime(true);
    _controller.allowEarlyGrades = true;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Done. You can turn this off again in Settings '
          '("Grade at any time").'),
    ));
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
      title: widget.plan.title,
      subtitle: finished ? 'Session finished' : _progress(c),
    );
  }

  static String _progress(SessionController c) =>
      'Card ${c.cardsPlayed} · ${c.remaining} left';

  @override
  Widget build(BuildContext context) {
    final verb = widget.plan.kind == SessionKind.learn ? 'Learn' : 'Review';
    return Scaffold(
      appBar: AppBar(title: Text('$verb · ${widget.plan.title}')),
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
          // A word you've probably met before: right first time, and it's
          // learned (no repeats this session).
          if (card.isNew && card.mark == CardMark.practise)
            Row(
              children: [
                Icon(Icons.replay, size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'To practise: get it right and it\'s learned',
                    style: theme.textTheme.labelMedium
                        ?.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
              ],
            ),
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
          // Add-ons' status lines (e.g. "Listening…").
          for (final addOn in _sessionAddOns) ...[
            const SizedBox(height: 16),
            addOn.buildStatus(context),
          ],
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
          // The grade buttons only work once the answer has played (unless
          // "grade at any time" is on); until then they are greyed out
          // (onPressed: null disables a button). A disabled button ignores
          // taps, so they fall through to this GestureDetector, which offers
          // to turn on grading at any time.
          GestureDetector(
            onTap:
                c.canGrade || c.allowEarlyGrades ? null : _offerEarlyGrading,
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.close),
                    label: const Text('Wrong'),
                    onPressed: c.canGrade
                        ? () => _screenSource.press(
                            const Grade(Rating.again, InputMethod.button))
                        : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.check),
                    label: const Text('Correct'),
                    onPressed: c.canGrade
                        ? () => _screenSource.press(
                            const Grade(Rating.good, InputMethod.button))
                        : null,
                  ),
                ),
              ],
            ),
          ),
          // Replay card in the middle; the small volume button on the left
          // when the volume keys are busy being session buttons. The empty
          // box on the right balances it, so Replay stays centred.
          Row(
            children: [
              SizedBox(
                width: 48,
                child: _volumeKeysCaptured ? _buildVolumeButton() : null,
              ),
              Expanded(
                child: Center(
                  child: TextButton.icon(
                    icon: const Icon(Icons.replay),
                    label: const Text('Replay card'),
                    onPressed: () => _screenSource.press(const Replay()),
                  ),
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
        ],
      ),
    );
  }

  /// The small volume button. While your mapping uses the volume keys as
  /// session buttons, they don't change the loudness; tapping this hands
  /// them back to Android as normal volume keys for the rest of the session
  /// (tap again to undo), and a bubble beside it says which mode you're in.
  Widget _buildVolumeButton() {
    final asVolume = _volumeKeysAsVolume;
    return Tooltip(
      key: _volumeBubble,
      // Only shown when we ask (after a tap), not on long-press or hover.
      triggerMode: TooltipTriggerMode.manual,
      showDuration: const Duration(seconds: 3),
      message: asVolume
          ? 'Volume keys now change the loudness. Tap again to use them as '
              'buttons.'
          : 'Volume keys are buttons again (Correct/Wrong).',
      child: asVolume
          // Filled while the keys are normal volume keys, so you can see the
          // mode at a glance.
          ? IconButton.filledTonal(
              icon: const Icon(Icons.volume_up),
              onPressed: _toggleVolumeKeys,
            )
          : IconButton(
              icon: const Icon(Icons.volume_up),
              onPressed: _toggleVolumeKeys,
            ),
    );
  }

  void _toggleVolumeKeys() {
    setState(() => _volumeKeysAsVolume = !_volumeKeysAsVolume);
    widget.handler.setCaptureVolumeKeys(!_volumeKeysAsVolume);
    // Show the bubble once the button has redrawn with its new message.
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => _volumeBubble.currentState?.ensureTooltipVisible());
  }

  Widget _buildFinished(BuildContext context) {
    final c = _controller;
    final remaining = _remaining;
    final isLearn = widget.plan.kind == SessionKind.learn;
    final verb = isLearn ? 'Learn' : 'Review';
    final settings = widget.settings;
    // How many the next session would take: a session's worth, or (Review
    // in continuous mode) everything that's due.
    final next = remaining == null
        ? 0
        : !isLearn && settings.continuousReview
            ? remaining
            : remaining < settings.cardsPerSession
                ? remaining
                : settings.cardsPerSession;
    final answers = c.correctCount + c.wrongCount;
    String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Session finished',
              style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          if (c.learnedCount > 0)
            Text('${plural(c.learnedCount, 'new word')} learned'),
          if (c.reviewedCount > 0)
            Text('${plural(c.reviewedCount, 'word')} reviewed'),
          Text('${plural(answers, 'answer')}: ${c.correctCount} correct, '
              '${c.wrongCount} wrong'),
          if (c.skippedCount > 0)
            Text('${plural(c.skippedCount, 'card')} skipped (audio couldn\'t '
                'be played)'),
          const SizedBox(height: 16),
          if (next > 0) ...[
            FilledButton(
              onPressed: _more,
              child: Text('$verb $next more'),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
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
