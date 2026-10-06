// Checks the decks screen shows a deck added while another screen was open.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/add_ons/add_on.dart';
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

  testWidgets('list refreshes after returning from the import screen', (
    tester,
  ) async {
    // Real files and a real database need real time, so the setup runs
    // outside the test's fake clock.
    final (temp, db, settings) =
        await tester.runAsync(() async {
              final temp = await Directory.systemTemp.createTemp(
                'decks_screen_test',
              );
              final db = await openAppDatabase(
                factory: databaseFactoryFfi,
                path: p.join(temp.path, 'test.db'),
              );
              return (temp, db, await Settings.load(CardStore(db)));
            })
            as (Directory, Database, Settings);
    final store = CardStore(db);
    final library = DeckLibrary(
      store: store,
      root: temp,
      audioChecker: _AllPlayable(),
    );

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }
    }

    await tester.pumpWidget(
      MaterialApp(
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
      ),
    );
    await settle();
    expect(find.text('No decks yet. Tap Import.'), findsOneWidget);

    await tester.tap(find.text('Import'));
    await settle();
    expect(find.text('Import deck'), findsOneWidget);

    // Stand-in for a finished import: save a deck while the import screen
    // is open, then go back.
    await tester.runAsync(
      () => library.store.insertDeck(
        name: 'French basics',
        languageCode: 'fr-FR',
        createdAt: DateTime.now(),
      ),
    );
    await tester.pageBack();
    await settle();

    expect(find.text('French basics'), findsOneWidget);

    await tester.runAsync(() async {
      await db.close();
      await temp.delete(recursive: true);
    });
  });

  testWidgets('a group (course) is one tile; a hidden group isn\'t shown', (
    tester,
  ) async {
    final (temp, db, settings) =
        await tester.runAsync(() async {
              final temp = await Directory.systemTemp.createTemp('groups');
              final db = await openAppDatabase(
                factory: databaseFactoryFfi,
                path: p.join(temp.path, 'test.db'),
              );
              return (temp, db, await Settings.load(CardStore(db)));
            })
            as (Directory, Database, Settings);
    final store = CardStore(db);
    final library = DeckLibrary(
      store: store,
      root: temp,
      audioChecker: _AllPlayable(),
    );
    Future<int> deck(String name) async => (await tester.runAsync(
      () => store.insertDeck(
        name: name,
        languageCode: 'es-ES',
        createdAt: DateTime.now(),
      ),
    ))!;
    final loose = await deck('My own words');
    final inCourse = await deck('Eating out');
    final hidden = await deck('Not added yet');
    final changes = ValueNotifier(0);
    var groups = [
      DeckGroup(
        title: 'Barcelona in 3 weeks',
        subtitle: '1 of 8 decks ready',
        languageCode: 'es-ES',
        deckIds: [inCourse],
        description: 'You\'re heading to Barcelona.',
      ),
      DeckGroup(
        title: 'Hidden course',
        subtitle: '',
        languageCode: 'es-ES',
        deckIds: [hidden],
        visible: false,
      ),
    ];

    /// Lets real time pass (for the database) and draws frames, until
    /// [done]. Not pumpAndSettle while loading: the spinner never stops.
    Future<void> settleUntil(bool Function() done) async {
      var rounds = 0;
      do {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      } while (!done() && ++rounds < 100);
      await tester.pumpAndSettle();
    }

    bool shows(String text) => find.text(text).evaluate().isNotEmpty;

    await tester.pumpWidget(
      MaterialApp(
        home: DecksScreen(
          library: library,
          queues: StudyQueues(store: store, settings: settings),
          guard: WorkloadGuard(store: store, settings: settings),
          settings: settings,
          deckGroups: () async => groups,
          changes: changes,
          buildProbe: (_) => const Text(''),
          buildSettings: (_) => const Text(''),
          buildButtons: (_) => const Text(''),
          buildSession: (_, _) => const Text(''),
        ),
      ),
    );
    await settleUntil(() => shows('My own words'));
    expect(loose, isNot(inCourse));
    expect(find.text('My own words'), findsOneWidget);
    expect(find.text('Barcelona in 3 weeks'), findsOneWidget);
    expect(find.text('1 of 8 decks ready'), findsOneWidget);
    // Grouped decks aren't listed on their own; hidden ones not at all.
    expect(find.text('Eating out'), findsNothing);
    expect(find.text('Not added yet'), findsNothing);
    expect(find.text('Hidden course'), findsNothing);

    // When the add-on says something changed, Home reloads.
    groups = [
      DeckGroup(
        title: 'Barcelona in 3 weeks',
        subtitle: '2 of 8 decks ready',
        languageCode: 'es-ES',
        deckIds: [inCourse, hidden],
        description: 'You\'re heading to Barcelona.',
      ),
    ];
    changes.value++;
    await settleUntil(() => shows('2 of 8 decks ready'));
    expect(find.text('2 of 8 decks ready'), findsOneWidget);

    // Opening the course: its description, then its decks.
    await tester.tap(find.text('Barcelona in 3 weeks'));
    await settleUntil(() => shows('Eating out'));
    expect(find.text('About this course'), findsOneWidget);
    expect(find.text('Eating out'), findsOneWidget);
    expect(find.text('Not added yet'), findsOneWidget);

    await tester.runAsync(() async {
      await db.close();
      await temp.delete(recursive: true);
    });
  });
}
