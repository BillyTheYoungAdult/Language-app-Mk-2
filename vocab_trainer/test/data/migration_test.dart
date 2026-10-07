// Tests the database upgrade from version 1 (step 2) to the latest: the same
// thing that happens on your phone the first time a new version opens an old
// database.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';

void main() {
  late Directory temp;
  late String path;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('migration_test');
    path = p.join(temp.path, 'test.db');
  });

  tearDown(() => temp.delete(recursive: true));

  test('version 1 → 4 adds scheduling (rebuilt from the reviews), Review '
      'inclusion, and courses',
      () async {
    // Build an old, version-1 database with two cards; one has two reviews.
    final old = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 1, onCreate: (db, _) => createSchemaVersion1(db)));
    final deckId = await old.insert('decks', {
      'name': 'Old deck',
      'language_code': 'fr-FR',
      'created_at': '2026-09-30T10:00:00.000Z',
    });
    Future<int> insertCard(int n) => old.insert('cards', {
          'deck_id': deckId,
          'prompt_audio_path': 'p$n',
          'answer_audio_path': 'a$n',
          'language_code': 'fr-FR',
          'source': 'import',
          'created_at': '2026-09-30T10:00:00.000Z',
        });
    final reviewed = await insertCard(1);
    final untouched = await insertCard(2);
    for (final (rating, at) in [
      (3, '2026-09-30T10:05:00.000Z'), // Correct...
      (3, '2026-09-30T10:06:00.000Z'), // ...and correct again: graduates.
    ]) {
      await old.insert('reviews', {
        'card_id': reviewed,
        'rating': rating,
        'reviewed_at': at,
        'input_method': 'button',
      });
    }
    await old.close();

    // Opening it the normal way upgrades it.
    final db = await openAppDatabase(factory: databaseFactoryFfi, path: path);
    final store = CardStore(db);
    final cards = {
      for (final c in await store.cardsInDeck(deckId)) c.id: c,
    };

    final schedule = cards[reviewed]!.schedule!;
    expect(schedule.state, 2); // In review, after two correct answers.
    expect(schedule.lastReview, DateTime.utc(2026, 9, 30, 10, 6));
    expect(schedule.due.isAfter(DateTime.utc(2026, 10, 1)), isTrue);
    expect(cards[untouched]!.isNew, isTrue);
    expect(await store.getSetting('anything'), isNull); // Table exists.
    // Version 3: existing decks start included in Review.
    final deck = (await store.decks()).single;
    expect(deck.inReviewAll, isTrue);
    // Version 4: courses (none yet); the deck in none, with all its audio;
    // no card marked.
    expect(await db.query('courses'), isEmpty);
    expect(deck.courseId, isNull);
    expect(deck.withoutAudio, 0);
    expect(deck.audioQueued, isFalse);
    expect(cards.values.every((c) => c.mark == null), isTrue);
    expect(await db.getVersion(), schemaVersion);
    await db.close();
  });
}
