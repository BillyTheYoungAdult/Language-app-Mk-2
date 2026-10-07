// Where the course planner keeps its own records: tables of its own (names
// starting `ai_`) in the app's database, created and upgraded here by the AI
// add-on, so the plain app's database never has them.
//
//   ai_courses          a course being planned: its chat's instructions, the
//                       overview (and while editing, the new draft), and once
//                       accepted, the core course it became
//   ai_course_messages  the chat, exactly as sent and received
//   ai_course_decks     each planned deck's topic, instructions and writing
//                       status, linked to its real (core) deck
//
// The words themselves are ordinary cards in the core decks (text only until
// their audio is made). See COURSE_PLANNER.md, "Data".

import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../data/models.dart' show toDbDate, toDbTime;
import '../claude_api.dart';
import 'course_overview.dart';
import 'effort.dart';

enum PlanStatus {
  /// Chatting and writing overviews.
  planning,

  /// Accepted: a real course (on Home once added there).
  accepted,

  /// Being changed with "Edit course": back in the planner (and still on
  /// Home) until the new overview is accepted.
  replanning,
}

/// A course in the planner.
class PlannedCourse {
  const PlannedCourse({
    required this.id,
    required this.status,
    required this.effort,
    required this.systemPrompt,
    required this.createdAt,
    this.overview,
    this.draft,
    this.courseId,
    this.title,
  });

  final int id;
  final PlanStatus status;
  final EffortLevel effort;

  /// The chat's instructions to Claude, written once when the course is
  /// started and never changed: current models reject a conversation whose
  /// system prompt changes partway through.
  final String systemPrompt;
  final DateTime createdAt;

  /// The latest overview while planning; once accepted, the plan in use
  /// (its brief is what each deck is written from).
  final CourseOverview? overview;

  /// While editing an accepted course: the new overview, not accepted yet.
  final CourseOverview? draft;

  /// The real course, once accepted.
  final int? courseId;

  /// A title you gave it before accepting it (afterwards, the real course's
  /// title is the one that counts).
  final String? title;

  bool get accepted => status != PlanStatus.planning;
}

/// What a message is, for showing it: an ordinary chat turn, your request
/// for an overview, Claude's overview, or the app's progress report (sent
/// to Claude with your next message when you edit a course).
enum MessageKind { chat, overviewRequest, overview, progress }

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
}

/// Where a planned deck's words have got to.
enum DeckStatus {
  /// Waiting for its words to be written (or rewritten).
  planned,
  writing,

  /// Words written (its audio is the core app's business).
  written,

  /// Claude couldn't write it; see [CourseDeck.error].
  failed,

  /// Waiting for Claude to re-choose which of its words you haven't learned
  /// are "to practise" (Edit course).
  remark;

  static DeckStatus fromDb(String value) => switch (value) {
    'planned' => planned,
    // Interrupted: it starts again.
    'writing' => planned,
    'failed' => failed,
    'remark' => remark,
    // Before version 4 the audio's progress was kept here too.
    _ => written,
  };
}

/// A word Claude wrote for a deck, before it's saved as a card.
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

  /// Claude's guess at whether you've met it before: `new` or
  /// `practise` (pre-ticks To learn / To practise).
  final String guess;
}

/// One planned deck of an accepted course: what the planner knows about the
/// real deck [deckId].
class CourseDeck {
  const CourseDeck({
    required this.id,
    required this.courseId,
    required this.deckId,
    required this.title,
    required this.topic,
    required this.targetWords,
    required this.mix,
    required this.instructions,
    required this.status,
    this.error,
    this.model,
    this.usage = const ClaudeUsage(),
    this.duplicatesRemoved = 0,
  });

  final int id;

  /// The planner's course.
  final int courseId;

  /// The real deck.
  final int deckId;
  final String title;
  final String topic;
  final int targetWords;
  final String mix;

  /// What the deck should include and avoid (editable).
  final String instructions;
  final DeckStatus status;

  /// Why writing it failed, if it did.
  final String? error;

  /// The model that wrote it (last time), and what that used.
  final ClaudeModel? model;
  final ClaudeUsage usage;

  /// Words Claude wrote that were already in your collection or another
  /// deck, and so were left out.
  final int duplicatesRemoved;

