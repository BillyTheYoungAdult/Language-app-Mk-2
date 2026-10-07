// Add-ons: optional bundles of features plugged into the app at startup.
//
// Both apps run with the pronunciation-grading add-on (lib/grading/); the AI
// app adds the AI add-on (main_ai.dart, code in lib/ai/), which brings
// everything that uses Claude. The core app never refers to any particular
// add-on: it only asks each one for the things below and shows whatever
// comes back. Like registering plugins in a list in Python (as pytest does).

import 'package:flutter/material.dart';

import '../controls/button_mapping.dart';
import '../data/course_store.dart';
import '../data/deck_library.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../scheduling/card_marks.dart';
import '../session/commands.dart';
import '../session/session_controller.dart';
import '../speech/audio_queue.dart';
import '../speech/azure_speech.dart';
import '../support/notifications.dart';

/// What the core app hands each add-on at startup.
class AppServices {
  const AppServices({
    required this.library,
    required this.settings,
    required this.courses,
    required this.audio,
    required this.marks,
    required this.notifications,
    required this.azure,
    required this.ui,
    required this.tabs,
  });

  /// Decks and their audio; `library.store` is the database (including the
  /// settings table, where an add-on can keep its own settings).
  final DeckLibrary library;

  /// The core app's settings (e.g. your language, the custom languages).
  final Settings settings;
  final CourseStore courses;

  /// Makes decks' missing audio in the background.
  final AudioQueue audio;

  /// I know this / Practise this.
  final CardMarks marks;
  final NotificationAccess notifications;

  /// Azure's speech service, or null without its key.
  final AzureSpeech? azure;

  /// Screens of the core app an add-on can open or show.
  final CoreUi ui;

  /// Switches between the navigation bar's tabs.
  final HomeTabsController tabs;
}

/// Screens of the core app an add-on can open, or show inside its own.
abstract class CoreUi {
  /// Opens a deck's screen.
  Future<void> openDeck(BuildContext context, int deckId);

  /// A course's decks, audio and (once it's on Home) progress, to show
  /// inside another screen: the AI app's planner shows a course it's still
  /// working on this way. [header] goes at the top.
  Widget courseView({required int courseId, Widget? header, Key? key});

  /// Makes the audio for [decks] in the background (asking for permission
  /// to show notifications the first time).
  Future<void> generate(BuildContext context, Iterable<Deck> decks);

  /// "Keep the next deck ready" for a course (see AudioQueue.keepAhead).
  Future<void> keepAhead(BuildContext context, int courseId);
}

/// Switches the navigation bar's tab from anywhere (e.g. the AI app's "Edit
/// course" takes you from a course on Home to the planner).
class HomeTabsController extends ChangeNotifier {
  String? _wanted;

  /// The label of the tab asked for last ("Home" for Home).
  String? get wanted => _wanted;

  void show(String label) {
    _wanted = label;
    notifyListeners();
  }
}

/// A button for the home screen's Add menu (e.g. "Create with AI").
class HomeAction {
  const HomeAction({
    required this.label,
    required this.icon,
    required this.buildScreen,
    this.description,
  });

  final String label;
  final IconData icon;
  final String? description;

  /// The screen it opens. The home screen reloads when you come back.
  final WidgetBuilder buildScreen;
}

/// A tab for the navigation bar at the bottom of the app (e.g. the AI app's
/// "Course planner"). The bar appears once there's a tab besides Home.
class AppTab {
  const AppTab({required this.label, required this.icon, required this.build});

  final String label;
  final IconData icon;

  /// The tab's screen.
  final WidgetBuilder build;
}

/// An item an add-on puts in a menu (e.g. "Edit course" in a course's ⋮
/// menu, "Rewrite this deck" in a deck's).
class MenuAction {
  const MenuAction({
    required this.label,
    required this.run,
    this.offerWhenBehind = false,
  });

  final String label;
  final Future<void> Function(BuildContext context) run;

  /// Also offered when the course has fallen behind (the off-track
  /// message), e.g. "Edit course".
  final bool offerWhenBehind;
}

/// A note an add-on shows under one of a course's decks, instead of its
/// counts (e.g. "Claude is writing it…"), with an optional button (e.g.
/// Retry).
class DeckNote {
  const DeckNote(
    this.text, {
    this.busy = false,
    this.isError = false,
    this.action,
  });

  final String text;

  /// Shows a spinner.
  final bool busy;
  final bool isError;
  final MenuAction? action;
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

  /// Items for the home screen's Add menu, after the core's (Import a deck,
  /// Import a course, Make a course).
  List<HomeAction> get homeActions => const [];

  /// Tabs for the navigation bar, after Home.
  List<AppTab> get tabs => const [];

  /// Notifies when something the home screen and course screens show has
  /// changed behind their backs (a deck written, a course added to Home),
  /// so they reload. Null if never.
  Listenable? get homeChanges => null;

  /// Notes under a course's decks: {deck id: note}.
  Future<Map<int, DeckNote>> deckNotes(int courseId) async => const {};

  /// Items for a course's ⋮ menu.
  Future<List<MenuAction>> courseActions(Course course) async => const [];

  /// Something to show at the top of a deck's screen (e.g. the planner's
  /// instructions for the deck, with Edit deck and Rewrite), or null.
  Widget? buildDeckHeader(BuildContext context, Deck deck) => null;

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
