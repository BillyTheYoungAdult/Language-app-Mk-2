// App entry point: starts the audio service, opens the database, and shows
// the decks screen. The controls probe is reachable from its menu.

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'data/card_store.dart';
import 'data/database.dart';
import 'data/deck_library.dart';
import 'probe/probe_audio_handler.dart';
import 'probe/probe_log.dart';
import 'probe/probe_screen.dart';
import 'ui/decks_screen.dart';

// `async` + `await` work as in Python's asyncio. main() waits for the audio
// service and the database before drawing anything.
Future<void> main() async {
  // Needed before any plugin is used ahead of runApp().
  WidgetsFlutterBinding.ensureInitialized();

  final log = ProbeLog();

  // Starts audio_service and creates the one handler the whole app uses.
  // Must happen exactly once, at startup.
  final handler = await AudioService.init(
    builder: () => ProbeAudioHandler(log),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.will.vocab_trainer.probe',
      androidNotificationChannelName: 'Controls probe',
    ),
  );

  final library = DeckLibrary(
    store: CardStore(await openAppDatabase()),
    // The app's private folder: other apps can't see it, and Android deletes
    // it when the app is uninstalled.
    root: await getApplicationDocumentsDirectory(),
  );

  runApp(VocabTrainerApp(log: log, handler: handler, library: library));
}

class VocabTrainerApp extends StatelessWidget {
  const VocabTrainerApp({
    super.key,
    required this.log,
    required this.handler,
    required this.library,
  });

  final ProbeLog log;
  final ProbeAudioHandler handler;
  final DeckLibrary library;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vocab trainer',
      theme: ThemeData(colorScheme: .fromSeed(seedColor: Colors.deepPurple)),
      home: DecksScreen(
        library: library,
        buildProbe: (_) => ProbeScreen(log: log, handler: handler),
      ),
    );
  }
}
