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
  const Grade(this.rating, this.via, {this.forCard});

  final Rating rating;
  final InputMethod via;

  /// If set, the grade only counts while this card (by id) is the current
  /// one. A grader that takes a moment sets it, so a late grade can't land
  /// on the next card.
  final int? forCard;
}

/// Someone is still answering (e.g. the pronunciation grader heard you start
/// speaking): stop the "your turn" countdown, so the answer waits for
/// [EndTurn] or play. Only acts during "your turn".
final class HoldTurn extends Command {
  const HoldTurn();
}

/// The answer is finished ("Done speaking", or the grader heard you stop):
/// play the answer now. Only acts during "your turn".
final class EndTurn extends Command {
  const EndTurn();
}

/// A score (0–100) for your answer to card [cardId] from an automatic
/// grader. It's saved with that card's review whoever grades it, so AI
/// grades can be checked against yours.
final class AttemptScore extends Command {
  const AttemptScore(this.cardId, this.score);

  final int cardId;
  final double score;
}

/// Anything that produces commands: on-screen buttons, headphone buttons,
/// later voice commands and an AI grader. A source never changes the session
/// directly; it only turns its own signals into commands. (The AI grader
/// also watches the session, read-only, to know when it's your turn.)
abstract class CommandSource {
  Stream<Command> get commands;
}
