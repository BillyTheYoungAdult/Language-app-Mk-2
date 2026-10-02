// The probe's only screen: Start/Stop, the "Capture volume keys" switch, and
// the scrolling log. Channels 1 and 2 arrive from the app's media session
// (AppAudioHandler.inputs); channels 3 and 4 are listened to here directly.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:volume_controller/volume_controller.dart';

import '../audio/app_audio_handler.dart';
import 'probe_log.dart';

/// A `StatefulWidget` is a widget with memory that survives redraws. Flutter
/// splits it into two classes: this one holds the fixed inputs (like
/// constructor arguments), and the `State` class below holds what changes.
class ProbeScreen extends StatefulWidget {
  const ProbeScreen({super.key, required this.log, required this.handler});

  final ProbeLog log;
  final AppAudioHandler handler;

  @override
  State<ProbeScreen> createState() => _ProbeScreenState();
}

class _ProbeScreenState extends State<ProbeScreen> {
  bool _running = false;
  bool _captureVolumeKeys = true;

  /// Our lease on the media session while running (see AppAudioHandler).
  int? _lease;

  /// The last system volume seen, so a change can be logged as up or down.
  double? _lastSystemVolume;

  /// Our subscription to the media session's raw inputs (channels 1 and 2).
  late final StreamSubscription<RawInput> _inputs;

  // initState and dispose are the widget's setup and teardown, like
  // __enter__ and __exit__ of a Python context manager.
  @override
  void initState() {
    super.initState();

    // Channels 1 and 2: everything the media session receives.
    _inputs = widget.handler.inputs.listen(_onMediaInput);

    // Channel 4: every key event Flutter sees while the app is on screen.
    HardwareKeyboard.instance.addHandler(_onKeyEvent);

    // Channel 3: system volume changes. The first value is the current level,
    // which becomes the starting point rather than a log entry.
    VolumeController.instance.addListener(_onSystemVolume);
  }

  @override
  void dispose() {
    _inputs.cancel();
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    VolumeController.instance.removeListener();
    // Leaving the probe screen stops the tick and releases the media session.
    if (_running) widget.handler.deactivate(_lease);
    super.dispose();
  }

  /// A `switch` over a sealed class: the compiler checks every kind of
  /// RawInput is handled, like an exhaustive `match` in Python.
  void _onMediaInput(RawInput input) {
    final channel = switch (input) {
      MediaInput() => ProbeChannel.mediaButton,
      RemoteVolumeAdjust() || RemoteVolumeSet() => ProbeChannel.remoteVolume,
    };
    widget.log.add(channel, input.label);
  }

  /// Returning false means "not handled", so Android still does its normal
  /// thing with the key (e.g. changing the volume). The probe only watches.
  bool _onKeyEvent(KeyEvent event) {
    // Each press produces a down and an up event; logging only the down keeps
    // the log readable.
    if (event is KeyDownEvent) {
      final key = event.logicalKey;
      widget.log.add(ProbeChannel.keyEvent, key.debugName ?? key.keyLabel);
    }
    return false;
  }

  void _onSystemVolume(double volume) {
    final previous = _lastSystemVolume;
    _lastSystemVolume = volume;
    if (previous == null || volume == previous) return;
    final direction = volume > previous ? 'UP' : 'DOWN';
    widget.log.add(ProbeChannel.systemVolume,
        'volume $direction to ${(volume * 100).round()}%');
  }

  Future<void> _toggleRunning() async {
    final handler = widget.handler;
    if (_running) {
      await handler.deactivate(_lease);
      widget.log.add(ProbeChannel.info, 'probe stopped');
    } else {
      // Claim the media session and loop the quiet tick, so Android routes
      // headphone buttons here, even with the screen locked.
      _lease = handler.activate(
        title: 'Controls probe',
        captureVolumeKeys: _captureVolumeKeys,
      );
      await handler.loopAsset('assets/probe_tone.wav');
      widget.log.add(ProbeChannel.info,
          'probe started, capture volume keys ${_captureVolumeKeys ? 'ON' : 'OFF'}');
    }
    // setState tells Flutter this widget's data changed, so it redraws.
    setState(() => _running = !_running);
  }

  void _setCaptureVolumeKeys(bool value) {
    setState(() => _captureVolumeKeys = value);
    if (_running) {
      widget.handler.setCaptureVolumeKeys(value);
      widget.log.add(
          ProbeChannel.info, 'capture volume keys ${value ? 'ON' : 'OFF'}');
    }
  }

  Future<void> _copyLog() async {
    await Clipboard.setData(ClipboardData(text: widget.log.asText()));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Log copied')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Controls probe')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(
              children: [
                FilledButton(
                  onPressed: _toggleRunning,
                  child: Text(_running ? 'Stop' : 'Start'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: widget.log.addMark,
                  child: const Text('Mark'),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Copy log',
                  icon: const Icon(Icons.copy),
                  onPressed: _copyLog,
                ),
                IconButton(
                  tooltip: 'Clear log',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: widget.log.clear,
                ),
              ],
            ),
          ),
          SwitchListTile(
            dense: true,
            title: const Text('Capture volume keys'),
            subtitle: const Text('On: channel 2. Off: keys change loudness.'),
            value: _captureVolumeKeys,
            onChanged: _setCaptureVolumeKeys,
          ),
          const Divider(height: 1),
          // ListenableBuilder redraws just the list whenever the log calls
          // notifyListeners(), without redrawing the whole screen.
          Expanded(
            child: ListenableBuilder(
              listenable: widget.log,
              builder: (context, _) {
                // Newest first, so the latest press is always at the top.
                final entries = widget.log.entries.reversed.toList();
                if (entries.isEmpty) {
                  return const Center(
                    child: Text('Press Start, then press buttons.'),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: entries.length,
                  itemBuilder: (context, i) => Text(
                    entries[i].format(),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
