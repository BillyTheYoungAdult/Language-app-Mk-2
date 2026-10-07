// Tests writing a course's words: the duplicate check, the request that
// writes a deck (against a fake Claude), and writing a whole course into its
// real decks as text-only cards, with Claude's guesses as marks.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocab_trainer/ai/claude_api.dart';
import 'package:vocab_trainer/ai/planner/course_writer.dart';
import 'package:vocab_trainer/ai/planner/deck_writer.dart';
import 'package:vocab_trainer/ai/planner/duplicates.dart';
import 'package:vocab_trainer/ai/planner/effort.dart';
import 'package:vocab_trainer/ai/planner/plan_actions.dart';
import 'package:vocab_trainer/ai/planner/planner_client.dart';
import 'package:vocab_trainer/ai/planner/planner_store.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/scheduling/card_scheduler.dart';

import '../../helpers/core_harness.dart';
import 'planner_test.dart' show overview, reply;

/// Claude's reply for a deck: these answers, each with an English prompt.
/// [guesses] gives some a guess other than "new".
http.Response deckReply(
  List<String> answers, {
  Map<String, String> guesses = const {},
}) => reply(
  jsonEncode({
    'words': [
      for (final a in answers)
        {
          'prompt': 'en: $a',
          'answer': a,
          'kind': 'word',
          'guess': guesses[a] ?? 'new',
        },
    ],
  }),
  model: 'claude-sonnet-5-5',
);

