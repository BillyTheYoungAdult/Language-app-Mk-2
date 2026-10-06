// Starting the app, shared by both versions: main.dart (plain) and
// main_ai.dart (with the AI add-on). Starts the audio service, opens the
// database, loads the settings, starts the add-ons and shows the home screen.

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show appFlavor;
import 'package:path_provider/path_provider.dart';

import 'add_ons/add_on.dart';
import 'audio/app_audio_handler.dart';
import 'data/card_store.dart';
import 'data/database.dart';
import 'data/deck_library.dart';
import 'data/settings.dart';
import 'import/audio_check.dart';
import 'probe/probe_log.dart';
import 'probe/probe_screen.dart';
import 'scheduling/card_scheduler.dart';
import 'scheduling/study_queues.dart';
import 'session/review_recorder.dart';
import 'ui/buttons_screen.dart';
import 'ui/decks_screen.dart';
import 'ui/home_tabs.dart';
import 'ui/session_screen.dart';
import 'ui/settings_screen.dart';
import 'ui/workload_warning.dart';

/// Starts the app. [flavor] is the Android flavor this starting file belongs
/// to ('plain' or 'ai'), checked against the one it was built with.
// `async` + `await` work as in Python's asyncio: this waits for the audio
// service, the database and the settings before drawing anything.
Future<void> runVocabApp({
  required String flavor,
  List<AddOn> addOns = const [],
}) async {
  // Needed before any plugin is used ahead of runApp().
  WidgetsFlutterBinding.ensureInitialized();

  // Built with one flavor but started from the other flavor's file (e.g.
  // `--flavor ai` without `-t lib/main_ai.dart`): stop with a clear message.
  if (appFlavor != null && appFlavor != flavor) {
    throw StateError(
      'This build is the "$appFlavor" flavor but started from the "$flavor" '
      'app\'s file. The AI app starts from lib/main_ai.dart and the plain '
      'app from lib/main.dart (see "Commands" in CLAUDE.md).',
    );
  }

  // Starts audio_service and creates the app's one audio handler, shared by
  // the probe and the session player. Must happen exactly once, at startup.
  final handler = await AudioService.init(
    builder: AppAudioHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.will.vocab_trainer.playback',
      androidNotificationChannelName: 'Playback',
    ),
  );

  // Opening the database also upgrades it if this version of the app has
  // new tables or columns (see database.dart).
  final store = CardStore(await openAppDatabase());
  final settings = await Settings.load(store);
  final library = DeckLibrary(
    store: store,
    // The app's private folder: other apps can't see it, and Android
    // deletes it when the app is uninstalled.
    root: await getApplicationDocumentsDirectory(),
    audioChecker: PlayerAudioChecker(),
  );

  for (final addOn in addOns) {
    await addOn.start(AppServices(library: library, settings: settings));
  }

  runApp(
    VocabTrainerApp(
      handler: handler,
      library: library,
      settings: settings,
      queues: StudyQueues(store: store, settings: settings),
      guard: WorkloadGuard(store: store, settings: settings),
      reviews: ReviewService(store, CardScheduler()),
      log: ProbeLog(),
      addOns: addOns,
    ),
  );
}

/// Creates every screen and hands each one only what it needs.
class VocabTrainerApp extends StatelessWidget {
  const VocabTrainerApp({
    super.key,
    required this.handler,
    required this.library,
    required this.settings,
    required this.queues,
    required this.guard,
    required this.reviews,
    required this.log,
    required this.addOns,
  });

  final AppAudioHandler handler;
  final DeckLibrary library;
  final Settings settings;
  final StudyQueues queues;
  final WorkloadGuard guard;
  final ReviewService reviews;

  /// The probe's log. Kept here so it survives leaving the probe screen.
  final ProbeLog log;

  /// The add-ons this version of the app runs with (none for the plain app).
  final List<AddOn> addOns;

  Widget _buildButtons(BuildContext context) => ButtonsScreen(
    settings: settings,
    handler: handler,
    actions: addOns.controls,
  );

  @override
  Widget build(BuildContext context) {
    final tabs = [for (final addOn in addOns) ...addOn.tabs];
    final home = _buildHome();
    return MaterialApp(
      title: 'Vocab trainer',
      theme: ThemeData(colorScheme: .fromSeed(seedColor: Colors.deepPurple)),
      // The navigation bar only appears when an add-on brings a tab.
      home: tabs.isEmpty ? home : HomeTabs(home: home, tabs: tabs),
    );
  }

  Widget _buildHome() => DecksScreen(
    library: library,
    queues: queues,
    guard: guard,
    settings: settings,
    homeActions: [for (final addOn in addOns) ...addOn.homeActions],
    deckGroups: addOns.isEmpty
        ? null
        : () async => [for (final addOn in addOns) ...await addOn.deckGroups()],
    changes: Listenable.merge([for (final addOn in addOns) addOn.homeChanges]),
    buildProbe: (_) => ProbeScreen(log: log, handler: handler),
    buildSettings: (_) => SettingsScreen(
      settings: settings,
      buildButtons: _buildButtons,
      addOns: addOns,
    ),
    buildButtons: _buildButtons,
    buildSession: (plan, cards) => SessionScreen(
      plan: plan,
      cards: cards,
      library: library,
      handler: handler,
      settings: settings,
      recorder: reviews,
      queues: queues,
      guard: guard,
      addOns: addOns,
    ),
  );
}
