// Drives the course planner screen like a finger would, against a fake
// Claude and a fake Azure, on the Jelly Star's small screen with large text:
//
//   1. chat, Create overview (its description and brief), Accept; Claude
//      writes each deck into the real course; a deck's card is deleted;
//      Generate makes the audio; Add to Home screen, and the course leaves
//      the planner.
//   2. Edit course: the progress report in the chat, sent with your next
//      message; Update overview; the revised plan (kept, new, dropped);
//      Accept changes.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocab_trainer/add_ons/add_on.dart';
import 'package:vocab_trainer/ai/claude_api.dart';
import 'package:vocab_trainer/ai/planner/course_overview.dart';
import 'package:vocab_trainer/ai/planner/course_writer.dart';
import 'package:vocab_trainer/ai/planner/deck_header.dart';
import 'package:vocab_trainer/ai/planner/deck_writer.dart';
import 'package:vocab_trainer/ai/planner/effort.dart';
import 'package:vocab_trainer/ai/planner/plan_actions.dart';
import 'package:vocab_trainer/ai/planner/planner_client.dart';
import 'package:vocab_trainer/ai/planner/planner_screen.dart';
import 'package:vocab_trainer/ai/planner/planner_store.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/scheduling/card_scheduler.dart';
import 'package:vocab_trainer/ui/home_tabs.dart';

import '../../helpers/core_harness.dart';
import 'course_writer_test.dart' show deckReply, idle;
import 'planner_test.dart' show blocks, overview, reply;

/// Stands in for the AI add-on's parts in the core screens: "something
/// changed" (screens reload), and the planner's header on a deck's screen.
class _Changes extends AddOn {
  _Changes(this.notifier);

  final ValueNotifier<int> notifier;
  Widget? Function(Deck deck)? deckHeader;

  @override
  Listenable get homeChanges => notifier;

  @override
  Widget? buildDeckHeader(BuildContext context, Deck deck) =>
      deckHeader?.call(deck);
}

