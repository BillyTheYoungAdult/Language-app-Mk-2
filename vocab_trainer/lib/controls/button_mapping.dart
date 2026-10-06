// Which physical button press does what: the user's button mapping.
// Plain Dart, tested in test/controls/button_mapping_test.dart.

/// A physical button the media session can tell apart.
enum PhysicalButton {
  playPause('play/pause button'),
  next('"next" button'),
  previous('"previous" button'),
  volumeUp('volume up'),
  volumeDown('volume down');

  const PhysicalButton(this.label);

  final String label;
}

/// How many presses in quick succession.
enum PressCount {
  single(1),
  double(2),
  triple(3);

  const PressCount(this.value);

  final int value;

  static PressCount of(int value) => values[value - 1];
}

/// One recognised press: which button, and how many times.
class ButtonPress {
  const ButtonPress(this.button, [this.count = PressCount.single]);

  final PhysicalButton button;
  final PressCount count;

  /// e.g. "volume up", or "play/pause button, double-press".
  String get label => switch (count) {
        PressCount.single => button.label,
        PressCount.double => '${button.label}, double-press',
        PressCount.triple => '${button.label}, triple-press',
      };

  // Two presses are equal when button and count match, so they can be
  // compared and used as map keys (like a Python dataclass with eq=True).
  @override
  bool operator ==(Object other) =>
      other is ButtonPress && other.button == button && other.count == count;

  @override
  int get hashCode => Object.hash(button, count);

  @override
  String toString() => label;
}

/// The things a button can be assigned to.
enum ControlAction {
  playPause('Play/pause'),
  correct('Correct'),
  wrong('Wrong'),
  replay('Replay card'),

  /// "I've finished answering": plays the answer. Only offered when an
  /// add-on asks for it (the AI app's pronunciation grader).
  doneSpeaking('Done speaking');

  const ControlAction(this.label);

  final String label;

  /// The actions every version of the app offers.
  static const core = [playPause, correct, wrong, replay];

  /// Actions that are fine without a button (they're on screen), so their
  /// capture screen offers "I don't need this".
  bool get optional => this == replay || this == doneSpeaking;
}

class ButtonMapping {
  const ButtonMapping(this.assignments);

  /// The agreed defaults (CLAUDE.md, "Controls"). Replay card has no button.
  static const defaults = ButtonMapping({
    ControlAction.playPause: ButtonPress(PhysicalButton.playPause),
    ControlAction.correct: ButtonPress(PhysicalButton.volumeUp),
    ControlAction.wrong: ButtonPress(PhysicalButton.volumeDown),
  });

  /// Actions with a button. An action that's missing is on-screen only.
  final Map<ControlAction, ButtonPress> assignments;

  ButtonPress? pressFor(ControlAction action) => assignments[action];

  /// What a press does, or null if it's not assigned.
  ControlAction? actionFor(ButtonPress press) {
    for (final MapEntry(key: action, value: assigned) in assignments.entries) {
      if (assigned == press) return action;
    }
    return null;
  }

  /// A copy with [action] set to [press], or made on-screen only if [press]
  /// is null.
  ButtonMapping withAssignment(ControlAction action, ButtonPress? press) {
    final updated = Map.of(assignments)..remove(action);
    if (press != null) updated[action] = press;
    return ButtonMapping(updated);
  }

  /// Whether any action uses a volume key, in which case the session
  /// captures the volume keys.
  bool get usesVolumeKeys => assignments.values.any((press) =>
      press.button == PhysicalButton.volumeUp ||
      press.button == PhysicalButton.volumeDown);

  /// The most presses mapped on [button] (1 if none). A button with a
  /// double- or triple-press mapped has to wait briefly after each press to
  /// see whether another follows.
  int maxCountFor(PhysicalButton button) => assignments.values
      .where((press) => press.button == button)
      .fold(1, (most, press) => press.count.value > most ? press.count.value : most);

  /// For changing one action on its own: the *other* action already using
  /// [press], or null if it's free.
  ControlAction? clashFor(ControlAction action, ButtonPress press) {
    final owner = actionFor(press);
    return owner == action ? null : owner;
  }

  /// Saved form, e.g. `playPause=playPause:1;correct=volumeUp:1`.
  String encode() => [
        for (final MapEntry(key: action, value: press) in assignments.entries)
          '${action.name}=${press.button.name}:${press.count.value}',
      ].join(';');

  /// Reads the saved form; anything unreadable falls back to the defaults.
  static ButtonMapping decode(String? saved) {
    if (saved == null) return defaults;
    if (saved.isEmpty) return const ButtonMapping({});
    try {
      return ButtonMapping({
        for (final part in saved.split(';'))
          ControlAction.values.byName(part.split('=')[0]): ButtonPress(
            PhysicalButton.values.byName(part.split('=')[1].split(':')[0]),
            PressCount.of(int.parse(part.split(':')[1])),
          ),
      });
    } on Object {
      return defaults;
    }
  }
}

/// "Map commands": setting every action in turn.
///
/// Changes are kept in a draft and only become a mapping at the end, so
/// backing out halfway changes nothing. A press clashes only with actions
/// *already set in this walk*: the ones still to come will be set anyway.
/// So with the defaults, volume down can become Correct (Wrong, which had
/// it, is still to come), but when Wrong's turn comes, it can't take
/// anything an earlier step chose.
class MappingWalk {
  MappingWalk(ButtonMapping start) : _draft = Map.of(start.assignments);

  final Map<ControlAction, ButtonPress> _draft;
  final _done = <ControlAction>{};

  /// The action already set in this walk that uses [press], or null.
  ControlAction? clashFor(ControlAction action, ButtonPress press) {
    for (final other in _done) {
      if (other != action && _draft[other] == press) return other;
    }
    return null;
  }

  /// [action]'s button in the draft (null = on-screen only).
  ButtonPress? currentFor(ControlAction action) => _draft[action];

  /// Whether "Keep current" is allowed: not if an earlier step took it.
  bool canKeep(ControlAction action) {
    final current = _draft[action];
    return current == null || clashFor(action, current) == null;
  }

  /// Sets [action] to [press] (null = on-screen only).
  void assign(ControlAction action, ButtonPress? press) {
    if (press == null) {
      _draft.remove(action);
    } else {
      _draft[action] = press;
    }
    _done.add(action);
  }

  void keep(ControlAction action) => _done.add(action);

  ButtonMapping get result => ButtonMapping(Map.of(_draft));
}
