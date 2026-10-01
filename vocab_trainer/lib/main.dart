// App entry point. For now the app is just the controls probe (roadmap
// step 1); the real session player replaces it later.

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';

import 'probe/probe_audio_handler.dart';
import 'probe/probe_log.dart';
import 'probe/probe_screen.dart';

// `async` + `await` work as in Python's asyncio. main() waits for the audio
// service to start before drawing anything.
Future<void> main() async {
  // Needed before any plugin (here, audio_service) is used ahead of runApp().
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

  runApp(VocabTrainerApp(log: log, handler: handler));
}

class VocabTrainerApp extends StatelessWidget {
  const VocabTrainerApp({super.key, required this.log, required this.handler});

  final ProbeLog log;
  final ProbeAudioHandler handler;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vocab trainer',
      theme: ThemeData(colorScheme: .fromSeed(seedColor: Colors.deepPurple)),
      home: ProbeScreen(log: log, handler: handler),
    );
  }
}
