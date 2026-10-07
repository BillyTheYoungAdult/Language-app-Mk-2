// The course screens, on the Jelly Star's small screen with large text:
// Make a course, Import a course, the off-track message, the progress graph,
// and marking a card "I know this" (greyed out).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/import/local_folder.dart';
import 'package:vocab_trainer/ui/course_import_screen.dart';
import 'package:vocab_trainer/ui/course_screen.dart';
import 'package:vocab_trainer/ui/decks_screen.dart';
import 'package:vocab_trainer/ui/progress_screen.dart';

import '../helpers/core_harness.dart';

void main() {
  void jellyStar(WidgetTester tester) {
    tester.view.physicalSize = const Size(480, 854);
    tester.view.devicePixelRatio = 220 / 160;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  /// Lets real time pass (for the database and files) and draws frames,
  /// until [done]. Up to about 45 s: importing is slow when the laptop is
  /// busy running every test at once.
  Future<void> settleUntil(WidgetTester tester, bool Function() done) async {
    var rounds = 0;
    do {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    } while (!done() && ++rounds < 300);
    await tester.pumpAndSettle();
  }

  bool shows(String text) => find.text(text).evaluate().isNotEmpty;

  /// Off the screen, then the database closed (a screen may still be
  /// loading).
  Future<void> finish(WidgetTester tester, CoreHarness h) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.runAsync(h.close);
  }

  testWidgets('Make a course from decks you have', (tester) async {
    jellyStar(tester);
    final h = (await tester.runAsync(() async {
      final h = await CoreHarness.open(withAzure: false);
      await h.deck('Greetings', ['hola', 'adiós'], withAudio: true);
      await h.deck('Food', ['pan'], withAudio: true);
      await h.settings.setHomeLanguage('es');
      return h;
    }))!;
    await tester.pumpWidget(MaterialApp(home: DecksScreen(screens: h.screens)));
    await settleUntil(tester, () => shows('Greetings'));

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make a course'));
    await settleUntil(tester, () => shows('Make the course'));
    expect(tester.takeException(), isNull);

    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'Holiday Spanish',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Daily goal: new words a day'),
      '5',
    );
    // The page's list (text boxes scroll too).
    final page = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Add decks'),
      100,
      scrollable: page,
    );
    await tester.tap(find.text('Add decks'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Food'));
    await tester.tap(find.text('Greetings'));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    // In the list's order (newest deck first), then reordered.
    expect(find.text('1. Food'), findsOneWidget);
    await tester.tap(find.byTooltip('Later').first);
    await tester.pumpAndSettle();
    expect(find.text('1. Greetings'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text('Make the course'),
      100,
      scrollable: page,
    );
    await tester.tap(find.text('Make the course'));
    await settleUntil(tester, () => shows('Holiday Spanish'));
    expect(find.text('Greetings'), findsNothing); // Inside the course now.
    final course = (await tester.runAsync(h.courses.courses))!.single;
    expect(course.dailyGoal, 5);
    final decks = (await tester.runAsync(() => h.courses.decks(course.id)))!;
    expect([for (final d in decks) d.name], ['Greetings', 'Food']);

    await finish(tester, h);
  });

  testWidgets('Import a course folder', (tester) async {
    jellyStar(tester);
    final (h, folder) = (await tester.runAsync(() async {
      final h = await CoreHarness.open(withAzure: false);
      final folder = Directory(p.join(h.temp.path, 'Spanish for Barcelona'));
      for (final (name, csv) in [
        ('01 Greetings', 'prompt_text,answer_text\nhello,hola\n'),
        ('02 Food', 'prompt_text,answer_text\nbread,el pan\nwine,el vino\n'),
      ]) {
        File(p.join(folder.path, name, 'deck.csv'))
          ..createSync(recursive: true)
          ..writeAsStringSync(csv);
      }
      return (h, folder);
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: CourseImportScreen(
          screens: h.screens,
          pickFolder: () async => LocalFolder(folder),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose folder'));
    await settleUntil(tester, () => shows('Spanish for Barcelona'));
    expect(find.textContaining('2 decks: Greetings, Food'), findsOneWidget);
    // The language was guessed from the name.
    expect(find.text('Spanish (Spain) (es-ES)'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text('Import'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Import'));
    await settleUntil(tester, () => shows('Done'));
    expect(find.textContaining('3 cards'), findsOneWidget);
    final course = (await tester.runAsync(h.courses.courses))!.single;
    expect(course.title, 'Spanish for Barcelona');
    expect(course.languageCode, 'es-ES');

    await finish(tester, h);
  });

  testWidgets('behind by over 3 days\' worth, after a week: the message', (
    tester,
  ) async {
    jellyStar(tester);
    final (h, courseId) = (await tester.runAsync(() async {
      final h = await CoreHarness.open(withAzure: false);
      final deck = await h.deck('Lots', [
        for (var i = 0; i < 40; i++) 'palabra $i',
      ], withAudio: true);
      final id = await h.courses.create(
        title: 'Behind',
        languageCode: 'es-ES',
        dailyGoal: 2,
        endDate: DateTime.now().add(const Duration(days: 30)),
        deckIds: [deck],
        now: DateTime.now().subtract(const Duration(days: 10)),
      );
      return (h, id);
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: CourseScreen(screens: h.screens, courseId: courseId),
      ),
    );
    // The course behind it loads too (its spinner never settles).
    await settleUntil(
      tester,
      () =>
          shows('You\'ve fallen behind') &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty,
    );
    expect(find.textContaining('about 22 words behind'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Not now'));
    await settleUntil(
      tester,
      () =>
          !shows('You\'ve fallen behind') &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty,
    );
    final course = (await tester.runAsync(() => h.courses.course(courseId)))!;
    expect(course.snoozedUntil, isNotNull);
    // The card says so too, in red.
    expect(find.text('Behind'), findsWidgets);

    await finish(tester, h);
  });

  testWidgets('the progress graph draws', (tester) async {
    jellyStar(tester);
    final (h, course) = (await tester.runAsync(() async {
      final h = await CoreHarness.open(withAzure: false);
      final deck = await h.deck('Basics', ['a', 'b', 'c', 'd'], withAudio: true);
      final id = await h.courses.create(
        title: 'Graph',
        languageCode: 'es-ES',
        dailyGoal: 1,
        endDate: DateTime.now().add(const Duration(days: 20)),
        deckIds: [deck],
        now: DateTime.now().subtract(const Duration(days: 3)),
      );
      final card = (await h.store.cardsInDeck(deck)).first;
      await h.store.setMark(card.id, CardMark.known, DateTime.now());
      return (h, (await h.courses.course(id))!);
    }))!;
    await tester.pumpWidget(
      MaterialApp(home: ProgressScreen(screens: h.screens, course: course)),
    );
    await settleUntil(tester, () => shows('Graph') || shows('Progress · Graph'));
    expect(find.textContaining('1 of 4 words learned'), findsOneWidget);
    // The legend is under the graph.
    await tester.scrollUntilVisible(find.text('Your goal'), 100);
    expect(find.text('Words learned'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await finish(tester, h);
  });

  testWidgets('"I know this" greys a card out', (tester) async {
    jellyStar(tester);
    final (h, deckId) = (await tester.runAsync(() async {
      final h = await CoreHarness.open(withAzure: false);
      return (h, await h.deck('Basics', ['hola'], withAudio: true));
    }))!;
    await tester.pumpWidget(
      MaterialApp(home: DecksScreen(screens: h.screens)),
    );
    await settleUntil(tester, () => shows('Basics'));
    await tester.tap(find.text('Basics'));
    await settleUntil(tester, () => shows('hola'));
    await tester.scrollUntilVisible(find.byTooltip('Mark or delete'), 100);
    await tester.tap(find.byTooltip('Mark or delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I know this'));
    await settleUntil(tester, () => shows('known'));
    expect(
      find.ancestor(of: find.text('hola'), matching: find.byType(Opacity)),
      findsOneWidget,
    );
    final card = (await tester.runAsync(() => h.store.cardsInDeck(deckId)))!;
    expect(card.single.isKnown, isTrue);
    // Nothing left to learn in it.
    expect(find.text('Learn · 0'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await finish(tester, h);
  });
}
