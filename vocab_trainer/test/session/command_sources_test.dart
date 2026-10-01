// Tests that headphone signals, volume keys and screen presses become the
// right commands.

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:vocab_trainer/audio/app_audio_handler.dart';
import 'package:vocab_trainer/session/command_sources.dart';
import 'package:vocab_trainer/session/commands.dart';

/// Matches a Grade with the given rating, made by a button.
Matcher isGrade(Rating rating) => isA<Grade>()
    .having((g) => g.rating, 'rating', rating)
    .having((g) => g.via, 'via', InputMethod.button);

void main() {
  late DateTime now;
  late MediaButtonCommandSource source;

  setUp(() {
    now = DateTime(2026, 10, 1, 12);
    source = MediaButtonCommandSource(const Stream.empty(), clock: () => now);
  });

  /// Feeds one input, [afterMs] milliseconds after the previous one.
  Command? feed(RawInput input, {int afterMs = 0}) {
    now = now.add(Duration(milliseconds: afterMs));
    return source.translate(input);
  }

  test('play/pause in any form becomes PlayPause', () {
    for (final signal in [
      MediaSignal.clickMedia,
      MediaSignal.play,
      MediaSignal.pause,
    ]) {
      expect(feed(MediaInput(signal)), isA<PlayPause>(), reason: '$signal');
    }
  });

  test('headphone "next" means correct (temporary, until step 6)', () {
    expect(feed(const MediaInput(MediaSignal.clickNext)), isGrade(Rating.good));
    expect(
        feed(const MediaInput(MediaSignal.skipToNext)), isGrade(Rating.good));
  });

  test('a volume tap grades once: up = correct, down = wrong', () {
    expect(feed(const RemoteVolumeAdjust(1)), isGrade(Rating.good));
    expect(feed(const RemoteVolumeAdjust(0), afterMs: 6), isNull); // Release.

    expect(feed(const RemoteVolumeAdjust(-1), afterMs: 900),
        isGrade(Rating.again));
    expect(feed(const RemoteVolumeAdjust(0), afterMs: 6), isNull);
  });

  test('holding a volume key still grades only once', () {
    // The pattern the probe logged: one "up", repeats every ~50 ms after
    // ~250 ms, then "same" on release.
    expect(feed(const RemoteVolumeAdjust(1)), isGrade(Rating.good));
    expect(feed(const RemoteVolumeAdjust(1), afterMs: 247), isNull);
    for (var i = 0; i < 15; i++) {
      expect(feed(const RemoteVolumeAdjust(1), afterMs: 50), isNull);
    }
    expect(feed(const RemoteVolumeAdjust(0), afterMs: 13), isNull);

    // The next press counts again.
    expect(feed(const RemoteVolumeAdjust(1), afterMs: 400), isGrade(Rating.good));
  });

  test('two quick taps are two grades', () {
    expect(feed(const RemoteVolumeAdjust(1)), isGrade(Rating.good));
    feed(const RemoteVolumeAdjust(0), afterMs: 5);
    expect(feed(const RemoteVolumeAdjust(1), afterMs: 200), isGrade(Rating.good));
  });

  test('a missed release still lets a later press count', () {
    expect(feed(const RemoteVolumeAdjust(1)), isGrade(Rating.good));
    // No "same" arrives, but the next press comes well after any repeat.
    expect(feed(const RemoteVolumeAdjust(-1), afterMs: 800),
        isGrade(Rating.again));
  });

  test('everything else means nothing to the session', () {
    expect(feed(const MediaInput(MediaSignal.clickPrevious)), isNull);
    expect(feed(const MediaInput(MediaSignal.stop)), isNull);
    expect(feed(const RemoteVolumeSet(3)), isNull);
  });

  test('screen presses come out as commands', () async {
    final screen = ScreenCommandSource();
    final received = <Command>[];
    screen.commands.listen(received.add);

    screen.press(const PlayPause());
    screen.press(const Grade(Rating.again, InputMethod.button));
    await screen.close();

    expect(received, [isA<PlayPause>(), isGrade(Rating.again)]);
  });
}
