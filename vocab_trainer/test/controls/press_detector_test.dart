// Tests turning raw signals into presses: volume taps and holds, and
// single/double/triple presses, with a clock and timers the test controls.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/audio/app_audio_handler.dart';
import 'package:vocab_trainer/controls/button_mapping.dart';
import 'package:vocab_trainer/controls/press_detector.dart';

/// A one-off timer that only fires when the test says so.
class FakeTimer implements Timer {
  FakeTimer(this._run);

  final void Function() _run;
  bool _active = true;

  void fire() {
    if (!_active) return;
    _active = false;
    _run();
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

void main() {
  late DateTime now;
  late List<FakeTimer> timers;
  late List<ButtonPress> presses;

  setUp(() {
    now = DateTime(2026, 10, 2, 12);
    timers = [];
    presses = [];
  });

  /// A detector that waits for up to [maxCount] presses on every button.
  PressDetector detector({int maxCount = 1}) {
    final d = PressDetector(
      maxCountFor: (_) => maxCount,
      timer: (_, run) {
        final t = FakeTimer(run);
        timers.add(t);
        return t;
      },
      clock: () => now,
    );
    d.presses.listen(presses.add);
    return d;
  }

  void after(int ms) => now = now.add(Duration(milliseconds: ms));

  const click = MediaInput(MediaSignal.clickMedia);
  ButtonPress press(PhysicalButton b, [PressCount c = PressCount.single]) =>
      ButtonPress(b, c);

  test('every kind of play/pause signal is the play/pause button', () {
    final d = detector();
    for (final signal in [
      MediaSignal.clickMedia,
      MediaSignal.play,
      MediaSignal.pause,
    ]) {
      d.handle(MediaInput(signal));
    }
    d.handle(const MediaInput(MediaSignal.skipToNext));
    d.handle(const MediaInput(MediaSignal.clickPrevious));

    expect(presses, [
      press(PhysicalButton.playPause),
      press(PhysicalButton.playPause),
      press(PhysicalButton.playPause),
      press(PhysicalButton.next),
      press(PhysicalButton.previous),
    ]);
  });

  test('without multi-presses mapped, a press reports instantly', () {
    final d = detector();
    d.handle(click);

    expect(presses, [press(PhysicalButton.playPause)]);
    expect(timers, isEmpty); // No waiting.
  });

  test('a double-press is counted when the window closes', () {
    final d = detector(maxCount: 3);
    d.handle(click);
    d.handle(click); // Within the window: the first timer was cancelled.
    expect(presses, isEmpty);

    timers.last.fire(); // No third press arrived.

    expect(presses, [press(PhysicalButton.playPause, PressCount.double)]);
  });

  test('a single press waits for the window, then reports single', () {
    final d = detector(maxCount: 2);
    d.handle(click);
    expect(presses, isEmpty);

    timers.single.fire();

    expect(presses, [press(PhysicalButton.playPause)]);
  });

  test('reaching the most presses mapped reports at once', () {
    final d = detector(maxCount: 3);
    d.handle(click);
    d.handle(click);
    d.handle(click);

    expect(presses, [press(PhysicalButton.playPause, PressCount.triple)]);
  });

  test('a different button ends a multi-press', () {
    final d = detector(maxCount: 3);
    d.handle(click);
    d.handle(const MediaInput(MediaSignal.clickNext));

    expect(presses, [press(PhysicalButton.playPause)]);
  });

  test('a volume tap is one press; its release is not', () {
    final d = detector();
    d.handle(const RemoteVolumeAdjust(1));
    after(6);
    d.handle(const RemoteVolumeAdjust(0));

    expect(presses, [press(PhysicalButton.volumeUp)]);
  });

  test('holding a volume key is one press, not twenty', () {
    final d = detector();
    d.handle(const RemoteVolumeAdjust(-1));
    after(247);
    for (var i = 0; i < 15; i++) {
      d.handle(const RemoteVolumeAdjust(-1));
      after(50);
    }
    d.handle(const RemoteVolumeAdjust(0));
    after(400);
    d.handle(const RemoteVolumeAdjust(-1)); // A new press.

    expect(presses, [
      press(PhysicalButton.volumeDown),
      press(PhysicalButton.volumeDown),
    ]);
  });

  test('a missed release still lets a later press count', () {
    final d = detector();
    d.handle(const RemoteVolumeAdjust(1));
    after(800);
    d.handle(const RemoteVolumeAdjust(1));

    expect(presses, hasLength(2));
  });

  test('volume double-press (for a wizard listening for up to 3)', () {
    final d = detector(maxCount: 3);
    d.handle(const RemoteVolumeAdjust(1));
    after(5);
    d.handle(const RemoteVolumeAdjust(0));
    after(150);
    d.handle(const RemoteVolumeAdjust(1));
    after(5);
    d.handle(const RemoteVolumeAdjust(0));
    timers.last.fire();

    expect(presses, [press(PhysicalButton.volumeUp, PressCount.double)]);
  });
}
