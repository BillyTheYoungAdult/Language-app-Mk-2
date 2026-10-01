// Tests that headphone signals and screen presses become the right commands.

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/audio/app_audio_handler.dart';
import 'package:vocab_trainer/session/command_sources.dart';
import 'package:vocab_trainer/session/commands.dart';

void main() {
  Command? map(RawInput input) => MediaButtonCommandSource.toCommand(input);

  test('play/pause in any form becomes PlayPause', () {
    for (final signal in [
      MediaSignal.clickMedia,
      MediaSignal.play,
      MediaSignal.pause,
    ]) {
      expect(map(MediaInput(signal)), isA<PlayPause>(), reason: '$signal');
    }
  });

  test('next becomes Next (temporary, step 3)', () {
    expect(map(const MediaInput(MediaSignal.clickNext)), isA<Next>());
    expect(map(const MediaInput(MediaSignal.skipToNext)), isA<Next>());
  });

  test('everything else means nothing to the session', () {
    expect(map(const MediaInput(MediaSignal.clickPrevious)), isNull);
    expect(map(const MediaInput(MediaSignal.stop)), isNull);
    expect(map(const RemoteVolumeAdjust(1)), isNull);
  });

  test('screen presses come out as commands', () async {
    final source = ScreenCommandSource();
    final received = <Command>[];
    source.commands.listen(received.add);

    source.press(const PlayPause());
    source.press(const Replay());
    await source.close();

    expect(received, [isA<PlayPause>(), isA<Replay>()]);
  });
}