/// Waits for the writer to finish (Accept starts it in the background).
Future<void> idle(CourseWriter writer) async {
  while (writer.running) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  group('duplicates', () {
    test('capitals, punctuation and a leading article don\'t count', () {
      expect(duplicateKey('La cuenta.', language: 'es-ES'), 'cuenta');
      expect(duplicateKey('¿Dónde está?', language: 'es'), 'dónde está');
      expect(duplicateKey("l'eau", language: 'fr-FR'), 'eau');
      expect(duplicateKey('The bill', language: 'en-GB'), 'bill');
    });

    test('accents count, and articles are per language', () {
      expect(
        duplicateKey('sí', language: 'es'),
        isNot(duplicateKey('si', language: 'es')),
      );
      // Spanish "de nada" (you're welcome) isn't "nada" (nothing)...
      expect(duplicateKey('de nada', language: 'es'), 'de nada');
      // ...but in Dutch, "de" is "the".
      expect(duplicateKey('de fiets', language: 'nl'), 'fiets');
      // A lone article is a word in its own right.
      expect(duplicateKey('la', language: 'es'), 'la');
    });

    test('the filter remembers as it goes', () {
      final filter = DuplicateFilter(['la cuenta'], language: 'es-ES');
      expect(filter.add('Cuenta'), isFalse);
      expect(filter.add('el menú'), isTrue);
      expect(filter.add('El menú'), isFalse); // Now seen.
    });
  });

  late CoreHarness h;
  late PlannerStore store;
  late CourseWriter writer;
  late PlanActions actions;
  late List<http.Response> replies;
  late List<Map<String, dynamic>> sent;

  setUp(() async {
    h = await CoreHarness.open();
    store = await PlannerStore.open(h.db);
    replies = [];
    sent = [];
    writer = CourseWriter(
      planner: store,
      writer: DeckWriter(
        ClaudeApi(
          apiKey: 'k',
          client: MockClient((r) async {
            sent.add(
              jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>,
            );
            return replies.removeAt(0);
          }),
        ),
      ),
      library: h.library,
      settings: h.settings,
    );
    actions = PlanActions(
      planner: store,
      courses: h.courses,
      library: h.library,
      writer: writer,
    );
  });

  tearDown(() => h.close());

  /// Accepts a course with the two decks from planner_test's overview, and
  /// waits for their words.
  Future<PlannedCourse> acceptedCourse() async {
    final course = await store.startCourse(
      effort: EffortLevel.balanced,
      systemPrompt: PlannerClient.systemPrompt(DateTime(2026, 10, 6)),
    );
    await actions.accept(course, overview);
    await idle(writer);
    return (await store.course(course.id))!;
  }

  /// The answers on a planned deck's cards.
  Future<List<String?>> answers(CourseDeck deck) async => [
    for (final c in await h.store.cardsInDeck(deck.deckId)) c.answerText,
  ];

  test(
    'writes every deck in order, leaving out what you already have',
    () async {
      await h.deck('Mine', ['la cerveza'], withAudio: true);
      replies.addAll([
        // "La cerveza" is yours already.
        deckReply(
          ['hola', 'gracias', 'La cerveza'],
          guesses: {'hola': 'practise'},
        ),
        deckReply(['la cuenta', 'Gracias']), // In the first deck.
      ]);
      final course = await acceptedCourse();

      final decks = await store.courseDecks(course.id);
      expect(
        [for (final d in decks) d.status],
        [DeckStatus.written, DeckStatus.written],
      );
      expect(await answers(decks[0]), ['hola', 'gracias']);
      expect(await answers(decks[1]), ['la cuenta']);
      expect([for (final d in decks) d.duplicatesRemoved], [1, 1]);
      // Balanced writes with Sonnet.
      expect(decks[0].model, ClaudeModel.sonnet);
      expect(decks[0].cost, greaterThan(0));

      // Text only, in the real course, with Claude's guesses as marks
      // (never "I know this": that's yours to decide).
      final cards = await h.store.cardsInDeck(decks[0].deckId);
      expect(cards.every((c) => !c.hasAudio), isTrue);
      expect([for (final c in cards) c.mark], [CardMark.practise, null]);
      final real = (await h.courses.decks(course.courseId!));
      expect([for (final d in real) d.name], ['Survival basics', 'Eating out']);
      expect((await h.courses.course(course.courseId!))!.onHome, isFalse);

      // What Claude was told: the brief and your words in the cached part,
      // the first deck's words for the second deck, and each deck's own
      // details.
      final first = (sent[0]['messages'] as List).single['content'] as List;
      expect(first[0]['text'], contains(overview.brief));
      expect(first[0]['text'], isNot(contains(overview.description)));
      expect(first[0]['text'], contains('- la cerveza'));
      expect(first[0]['cache_control'], {'type': 'ephemeral'});
      expect(first[1]['text'], contains('(none)'));
      expect(first[2]['text'], contains('Title: Survival basics'));
      final second = (sent[1]['messages'] as List).single['content'] as List;
      expect(second[0]['text'], first[0]['text']); // Same, so it's cached.
      expect(second[1]['text'], contains('- hola'));
      expect(second[2]['text'], contains('About 60 cards'));
      expect((sent[0]['output_config'] as Map)['effort'], 'medium');
    },
  );

  test('a failed deck says why; Retry writes it again', () async {
    replies.addAll([
      http.Response('{}', 529), // Busy.
      deckReply(['la cuenta']),
    ]);
    final course = await acceptedCourse();

    var decks = await store.courseDecks(course.id);
    expect(decks[0].status, DeckStatus.failed);
    expect(decks[0].error, contains('busy'));
    // It carried on with the next deck.
    expect(decks[1].status, DeckStatus.written);

    replies.add(deckReply(['hola']));
    await writer.rewrite(course, decks[0]);
    decks = await store.courseDecks(course.id);
    expect(decks[0].status, DeckStatus.written);
    expect(decks[0].error, isNull);
    expect(await answers(decks[0]), ['hola']);
  });

  test('a rewrite keeps your learned words and replaces the rest', () async {
    replies.addAll([
      deckReply(['hola', 'adiós', 'buenas']),
      deckReply(['la cuenta']),
    ]);
    final course = await acceptedCourse();
    var decks = await store.courseDecks(course.id);

    // You've answered "hola", and know "adiós"; "buenas" is still new.
    final [hola, adios, _] = await h.store.cardsInDeck(decks[0].deckId);
    final now = DateTime(2026, 10, 7);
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
    await h.store.setMark(adios.id, CardMark.known, now);

    await store.updateDeck(
      decks[0].id,
      targetWords: 10,
      instructions: 'Only greetings.',
    );
    replies.add(deckReply(['buenos días', 'la cuenta'])); // In deck 2.
    await writer.rewrite(course, (await store.courseDecks(course.id))[0]);

    decks = await store.courseDecks(course.id);
    expect(await answers(decks[0]), ['hola', 'adiós', 'buenos días']);
    final request = sent.last['messages'].single['content'] as List;
    // The learned words are listed so they aren't repeated...
    expect(request[1]['text'], contains('- hola'));
    expect(request[1]['text'], contains('- la cuenta'));
    // ...and only the rest are asked for.
    expect(request[2]['text'], contains('About 8 cards'));
    expect(request[2]['text'], contains('Only greetings.'));
  });

  test('re-choosing the words to practise keeps the words', () async {
    replies.addAll([
      deckReply(['hola', 'adiós', 'buenas'], guesses: {'hola': 'practise'}),
      deckReply(['la cuenta']),
    ]);
    final course = await acceptedCourse();
    var decks = await store.courseDecks(course.id);
    // You know "adiós" yourself: that stays.
    final [_, adios, _] = await h.store.cardsInDeck(decks[0].deckId);
    await h.store.setMark(adios.id, CardMark.known, DateTime(2026, 10, 7));

    // Edit course asked for it (Accept changes puts the deck in line).
    await store.replan(
      decks[0].id,
      overview.decks[0],
      position: 0,
      rewrite: false,
      remark: true,
    );
    replies.add(
      reply(
        jsonEncode({
          'practise': ['buenas'],
        }),
        model: 'claude-sonnet-5-5',
      ),
    );
    await writer.writeAll(course);

    decks = await store.courseDecks(course.id);
    expect(decks[0].status, DeckStatus.written);
    final cards = await h.store.cardsInDeck(decks[0].deckId);
    expect([for (final c in cards) c.answerText], ['hola', 'adiós', 'buenas']);
    expect([for (final c in cards) c.mark], [
      null,
      CardMark.known,
      CardMark.practise,
    ]);
    // Claude saw the brief and only the words not learned or known.
    final request = sent.last['messages'].single['content'] as String;
    expect(request, contains(overview.brief));
    expect(request, contains('→ buenas'));
    expect(request, isNot(contains('adiós')));
  });

  test('carries on after the app was closed part-way', () async {
    replies.addAll([
      deckReply(['hola']),
      deckReply(['la cuenta']),
    ]);
    final course = await acceptedCourse();
    final decks = await store.courseDecks(course.id);
    // As if the app closed while rewriting the first deck.
    await store.setDeckStatus(decks[0].id, DeckStatus.writing);
    replies.add(deckReply(['buenos días']));
    await writer.writeAll(course);
    expect(
      [for (final d in await store.courseDecks(course.id)) d.status],
      [DeckStatus.written, DeckStatus.written],
    );
    expect(await answers(decks[0]), ['buenos días']);
  });
}
