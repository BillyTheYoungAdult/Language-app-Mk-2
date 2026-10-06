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

class PlannerStore {
  PlannerStore._(this._db);

  final Database _db;

  /// Bump when the tables below change, and add the upgrade to [open].
  static const _version = 1;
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
        await txn.insert('settings', {
          'key': _versionKey,
          'value': '$_version',
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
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
