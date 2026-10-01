// Commands: abstract inputs to the session player. They are plain data and
// don't do anything themselves; SessionController.handle decides what each
// one means in the current state. See "Architecture" in CLAUDE.md.

// `show Rating` imports only Rating: the fsrs package also defines `State`
// and `Card`, which would clash with Flutter's own classes of those names.
import 'package:fsrs/fsrs.dart' show Rating;

/// Every command the player understands.
///
/// `sealed` means the subclasses in this file are the only ones, so the
/// controller's `switch` must handle every one of them or it won't compile.
sealed class Command {
  const Command();
}

/// The play/pause button. Its meaning depends on the state: pause, resume,
/// skip the countdown, or replay the answer.
final class PlayPause extends Command {
  const PlayPause();
}

/// Replay the whole card from its prompt.
final class Replay extends Command {
  const Replay();
}

/// Which kind of input produced a grade. Stored with each review, so AI
/// grades can later be checked against button grades.
enum InputMethod { button, voice, ai }

/// Grade the current card. Buttons give [Rating.good] (correct) or
/// [Rating.again] (wrong); the AI grader may later use all four ratings.
final class Grade extends Command {
  const Grade(this.rating, this.via);

  final Rating rating;
  final InputMethod via;
}

/// Anything that produces commands: on-screen buttons, headphone buttons,
/// later voice commands and an AI grader. A source knows nothing about the
/// session; it only turns its own raw signals into commands.
abstract class CommandSource {
  Stream<Command> get commands;
}
