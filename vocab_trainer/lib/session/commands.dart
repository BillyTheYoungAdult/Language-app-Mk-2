// Commands: abstract inputs to the session player. They are plain data and
// don't do anything themselves; SessionController.handle decides what each
// one means in the current state. See "Architecture" in CLAUDE.md.

/// Every command the player understands.
///
/// `sealed` means the subclasses in this file are the only ones, so the
/// controller's `switch` must handle every one of them or it won't compile.
/// That's how adding `Grade` in step 4 will make the compiler point at every
/// place that needs updating.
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

/// Move to the next card without grading.
///
/// Temporary (roadmap step 3 only): step 4's grades will move the session on
/// instead, and this command gets removed or reconsidered then.
final class Next extends Command {
  const Next();
}

/// Anything that produces commands: on-screen buttons, headphone buttons,
/// later voice commands and an AI grader. A source knows nothing about the
/// session; it only turns its own raw signals into commands.
abstract class CommandSource {
  Stream<Command> get commands;
}
