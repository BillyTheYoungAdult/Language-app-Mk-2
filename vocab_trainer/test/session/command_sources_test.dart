// Tests that headphone presses become commands through the button mapping,
// and that screen presses come out as commands.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:vocab_trainer/audio/app_audio_handler.dart';
import 'package:vocab_trainer/controls/button_mapping.dart';
import 'package:vocab_trainer/session/command_sources.dart';
import 'package:vocab_trainer/session/commands.dart';

/// A timer that never fires by itself; the test runs its callback by hand.
class _StubTimer implements Timer {
  @override
  void cancel() {}

  @override
  bool get isActive => false;

  @override
  int get tick => 0;
}

/// Matches a Grade with the given rating, made by a button.
Matcher isGrade(Rating rating) => isA<Grade>()
    .having((g) => g.rating, 'rating', rating)
    .having((g) => g.via, 'via', InputMethod.button);

void main() {
  late StreamController<RawInput> inputs;
  late List<Command> received;
  late List<void Function()> timers;

  setUp(() {
    // sync: true delivers each input immediately, so no waiting in tests.
    inputs = StreamController<RawInput>.broadcast(sync: true);
    received = [];
    timers = [];
  });

  tearDown(() => inputs.close());

  /// The source's output stream delivers on the next turn of Dart's event
  /// loop (like asyncio's call_soon), so let that turn happen before
  /// checking.
  Future<void> delivered() => Future<void>.delayed(Duration.zero);

  /// Starts a source with [mapping]; its timers only fire via [timers].
  void listen(ButtonMapping mapping) {
    MediaButtonCommandSource(
      inputs.stream,
      mapping,
      timer: (_, run) {
        timers.add(run);
        return _StubTimer();
      },
    ).commands.listen(received.add);
  }

  test('the defaults: play/pause, volume up = correct, down = wrong',
      () async {
    listen(ButtonMapping.defaults);

    inputs.add(const MediaInput(MediaSignal.clickMedia));
    inputs.add(const RemoteVolumeAdjust(1));
    inputs.add(const RemoteVolumeAdjust(0));
    inputs.add(const RemoteVolumeAdjust(-1));
    await delivered();

    expect(received,
        [isA<PlayPause>(), isGrade(Rating.good), isGrade(Rating.again)]);
  });

  test('unmapped buttons do nothing', () async {
    listen(ButtonMapping.defaults);

    inputs.add(const MediaInput(MediaSignal.clickNext));
    inputs.add(const MediaInput(MediaSignal.stop));
    await delivered();

    expect(received, isEmpty);
  });

  test('a one-button headset: single, double and triple presses', () async {
    listen(const ButtonMapping({
      ControlAction.playPause: ButtonPress(PhysicalButton.playPause),
      ControlAction.correct:
          ButtonPress(PhysicalButton.playPause, PressCount.double),
      ControlAction.wrong:
          ButtonPress(PhysicalButton.playPause, PressCount.triple),
    }));
    const click = MediaInput(MediaSignal.clickMedia);

    inputs.add(click);
    timers.removeLast()(); // Window closes: a single press.
    inputs.add(click);
    inputs.add(click);
    timers.removeLast()(); // A double press.
    inputs.add(click);
    inputs.add(click);
    inputs.add(click); // A triple press reports at once.
    await delivered();

    expect(received,
        [isA<PlayPause>(), isGrade(Rating.good), isGrade(Rating.again)]);
  });

  test('replay can be mapped', () async {
    listen(ButtonMapping.defaults.withAssignment(
        ControlAction.replay, const ButtonPress(PhysicalButton.next)));

    inputs.add(const MediaInput(MediaSignal.skipToNext));
    await delivered();

    expect(received, [isA<Replay>()]);
  });

  test('screen presses come out as commands', () async {
    final screen = ScreenCommandSource();
    final out = <Command>[];
    screen.commands.listen(out.add);

    screen.press(const PlayPause());
    screen.press(const Grade(Rating.again, InputMethod.button));
    await screen.close();

    expect(out, [isA<PlayPause>(), isGrade(Rating.again)]);
  });
}