/// The planner and everything it needs, over a [CoreHarness], with a fake
/// Claude answering from [replies] (and remembering what was [sent]).
class _Planner {
  _Planner(this.h, this.store, this.changes, this.replies, this.sent) {
    final api = ClaudeApi(
      apiKey: 'k',
      client: MockClient((r) async {
        sent.add(jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
        return replies.removeAt(0);
      }),
    );
    client = PlannerClient(api);
    writer = CourseWriter(
      planner: store,
      writer: DeckWriter(api),
      library: h.library,
      settings: h.settings,
      onDeckWritten: (_) => _changed(),
    );
    actions = PlanActions(
      planner: store,
      courses: h.courses,
      library: h.library,
      writer: writer,
      onChanged: _changed,
    );
  }

  void _changed() {
    homeChanged++;
    changes.value++;
  }

  final CoreHarness h;
  final PlannerStore store;
  final ValueNotifier<int> changes;
  final List<http.Response> replies;
  final List<Map<String, dynamic>> sent;
  late final PlannerClient client;
  late final CourseWriter writer;
  late final PlanActions actions;
  final select = ValueNotifier<int?>(null);
  var homeChanged = 0;

  static Future<_Planner> open() async {
    final changes = ValueNotifier(0);
    final addOn = _Changes(changes);
    final h = await CoreHarness.open(addOns: [addOn]);
    final planner = _Planner(h, await PlannerStore.open(h.db), changes, [], []);
    addOn.deckHeader = (deck) => PlannerDeckHeader(
      planner: planner.store,
      writer: planner.writer,
      deckId: deck.id,
    );
    return planner;
  }

  Widget screen() => MaterialApp(
    home: PlannerScreen(
      store: store,
      client: client,
      writer: writer,
      actions: actions,
      cards: h.store,
      ui: h.screens,
      select: select,
    ),
  );
}

void main() {
  void jellyStar(WidgetTester tester) {
    tester.view.physicalSize = const Size(480, 854);
    tester.view.devicePixelRatio = 220 / 160;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  /// Lets real time pass (for the database) and draws a few frames. Not
  /// pumpAndSettle: while Claude is "thinking", the progress bar moves
  /// forever, so the screen never settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Settles at least once, then until [done] (giving up after 100 rounds):
  /// the real database can be slow when the laptop is busy. Then lets any
  /// animation finish.
  Future<void> settleUntil(WidgetTester tester, bool Function() done) async {
    var rounds = 0;
    do {
      await settle(tester);
    } while (!done() && ++rounds < 100);
    await tester.pumpAndSettle();
  }

  bool shows(String text) => find.text(text).evaluate().isNotEmpty;

  testWidgets('plan, accept, check the words, make the audio, add to Home', (
    tester,
  ) async {
    jellyStar(tester);
    final planner = (await tester.runAsync(_Planner.open))!;
    final h = planner.h;
    planner.replies.addAll([
      reply('How many new words a day can you manage?'),
      reply(overview.encode()),
      // The two decks' words. The second repeats a word from the first
      // ("Gracias"), which the duplicate check leaves out.
      deckReply(['hola', 'gracias']),
      deckReply(['la cuenta', 'Gracias']),
    ]);

    await tester.pumpWidget(planner.screen());
    await settle(tester);
    expect(find.text('Plan a course with Claude'), findsOneWidget);
    expect(find.text('Create overview'), findsNothing); // Nothing to go on.

    // Say something; Claude replies.
    await tester.enterText(find.byType(TextField), 'Spanish for Barcelona');
    await tester.tap(find.byTooltip('Send'));
    await settleUntil(
      tester,
      () => shows('How many new words a day can you manage?'),
    );
    expect(tester.takeException(), isNull);

    // Create overview: the overview fills the screen, the chat folds away.
    await tester.tap(find.text('Create overview'));
    await settleUntil(tester, () => shows('Chat with Claude'));
    expect(find.text('Barcelona in 3 weeks'), findsWidgets);
    // The description for you and the brief for Claude, apart.
    expect(find.text('About this course'), findsOneWidget);
    expect(find.text(overview.description), findsOneWidget);
    expect(find.text('Claude\'s brief'), findsOneWidget);
    expect(find.text(overview.brief), findsOneWidget);
    expect(find.text('Spanish for Barcelona'), findsNothing); // Folded away.
    expect(tester.takeException(), isNull);

    // Edit the description.
    await tester.tap(find.byTooltip('Edit').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Barcelona with the family.',
    );
    await tester.tap(find.text('Save'));
    await settleUntil(tester, () => shows('Barcelona with the family.'));

    // The estimate and the choices are further down.
    await tester.scrollUntilVisible(find.text('Accept'), 200);
    expect(find.text('Cost and time'), findsOneWidget);
    expect(find.text('Regenerate'), findsOneWidget);

    // Accept: the course, like Home shows it; Claude writes both decks.
    await tester.tap(find.text('Accept'));
    await settleUntil(tester, () => shows('2 words · 2 need audio'));
    expect(find.text('Accept'), findsNothing);
    final course = (await tester.runAsync(
      () async => (await planner.store.plannerCourses()).single,
    ))!;
    expect(course.status, PlanStatus.accepted);
    final real = (await tester.runAsync(
      () => h.courses.course(course.courseId!),
    ))!;
    expect(real.description, 'Barcelona with the family.');
    expect(real.onHome, isFalse);
    // Let the "Course accepted" message go: it covers the bottom of the
    // screen for a few seconds.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Add to Home screen'), findsOneWidget);
    expect(find.text('2 words · 2 need audio'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The course view's list (the one to scroll from here on).
    final courseList = find.descendant(
      of: find.byKey(ValueKey('course ${course.courseId}')),
      matching: find.byType(Scrollable),
    );
    // "Gracias" was in the first deck, so the second has one word.
    await tester.scrollUntilVisible(
      find.text('1 word · 1 need audio'),
      100,
      scrollable: courseList,
    );

    // Tap the second deck: its words, the left-out repeat noted, and a card
    // deleted from its menu. (Its title fully into view first.)
    await tester.ensureVisible(find.text('2. Eating out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2. Eating out'));
    await settleUntil(tester, () => shows('la cuenta'));
    expect(find.textContaining('1 already in your collection'), findsOneWidget);
    // The card is below the deck's buttons.
    await tester.scrollUntilVisible(find.byTooltip('Mark or delete'), 100);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mark or delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete card'));
    await settleUntil(tester, () => !shows('la cuenta'));
    expect(tester.takeException(), isNull);

    // Back to the course: Generate asks first, with the estimate, then
    // makes the first deck's audio (the second has no words now).
    await tester.pageBack();
    await settleUntil(tester, () => shows('No words yet'));
    await tester.scrollUntilVisible(
      find.text('Generate the audio'),
      -100,
      scrollable: courseList,
    );
    await tester.tap(find.text('Generate the audio'));
    await settle(tester);
    expect(find.text('Make the audio for every deck?'), findsOneWidget);
    expect(find.textContaining('1 deck, 2 cards'), findsOneWidget);
    await tester.tap(find.text('Make the audio'));
    await settleUntil(tester, () => shows('2 words'));
    final cards = (await tester.runAsync(
      () async => h.store.cardsInDeck(
        (await h.courses.decks(course.courseId!)).first.id,
      ),
    ))!;
    expect([for (final c in cards) c.answerText], ['hola', 'gracias']);
    expect(cards.every((c) => c.hasAudio), isTrue);
    expect(tester.takeException(), isNull);

    // Add to Home screen: on Home, and out of the planner.
    await tester.scrollUntilVisible(
      find.text('Add to Home screen'),
      -100,
      scrollable: courseList,
    );
    await tester.tap(find.text('Add to Home screen'));
    await settleUntil(tester, () => shows('Plan a course with Claude'));
    expect(
      (await tester.runAsync(() => h.courses.course(course.courseId!)))!.onHome,
      isTrue,
    );
    expect(
      await tester.runAsync(planner.store.plannerCourses),
      isEmpty,
    );
    expect(planner.homeChanged, greaterThan(0));

    // Let the snack bar's timer finish before the test ends.
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(h.close);
  });

  testWidgets('chatting after an overview: the note goes with you, and an '
      'overview in reply becomes the overview', (tester) async {
    // What happened on "Agro Business": asked to scale the course down in
    // the chat, Claude answered with a whole new overview as data.
    jellyStar(tester);
    final planner = (await tester.runAsync(_Planner.open))!;
    final h = planner.h;
    final smaller = CourseOverview.fromJson({
      ...overview.toJson(),
      'title': 'Barcelona in 2 weeks',
    });
    planner.replies.addAll([
      reply('How many new words a day?'),
      reply(overview.encode()),
      reply(smaller.encode()),
    ]);
    await tester.pumpWidget(planner.screen());
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Spanish for Barcelona');
    await tester.tap(find.byTooltip('Send'));
    await settleUntil(tester, () => shows('How many new words a day?'));
    await tester.tap(find.text('Create overview'));
    await settleUntil(tester, () => shows('Chat with Claude'));

    await tester.tap(find.text('Chat with Claude'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Can we make it 2 weeks?');
    await tester.tap(find.byTooltip('Send'));
    await settleUntil(
      tester,
      () => find.text('Barcelona in 2 weeks').evaluate().isNotEmpty,
    );

    // The note went with your message.
    final mine = (planner.sent.last['messages'] as List).last as Map;
    expect(jsonEncode(mine['content']), contains('note from the app'));
    // No raw data in the chat; the new overview is the overview.
    expect(find.textContaining('"language_code"'), findsNothing);
    final course = (await tester.runAsync(
      () async => (await planner.store.plannerCourses()).single,
    ))!;
    expect(course.overview!.title, 'Barcelona in 2 weeks');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(h.close);
  });

  testWidgets('Edit course: progress report, revised plan, accept changes', (
    tester,
  ) async {
    jellyStar(tester);
    final planner = (await tester.runAsync(_Planner.open))!;
    final h = planner.h;
    final store = planner.store;

    // A course planned earlier, on Home, with "hola" answered.
    final (course, decks) = (await tester.runAsync(() async {
      var course = await store.startCourse(
        effort: EffortLevel.balanced,
        systemPrompt: PlannerClient.systemPrompt(DateTime(2026, 10, 6)),
      );
      await store.addMessage(
        courseId: course.id,
        role: 'user',
        kind: MessageKind.chat,
        content: 'Spanish for Barcelona',
        text: 'Spanish for Barcelona',
      );
      await store.addMessage(
        courseId: course.id,
        role: 'assistant',
        kind: MessageKind.chat,
        content: blocks('Sounds good.'),
        text: 'Sounds good.',
      );
      planner.replies.addAll([
        deckReply(['hola', 'gracias']),
        deckReply(['la cuenta']),
      ]);
      await planner.actions.accept(course, overview);
      await idle(planner.writer);
      course = (await store.course(course.id))!;
      await planner.actions.addToHome(course);
      final decks = await h.courses.decks(course.courseId!);
      final hola = (await h.store.cardsInDeck(decks[0].id)).first;
      final now = DateTime.now();
      await h.store.recordReview(
        cardId: hola.id,
        rating: Rating.good.value,
        reviewedAt: now,
        inputMethod: 'button',
        schedule: CardScheduler(enableFuzzing: false).review(
          cardId: hola.id,
          current: null,
          rating: Rating.good,
          at: now,
        ),
      );
      // "Edit course" on Home.
      await planner.actions.startEditing(course);
      return ((await store.course(course.id))!, decks);
    }))!;
    expect(course.status, PlanStatus.replanning);
    planner.select.value = course.id;

    await tester.pumpWidget(planner.screen());
    await settleUntil(tester, () => shows('Your progress report'));
    expect(find.text('Goes to Claude with your next message'), findsOneWidget);
    expect(find.text('Update overview'), findsOneWidget);

    // Your message goes with the report, as one turn.
    planner.replies.add(reply('Two weeks it is. Anything else?'));
    await tester.enterText(find.byType(TextField), 'I only have 2 weeks now');
    await tester.tap(find.byTooltip('Send'));
    await settleUntil(tester, () => shows('Two weeks it is. Anything else?'));
    final turns = planner.sent.last['messages'] as List;
    final last = turns.last as Map;
    expect(last['role'], 'user');
    final content = last['content'] as List;
    expect(content[0]['text'], contains('[Written by the app'));
    // What Claude can change, so it doesn't say it can't.
    expect(content[0]['text'], contains('marked "to practise"'));
    expect(content[0]['text'], contains('${decks[0].id}, Survival basics'));
    expect(content[1]['text'], 'I only have 2 weeks now');
    expect(find.text('Sent to Claude with your message'), findsOneWidget);

    // Update overview: keep the first deck, drop the second (not started),
    // add a new one.
    final revised = CourseOverview.fromJson({
      ...overview.toJson(),
      'new_words_per_week': 70,
      'end_date': '2026-11-01',
      'decks': [
        {
          ...overview.decks[0].toJson(),
          'existing_deck_id': decks[0].id,
          'rewrite': false,
        },
        {
          'title': 'Getting around',
          'topic': 'transport',
          'target_words': 20,
          'mix': 'phrases',
          'instructions': 'Metro and taxis.',
          'existing_deck_id': 0,
          'rewrite': false,
        },
      ],
    });
    planner.replies.add(reply(revised.encode()));
    await tester.tap(find.text('Update overview'));
    await settleUntil(tester, () => shows('The revised plan'));
    // Further down: what happens to each deck.
    await tester.scrollUntilVisible(find.text('Kept as it is'), 200);
    await tester.scrollUntilVisible(find.text('New deck'), 200);
    await tester.scrollUntilVisible(find.text('Dropped: Eating out'), 200);
    expect(tester.takeException(), isNull);
    final format = planner.sent.last['output_config']['format'] as Map;
    expect(jsonEncode(format), contains('existing_deck_id'));

    // Accept changes: the new deck is written, the course goes back to
    // just Home.
    planner.replies.add(deckReply(['el metro']));
    await tester.scrollUntilVisible(find.text('Accept changes'), 200);
    await tester.tap(find.text('Accept changes'));
    await settleUntil(tester, () => shows('Plan a course with Claude'));
    await tester.runAsync(() => idle(planner.writer));
    final now = (await tester.runAsync(() async {
      final real = (await h.courses.course(course.courseId!))!;
      return (
        real,
        [for (final d in await h.courses.decks(real.id)) d.name],
        await h.store.deck(decks[1].id),
      );
    }))!;
    final (real, names, dropped) = now;
    expect(names, ['Survival basics', 'Getting around']);
    expect(dropped, isNull);
    expect(real.dailyGoal, 10);
    expect(real.endDate, DateTime(2026, 11, 1));
    expect(
      (await tester.runAsync(() => store.course(course.id)))!.status,
      PlanStatus.accepted,
    );

    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(h.close);
  });

  testWidgets('the navigation bar switches tabs, also when asked to', (
    tester,
  ) async {
    final controller = HomeTabsController();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeTabs(
          home: const Text('Home screen'),
          controller: controller,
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
    controller.show('Home');
    await tester.pumpAndSettle();
    expect(find.text('Home screen'), findsOneWidget);
    controller.show('Course planner');
    await tester.pumpAndSettle();
    expect(find.text('Planner screen'), findsOneWidget);
  });
}