  /// What writing it cost, in US dollars.
  double get cost => model == null ? 0 : usage.cost(model!);
}

class PlannerStore {
  PlannerStore._(this._db);

  final Database _db;

  /// Bump when the tables below change, and add the upgrade to [open].
  static const _version = 4;
  static const _versionKey = 'ai_planner_schema_version';

  /// Opens the store, creating its tables the first time. The core
  /// database must be open (and upgraded) first.
  static Future<PlannerStore> open(Database db, {DateTime? now}) async {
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
      // Stage 3: is the course on the Home screen. (Since version 4, the
      // core course's own on_home says.)
      await db.execute(
        'ALTER TABLE ai_courses ADD COLUMN on_home INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (version < 4) {
      await db.transaction((txn) => _upgradeTo4(txn, now ?? DateTime.now()));
    }
    if (version < _version) {
      await db.insert('settings', {
        'key': _versionKey,
        'value': '$_version',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    return PlannerStore._(db);
  }

  /// Version 4: courses move into the core app (both apps have them now).
  /// Each accepted course becomes a core course; its decks become core
  /// decks in it (a deck still waiting for audio becomes text-only cards),
  /// and the planner's own word list goes. Claude's guesses become marks.
  static Future<void> _upgradeTo4(Transaction txn, DateTime now) async {
    for (final column in [
      'course_id INTEGER REFERENCES courses(id) ON DELETE SET NULL',
      'title TEXT',
      'draft_json TEXT',
    ]) {
      await txn.execute('ALTER TABLE ai_courses ADD COLUMN $column');
    }
    final created = toDbTime(now);
    final accepted = await txn.query(
      'ai_courses',
      where: 'status = ?',
      whereArgs: ['accepted'],
    );
    for (final row in accepted) {
      final json = row['overview_json'] as String?;
      if (json == null) continue;
      final overview = CourseOverview.decode(json);
      final courseId = await txn.insert('courses', {
        'title': overview.title,
        'language_code': overview.languageCode,
        'description': overview.description,
        'on_home': row['on_home'] ?? 0,
        'daily_goal': overview.dailyGoal,
        'base_date': toDbDate(now),
        'created_at': row['created_at'],
      });
      await txn.update(
        'ai_courses',
        // Saved again so it has a brief (the old description).
        {'course_id': courseId, 'overview_json': overview.encode()},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
      final decks = await txn.query(
        'ai_course_decks',
        where: 'course_id = ?',
        whereArgs: [row['id']],
        orderBy: 'position',
      );
      for (final deck in decks) {
        var deckId = deck['deck_id'] as int?;
        if (deckId == null) {
          deckId = await txn.insert('decks', {
            'name': deck['title'],
            'language_code': overview.languageCode,
            'created_at': created,
          });
          final words = await txn.query(
            'ai_course_words',
            where: 'course_deck_id = ?',
            whereArgs: [deck['id']],
            orderBy: 'position',
          );
          for (final word in words) {
            final mark = markForGuess('${word['guess']}');
            await txn.insert('cards', {
              'deck_id': deckId,
              'prompt_audio_path': '',
              'answer_audio_path': '',
              'prompt_text': word['prompt'],
              'answer_text': word['answer'],
              'language_code': overview.languageCode,
              'source': 'ai',
              'created_at': created,
              'mark': mark,
              'marked_at': mark == null ? null : created,
            });
          }
        }
        await txn.update(
          'decks',
          {'course_id': courseId, 'course_position': deck['position']},
          where: 'id = ?',
          whereArgs: [deckId],
        );
        await txn.update(
          'ai_course_decks',
          {
            'deck_id': deckId,
            'status': DeckStatus.fromDb('${deck['status']}').name,
          },
          where: 'id = ?',
          whereArgs: [deck['id']],
        );
      }
      // Progress is measured from today, from what's learned already.
      final learned = Sqflite.firstIntValue(await txn.rawQuery(
            'SELECT COUNT(*) FROM cards c JOIN decks d ON d.id = c.deck_id '
            "WHERE d.course_id = ? AND (c.fsrs_due IS NOT NULL OR c.mark = 'known')",
            [courseId],
          )) ??
          0;
      await txn.update(
        'courses',
        {'base_learned': learned},
        where: 'id = ?',
        whereArgs: [courseId],
      );
    }
    await txn.execute('DROP TABLE ai_course_words');
  }

  /// The card mark for Claude's guess: `practise` (or, from before
  /// 2026-10-07, `rusty` or `known`) → To practise; `new` → none. Claude
  /// never marks a word "I know this": that's yours to decide.
  static String? markForGuess(String guess) => switch (guess) {
    'practise' || 'rusty' || 'known' => 'practise',
    _ => null,
  };

  // ---- Courses.

  /// The courses the planner shows: still being planned, accepted but not
  /// added to Home yet, or being edited. Newest first.
  Future<List<PlannedCourse>> plannerCourses() async {
    final rows = await _db.rawQuery('''
      SELECT a.* FROM ai_courses a LEFT JOIN courses c ON c.id = a.course_id
      WHERE a.status IN ('planning', 'replanning')
        OR (a.status = 'accepted' AND c.on_home = 0)
      ORDER BY a.id DESC''');
    return [for (final row in rows) _course(row)];
  }

  Future<PlannedCourse?> course(int id) async {
    final rows = await _db.query(
      'ai_courses',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : _course(rows.single);
  }

  /// The planner's course behind a real course, if it was planned here.
  Future<PlannedCourse?> courseFor(int coreCourseId) async {
    final rows = await _db.query(
      'ai_courses',
      where: 'course_id = ?',
      whereArgs: [coreCourseId],
    );
    return rows.isEmpty ? null : _course(rows.single);
  }

  Future<PlannedCourse> startCourse({
    required EffortLevel effort,
    required String systemPrompt,
  }) async {
    final id = await _db.insert('ai_courses', {
      'status': PlanStatus.planning.name,
      'effort': effort.name,
      'system_prompt': systemPrompt,
      'created_at': toDbTime(DateTime.now()),
    });
    return (await course(id))!;
  }

  Future<void> _update(int courseId, Map<String, Object?> values) =>
      _db.update('ai_courses', values, where: 'id = ?', whereArgs: [courseId]);

  Future<void> setEffort(int courseId, EffortLevel effort) =>
      _update(courseId, {'effort': effort.name});

  /// A title of your own, before the course is accepted.
  Future<void> setTitle(int courseId, String title) =>
      _update(courseId, {'title': title});

  /// Keeps Claude's latest overview with the course (or your edits to it).
  Future<void> saveOverview(int courseId, CourseOverview overview) =>
      _update(courseId, {'overview_json': overview.encode()});

  /// While editing an accepted course: the new overview, not accepted yet.
  Future<void> saveDraft(int courseId, CourseOverview? draft) =>
      _update(courseId, {'draft_json': draft?.encode()});

  /// "Accept": the plan is settled and became the real course [coreCourseId].
  Future<void> accept(
    int courseId,
    CourseOverview overview,
    int coreCourseId,
  ) => _update(courseId, {
    'status': PlanStatus.accepted.name,
    'overview_json': overview.encode(),
    'draft_json': null,
    'course_id': coreCourseId,
  });

  Future<void> setStatus(int courseId, PlanStatus status) =>
      _update(courseId, {'status': status.name});

  /// Deletes the planner's course: its chat and planned decks go with it.
  Future<void> deleteCourse(int courseId) =>
      _db.delete('ai_courses', where: 'id = ?', whereArgs: [courseId]);

  // ---- Planned decks.

  static const _deckSelect = '''
      SELECT p.* FROM ai_course_decks p JOIN decks d ON d.id = p.deck_id''';

  /// An accepted course's planned decks, in the course's order (decks
  /// deleted from Home are left out).
  Future<List<CourseDeck>> courseDecks(int courseId) async {
    final rows = await _db.rawQuery(
      '$_deckSelect WHERE p.course_id = ? ORDER BY d.course_position, d.id',
      [courseId],
    );
    return [for (final row in rows) _courseDeck(row)];
  }

  Future<CourseDeck?> courseDeck(int id) async {
    final rows = await _db.rawQuery('$_deckSelect WHERE p.id = ?', [id]);
    return rows.isEmpty ? null : _courseDeck(rows.single);
  }

  /// What the planner knows about the real deck [deckId], if it planned it.
  Future<CourseDeck?> deckFor(int deckId) async {
    final rows = await _db.rawQuery('$_deckSelect WHERE p.deck_id = ?', [
      deckId,
    ]);
    return rows.isEmpty ? null : _courseDeck(rows.single);
  }

  /// A new planned deck for the real deck [deckId], waiting for its words.
  Future<void> addDeck(
    int courseId,
    PlannedDeck deck, {
    required int deckId,
    required int position,
  }) => _db.insert('ai_course_decks', {
    'course_id': courseId,
    'position': position,
    'title': deck.title,
    'topic': deck.topic,
    'target_words': deck.targetWords,
    'mix': deck.mix,
    'instructions': deck.instructions,
    'status': DeckStatus.planned.name,
    'deck_id': deckId,
  });

  /// A planned deck's new plan (when editing the course). [rewrite] puts it
  /// back in line for new words; [remark], for re-choosing its words to
  /// practise.
  Future<void> replan(
    int id,
    PlannedDeck deck, {
    required int position,
    required bool rewrite,
    bool remark = false,
  }) => _db.update(
    'ai_course_decks',
    {
      'position': position,
      'title': deck.title,
      'topic': deck.topic,
      'target_words': deck.targetWords,
      'mix': deck.mix,
      'instructions': deck.instructions,
      if (rewrite)
        'status': DeckStatus.planned.name
      else if (remark)
        'status': DeckStatus.remark.name,
      if (rewrite || remark) 'error': null,
    },
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<void> removeDeck(int id) =>
      _db.delete('ai_course_decks', where: 'id = ?', whereArgs: [id]);

  Future<void> setDeckStatus(
    int id,
    DeckStatus status, {
    String? error,
  }) => _db.update(
    'ai_course_decks',
    {'status': status.name, 'error': error},
    where: 'id = ?',
    whereArgs: [id],
  );

  /// A deck's words are written: what it cost, and how many repeats were
  /// left out.
  Future<void> markWritten(
    int id, {
    required ClaudeModel? model,
    required ClaudeUsage usage,
    required int duplicatesRemoved,
  }) => _db.update(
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
    whereArgs: [id],
  );

  /// "Edit deck": a new word count or instructions (rewrite to apply).
  Future<void> updateDeck(
    int id, {
    required int targetWords,
    required String instructions,
  }) => _db.update(
    'ai_course_decks',
    {'target_words': targetWords, 'instructions': instructions},
    where: 'id = ?',
    whereArgs: [id],
  );

  // ---- The chat.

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
  /// see [PlannedCourse.systemPrompt]).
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

  /// Takes back one of your turns that Claude never answered (so nothing
  /// half-done is kept). Only ever at the end of the chat, which nothing
  /// after it depends on.
  Future<void> removeUnanswered(PlannerMessage message) => _db.delete(
    'ai_course_messages',
    where: 'id = ? AND role = ?',
    whereArgs: [message.id, 'user'],
  );

  static PlannedCourse _course(Map<String, Object?> row) {
    final overview = row['overview_json'] as String?;
    final draft = row['draft_json'] as String?;
    return PlannedCourse(
      id: row['id'] as int,
      status: PlanStatus.values.byName(row['status'] as String),
      effort: EffortLevel.byName(row['effort'] as String?),
      systemPrompt: row['system_prompt'] as String,
      createdAt: DateTime.parse(row['created_at'] as String),
      overview: overview == null ? null : CourseOverview.decode(overview),
      draft: draft == null ? null : CourseOverview.decode(draft),
      courseId: row['course_id'] as int?,
      title: row['title'] as String?,
    );
  }

  static CourseDeck _courseDeck(Map<String, Object?> row) {
    final model = row['model'] as String?;
    return CourseDeck(
      id: row['id'] as int,
      courseId: row['course_id'] as int,
      deckId: row['deck_id'] as int,
      title: row['title'] as String,
      topic: row['topic'] as String,
      targetWords: row['target_words'] as int,
      mix: row['mix'] as String,
      instructions: row['instructions'] as String,
      status: DeckStatus.fromDb(row['status'] as String),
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
