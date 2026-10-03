// Opens the SQLite database and creates or upgrades the tables.
//
// sqflite is the Flutter equivalent of Python's sqlite3 module: you write SQL
// as strings and get rows back as maps (like sqlite3.Row).

import 'package:flutter/foundation.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../scheduling/card_scheduler.dart';
import 'models.dart';

/// Bump this when the tables change, and add an upgrade step below.
///
/// 1: decks, cards, reviews (step 2).
/// 2: FSRS columns on cards, and a settings table (step 5).
/// 3: decks.in_review_all, to leave a deck out of "Review".
const schemaVersion = 3;

/// Opens (creating or upgrading if needed) the app's database.
///
/// [factory] and [path] are only passed by tests, which use SQLite running on
/// the laptop. The app uses the defaults.
Future<Database> openAppDatabase({
  DatabaseFactory? factory,
  String? path,
}) async {
  final dbFactory = factory ?? databaseFactory;
  final dbPath =
      path ?? p.join(await dbFactory.getDatabasesPath(), 'vocab_trainer.db');
  return dbFactory.openDatabase(
    dbPath,
    options: OpenDatabaseOptions(
      version: schemaVersion,
      // SQLite ignores REFERENCES (foreign keys) unless this is switched on
      // for every connection. With it on, deleting a deck deletes its cards.
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      // A brand-new database is built the same way an old one is upgraded:
      // version 1's tables, then every upgrade step in order. That way both
      // paths always end up with identical tables.
      onCreate: (db, version) async {
        await createSchemaVersion1(db);
        await _upgradeToVersion2(db);
        await _upgradeToVersion3(db);
      },
      // An existing database from an older app version: apply each step it
      // hasn't had yet. sqflite runs this inside a transaction, so a failed
      // upgrade leaves the old database untouched.
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _upgradeToVersion2(db);
        if (oldVersion < 3) await _upgradeToVersion3(db);
      },
    ),
  );
}

/// The original tables (step 2). Public only so the migration test can build
/// an old-style database to upgrade.
@visibleForTesting
Future<void> createSchemaVersion1(Database db) async {
  // Times are stored as ISO-8601 text in UTC, e.g. 2026-10-01T12:00:00.000Z,
  // which sorts correctly as text.
  await db.execute('''
    CREATE TABLE decks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      language_code TEXT NOT NULL,
      created_at TEXT NOT NULL
    )''');
  await db.execute('''
    CREATE TABLE cards (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      deck_id INTEGER NOT NULL REFERENCES decks(id) ON DELETE CASCADE,
      prompt_audio_path TEXT NOT NULL,
      answer_audio_path TEXT NOT NULL,
      prompt_text TEXT,
      answer_text TEXT,
      language_code TEXT NOT NULL,
      source TEXT NOT NULL CHECK (source IN ('import', 'recorded', 'ai')),
      created_at TEXT NOT NULL
    )''');
  await db.execute('CREATE INDEX cards_deck_id ON cards(deck_id)');
  // One row per graded attempt.
  await db.execute('''
    CREATE TABLE reviews (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      card_id INTEGER NOT NULL REFERENCES cards(id) ON DELETE CASCADE,
      rating INTEGER NOT NULL,
      reviewed_at TEXT NOT NULL,
      input_method TEXT NOT NULL,
      ai_score REAL
    )''');
  await db.execute('CREATE INDEX reviews_card_id ON reviews(card_id)');
}

/// Step 5: FSRS scheduling columns on cards, and a settings table.
Future<void> _upgradeToVersion2(Database db) async {
  // A new card has all of these NULL until its first review.
  for (final column in [
    'fsrs_state INTEGER',
    'fsrs_step INTEGER',
    'fsrs_stability REAL',
    'fsrs_difficulty REAL',
    'fsrs_due TEXT',
    'fsrs_last_review TEXT',
  ]) {
    await db.execute('ALTER TABLE cards ADD COLUMN $column');
  }
  await db.execute('CREATE INDEX cards_fsrs_due ON cards(fsrs_due)');
  await db.execute(
      'CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
  await _rebuildSchedulesFromReviews(db);
}

/// Whether a deck is part of "Review" (1) or left out of it (0). Existing
/// decks start included.
Future<void> _upgradeToVersion3(Database db) => db.execute(
    'ALTER TABLE decks ADD COLUMN in_review_all INTEGER NOT NULL DEFAULT 1');

/// Replays every logged review through FSRS, in order, to work out each
/// card's schedule. This is why CLAUDE.md says to log every review from day
/// one: the review log is the history, and schedules can always be rebuilt
/// from it.
Future<void> _rebuildSchedulesFromReviews(Database db) async {
  final scheduler = CardScheduler(enableFuzzing: false);
  final reviews =
      await db.query('reviews', orderBy: 'card_id, reviewed_at, id');
  final schedules = <int, CardSchedule>{};
  for (final review in reviews) {
    final cardId = review['card_id'] as int;
    schedules[cardId] = scheduler.review(
      cardId: cardId,
      current: schedules[cardId],
      rating: Rating.fromValue(review['rating'] as int),
      at: DateTime.parse(review['reviewed_at'] as String),
    );
  }
  for (final MapEntry(key: cardId, value: schedule) in schedules.entries) {
    await db.update('cards', schedule.toColumns(),
        where: 'id = ?', whereArgs: [cardId]);
  }
}
