// Tests stage 3's audio making (against a fake Azure): the queue, Stop,
// a failure, and carrying on after a restart.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/ai/ai_settings.dart';
import 'package:vocab_trainer/ai/audio_maker.dart';
import 'package:vocab_trainer/ai/azure_speech.dart';
import 'package:vocab_trainer/ai/background_work.dart';
import 'package:vocab_trainer/ai/claude_api.dart';
import 'package:vocab_trainer/ai/planner/course_audio.dart';
import 'package:vocab_trainer/ai/planner/effort.dart';
import 'package:vocab_trainer/ai/planner/planner_client.dart';
import 'package:vocab_trainer/ai/planner/planner_store.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/deck_library.dart';
import 'package:vocab_trainer/import/audio_check.dart';

import 'planner_test.dart' show overview;

class _AllPlayable implements AudioChecker {
  @override
  Future<Set<String>> unplayable(List<String> paths) async => {};
}

/// Remembers what the notification was told.
class _Work implements BackgroundWork {
  final calls = <String>[];

  @override
  Future<void> start(String text) async => calls.add('start');

  @override
  Future<void> update(String text) async => calls.add('update: $text');

  @override
  Future<void> stop() async => calls.add('stop');
}

void main() {
  late Directory temp;
  late Database db;
  late PlannerStore store;
  late DeckLibrary library;
  late AiSettings settings;
  late _Work work;

  /// What the fake Azure does with a text-to-speech request (returns the
  /// response). Clips are three bytes.
  late Future<http.Response> Function(http.Request) speak;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('course_audio_test');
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
    work = _Work();
    speak = (_) async => http.Response.bytes([1, 2, 3], 200);
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  late CourseAudio audio;
  var decksMade = 0;

  CourseAudio make() {
    decksMade = 0;
    final azure = AzureSpeech(
      key: 'k',
      region: 'uksouth',
      wait: (_) async {},
      client: MockClient((r) async {
        if (r.url.path.endsWith('/voices/list')) {
          return http.Response(
            jsonEncode([
              {'ShortName': 'es-ES-ElviraNeural', 'Locale': 'es-ES'},
              {'ShortName': 'en-GB-SoniaNeural', 'Locale': 'en-GB'},
            ]),
            200,
          );
        }
        return speak(r);
      }),
    );
    return audio = CourseAudio(
      store: store,
      maker: AudioMaker(azure, library),
      settings: settings,
      work: work,
      onDeckMade: () => decksMade++,
    );
  }

  /// An accepted course whose two decks have their words written.
  Future<Course> writtenCourse() async {
    final course = await store.startCourse(
      effort: EffortLevel.balanced,
      systemPrompt: PlannerClient.systemPrompt(DateTime(2026, 10, 6)),
    );
    await store.accept(course.id, overview);
    final decks = await store.courseDecks(course.id);
    for (final (deck, answers) in [
      (decks[0], ['hola', 'gracias']),
      (decks[1], ['la cuenta']),
    ]) {
      await store.saveDeckWords(
        deck.id,
        [
          for (final a in answers)
            WordDraft(prompt: 'en: $a', answer: a, kind: 'word', guess: 'new'),
        ],
        model: null,
        usage: const ClaudeUsage(),
        duplicatesRemoved: 0,
      );
    }
    return (await store.course(course.id))!;
  }

  test('Generate all makes each deck in turn and links it', () async {
    final course = await writtenCourse();
    make();
    await audio.generate(await store.courseDecks(course.id));

    final decks = await store.courseDecks(course.id);
    expect(
      [for (final d in decks) d.status],
      [DeckStatus.ready, DeckStatus.ready],
    );
    expect(decksMade, 2);
    final cards = await library.store.cardsInDeck(decks[0].deckId!);
    expect([for (final c in cards) c.answerText], ['hola', 'gracias']);
    expect((await library.store.decks()).map((d) => d.name).toSet(), {
      'Survival basics',
      'Eating out',
    });
    // The notification came and went.
    expect(work.calls.first, 'start');
    expect(work.calls, contains('update: Survival basics (1 more after this)'));
    expect(work.calls.last, 'stop');
    expect(audio.running, isFalse);
  });

  test('Stop: nothing half made is kept, and the queue empties', () async {
    final course = await writtenCourse();
    make();
    var clips = 0;
    speak = (_) async {
      // Stop pressed after the first clip.
      if (++clips == 1) await audio.stop();
      return http.Response.bytes([1, 2, 3], 200);
    };
    await audio.generate(await store.courseDecks(course.id));

    final decks = await store.courseDecks(course.id);
    expect(
      [for (final d in decks) d.status],
      [DeckStatus.written, DeckStatus.written],
    );
    expect(await library.store.decks(), isEmpty);
    expect(decksMade, 0);
    expect(work.calls.last, 'stop');
  });

  test('a deck that fails says why; the next one still gets made', () async {
    final course = await writtenCourse();
    make();
    var requests = 0;
    speak = (_) async {
      // The first deck's first clip: Azure refuses.
      if (++requests == 1) return http.Response('', 403);
      return http.Response.bytes([1, 2, 3], 200);
    };
    await audio.generate(await store.courseDecks(course.id));

    final decks = await store.courseDecks(course.id);
    expect(decks[0].status, DeckStatus.audioFailed);
    expect(decks[0].error, contains('didn\'t accept the key'));
    expect(decks[1].status, DeckStatus.ready);
    // A failed deck can be tried again.
    expect(decks[0].canMakeAudio, isTrue);
  });

  test('carries on after the app was closed part-way', () async {
    final course = await writtenCourse();
    final decks = await store.courseDecks(course.id);
    await store.queueAudio([decks[0].id, decks[1].id]);
    await store.setDeckStatus(decks[0].id, DeckStatus.makingAudio);

    make();
    await audio.resume();

    expect(
      [for (final d in await store.courseDecks(course.id)) d.status],
      [DeckStatus.ready, DeckStatus.ready],
    );
  });

  test('a deck with no words left can\'t have audio', () async {
    final course = await writtenCourse();
    final second = (await store.courseDecks(course.id))[1];
    await store.removeWord((await store.words(second.id)).single.id);
    final emptied = (await store.courseDecks(course.id))[1];
    expect(emptied.canMakeAudio, isFalse);

    make();
    await audio.generate([emptied]);
    expect((await store.courseDecks(course.id))[1].status, DeckStatus.written);
  });
}
