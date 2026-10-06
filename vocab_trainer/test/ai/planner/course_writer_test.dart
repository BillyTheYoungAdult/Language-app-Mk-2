// Tests stage 2 of the course planner: the duplicate check, the request
// that writes a deck (against a fake Claude), and writing a whole course.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/ai/ai_settings.dart';
import 'package:vocab_trainer/ai/claude_api.dart';
import 'package:vocab_trainer/ai/planner/course_writer.dart';
import 'package:vocab_trainer/ai/planner/deck_writer.dart';
import 'package:vocab_trainer/ai/planner/duplicates.dart';
import 'package:vocab_trainer/ai/planner/effort.dart';
import 'package:vocab_trainer/ai/planner/planner_client.dart';
import 'package:vocab_trainer/ai/planner/planner_store.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/deck_library.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/import/audio_check.dart';

import 'planner_test.dart' show overview, reply;

class _AllPlayable implements AudioChecker {
  @override
  Future<Set<String>> unplayable(List<String> paths) async => {};
}

/// Claude's reply for a deck: these answers, each with an English prompt.
http.Response deckReply(List<String> answers) => reply(
  jsonEncode({
    'words': [
      for (final a in answers)
        {'prompt': 'en: $a', 'answer': a, 'kind': 'word', 'guess': 'new'},
    ],
  }),
  model: 'claude-sonnet-5-5',
);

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

  late Directory temp;
  late Database db;
  late PlannerStore store;
  late DeckLibrary library;
  late AiSettings settings;
  late List<http.Response> replies;
  late List<Map<String, dynamic>> sent;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('course_writer_test');
    db = await openAppDatabase(
      factory: databaseFactoryFfi,
      path: p.join(temp.path, 'test.db'),
    );
    store = await PlannerStore.open(db);
    library = DeckLibrary(
      store: CardStore(db),
      root: temp,
      audioChecker: _AllPlayable(),
    );
    settings = await AiSettings.load(CardStore(db));
    replies = [];
    sent = [];
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  CourseWriter writer() => CourseWriter(
    store: store,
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
    library: library,
    settings: settings,
  );

  /// An accepted course with the two decks from planner_test's overview.
  Future<Course> acceptedCourse() async {
    final course = await store.startCourse(
      effort: EffortLevel.balanced,
      systemPrompt: PlannerClient.systemPrompt(DateTime(2026, 10, 6)),
    );
    await store.accept(course.id, overview);
    return (await store.latestCourse())!;
  }

  /// One of your own decks in Spanish, with a card whose answer is [answer].
  Future<void> yourDeckWith(String answer) async {
    final deckId = await library.store.insertDeck(
      name: 'Mine',
      languageCode: 'es-ES',
      createdAt: DateTime(2026),
    );
    await library.store.insertCards(
      deckId: deckId,
      languageCode: 'es-ES',
      origin: CardOrigin.imported,
      cards: [
        NewCardRow(
          promptAudioPath: 'p',
          answerAudioPath: 'a',
          promptText: 'the beer',
          answerText: answer,
        ),
      ],
      createdAt: DateTime(2026),
    );
  }

  test(
    'writes every deck in order, leaving out what you already have',
    () async {
      await yourDeckWith('la cerveza');
      final course = await acceptedCourse();
      replies.addAll([
        deckReply(['hola', 'gracias', 'La cerveza']), // Yours already.
        deckReply(['la cuenta', 'Gracias']), // In the first deck.
      ]);

      await writer().writeAll(course);

      final decks = await store.courseDecks(course.id);
      expect(
        [for (final d in decks) d.status],
        [DeckStatus.written, DeckStatus.written],
      );
      expect(
        [for (final w in await store.words(decks[0].id)) w.answer],
        ['hola', 'gracias'],
      );
      expect(
        [for (final w in await store.words(decks[1].id)) w.answer],
        ['la cuenta'],
      );
      expect([for (final d in decks) d.duplicatesRemoved], [1, 1]);
      expect(
        decks[0].model,
        ClaudeModel.sonnet,
      ); // Balanced writes with Sonnet.
      expect(decks[0].cost, greaterThan(0));

      // What Claude was told: your words in the cached part, the first deck's
      // words for the second deck, and each deck's own details.
      final first = (sent[0]['messages'] as List).single['content'] as List;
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
    final course = await acceptedCourse();
    replies.addAll([
      http.Response('{}', 529), // Busy.
      deckReply(['la cuenta']),
    ]);
    final w = writer();
    await w.writeAll(course);

    var decks = await store.courseDecks(course.id);
    expect(decks[0].status, DeckStatus.failed);
    expect(decks[0].error, contains('busy'));
    // It carried on with the next deck.
    expect(decks[1].status, DeckStatus.written);

    replies.add(deckReply(['hola']));
    await w.rewrite(course, decks[0]);
    decks = await store.courseDecks(course.id);
    expect(decks[0].status, DeckStatus.written);
    expect(decks[0].error, isNull);
  });

  test(
    'a rewrite replaces the deck\'s words and avoids the other decks\'',
    () async {
      final course = await acceptedCourse();
      replies.addAll([
        deckReply(['hola', 'adiós']),
        deckReply(['la cuenta']),
      ]);
      final w = writer();
      await w.writeAll(course);
      var decks = await store.courseDecks(course.id);

      await store.updateDeck(
        decks[0].id,
        targetWords: 10,
        instructions: 'Only greetings.',
      );
      replies.add(deckReply(['buenos días', 'la cuenta'])); // In deck 2.
      await w.rewrite(course, (await store.courseDecks(course.id))[0]);

      decks = await store.courseDecks(course.id);
      expect(
        [for (final w in await store.words(decks[0].id)) w.answer],
        ['buenos días'],
      );
      expect(
        sent.last['messages'].single['content'][1]['text'],
        contains('- la cuenta'),
      );
      expect(
        sent.last['messages'].single['content'][2]['text'],
        contains('About 10 cards'),
      );
      expect(
        sent.last['messages'].single['content'][2]['text'],
        contains('Only greetings.'),
      );
    },
  );

  test('carries on after the app was closed part-way', () async {
    final course = await acceptedCourse();
    final decks = await store.courseDecks(course.id);
    // As if the app closed while writing the first deck.
    await store.setDeckStatus(decks[0].id, DeckStatus.writing);
    replies.addAll([
      deckReply(['hola']),
      deckReply(['la cuenta']),
    ]);
    await writer().writeAll(course);
    expect(
      [for (final d in await store.courseDecks(course.id)) d.status],
      [DeckStatus.written, DeckStatus.written],
    );
  });
}
