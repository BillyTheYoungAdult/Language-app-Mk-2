// "Customise buttons": choose which headphone or phone button press does
// what. The rules are in CLAUDE.md ("Controls").

import 'dart:async';

import 'package:flutter/material.dart';

import '../audio/app_audio_handler.dart';
import '../controls/button_mapping.dart';
import '../controls/press_detector.dart';
import '../data/settings.dart';

class ButtonsScreen extends StatefulWidget {
  const ButtonsScreen({
    super.key,
    required this.settings,
    required this.handler,
    this.actions = ControlAction.core,
  });

  final Settings settings;
  final AppAudioHandler handler;

  /// The commands to offer: the core four, plus any an add-on uses (e.g.
  /// Done speaking in the AI app).
  final List<ControlAction> actions;

  @override
  State<ButtonsScreen> createState() => _ButtonsScreenState();
}

class _ButtonsScreenState extends State<ButtonsScreen> {
  @override
  void initState() {
    super.initState();
    // Seen this screen, so the intro message has done its job.
    widget.settings.markButtonsIntroDone();
  }

  /// Opens the capture screen for one action. Returns null if you backed
  /// out.
  Future<_CaptureResult?> _capture(
    ControlAction action, {
    required ButtonPress? current,
    required bool canKeep,
    required ControlAction? Function(ButtonPress press) clashFor,
  }) =>
      Navigator.of(context).push<_CaptureResult>(MaterialPageRoute(
        builder: (_) => _CaptureScreen(
          action: action,
          current: current,
          canKeep: canKeep,
          clashFor: clashFor,
          handler: widget.handler,
        ),
      ));

  /// "Change" next to one action: clashes with any other action.
  Future<void> _changeOne(ControlAction action) async {
    final settings = widget.settings;
    final mapping = settings.buttonMapping;
    final result = await _capture(
      action,
      current: mapping.pressFor(action),
      canKeep: true,
      clashFor: (press) => mapping.clashFor(action, press),
    );
    if (result case _Assign(:final press)) {
      await settings.setButtonMapping(mapping.withAssignment(action, press));
    }
  }

