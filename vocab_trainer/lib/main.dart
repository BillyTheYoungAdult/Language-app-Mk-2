// App entry point: starts the audio service, opens the database, and shows
// the decks screen. The controls probe is reachable from its menu.

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'audio/app_audio_handler.dart';
import 'data/card_store.dart';
import 'data/database.dart';
import 'data/deck_library.dart';
import 'probe/probe_log.dart';
import 'probe/probe_screen.dart';
import 'ui/decks_screen.dart';
import 'ui/session_screen.dart';

// `async` + `await` work as in Python's asyncio. main() waits for the audio
// service and the database before drawing anything.
Future<void> main() async {
  // Needed before any plugin is used ahead of runApp().
  WidgetsFlutterBinding.ensureInitialized();

  // Starts audio_service and creates the app's one audio handler, shared by
  // the probe and the session player. Must happen exactly once, at startup.
  final handler = await AudioService.init(
    builder: AppAudioHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.will.vocab_trainer.playback',
      androidNotificationChannelName: 'Playback',
    ),
  );

  final library = DeckLibrary(
    store: CardStore(await openAppDatabase()),
    // The app's private folder: other apps can't see it, and Android deletes
    // it when the app is uninstalled.
    root: await getApplicationDocumentsDirectory(),
  );

  runApp(VocabTrainerApp(handler: handler, library: library, log: ProbeLog()));
}

class VocabTrainerApp extends StatelessWidget {
  const VocabTrainerApp({
    super.key,
    required this.handler,
    required this.library,
    required this.log,
  });

  final AppAudioHandler handler;
  final DeckLibrary library;

  /// The probe's log. Kept here so it survives leaving the probe screen.
  final ProbeLog log;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vocab trainer',
      theme: ThemeData(colorScheme: .fromSeed(seedColor: Colors.deepPurple)),
      home: DecksScreen(
        library: library,
        buildProbe: (_) => ProbeScreen(log: log, handler: handler),
        buildSession: (deck, cards) => SessionScreen(
          deck: deck,
          cards: cards,
          library: library,
          handler: handler,
        ),
      ),
    );
  }
}
