// The command sources: the on-screen buttons and the headphone/volume
// buttons. Both only translate their own signals into commands.

import 'dart:async';

import 'package:fsrs/fsrs.dart' show Rating;

import '../audio/app_audio_handler.dart';
import 'commands.dart';

/// Commands from the session screen's buttons.
class ScreenCommandSource implements CommandSource {
  final _commands = StreamController<Command>.broadcast();

  @override
  Stream<Command> get commands => _commands.stream;

  /// Called by a button's onPressed.
  void press(Command command) => _commands.add(command);

  Future<void> close() => _commands.close();
}

/// Commands from headphone buttons and captured volume keys, read from the
/// media session.
///
/// The mapping is the agreed default (CLAUDE.md, "Controls"). Step 6's
/// "Customise buttons" will replace it with the user's own mapping.
class MediaButtonCommandSource implements CommandSource {
  MediaButtonCommandSource(this._inputs, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final Stream<RawInput> _inputs;
  final DateTime Function() _clock;

  /// Volume-key repeats arrive ~50 ms apart while a key is held (see
  /// NOTES.md). Anything closer together than this counts as the same press.
  static const repeatWindow = Duration(milliseconds: 500);

  /// True between a volume press and its release ("volume same").
  bool _volumeKeyDown = false;
  DateTime? _lastVolumeEvent;

  @override
  Stream<Command> get commands => _inputs
      .map(translate)
      // Drop the inputs that mean nothing to the session (null).
      .where((command) => command != null)
      .cast<Command>();

  /// What one raw input means, or null for "nothing".
  ///
  /// This uses Dart's pattern matching: each line matches a shape of input,
  /// like `case` lines in a Python `match` statement.
  Command? translate(RawInput input) => switch (input) {
        // Some headphones send a toggle ("click"), others send play or pause
        // according to what they think the state is. All mean play/pause.
        MediaInput(
          signal: MediaSignal.clickMedia || MediaSignal.play || MediaSignal.pause
        ) =>
          const PlayPause(),
        // Your Bluetooth headphones' left double-press. Temporary, until
        // step 6 lets you map buttons yourself.
        MediaInput(signal: MediaSignal.clickNext || MediaSignal.skipToNext) =>
          const Grade(Rating.good, InputMethod.button),
        RemoteVolumeAdjust(:final direction) => _volumeKey(direction),
        _ => null,
      };

  /// Volume up = correct, volume down = wrong, once per press.
  ///
  /// A tap arrives as "up" then "same" (released); a hold as "up", repeats
  /// every ~50 ms, then "same". Only the first "up" of a press counts. If a
  /// release is ever missed, a gap longer than [repeatWindow] still starts a
  /// new press.
  Command? _volumeKey(int direction) {
    if (direction == 0) {
      _volumeKeyDown = false;
      return null;
    }
    final now = _clock();
    final last = _lastVolumeEvent;
    _lastVolumeEvent = now;
    final isRepeat =
        _volumeKeyDown && last != null && now.difference(last) < repeatWindow;
    if (isRepeat) return null;
    _volumeKeyDown = true;
    return Grade(
      direction > 0 ? Rating.good : Rating.again,
      InputMethod.button,
    );
  }
}
