// Drives the course planner screen like a finger would, against a fake
// Claude, on the Jelly Star's small screen with large text: chat, Create
// overview, Accept, then Claude writes each deck (stage 2) and a deck's
// words can be seen and dropped.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/add_ons/add_on.dart';
import 'package:vocab_trainer/ai/ai_settings.dart';
import 'package:vocab_trainer/ai/claude_api.dart';
import 'package:vocab_trainer/ai/planner/course_writer.dart';
import 'package:vocab_trainer/ai/planner/deck_writer.dart';
import 'package:vocab_trainer/ai/planner/planner_client.dart';
import 'package:vocab_trainer/ai/planner/planner_screen.dart';
import 'package:vocab_trainer/ai/planner/planner_store.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/deck_library.dart';
import 'package:vocab_trainer/import/audio_check.dart';
import 'package:vocab_trainer/ui/home_tabs.dart';

import 'planner_test.dart' show overview, reply;

class _AllPlayable implements AudioChecker {
  @override
  Future<Set<String>> unplayable(List<String> paths) async => {};
}

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('chat, Create overview, Accept, the decks written', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 854);
    tester.view.devicePixelRatio = 220 / 160;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final (temp, db, store, aiSettings) =
        await tester.runAsync(() async {
              final temp = await Directory.systemTemp.createTemp('planner');
              final db = await openAppDatabase(
                factory: databaseFactoryFfi,
                path: p.join(temp.path, 'test.db'),
              );
              return (
                temp,
                db,
                await PlannerStore.open(db),
                await AiSettings.load(CardStore(db)),
              );
            })
            as (Directory, Database, PlannerStore, AiSettings);
    final library = DeckLibrary(
      store: CardStore(db),
      root: temp,
      audioChecker: _AllPlayable(),
    );
    final replies = <http.Response>[
      reply('How many new words a day can you manage?'),
      reply(overview.encode()),
      // The two decks' words. The second repeats a word from the first
      // ("Gracias"), which the duplicate check leaves out.
      reply(
        jsonEncode({
          'words': [
            {
              'prompt': 'hello',
              'answer': 'hola',
              'kind': 'word',
              'guess': 'new',
            },
            {
              'prompt': 'thank you',
              'answer': 'gracias',
              'kind': 'word',
              'guess': 'new',
            },
          ],
        }),
        model: 'claude-sonnet-5-5',
      ),
      reply(
        jsonEncode({
          'words': [
            {
              'prompt': 'the bill',
              'answer': 'la cuenta',
              'kind': 'word',
              'guess': 'new',
            },
            {
              'prompt': 'thanks',
              'answer': 'Gracias',
              'kind': 'word',
              'guess': 'new',
            },
          ],
        }),
        model: 'claude-sonnet-5-5',
      ),
    ];
    final api = ClaudeApi(
      apiKey: 'k',
      client: MockClient((_) async => replies.removeAt(0)),
    );
    final client = PlannerClient(api);
    final writer = CourseWriter(
      store: store,
      writer: DeckWriter(api),
      library: library,
      settings: aiSettings,
    );

    /// Lets real time pass (for the database) and draws a few frames. Not
    /// pumpAndSettle: while Claude is "thinking", the progress bar moves
    /// forever, so the screen never settles.
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// Settles at least once, then until [done] (giving up after 100
    /// rounds): the real database can be slow when the laptop is busy.
    /// Then lets any animation finish.
    Future<void> settleUntil(bool Function() done) async {
      var rounds = 0;
      do {
        await settle();
      } while (!done() && ++rounds < 100);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: PlannerScreen(
          store: store,
          client: client,
          writer: writer,
          library: library,
        ),
      ),
    );
    await settle();
    expect(find.text('Plan a course with Claude'), findsOneWidget);
    expect(find.text('Create overview'), findsNothing); // Nothing to go on.

    // Say something; Claude replies.
    await tester.enterText(find.byType(TextField), 'Spanish for Barcelona');
    await tester.tap(find.byTooltip('Send'));
    await settleUntil(
      () => find
          .text('How many new words a day can you manage?')
          .evaluate()
          .isNotEmpty,
    );
    expect(find.text('Spanish for Barcelona'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Create overview: the overview fills the screen, the chat folds away.
    await tester.tap(find.text('Create overview'));
    await settleUntil(
      () => find.text('Chat with Claude').evaluate().isNotEmpty,
    );
    expect(find.text('Barcelona in 3 weeks'), findsWidgets);
    expect(find.text('1. Survival basics'), findsOneWidget);
    expect(find.text('Spanish for Barcelona'), findsNothing); // Folded away.
    expect(tester.takeException(), isNull);

    // The estimate and the choices are further down.
    await tester.scrollUntilVisible(find.text('Accept'), 200);
    expect(find.text('Cost and time'), findsOneWidget);
    expect(find.text('Regenerate'), findsOneWidget);
    expect(find.text('Keep chatting'), findsOneWidget);

    // Accept: the course view, and Claude writes both decks in turn.
    await tester.tap(find.text('Accept'));
    await settleUntil(
      () => find.text('3 words in 2 decks').evaluate().isNotEmpty,
    );
    expect(find.text('Accept'), findsNothing);
    final course = (await tester.runAsync(store.latestCourse))!;
    expect(course.status, CourseStatus.accepted);
    expect(find.text('2 words · about 40 planned'), findsOneWidget);
    // "Gracias" was already in the first deck, so it was left out.
    expect(find.text('1 word · about 60 planned'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Tap the second deck: its words, the duplicate noted, ✕ to drop one.
    await tester.tap(find.text('2. Eating out'));
    await settleUntil(() => find.text('la cuenta').evaluate().isNotEmpty);
    expect(find.textContaining('1 already in your collection'), findsOneWidget);
    await tester.tap(find.byTooltip('Drop this one'));
    await settleUntil(() => find.text('la cuenta').evaluate().isEmpty);
    expect(tester.takeException(), isNull);

    // Let the snack bar's timer finish before the test ends.
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(() async {
      await db.close();
      await temp.delete(recursive: true);
    });
  });

  testWidgets('the navigation bar only appears with add-on tabs', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeTabs(
          home: const Text('Home screen'),
          tabs: [
            AppTab(
              label: 'Course planner',
              icon: Icons.auto_stories,
              build: (_) => const Text('Planner screen'),
            ),
          ],
        ),
      ),
    );
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Home screen'), findsOneWidget);
    await tester.tap(find.text('Course planner'));
    await tester.pumpAndSettle();
    expect(find.text('Planner screen'), findsOneWidget);
  });
}
