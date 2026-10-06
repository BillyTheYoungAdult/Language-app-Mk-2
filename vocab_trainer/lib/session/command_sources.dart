// The command sources: the on-screen buttons and the headphone/volume
// buttons. Both only translate their own signals into commands.

import 'dart:async';

import 'package:fsrs/fsrs.dart' show Rating;

import '../audio/app_audio_handler.dart';
import '../controls/button_mapping.dart';
import '../controls/press_detector.dart';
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
/// media session and looked up in the user's button mapping.
class MediaButtonCommandSource implements CommandSource {
  MediaButtonCommandSource(
    this._inputs,
    this._mapping, {
    this._timer = Timer.new,
  });

  final Stream<RawInput> _inputs;
  final ButtonMapping _mapping;
  final TimerFactory _timer;

  /// The commands. Listening starts the press detector; cancelling stops it.
  @override
  Stream<Command> get commands {
    // `late` lets the callbacks below refer to `out` before it's assigned.
    late final StreamController<Command> out;
    PressDetector? detector;
    StreamSubscription<RawInput>? inputs;
    out = StreamController<Command>(
      onListen: () {
        detector = PressDetector(
          maxCountFor: _mapping.maxCountFor,
          timer: _timer,
        );
        detector!.presses.listen((press) {
          final command = toCommand(_mapping.actionFor(press));
          if (command != null) out.add(command);
        });
        inputs = _inputs.listen(detector!.handle);
      },
      onCancel: () async {
        await inputs?.cancel();
        detector?.dispose();
      },
    );
    return out.stream;
  }

  /// The command for an assigned action (null = the press isn't assigned).
  static Command? toCommand(ControlAction? action) => switch (action) {
        ControlAction.playPause => const PlayPause(),
        ControlAction.correct => const Grade(Rating.good, InputMethod.button),
        ControlAction.wrong => const Grade(Rating.again, InputMethod.button),
        ControlAction.replay => const Replay(),
        ControlAction.doneSpeaking => const EndTurn(),
        null => null,
      };
}
