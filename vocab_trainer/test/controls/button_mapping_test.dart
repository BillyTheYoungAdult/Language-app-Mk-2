// Tests the button mapping: defaults, lookups, changes and saving.

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/add_ons/add_on.dart';
import 'package:vocab_trainer/controls/button_mapping.dart';
import 'package:vocab_trainer/session/command_sources.dart';
import 'package:vocab_trainer/session/commands.dart';

void main() {
  const volumeUp = ButtonPress(PhysicalButton.volumeUp);
  const playDouble = ButtonPress(PhysicalButton.playPause, PressCount.double);

  test('Done speaking: offered only when an add-on asks; ends your turn', () {
    expect(<AddOn>[].controls, ControlAction.core);
    expect(ControlAction.core, isNot(contains(ControlAction.doneSpeaking)));
    expect(MediaButtonCommandSource.toCommand(ControlAction.doneSpeaking),
        isA<EndTurn>());
    final m = ButtonMapping.defaults.withAssignment(
        ControlAction.doneSpeaking, const ButtonPress(PhysicalButton.next));
    expect(ButtonMapping.decode(m.encode()).pressFor(ControlAction.doneSpeaking),
        const ButtonPress(PhysicalButton.next));
  });

  test('defaults: play/pause, volume up = correct, volume down = wrong', () {
    const m = ButtonMapping.defaults;

    expect(m.actionFor(volumeUp), ControlAction.correct);
    expect(m.actionFor(const ButtonPress(PhysicalButton.volumeDown)),
        ControlAction.wrong);
    expect(m.actionFor(const ButtonPress(PhysicalButton.playPause)),
        ControlAction.playPause);
    expect(m.pressFor(ControlAction.replay), isNull); // On-screen only.
    expect(m.usesVolumeKeys, isTrue);
  });

  test('presses with a different count are different buttons', () {
    expect(ButtonMapping.defaults.actionFor(playDouble), isNull);
  });

  test('withAssignment changes one action, and null makes it on-screen only',
      () {
    final m = ButtonMapping.defaults
        .withAssignment(ControlAction.replay, playDouble)
        .withAssignment(ControlAction.correct, null);

    expect(m.actionFor(playDouble), ControlAction.replay);
    expect(m.pressFor(ControlAction.correct), isNull);
    expect(ButtonMapping.defaults.pressFor(ControlAction.correct), volumeUp,
        reason: 'the original is unchanged');
  });

  test('maxCountFor: how many presses a button waits for', () {
    final m = ButtonMapping.defaults
        .withAssignment(ControlAction.replay, playDouble);

    expect(m.maxCountFor(PhysicalButton.playPause), 2);
    expect(m.maxCountFor(PhysicalButton.volumeUp), 1);
    expect(m.maxCountFor(PhysicalButton.next), 1); // Unmapped.
  });

  test('a mapping without volume keys leaves them alone', () {
    const m = ButtonMapping({
      ControlAction.playPause: ButtonPress(PhysicalButton.playPause),
      ControlAction.correct: playDouble,
    });

    expect(m.usesVolumeKeys, isFalse);
  });

  test('changing one action clashes with any other action', () {
    const m = ButtonMapping.defaults;
    const volumeDown = ButtonPress(PhysicalButton.volumeDown);

    expect(m.clashFor(ControlAction.correct, volumeDown), ControlAction.wrong);
    expect(m.clashFor(ControlAction.correct, volumeUp), isNull); // Its own.
    expect(m.clashFor(ControlAction.replay, playDouble), isNull); // Free.
  });

  group('map commands (the walk)', () {
    const volumeDown = ButtonPress(PhysicalButton.volumeDown);
    const playPause = ButtonPress(PhysicalButton.playPause);

    test('a press held by a command still to come is allowed', () {
      final walk = MappingWalk(ButtonMapping.defaults)
        ..keep(ControlAction.playPause);

      // Volume down belongs to Wrong, but Wrong hasn't been set yet.
      expect(walk.clashFor(ControlAction.correct, volumeDown), isNull);
    });

    test('a press taken earlier in the walk is refused', () {
      final walk = MappingWalk(ButtonMapping.defaults)
        ..keep(ControlAction.playPause)
        ..assign(ControlAction.correct, volumeDown);

      expect(walk.clashFor(ControlAction.wrong, playPause),
          ControlAction.playPause);
      expect(walk.clashFor(ControlAction.wrong, volumeDown),
          ControlAction.correct);
      expect(walk.clashFor(ControlAction.wrong, volumeUp), isNull);
    });

    test('"keep current" is only offered if nobody earlier took it', () {
      final walk = MappingWalk(ButtonMapping.defaults)
        ..keep(ControlAction.playPause)
        ..assign(ControlAction.correct, volumeDown);

      expect(walk.canKeep(ControlAction.wrong), isFalse); // Correct took it.
      expect(walk.canKeep(ControlAction.replay), isTrue); // Nothing to keep.
    });

    test('the result is only built at the end, with no duplicates', () {
      final walk = MappingWalk(ButtonMapping.defaults)
        ..keep(ControlAction.playPause)
        ..assign(ControlAction.correct, volumeDown)
        ..assign(ControlAction.wrong, volumeUp)
        ..assign(ControlAction.replay, null);

      expect(walk.result.assignments, {
        ControlAction.playPause: playPause,
        ControlAction.correct: volumeDown,
        ControlAction.wrong: volumeUp,
      });
    });
  });

  test('saved form round-trips; nothing saved means the defaults', () {
    final m = ButtonMapping.defaults
        .withAssignment(ControlAction.wrong,
            const ButtonPress(PhysicalButton.next, PressCount.triple))
        .withAssignment(ControlAction.replay, null);

    final back = ButtonMapping.decode(m.encode());

    expect(back.assignments, m.assignments);
    expect(ButtonMapping.decode(null).assignments,
        ButtonMapping.defaults.assignments);
    expect(ButtonMapping.decode('nonsense').assignments,
        ButtonMapping.defaults.assignments);
    expect(ButtonMapping.decode('').assignments, isEmpty);
  });
}
