// Where the course planner keeps its courses, chats and planned decks: three
// tables of its own (names starting `ai_`) in the app's database, created and
// upgraded here by the AI add-on, so the plain app's database never has them.
// See COURSE_PLANNER.md, "Data".

import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../data/models.dart' show toDbTime;
import '../claude_api.dart';
import 'course_overview.dart';
import 'effort.dart';

enum CourseStatus { planning, accepted }

class Course {
  const Course({
    required this.id,
    required this.status,
    required this.effort,
    required this.systemPrompt,
    required this.createdAt,
    this.overview,
    this.onHome = false,
  });

  final int id;
  final CourseStatus status;
  final EffortLevel effort;

  /// The chat's instructions to Claude, written once when the course is
  /// started and never changed: current models reject a conversation whose
  /// system prompt changes partway through.
  final String systemPrompt;
  final DateTime createdAt;

  /// The latest overview, once there is one.
  final CourseOverview? overview;

  /// Whether "Add to Home screen" has been pressed.
  final bool onHome;
}

/// What a message is, for showing it: an ordinary chat turn, your request
/// for an overview, or Claude's overview.
enum MessageKind { chat, overviewRequest, overview }

class PlannerMessage {
  const PlannerMessage({
    required this.id,
    required this.role,
    required this.kind,
    required this.content,
    required this.text,
    this.model,
    this.usage = const ClaudeUsage(),
  });

  final int id;

  /// `user` or `assistant`.
  final String role;
  final MessageKind kind;

  /// Exactly as sent (yours: a string) or received (Claude's: a list of
  /// content blocks, hidden thinking included). Sent back unchanged on
  /// every later turn.
  final Object content;

  /// What's shown on screen.
  final String text;

  /// For Claude's turns: the model that answered and what it used.
  final ClaudeModel? model;
  final ClaudeUsage usage;

  /// What this turn cost, in US dollars (0 for yours).
  double get cost => model == null ? 0 : usage.cost(model!);

  /// As the Messages API wants it.
  Map<String, Object> toApi() => {'role': role, 'content': content};
}

/// Where an accepted course's deck has got to (stage 2: its words; stage 3
/// will add its audio).
enum DeckStatus {
  /// Waiting for its words to be written.
  planned,
  writing,

  /// Words written (text only).
  written,

  /// Claude couldn't write it; see [CourseDeck.error].
  failed,

  /// Waiting for its audio (Generate / Generate all).
  audioQueued,
  makingAudio,

  /// Audio made: it's a real deck now ([CourseDeck.deckId]).
  ready,

  /// The audio couldn't be made; see [CourseDeck.error].
  audioFailed;

  /// Its words are written (whatever has happened to its audio since).
  bool get hasWords => switch (this) {
    planned || writing || failed => false,
    _ => true,
  };

  /// Its words can be edited (no audio made or being made).
  bool get editable => this == written || this == failed;

  /// Its words are written and it can have audio made.
  bool get canMakeAudio => this == written || this == audioFailed;
}

/// A word Claude wrote for a deck, before it's saved.
class WordDraft {
  const WordDraft({
    required this.prompt,
    required this.answer,
    required this.kind,
    required this.guess,
  });

  /// In your language.
  final String prompt;

  /// In the language you're learning.
  final String answer;

  /// `word` or `phrase`.
  final String kind;

  /// Claude's guess at whether you know it already: `new`, `rusty` or
  /// `known` (used by stage 4's Know / Practise / Don't know).
  final String guess;
}

/// A saved word in a course's deck.
class CourseWord extends WordDraft {
  const CourseWord({
    required this.id,
    required super.prompt,
    required super.answer,
    required super.kind,
    required super.guess,
  });

  final int id;
}

/// One deck of an accepted course.
class CourseDeck {
  const CourseDeck({
    required this.id,
    required this.courseId,
    required this.position,
    required this.title,
    required this.topic,
    required this.targetWords,
    required this.mix,
    required this.instructions,
    required this.status,
    required this.wordCount,
    this.deckId,
    this.error,
    this.model,
    this.usage = const ClaudeUsage(),
    this.duplicatesRemoved = 0,
  });

  final int id;
  final int courseId;

