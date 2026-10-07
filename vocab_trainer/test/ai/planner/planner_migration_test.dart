// The planner's upgrade to version 4, as it happens on your phone the first
// time this version opens: an accepted course becomes a real course (on Home
// if it was), its decks become real decks in order (a deck that had no audio
// yet becomes text-only cards, with Claude's guesses as marks), and the
// planner's own word list goes. A course still being planned is left alone.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/ai/planner/course_overview.dart';
import 'package:vocab_trainer/ai/planner/planner_store.dart';
import 'package:vocab_trainer/data/models.dart';

import '../../helpers/core_harness.dart';
import 'planner_test.dart' show overview;

void main() {
  late CoreHarness h;
  setUp(() async => h = await CoreHarness.open());
  tearDown(() => h.close());

  /// The planner's tables as version 3 left them.
  Future<void> version3() async {
    final db = h.db;
    await db.execute('''
      CREATE TABLE ai_courses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        status TEXT NOT NULL,
        effort TEXT NOT NULL,
        system_prompt TEXT NOT NULL,
        overview_json TEXT,
        created_at TEXT NOT NULL,
        on_home INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE ai_course_messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        course_id INTEGER NOT NULL REFERENCES ai_courses(id) ON DELETE CASCADE,
        role TEXT NOT NULL,
        kind TEXT NOT NULL,
        content_json TEXT NOT NULL,
        text TEXT NOT NULL,
        model TEXT,
        input_tokens INTEGER NOT NULL DEFAULT 0,
        output_tokens INTEGER NOT NULL DEFAULT 0,
        cache_read_tokens INTEGER NOT NULL DEFAULT 0,
        cache_write_tokens INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE ai_course_decks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        course_id INTEGER NOT NULL REFERENCES ai_courses(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        title TEXT NOT NULL,
        topic TEXT NOT NULL,
        target_words INTEGER NOT NULL,
        mix TEXT NOT NULL,
        instructions TEXT NOT NULL,
        status TEXT NOT NULL,
        deck_id INTEGER REFERENCES decks(id) ON DELETE SET NULL,
        error TEXT,
        model TEXT,
        input_tokens INTEGER NOT NULL DEFAULT 0,
        output_tokens INTEGER NOT NULL DEFAULT 0,
        cache_read_tokens INTEGER NOT NULL DEFAULT 0,
        cache_write_tokens INTEGER NOT NULL DEFAULT 0,
        duplicates_removed INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE ai_course_words (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        course_deck_id INTEGER NOT NULL
          REFERENCES ai_course_decks(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        prompt TEXT NOT NULL,
        answer TEXT NOT NULL,
        kind TEXT NOT NULL,
        guess TEXT NOT NULL
      )''');
    await h.store.setSetting('ai_planner_schema_version', '3');
  }

  test('an accepted course moves into the core app', () async {
    await version3();
    final db = h.db;
    // An overview from before the brief existed.
    final oldJson = jsonEncode(overview.toJson()..remove('brief'));
    final planning = await db.insert('ai_courses', {
      'status': 'planning',
      'effort': 'balanced',
      'system_prompt': 'plan',
      'created_at': '2026-10-05T10:00:00.000Z',
    });
    final accepted = await db.insert('ai_courses', {
      'status': 'accepted',
      'effort': 'balanced',
      'system_prompt': 'plan',
      'overview_json': oldJson,
      'created_at': '2026-10-06T10:00:00.000Z',
      'on_home': 1,
    });
    // Deck 1 had its audio made: a real deck, with one card answered.
    final real = await h.deck('Survival basics', ['hola', 'gracias'],
        withAudio: true);
    final hola = (await h.store.cardsInDeck(real)).first;
    await db.update('cards', {'fsrs_due': '2026-10-08T10:00:00.000Z',
        'fsrs_state': 2}, where: 'id = ?', whereArgs: [hola.id]);
    Future<int> plannedDeck(int position, String title, String status,
            {int? deckId}) =>
        db.insert('ai_course_decks', {
          'course_id': accepted,
          'position': position,
          'title': title,
          'topic': title,
          'target_words': 10,
          'mix': 'words',
          'instructions': 'Do $title.',
          'status': status,
          'deck_id': deckId,
        });
    await plannedDeck(0, 'Survival basics', 'ready', deckId: real);
    // Deck 2: words written, no audio yet.
    final written = await plannedDeck(1, 'Eating out', 'written');
    for (final (i, (answer, guess)) in [
      ('la cuenta', 'known'),
      ('el menú', 'rusty'),
      ('la mesa', 'new'),
    ].indexed) {
      await db.insert('ai_course_words', {
        'course_deck_id': written,
        'position': i,
        'prompt': 'en: $answer',
        'answer': answer,
        'kind': 'word',
        'guess': guess,
      });
    }
    // Deck 3: not written yet.
    await plannedDeck(2, 'Getting around', 'planned');

    final store = await PlannerStore.open(db, now: DateTime(2026, 10, 7));

    // The real course, on Home as it was.
    final course = (await h.courses.courses()).single;
    expect(course.title, overview.title);
    expect(course.languageCode, 'es-ES');
    expect(course.description, overview.description);
    expect(course.onHome, isTrue);
    expect(course.dailyGoal, 15); // 105 a week.
    expect(course.baseDate, DateTime(2026, 10, 7));
    // "hola" answered (Claude's guesses are only ever "to practise" now).
    expect(course.baseLearned, 1);

    final decks = await h.courses.decks(course.id);
    expect([for (final d in decks) d.name], [
      'Survival basics',
      'Eating out',
      'Getting around',
    ]);
    expect(decks[0].id, real);
    expect([for (final d in decks) d.cardCount], [2, 3, 0]);
    expect([for (final d in decks) d.withoutAudio], [0, 3, 0]);
    final eating = await h.store.cardsInDeck(decks[1].id);
    expect([for (final c in eating) c.mark], [
      CardMark.practise,
      CardMark.practise,
      null,
    ]);
    expect(eating.first.origin, CardOrigin.ai);

    // The planner's side: linked, with a brief now, and statuses only about
    // writing.
    final planned = (await store.courseFor(course.id))!;
    expect(planned.id, accepted);
    expect(planned.overview!.brief, overview.description);
    expect(
      [for (final d in await store.courseDecks(accepted)) d.status],
      [DeckStatus.written, DeckStatus.written, DeckStatus.planned],
    );
    // On Home, so not in the planner; the one being planned is.
    expect([for (final c in await store.plannerCourses()) c.id], [planning]);
    // The planner's word list is gone.
    expect(
      await db.query('sqlite_master',
          where: 'name = ?', whereArgs: ['ai_course_words']),
      isEmpty,
    );

    // Opening again doesn't do it twice.
    await PlannerStore.open(db);
    expect(await h.courses.courses(), hasLength(1));
    expect(CourseOverview.decode(oldJson).brief, overview.description);
  });
}
