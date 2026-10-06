// Add-ons: optional bundles of features plugged into the app at startup.
//
// The plain app runs with no add-ons (main.dart); the AI app runs with the AI
// add-on (main_ai.dart, code in lib/ai/). The core app never refers to any
// particular add-on: it only asks each one for the things below and shows
// whatever comes back. Like registering plugins in a list in Python (as
// pytest does).

import 'package:flutter/widgets.dart';

import '../controls/button_mapping.dart';
import '../data/deck_library.dart';
import '../data/settings.dart';
import '../session/commands.dart';
import '../session/session_controller.dart';

/// What the core app hands each add-on at startup.
class AppServices {
  const AppServices({required this.library, required this.settings});

  /// Decks and their audio; `library.store` is the database (including the
  /// settings table, where an add-on can keep its own settings).
  final DeckLibrary library;

  /// The core app's settings (e.g. the custom languages).
  final Settings settings;
}

/// A button for the home screen, next to Import.
class HomeAction {
  const HomeAction({
    required this.label,
    required this.icon,
    required this.buildScreen,
  });

  final String label;
  final IconData icon;

  /// The screen it opens. The home screen reloads when you come back.
  final WidgetBuilder buildScreen;
}

/// A tab for the navigation bar at the bottom of the app (e.g. the AI app's
/// "Course planner"). With no add-on tabs, there's no bar at all.
class AppTab {
  const AppTab({required this.label, required this.icon, required this.build});

  final String label;
  final IconData icon;

  /// The tab's screen.
  final WidgetBuilder build;
}

/// A set of decks shown on the home screen as one tile (the AI app's
/// courses). Tapping the tile opens the group: its description, then its
/// decks. The home screen doesn't list a grouped deck on its own.
class DeckGroup {
  const DeckGroup({
    required this.title,
    required this.subtitle,
    required this.languageCode,
    required this.deckIds,
    this.description,
    this.visible = true,
  });

  final String title;

  /// e.g. "4 of 8 decks ready".
  final String subtitle;

  /// The group's language (it shows under that language on Home).
  final String languageCode;

  /// Its decks, in the order to learn them.
  final List<int> deckIds;

  /// Shown at the top when the group is opened (tap to expand).
  final String? description;

  /// False hides the group and its decks from Home altogether (e.g. a
  /// course not added to the Home screen yet).
  final bool visible;
}

/// An add-on's part in one session (e.g. the pronunciation grader).
abstract class SessionAddOn {
  /// Commands for the session, merged with the buttons' commands.
  Stream<Command> get commands;

  /// Shown on the session screen under the card's text (e.g. "Listening…").
  Widget buildStatus(BuildContext context);

  /// The session is ending: stop everything.
  Future<void> close();
}

abstract class AddOn {
  /// Called once at startup, before the first screen appears.
  Future<void> start(AppServices app) async {}

  /// Buttons for the home screen, next to Import.
  List<HomeAction> get homeActions => const [];

  /// Tabs for the navigation bar, after Home.
  List<AppTab> get tabs => const [];

  /// Groups of decks for the home screen (see [DeckGroup]).
  Future<List<DeckGroup>> deckGroups() async => const [];

  /// Notifies when something the home screen shows has changed behind its
  /// back (a deck made, a course added), so it reloads. Null if never.
  Listenable? get homeChanges => null;

  /// Commands beyond the core four that this add-on lets you assign to a
  /// button (shown in Customise buttons).
  List<ControlAction> get extraControls => const [];

  /// A section for the Settings screen, or null for none.
  Widget? buildSettings(BuildContext context) => null;

  /// Joins a session as it starts, or returns null to sit this one out.
  /// [session] is for reading only: an add-on changes the session by sending
  /// commands, like any other command source.
  SessionAddOn? joinSession(SessionController session) => null;
}

extension AddOnList on List<AddOn> {
  /// Every command to offer in Customise buttons.
  List<ControlAction> get controls => [
    ...ControlAction.core,
    for (final addOn in this) ...addOn.extraControls,
  ];
}
