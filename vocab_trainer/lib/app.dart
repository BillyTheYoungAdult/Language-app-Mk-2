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
import 'data/course_store.dart';
import 'data/database.dart';
import 'data/deck_library.dart';
import 'data/settings.dart';
import 'grading/grading_add_on.dart';
import 'import/audio_check.dart';
import 'probe/probe_log.dart';
import 'scheduling/card_marks.dart';
import 'scheduling/card_scheduler.dart';
import 'scheduling/study_queues.dart';
import 'session/review_recorder.dart';
import 'speech/audio_queue.dart';
import 'speech/azure_speech.dart';
import 'speech/deck_audio.dart';
import 'speech/speech_keys.dart';
import 'support/background_work.dart';
import 'support/notifications.dart';
import 'ui/core_screens.dart';
import 'ui/home_tabs.dart';
import 'ui/workload_warning.dart';

/// Starts the app. [flavor] is the Android flavor this starting file belongs
/// to ('plain' or 'ai'), checked against the one it was built with.
/// [addOns] are the version's own extras (the AI app's); pronunciation
/// grading, which both have, is added here.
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
  final courses = CourseStore(store.database);
  final scheduler = CardScheduler();
  final marks = CardMarks(store, scheduler);
  // One connection to Azure, shared by audio-making and grading. Null
  // without its key (ai_keys.json).
  final azure = hasAzureKey
      ? AzureSpeech(key: azureSpeechKey, region: azureSpeechRegion)
      : null;
  final audio = AudioQueue(
    store: store,
    courses: courses,
    maker: azure == null
        ? null
        : DeckAudioMaker(
            azure: azure,
            library: library,
            settings: settings,
            marks: marks,
          ),
    settings: settings,
    work: AndroidBackgroundWork(),
  );

  final allAddOns = [GradingAddOn(), ...addOns];
  final tabs = HomeTabsController();
  final screens = CoreScreens(
    handler: handler,
    library: library,
    settings: settings,
    courses: courses,
    queues: StudyQueues(store: store, settings: settings),
    guard: WorkloadGuard(store: store, settings: settings),
    reviews: ReviewService(store, scheduler),
    marks: marks,
    audio: audio,
    notifications: AndroidNotificationAccess(),
    log: ProbeLog(),
    addOns: allAddOns,
    tabs: tabs,
  );

  for (final addOn in allAddOns) {
    await addOn.start(
      AppServices(
        library: library,
        settings: settings,
        courses: courses,
        audio: audio,
        marks: marks,
        notifications: screens.notifications,
        azure: azure,
        ui: screens,
        tabs: tabs,
      ),
    );
  }

  runApp(VocabTrainerApp(screens: screens));
}

class VocabTrainerApp extends StatelessWidget {
  const VocabTrainerApp({super.key, required this.screens});

  final CoreScreens screens;

  @override
  Widget build(BuildContext context) {
    final tabs = [for (final addOn in screens.addOns) ...addOn.tabs];
    final home = screens.home();
    return MaterialApp(
      title: 'Vocab trainer',
      theme: ThemeData(colorScheme: .fromSeed(seedColor: Colors.deepPurple)),
      // The navigation bar appears once there's a tab besides Home.
      home: tabs.isEmpty
          ? home
          : HomeTabs(home: home, tabs: tabs, controller: screens.tabs),
    );
  }
}
