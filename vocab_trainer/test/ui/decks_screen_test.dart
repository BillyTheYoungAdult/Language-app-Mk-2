// Checks the decks screen shows a deck added while another screen was open.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/deck_library.dart';
import 'package:vocab_trainer/data/settings.dart';
import 'package:vocab_trainer/import/audio_check.dart';
import 'package:vocab_trainer/scheduling/study_queues.dart';
import 'package:vocab_trainer/ui/decks_screen.dart';
import 'package:vocab_trainer/ui/workload_warning.dart';

/// This test doesn't import audio, so every file counts as playable.
class _AllPlayable implements AudioChecker {
  @override
  Future<Set<String>> unplayable(List<String> paths) async => {};
}

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('list refreshes after returning from the import screen',
      (tester) async {
    // Real files and a real database need real time, so the setup runs
    // outside the test's fake clock.
    final (temp, db, settings) = await tester.runAsync(() async {
      final temp = await Directory.systemTemp.createTemp('decks_screen_test');
      final db = await openAppDatabase(
          factory: databaseFactoryFfi, path: p.join(temp.path, 'test.db'));
      return (temp, db, await Settings.load(CardStore(db)));
    }) as (Directory, Database, Settings);
    final store = CardStore(db);
    final library = DeckLibrary(
        store: store, root: temp, audioChecker: _AllPlayable());

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(
            const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
      }
    }

    await tester.pumpWidget(MaterialApp(
      home: DecksScreen(
        library: library,
        queues: StudyQueues(store: store, settings: settings),
        guard: WorkloadGuard(store: store, settings: settings),
        settings: settings,
        buildProbe: (_) => const Text(''),
        buildSettings: (_) => const Text(''),
        buildButtons: (_) => const Text(''),
        buildSession: (_, _) => const Text(''),
      ),
    ));
    await settle();
    expect(find.text('No decks yet. Tap Import.'), findsOneWidget);

    await tester.tap(find.text('Import'));
    await settle();
    expect(find.text('Import deck'), findsOneWidget);

    // Stand-in for a finished import: save a deck while the import screen
    // is open, then go back.
    await tester.runAsync(() => library.store.insertDeck(
        name: 'French basics', languageCode: 'fr-FR', createdAt: DateTime.now()));
    await tester.pageBack();
    await settle();

    expect(find.text('French basics'), findsOneWidget);

    await tester.runAsync(() async {
      await db.close();
      await temp.delete(recursive: true);
    });
  });
}
