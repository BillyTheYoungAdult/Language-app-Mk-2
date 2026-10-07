// The home screen: a deck added while another screen was open shows up when
// you come back; a course is one tile (its decks aren't listed on their
// own), coloured by how it's going, and opens to its own screen; a course
// still being planned isn't shown at all.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/ui/decks_screen.dart';

import '../helpers/core_harness.dart';

void main() {
  /// Lets real time pass (for the database) and draws frames, until [done].
  /// Not pumpAndSettle while loading: the spinner never stops.
  Future<void> settleUntil(
    WidgetTester tester,
    bool Function() done,
  ) async {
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

  testWidgets('list refreshes after returning from the import screen', (
    tester,
  ) async {
    final h = (await tester.runAsync(() => CoreHarness.open()))!;
    await tester.pumpWidget(MaterialApp(home: DecksScreen(screens: h.screens)));
    await settleUntil(tester, () => shows('No decks yet. Tap Add.'));
    expect(find.text('No decks yet. Tap Add.'), findsOneWidget);

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Make a course'), findsOneWidget);
    await tester.tap(find.text('Import a deck'));
    await settleUntil(tester, () => shows('Import deck'));
    expect(find.text('Import deck'), findsOneWidget);

    // Stand-in for a finished import: save a deck while the import screen
    // is open, then go back.
    await tester.runAsync(
      () => h.deck('French basics', ['bonjour'], language: 'fr-FR'),
    );
    await tester.pageBack();
    await settleUntil(tester, () => shows('French basics'));
    expect(find.text('French basics'), findsOneWidget);

    await tester.runAsync(h.close);
  });

  testWidgets('a course is one tile that opens to its screen', (tester) async {
    // No Azure key: opening a course would otherwise start making the
    // audio for its decks (keep the next deck ready).
    final h = (await tester.runAsync(
      () => CoreHarness.open(withAzure: false),
    ))!;
    final ids = (await tester.runAsync(() async {
      final loose = await h.deck('My own words', ['hola'], withAudio: true);
      final first = await h.deck(
        'Survival basics',
        ['gracias', 'por favor'],
        withAudio: true,
      );
      final second = await h.deck('Eating out', ['la cuenta']);
      final planned = await h.deck('Still planning', ['adiós']);
      await h.courses.create(
        title: 'Barcelona in 3 weeks',
        languageCode: 'es-ES',
        description: 'You\'re heading to Barcelona.',
        dailyGoal: 10,
        deckIds: [first, second],
        now: DateTime.now(),
      );
      // A course the AI app's planner hasn't added to Home yet.
      await h.courses.create(
        title: 'Hidden course',
        languageCode: 'es-ES',
        onHome: false,
        deckIds: [planned],
        now: DateTime.now(),
      );
      return [loose, first, second];
    }))!;
    expect(ids, hasLength(3));

    await tester.pumpWidget(MaterialApp(home: DecksScreen(screens: h.screens)));
    await settleUntil(tester, () => shows('My own words'));
    expect(find.text('Barcelona in 3 weeks'), findsOneWidget);
    // Nothing learned yet, with a goal of 10 a day: today's goal to go.
    expect(
      find.textContaining('0 of 3 words learned · Today\'s goal to go'),
      findsOneWidget,
    );
    // The course's decks aren't listed on their own; a hidden course's not
    // at all.
    expect(find.text('Survival basics'), findsNothing);
    expect(find.text('Still planning'), findsNothing);
    expect(find.text('Hidden course'), findsNothing);

    // The language list counts courses (and decks outside one).
    await tester.tap(find.byTooltip('Choose language'));
    await tester.pumpAndSettle();
    expect(find.text('Spanish · 1 course · 1 deck'), findsOneWidget);
    await tester.tap(find.text('Spanish · 1 course · 1 deck'));
    await settleUntil(tester, () => shows('Barcelona in 3 weeks'));

    // Opening it: progress, its description, Learn (only cards with
    // audio), and its decks in order.
    await tester.tap(find.text('Barcelona in 3 weeks'));
    await settleUntil(tester, () => shows('Decks'));
    expect(find.text('About this course'), findsOneWidget);
    expect(find.text('Learn · 2'), findsOneWidget);
    expect(find.text('1. Survival basics'), findsOneWidget);
    expect(find.text('2. Eating out'), findsOneWidget);
    expect(find.textContaining('1 need audio'), findsOneWidget);
    expect(find.text('Generate'), findsOneWidget);

    // The ⋮ menu.
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    for (final item in [
      'Edit title',
      'Edit description',
      'Pace and decks',
      'Progress',
      'Delete course',
    ]) {
      expect(find.text(item), findsOneWidget);
    }
    await tester.tap(find.text('Edit title'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Barcelona');
    await tester.tap(find.text('Save'));
    // In the title bar (the closing pop-up's box says it too, at first).
    final title = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('Barcelona'),
    );
    await settleUntil(tester, () => title.evaluate().isNotEmpty);
    expect(title, findsOneWidget);

    // Off the screen before the database closes (it may still be loading).
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.runAsync(h.close);
  });
}
