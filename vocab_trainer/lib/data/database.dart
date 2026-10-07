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
/// 4: courses; decks in a course, and waiting for their audio; card marks
///    (I know this / Practise this).
/// 5: "to practise" words wait for their deck instead of being reviewed
///    straight away; Claude's guesses no longer mark words known.
const schemaVersion = 5;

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
        await _upgradeToVersion4(db);
        await upgradeToVersion5(db);
      },
      // An existing database from an older app version: apply each step it
      // hasn't had yet. sqflite runs this inside a transaction, so a failed
      // upgrade leaves the old database untouched.
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _upgradeToVersion2(db);
        if (oldVersion < 3) await _upgradeToVersion3(db);
        if (oldVersion < 4) await _upgradeToVersion4(db);
        if (oldVersion < 5) await upgradeToVersion5(db);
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

/// Courses, and what goes with them:
/// - a course: a set of decks to learn in order, with a pace and an end
///   date, shown on Home as one tile;
/// - each deck's course and place in it, and whether it's waiting for its
///   audio (or failed to get it);
/// - each card's mark: I know this (never drilled, counts as learned) or
///   Practise this (its first answer is recorded as Hard).
///
/// A card can now exist before its audio: its audio paths are empty ('')
/// until Generate reads it aloud (VocabCard.hasAudio).
Future<void> _upgradeToVersion4(Database db) async {
  await db.execute('''
    CREATE TABLE courses (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      language_code TEXT NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      on_home INTEGER NOT NULL DEFAULT 1,
      daily_goal REAL,
      end_date TEXT,
      base_date TEXT,
      base_learned INTEGER NOT NULL DEFAULT 0,
      snoozed_until TEXT,
      created_at TEXT NOT NULL
    )''');
  for (final column in [
    'course_id INTEGER REFERENCES courses(id) ON DELETE SET NULL',
    'course_position INTEGER NOT NULL DEFAULT 0',
    // 0, or when it was queued (milliseconds), so decks are made in turn.
    'audio_queued INTEGER NOT NULL DEFAULT 0',
    'audio_error TEXT',
  ]) {
    await db.execute('ALTER TABLE decks ADD COLUMN $column');
  }
  await db.execute('CREATE INDEX decks_course_id ON decks(course_id)');
  for (final column in ['mark TEXT', 'marked_at TEXT']) {
    await db.execute('ALTER TABLE cards ADD COLUMN $column');
  }
}

/// "To practise" reworked (talked through on 2026-10-07):
/// - A "to practise" card no longer gets a Hard answer recorded up front
///   (which put whole decks you hadn't started up for review at once).
///   Those recorded answers go, and the card is new again: it comes up when
///   you learn its deck, and right first time it's learned.
/// - Claude's guesses no longer mark words "I know this": those become "to
///   practise". (A guess was saved with the card, so its mark has the card's
///   own time; a mark you set came later, and stays.)
/// - What counts as learned changed, so every course's progress is counted
///   afresh from today.
@visibleForTesting
Future<void> upgradeToVersion5(Database db) async {
  await db.execute("DELETE FROM reviews WHERE input_method = 'marked'");
  await db.execute('''
    UPDATE cards SET fsrs_state = NULL, fsrs_step = NULL,
      fsrs_stability = NULL, fsrs_difficulty = NULL, fsrs_due = NULL,
      fsrs_last_review = NULL
    WHERE fsrs_due IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM reviews r WHERE r.card_id = cards.id)''');
  await db.execute('''
    UPDATE cards SET mark = 'practise'
    WHERE mark = 'known' AND source = 'ai' AND marked_at = created_at''');
  await db.execute('''
    UPDATE courses SET base_date = ?, base_learned = (
      SELECT COUNT(*) FROM cards c JOIN decks d ON d.id = c.deck_id
      WHERE d.course_id = courses.id
        AND (c.fsrs_due IS NOT NULL OR c.mark = 'known'))''',
      [toDbDate(DateTime.now())]);
}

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
