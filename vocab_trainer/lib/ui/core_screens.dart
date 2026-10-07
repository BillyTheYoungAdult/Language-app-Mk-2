// Builds the core app's screens and hands each what it needs: one object made
// at startup (app.dart) holding the database, settings, audio and so on,
// which every screen can reach. Add-ons see it as [CoreUi], so the AI app's
// planner can open a deck or show a course like the core screens do.

import 'dart:async';

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';
import '../audio/app_audio_handler.dart';
import '../data/course_store.dart';
import '../data/deck_library.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../probe/probe_log.dart';
import '../probe/probe_screen.dart';
import '../scheduling/card_marks.dart';
import '../scheduling/study_queues.dart';
import '../session/review_recorder.dart';
import '../speech/audio_queue.dart';
import '../support/notifications.dart';
import 'buttons_screen.dart';
import 'course_screen.dart';
import 'deck_screen.dart';
import 'decks_screen.dart';
import 'session_screen.dart';
import 'settings_screen.dart';
import 'start_session.dart' as sessions;
import 'workload_warning.dart';

class CoreScreens implements CoreUi {
  CoreScreens({
    required this.handler,
    required this.library,
    required this.settings,
    required this.courses,
    required this.queues,
    required this.guard,
    required this.reviews,
    required this.marks,
    required this.audio,
    required this.notifications,
    required this.log,
    required this.addOns,
    required this.tabs,
  });

  final AppAudioHandler handler;
  final DeckLibrary library;
  final Settings settings;
  final CourseStore courses;
  final StudyQueues queues;
  final WorkloadGuard guard;
  final ReviewRecorder reviews;
  final CardMarks marks;
  final AudioQueue audio;
  final NotificationAccess notifications;

  /// The probe's log. Kept here so it survives leaving the probe screen.
  final ProbeLog log;
  final List<AddOn> addOns;
  final HomeTabsController tabs;

  /// Fires when decks or courses change behind a screen's back (a deck's
  /// audio made, an add-on's deck written), so it reloads.
  late final Listenable changes = Listenable.merge([
    audio.decksChanged,
    for (final addOn in addOns) addOn.homeChanges,
  ]);

  Widget home() => DecksScreen(screens: this);

  Widget buildButtons(BuildContext context) => ButtonsScreen(
    settings: settings,
    handler: handler,
    actions: addOns.controls,
  );

  Widget buildSettings(BuildContext context) => SettingsScreen(
    settings: settings,
    buildButtons: buildButtons,
    addOns: addOns,
    notifications: notifications,
    canMakeAudio: audio.canMakeAudio,
  );

  Widget buildProbe(BuildContext context) =>
      ProbeScreen(log: log, handler: handler);

  Widget buildSession(SessionPlan plan, List<VocabCard> cards) =>
      SessionScreen(
        plan: plan,
        cards: cards,
        library: library,
        handler: handler,
        settings: settings,
        recorder: reviews,
        queues: queues,
        guard: guard,
        addOns: addOns,
      );

  /// Opens a screen; completes when you come back from it.
  Future<void> open(BuildContext context, WidgetBuilder builder) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: builder));

  @override
  Future<void> openDeck(BuildContext context, int deckId) async {
    final deck = await library.store.deck(deckId);
    if (deck == null || !context.mounted) return;
    await open(context, (_) => DeckScreen(screens: this, deck: deck));
  }

  Future<void> openCourse(BuildContext context, int courseId) =>
      open(context, (_) => CourseScreen(screens: this, courseId: courseId));

  @override
  Widget courseView({required int courseId, Widget? header, Key? key}) =>
      CourseView(key: key, screens: this, courseId: courseId, header: header);

  /// Starts a Learn or Review session (see start_session.dart). Learning a
  /// course's words also gets the next deck's audio ready.
  Future<void> startSession(BuildContext context, SessionPlan plan) async {
    var courseId = plan.courseId;
    if (courseId == null && plan.deckId != null) {
      courseId = (await library.store.deck(plan.deckId!))?.courseId;
    }
    if (!context.mounted) return;
    if (plan.kind == SessionKind.learn && courseId != null) {
      await keepAhead(context, courseId);
      if (!context.mounted) return;
    }
    await sessions.startSession(
      context,
      plan: plan,
      queues: queues,
      guard: guard,
      settings: settings,
      buildButtons: buildButtons,
      buildSession: buildSession,
    );
  }

  @override
  Future<void> generate(BuildContext context, Iterable<Deck> decks) async {
    if (!audio.canMakeAudio) return;
    await askForNotificationsOnce(context, settings, notifications);
    unawaited(audio.generate(decks));
  }

  @override
  Future<void> keepAhead(BuildContext context, int courseId) async {
    if (!audio.canMakeAudio || !settings.keepNextDeckReady) return;
    await askForNotificationsOnce(context, settings, notifications);
    unawaited(audio.keepAhead(courseId));
  }
}
