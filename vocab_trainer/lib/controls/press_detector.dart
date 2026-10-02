// Turns raw media-session signals into recognised button presses:
// "volume up", "play/pause button, double-press", ...
//
// Two jobs:
//   1. Volume keys: one press = one event. A hold repeats every ~50 ms and a
//      release arrives as "same" (see NOTES.md, probe findings); repeats are
//      ignored.
//   2. Multi-presses: presses of the same button within [window] of each
//      other are counted together. A button only waits for more presses if
//      something is mapped to its double- or triple-press, so other buttons
//      react instantly.
//
// Plain Dart with an injectable timer, tested in
// test/controls/press_detector_test.dart.

import 'dart:async';

import '../audio/app_audio_handler.dart';
import 'button_mapping.dart';

/// Creates a one-off timer. The app uses the real `Timer.new`; tests pass a
/// fake they fire by hand.
typedef TimerFactory = Timer Function(Duration duration, void Function() run);

class PressDetector {
  PressDetector({
    required this._maxCountFor,
    this.window = const Duration(milliseconds: 400),
    this.volumeRepeatWindow = const Duration(milliseconds: 500),
    this._timer = Timer.new,
    this._clock = DateTime.now,
  });

  /// The most presses worth waiting for on a button (1 = react instantly).
  final int Function(PhysicalButton button) _maxCountFor;
  final TimerFactory _timer;
  final DateTime Function() _clock;

  /// How long to wait for the next press of a multi-press.
  final Duration window;

  /// Volume events closer together than this belong to the same press.
  final Duration volumeRepeatWindow;

  // `sync: true` delivers each press immediately, which keeps tests simple.
  final _presses = StreamController<ButtonPress>.broadcast(sync: true);

  /// Every recognised press.
  Stream<ButtonPress> get presses => _presses.stream;

  // The multi-press being counted, if any.
  PhysicalButton? _pendingButton;
  int _pendingCount = 0;
  Timer? _pendingTimer;

  bool _volumeKeyDown = false;
  DateTime? _lastVolumeEvent;

  /// Feeds one raw signal from the media session.
  void handle(RawInput input) {
    final button = _buttonFor(input);
    if (button != null) _press(button);
  }

  /// Which button a raw signal is a press of, or null (a release, a repeat,
  /// or something that isn't a button).
  PhysicalButton? _buttonFor(RawInput input) => switch (input) {
        // Headphones send a toggle ("click") or play/pause depending on what
        // they think the state is; all are the play/pause button.
        MediaInput(
          signal: MediaSignal.clickMedia || MediaSignal.play || MediaSignal.pause
        ) =>
          PhysicalButton.playPause,
        MediaInput(signal: MediaSignal.clickNext || MediaSignal.skipToNext) =>
          PhysicalButton.next,
        MediaInput(
          signal: MediaSignal.clickPrevious || MediaSignal.skipToPrevious
        ) =>
          PhysicalButton.previous,
        RemoteVolumeAdjust(:final direction) => _volumeKey(direction),
        _ => null,
      };

  PhysicalButton? _volumeKey(int direction) {
    if (direction == 0) {
      _volumeKeyDown = false; // Released.
      return null;
    }
    final now = _clock();
    final last = _lastVolumeEvent;
    _lastVolumeEvent = now;
    final isRepeat = _volumeKeyDown &&
        last != null &&
        now.difference(last) < volumeRepeatWindow;
    if (isRepeat) return null;
    _volumeKeyDown = true;
    return direction > 0 ? PhysicalButton.volumeUp : PhysicalButton.volumeDown;
  }

  void _press(PhysicalButton button) {
    // A different button ends any multi-press being counted.
    if (_pendingButton != null && _pendingButton != button) _flush();

    final maxCount = _maxCountFor(button);
    if (maxCount <= 1) {
      _presses.add(ButtonPress(button));
      return;
    }
    _pendingButton = button;
    _pendingCount++;
    _pendingTimer?.cancel();
    if (_pendingCount >= maxCount) {
      _flush(); // No point waiting: nothing bigger is mapped.
    } else {
      _pendingTimer = _timer(window, _flush);
    }
  }

  /// Reports the multi-press being counted, if any.
  void _flush() {
    final button = _pendingButton;
    if (button == null) return;
    _pendingTimer?.cancel();
    _presses.add(ButtonPress(button, PressCount.of(_pendingCount)));
    _pendingButton = null;
    _pendingCount = 0;
    _pendingTimer = null;
  }

  void dispose() {
    _pendingTimer?.cancel();
    _presses.close();
  }
}