  /// 0 for the first deck to learn.
  final int position;
  final String title;
  final String topic;
  final int targetWords;
  final String mix;

  /// What the deck should include and avoid (editable).
  final String instructions;
  final DeckStatus status;

  /// How many words it has now.
  final int wordCount;

  /// The real deck (with audio), once made.
  final int? deckId;

  /// Why writing it failed, if it did.
  final String? error;

  /// The model that wrote it, and what that used.
  final ClaudeModel? model;
  final ClaudeUsage usage;

  /// Words Claude wrote that were already in your collection or an earlier
  /// deck, and so were left out.
  final int duplicatesRemoved;

  /// What writing it cost, in US dollars.
  double get cost => model == null ? 0 : usage.cost(model!);

  /// It can have its audio made: words written, no audio yet, and at least
  /// one word left.
  bool get canMakeAudio => status.canMakeAudio && wordCount > 0;
}

class PlannerStore {
  PlannerStore._(this._db);

  final Database _db;

  /// Bump when the tables below change, and add the upgrade to [open].
  static const _version = 3;
  static const _versionKey = 'ai_planner_schema_version';

  /// Opens the store, creating its tables the first time.
  static Future<PlannerStore> open(Database db) async {
    final rows = await db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [_versionKey],
    );
    final version = int.tryParse('${rows.firstOrNull?['value'] ?? ''}') ?? 0;
    if (version < 1) {
      await db.transaction((txn) async {
        await txn.execute('''
          CREATE TABLE ai_courses (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            status TEXT NOT NULL,
            effort TEXT NOT NULL,
            system_prompt TEXT NOT NULL,
            overview_json TEXT,
            created_at TEXT NOT NULL
          )''');
        await txn.execute('''
          CREATE TABLE ai_course_messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            course_id INTEGER NOT NULL
              REFERENCES ai_courses(id) ON DELETE CASCADE,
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
        await txn.execute('''
          CREATE TABLE ai_course_decks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            course_id INTEGER NOT NULL
              REFERENCES ai_courses(id) ON DELETE CASCADE,
            position INTEGER NOT NULL,
            title TEXT NOT NULL,
            topic TEXT NOT NULL,
            target_words INTEGER NOT NULL,
            mix TEXT NOT NULL,
            instructions TEXT NOT NULL,
            status TEXT NOT NULL,
            deck_id INTEGER REFERENCES decks(id) ON DELETE SET NULL
          )''');
      });
    }
    if (version < 2) {
      // Stage 2: each planned deck's words (text only until its audio is
      // made), and what writing each deck cost.
      await db.transaction((txn) async {
        for (final column in [
          'error TEXT',
          'model TEXT',
          'input_tokens INTEGER NOT NULL DEFAULT 0',
          'output_tokens INTEGER NOT NULL DEFAULT 0',
          'cache_read_tokens INTEGER NOT NULL DEFAULT 0',
          'cache_write_tokens INTEGER NOT NULL DEFAULT 0',
          'duplicates_removed INTEGER NOT NULL DEFAULT 0',
        ]) {
          await txn.execute('ALTER TABLE ai_course_decks ADD COLUMN $column');
        }
        await txn.execute('''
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
      });
    }
    if (version < 3) {
      // Stage 3: is the course on the Home screen.
      await db.execute(
        'ALTER TABLE ai_courses ADD COLUMN on_home INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (version < _version) {
      await db.insert('settings', {
        'key': _versionKey,
        'value': '$_version',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    return PlannerStore._(db);
  }

  /// The course started most recently, or null if there are none yet.
  Future<Course?> latestCourse() async {
    final rows = await _db.query('ai_courses', orderBy: 'id DESC', limit: 1);
    return rows.isEmpty ? null : _course(rows.single);
  }

  Future<Course> startCourse({
    required EffortLevel effort,
    required String systemPrompt,
  }) async {
    final id = await _db.insert('ai_courses', {
      'status': CourseStatus.planning.name,
      'effort': effort.name,
      'system_prompt': systemPrompt,
      'created_at': toDbTime(DateTime.now()),
    });
    return (await _courseById(id))!;
  }

  Future<void> setEffort(int courseId, EffortLevel effort) => _db.update(
    'ai_courses',
    {'effort': effort.name},
    where: 'id = ?',
    whereArgs: [courseId],
  );

  /// Keeps Claude's latest overview with the course.
  Future<void> saveOverview(int courseId, CourseOverview overview) =>
      _db.update(
        'ai_courses',
        {'overview_json': overview.encode()},
        where: 'id = ?',
        whereArgs: [courseId],
      );

  /// "Accept": the course's plan is settled, and its decks are listed (to
  /// be written in stage 2).
  Future<void> accept(int courseId, CourseOverview overview) =>
      _db.transaction((txn) async {
        await txn.update(
          'ai_courses',
          {
            'status': CourseStatus.accepted.name,
            'overview_json': overview.encode(),
          },
          where: 'id = ?',
          whereArgs: [courseId],
        );
        await txn.delete(
          'ai_course_decks',
          where: 'course_id = ?',
          whereArgs: [courseId],
        );
        for (final (i, deck) in overview.decks.indexed) {
          await txn.insert('ai_course_decks', {
            'course_id': courseId,
            'position': i,
            'title': deck.title,
            'topic': deck.topic,
            'target_words': deck.targetWords,
            'mix': deck.mix,
            'instructions': deck.instructions,
            'status': 'planned',
          });
        }
      });

  /// How many decks a course has listed (after Accept).
  Future<int> deckCount(int courseId) async =>
      Sqflite.firstIntValue(
        await _db.rawQuery(
          'SELECT COUNT(*) FROM ai_course_decks WHERE course_id = ?',
          [courseId],
        ),
      ) ??
      0;

  /// An accepted course's decks, first to learn first, with how many words
  /// each has.
  Future<List<CourseDeck>> courseDecks(int courseId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT d.*, COUNT(w.id) AS word_count
      FROM ai_course_decks d
      LEFT JOIN ai_course_words w ON w.course_deck_id = d.id
      WHERE d.course_id = ?
      GROUP BY d.id
      ORDER BY d.position''',
      [courseId],
    );
    return [for (final row in rows) _courseDeck(row)];
  }

  Future<CourseDeck> courseDeck(int id) async {
    final rows = await _db.rawQuery(
      '''
      SELECT d.*, COUNT(w.id) AS word_count
      FROM ai_course_decks d
      LEFT JOIN ai_course_words w ON w.course_deck_id = d.id
      WHERE d.id = ?
      GROUP BY d.id''',
      [id],
    );
    return _courseDeck(rows.single);
  }

  /// A deck's words, in the order Claude wrote them.
  Future<List<CourseWord>> words(int courseDeckId) async {
    final rows = await _db.query(
      'ai_course_words',
      where: 'course_deck_id = ?',
      whereArgs: [courseDeckId],
      orderBy: 'position',
    );
    return [
      for (final row in rows)
        CourseWord(
          id: row['id'] as int,
          prompt: row['prompt'] as String,
          answer: row['answer'] as String,
          kind: row['kind'] as String,
          guess: row['guess'] as String,
        ),
    ];
  }

  /// The answers of every word in a course's decks, except [exceptDeckId]'s
  /// (for checking a rewritten deck against all the others).
  Future<List<String>> courseAnswers(int courseId, {int? exceptDeckId}) async {
    final rows = await _db.rawQuery(
      '''
      SELECT w.answer FROM ai_course_words w
      JOIN ai_course_decks d ON d.id = w.course_deck_id
      WHERE d.course_id = ? AND d.id != ?''',
      [courseId, exceptDeckId ?? -1],
    );
    return [for (final row in rows) row['answer'] as String];
  }

  Future<void> setDeckStatus(
    int courseDeckId,
    DeckStatus status, {
    String? error,
  }) => _db.update(
    'ai_course_decks',
    {'status': status.name, 'error': error},
    where: 'id = ?',
    whereArgs: [courseDeckId],
  );

  /// Replaces a deck's words with [words] (all at once, so a deck is never
  /// half old, half new) and marks it written.
  Future<void> saveDeckWords(
    int courseDeckId,
    List<WordDraft> words, {
    required ClaudeModel? model,
    required ClaudeUsage usage,
    required int duplicatesRemoved,
  }) => _db.transaction((txn) async {
    await txn.delete(
      'ai_course_words',
      where: 'course_deck_id = ?',
      whereArgs: [courseDeckId],
    );
    for (final (i, word) in words.indexed) {
      await txn.insert('ai_course_words', {
        'course_deck_id': courseDeckId,
        'position': i,
        'prompt': word.prompt,
        'answer': word.answer,
        'kind': word.kind,
        'guess': word.guess,
      });
    }
    await txn.update(
      'ai_course_decks',
      {
        'status': DeckStatus.written.name,
        'error': null,
        'model': model?.id,
        'input_tokens': usage.inputTokens,
        'output_tokens': usage.outputTokens,
        'cache_read_tokens': usage.cacheReadTokens,
        'cache_write_tokens': usage.cacheWriteTokens,
        'duplicates_removed': duplicatesRemoved,
      },
      where: 'id = ?',
      whereArgs: [courseDeckId],
    );
  });

  /// The ✕ on a word.
  Future<void> removeWord(int wordId) =>
      _db.delete('ai_course_words', where: 'id = ?', whereArgs: [wordId]);

  /// Every accepted course, oldest first.
  Future<List<Course>> acceptedCourses() async {
    final rows = await _db.query(
      'ai_courses',
      where: 'status = ?',
      whereArgs: [CourseStatus.accepted.name],
      orderBy: 'id',
    );
    return [for (final row in rows) _course(row)];
  }

  Future<Course?> course(int id) => _courseById(id);

  /// "Add to Home screen".
  Future<void> putOnHome(int courseId) => _db.update(
    'ai_courses',
    {'on_home': 1},
    where: 'id = ?',
    whereArgs: [courseId],
  );

  /// Generate / Generate all: these decks wait for their audio.
  Future<void> queueAudio(Iterable<int> courseDeckIds) =>
      _db.transaction((txn) async {
        for (final id in courseDeckIds) {
          await txn.update(
            'ai_course_decks',
            {'status': DeckStatus.audioQueued.name, 'error': null},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      });

  /// The next deck waiting for audio (any course; the order you queued
  /// courses, then first to learn), or null. A deck left "making audio"
  /// when the app closed counts as waiting.
  Future<CourseDeck?> nextForAudio() async {
    final rows = await _db.rawQuery(
      '''
      SELECT d.*, COUNT(w.id) AS word_count
      FROM ai_course_decks d
      LEFT JOIN ai_course_words w ON w.course_deck_id = d.id
      WHERE d.status IN (?, ?)
      GROUP BY d.id
      ORDER BY d.course_id, d.position
      LIMIT 1''',
      [DeckStatus.makingAudio.name, DeckStatus.audioQueued.name],
    );
    return rows.isEmpty ? null : _courseDeck(rows.single);
  }

  /// How many decks are waiting for audio, or having it made.
  Future<int> audioWaiting() async =>
      Sqflite.firstIntValue(
        await _db.rawQuery(
          'SELECT COUNT(*) FROM ai_course_decks WHERE status IN (?, ?)',
          [DeckStatus.makingAudio.name, DeckStatus.audioQueued.name],
        ),
      ) ??
      0;

  /// "Stop generating": everything waiting goes back to just its words.
  Future<void> unqueueAudio() => _db.update(
    'ai_course_decks',
    {'status': DeckStatus.written.name},
    where: 'status IN (?, ?)',
    whereArgs: [DeckStatus.makingAudio.name, DeckStatus.audioQueued.name],
  );

  /// A deck's audio is made: it's the real deck [deckId] now.
  Future<void> linkDeck(int courseDeckId, int deckId) => _db.update(
    'ai_course_decks',
    {'status': DeckStatus.ready.name, 'deck_id': deckId, 'error': null},
    where: 'id = ?',
    whereArgs: [courseDeckId],
  );

  /// "Edit deck": a new word count or instructions (rewrite to apply).
  Future<void> updateDeck(
    int courseDeckId, {
    required int targetWords,
    required String instructions,
  }) => _db.update(
    'ai_course_decks',
    {'target_words': targetWords, 'instructions': instructions},
    where: 'id = ?',
    whereArgs: [courseDeckId],
  );

  /// The course's chat, oldest first.
  Future<List<PlannerMessage>> messages(int courseId) async {
    final rows = await _db.query(
      'ai_course_messages',
      where: 'course_id = ?',
      whereArgs: [courseId],
      orderBy: 'id',
    );
    return [for (final row in rows) _message(row)];
  }

  /// Adds a turn to the end of the chat (the only way it ever changes:
  /// see [Course.systemPrompt]).
  Future<PlannerMessage> addMessage({
    required int courseId,
    required String role,
    required MessageKind kind,
    required Object content,
    required String text,
    ClaudeModel? model,
    ClaudeUsage usage = const ClaudeUsage(),
  }) async {
    final id = await _db.insert('ai_course_messages', {
      'course_id': courseId,
      'role': role,
      'kind': kind.name,
      'content_json': jsonEncode(content),
      'text': text,
      'model': model?.id,
      'input_tokens': usage.inputTokens,
      'output_tokens': usage.outputTokens,
      'cache_read_tokens': usage.cacheReadTokens,
      'cache_write_tokens': usage.cacheWriteTokens,
      'created_at': toDbTime(DateTime.now()),
    });
    return PlannerMessage(
      id: id,
      role: role,
      kind: kind,
      content: content,
      text: text,
      model: model,
      usage: usage,
    );
  }

  /// Takes back your last message when Claude couldn't answer it, so the
  /// chat never has two of your turns in a row. Only ever the very last
  /// turn, which nothing after it depends on.
  Future<void> removeUnanswered(PlannerMessage message) => _db.delete(
    'ai_course_messages',
    where: 'id = ? AND role = ?',
    whereArgs: [message.id, 'user'],
  );

  Future<Course?> _courseById(int id) async {
    final rows = await _db.query(
      'ai_courses',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : _course(rows.single);
  }

  static Course _course(Map<String, Object?> row) {
    final overview = row['overview_json'] as String?;
    return Course(
      id: row['id'] as int,
      status: CourseStatus.values.byName(row['status'] as String),
      effort: EffortLevel.byName(row['effort'] as String?),
      systemPrompt: row['system_prompt'] as String,
      createdAt: DateTime.parse(row['created_at'] as String),
      overview: overview == null ? null : CourseOverview.decode(overview),
      onHome: row['on_home'] == 1,
    );
  }

  static CourseDeck _courseDeck(Map<String, Object?> row) {
    final model = row['model'] as String?;
    final deckId = row['deck_id'] as int?;
    var status = DeckStatus.values.byName(row['status'] as String);
    // Its deck was deleted from Home: back to needing audio.
    if (status == DeckStatus.ready && deckId == null) {
      status = DeckStatus.written;
    }
    return CourseDeck(
      id: row['id'] as int,
      courseId: row['course_id'] as int,
      position: row['position'] as int,
      title: row['title'] as String,
      topic: row['topic'] as String,
      targetWords: row['target_words'] as int,
      mix: row['mix'] as String,
      instructions: row['instructions'] as String,
      status: status,
      wordCount: row['word_count'] as int,
      deckId: deckId,
      error: row['error'] as String?,
      model: model == null ? null : ClaudeModel.byId(model),
      usage: ClaudeUsage(
        inputTokens: row['input_tokens'] as int,
        outputTokens: row['output_tokens'] as int,
        cacheReadTokens: row['cache_read_tokens'] as int,
        cacheWriteTokens: row['cache_write_tokens'] as int,
      ),
      duplicatesRemoved: row['duplicates_removed'] as int,
    );
  }

  static PlannerMessage _message(Map<String, Object?> row) {
    final model = row['model'] as String?;
    return PlannerMessage(
      id: row['id'] as int,
      role: row['role'] as String,
      kind: MessageKind.values.byName(row['kind'] as String),
      content: jsonDecode(row['content_json'] as String) as Object,
      text: row['text'] as String,
      model: model == null ? null : ClaudeModel.byId(model),
      usage: ClaudeUsage(
        inputTokens: row['input_tokens'] as int,
        outputTokens: row['output_tokens'] as int,
        cacheReadTokens: row['cache_read_tokens'] as int,
        cacheWriteTokens: row['cache_write_tokens'] as int,
      ),
    );
  }
}
