// The step 3 command sources: the on-screen buttons and the headphone
// buttons. Both only translate their own signals into commands.

import 'dart:async';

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

/// Commands from headphone (media) buttons, read from the media session.
///
/// The mapping is fixed for now. Step 6's "Customise buttons" will replace
/// [toCommand] with the user's own mapping.
class MediaButtonCommandSource implements CommandSource {
  MediaButtonCommandSource(this._inputs);

  final Stream<RawInput> _inputs;

  @override
  Stream<Command> get commands => _inputs
      .map(toCommand)
      // Drop the inputs that mean nothing to the session (null).
      .where((command) => command != null)
      .cast<Command>();

  /// What one raw input means, or null for "nothing".
  ///
  /// This uses Dart's pattern matching: each line matches a shape of input,
  /// like `case` lines in a Python `match` statement.
  static Command? toCommand(RawInput input) => switch (input) {
        // Some headphones send a toggle ("click"), others send play or pause
        // according to what they think the state is. All mean play/pause.
        MediaInput(
          signal: MediaSignal.clickMedia || MediaSignal.play || MediaSignal.pause
        ) =>
          const PlayPause(),
        // Your Bluetooth headphones' left double-press. Temporary (step 3).
        MediaInput(signal: MediaSignal.clickNext || MediaSignal.skipToNext) =>
          const Next(),
        _ => null,
      };
}