  /// "Map commands": every action in turn, saved only at the end.
  Future<void> _mapCommands() async {
    final walk = MappingWalk(widget.settings.buttonMapping);
    for (final action in widget.actions) {
      if (!mounted) return;
      final result = await _capture(
        action,
        current: walk.currentFor(action),
        canKeep: walk.canKeep(action),
        clashFor: (press) => walk.clashFor(action, press),
      );
      switch (result) {
        case null:
          return; // Backed out: nothing is saved.
        case _KeepCurrent():
          walk.keep(action);
        case _Assign(:final press):
          walk.assign(action, press);
      }
    }
    await widget.settings.setButtonMapping(walk.result);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('All commands mapped')));
  }

  Future<void> _resetToDefaults() async {
    await widget.settings.setButtonMapping(ButtonMapping.defaults);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Back to the defaults')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Customise buttons')),
      body: ListenableBuilder(
        listenable: widget.settings,
        builder: (context, _) {
          final settings = widget.settings;
          final mapping = settings.buttonMapping;
          // With "on-screen only" on, the mapping is kept but not used.
          final enabled = !settings.onScreenOnly;
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              SwitchListTile(
                title: const Text('On-screen buttons only'),
                subtitle: const Text(
                    'Headphone and phone buttons do nothing during sessions, '
                    'and the volume keys just change the loudness.'),
                value: settings.onScreenOnly,
                onChanged: settings.setOnScreenOnly,
              ),
              const Divider(),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                    'Choose which headphone or phone button does what during '
                    'a session. The on-screen controls always work too.'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: FilledButton(
                  onPressed: enabled ? _mapCommands : null,
                  child: const Text('Map commands'),
                ),
              ),
              for (final action in widget.actions)
                ListTile(
                  enabled: enabled,
                  title: Text(action.label),
                  subtitle: Text(
                      mapping.pressFor(action)?.label ?? 'On-screen only'),
                  trailing: TextButton(
                    onPressed: enabled ? () => _changeOne(action) : null,
                    child: const Text('Change'),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: OutlinedButton(
                  onPressed: enabled ? _resetToDefaults : null,
                  child: const Text('Reset to defaults'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// What the capture screen decided.
sealed class _CaptureResult {
  const _CaptureResult();
}

/// Use this press (null = no button, on-screen only).
final class _Assign extends _CaptureResult {
  const _Assign(this.press);

  final ButtonPress? press;
}

final class _KeepCurrent extends _CaptureResult {
  const _KeepCurrent();
}

/// "Press the button you want for Correct": listens for one press.
class _CaptureScreen extends StatefulWidget {
  const _CaptureScreen({
    required this.action,
    required this.current,
    required this.canKeep,
    required this.clashFor,
    required this.handler,
  });

  final ControlAction action;

  /// The action's button now (null = on-screen only).
  final ButtonPress? current;

  /// Whether to offer "Keep current".
  final bool canKeep;

  /// The other action already using a press, or null if it's free.
  final ControlAction? Function(ButtonPress press) clashFor;
  final AppAudioHandler handler;

  @override
  State<_CaptureScreen> createState() => _CaptureScreenState();
}

enum _Stage { listening, heard, nothingArrived }

class _CaptureScreenState extends State<_CaptureScreen> {
  /// How long to wait for a press before suggesting another button.
  static const _timeout = Duration(seconds: 10);

  // Waits for up to three presses on every button, so double and triple
  // presses can be told apart.
  final _detector = PressDetector(maxCountFor: (_) => 3);
  late final StreamSubscription<RawInput> _inputs;
  late final StreamSubscription<ButtonPress> _presses;
  late final int _lease;
  Timer? _timer;

  _Stage _stage = _Stage.listening;
  ButtonPress? _heard;

  /// Shown when the press is already used by another action.
  String? _problem;

  @override
  void initState() {
    super.initState();
    final handler = widget.handler;
    // Like the probe: claim the media session and play the quiet tick, so
    // headphone buttons and volume keys are sent to us. The lease means the
    // previous capture screen's clean-up (which runs after this) can't undo
    // it.
    _lease = handler.activate(
        title: 'Customise buttons', captureVolumeKeys: true);
    handler.loopAsset('assets/probe_tone.wav');
    _inputs = handler.inputs.listen(_detector.handle);
    _presses = _detector.presses.listen(_onPress);
    _listen();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _inputs.cancel();
    _presses.cancel();
    _detector.dispose();
    widget.handler.deactivate(_lease);
    super.dispose();
  }

  void _listen() {
    _timer?.cancel();
    _timer = Timer(_timeout, () {
      if (mounted) setState(() => _stage = _Stage.nothingArrived);
    });
    setState(() {
      _stage = _Stage.listening;
      _heard = null;
    });
  }

  void _onPress(ButtonPress press) {
    if (_stage != _Stage.listening) return;
    final owner = widget.clashFor(press);
    if (owner != null) {
      // Already used: say so and keep listening.
      setState(() => _problem =
          'That\'s already ${owner.label} (${press.label}). Press a '
          'different button.');
      _listen();
      return;
    }
    _timer?.cancel();
    setState(() {
      _stage = _Stage.heard;
      _heard = press;
      _problem = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final action = widget.action;
    final current = widget.current?.label ?? 'on-screen only';
    return Scaffold(
      appBar: AppBar(title: Text('Button for ${action.label}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ...switch (_stage) {
            _Stage.listening => [
                Text('Press the button you want for ${action.label}',
                    style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                const Text('A single, double or triple press.'),
                const SizedBox(height: 24),
                const Center(child: CircularProgressIndicator()),
              ],
            _Stage.heard => [
                Text('Got it: ${_heard!.label}',
                    style: theme.textTheme.headlineSmall),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(_Assign(_heard)),
                  child: const Text('Use this'),
                ),
                TextButton(onPressed: _listen, child: const Text('Try again')),
              ],
            _Stage.nothingArrived => [
                Text('Nothing arrived', style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                const Text(
                    'That button may not reach the phone. Some headphones '
                    'handle their volume buttons themselves, and Apple '
                    'headphones\' volume buttons don\'t work with Android. '
                    'Try a different button.'),
                const SizedBox(height: 24),
                FilledButton(onPressed: _listen, child: const Text('Try again')),
              ],
          },
          if (_problem != null) ...[
            const SizedBox(height: 16),
            Text(_problem!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 32),
          const Divider(),
          if (action.optional) ...[
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(const _Assign(null)),
              child: const Text('I don\'t need this'),
            ),
            const SizedBox(height: 4),
            Text('${action.label} stays on the session screen only.'),
          ] else if (widget.canKeep)
            TextButton(
              onPressed: () => Navigator.of(context).pop(const _KeepCurrent()),
              child: Text('Keep current ($current)'),
            )
          else
            Text('$current is now used by an earlier command, so choose a '
                'new button.'),
        ],
      ),
    );
  }
}
