// Opens the SQLite database and creates the tables.
//
// sqflite is the Flutter equivalent of Python's sqlite3 module: you write SQL
// as strings and get rows back as maps (like sqlite3.Row).

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Bump this when the tables change, and add the change to [_upgrade].
/// Step 5 (FSRS scheduling) will be the first upgrade.
const schemaVersion = 1;

/// Opens (creating if needed) the app's database.
///
/// [factory] and [path] are only passed by tests, which use an in-memory
/// SQLite that runs on the laptop. The app uses the defaults.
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
      onCreate: _create,
      onUpgrade: _upgrade,
    ),
  );
}

/// Runs once, the first time the app opens the database.
Future<void> _create(Database db, int version) async {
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
  // One row per graded attempt. Empty until grading arrives in step 4.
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

/// Runs when an existing database is older than [schemaVersion]. Each future
/// version adds an `if (oldVersion < N)` block, so a phone several versions
/// behind applies every change in order.
Future<void> _upgrade(Database db, int oldVersion, int newVersion) async {}
