// Courses' SQL: a course is a row in `courses`, and its decks are ordinary
// decks with `course_id` set (and `course_position` for their order). So a
// deck in a course is still a deck: it plays, reviews and deletes like any
// other.

import 'package:sqflite/sqflite.dart';

import 'models.dart';

/// How far one deck of a course has got.
class DeckProgress {
  const DeckProgress({
    required this.cards,
    required this.learned,
    required this.known,
    required this.answered,
    required this.toLearn,
    required this.due,
    this.toPractise = 0,
  });

  final int cards;

  /// Answered at least once, or marked "I know this".
  final int learned;

  /// Marked "I know this".
  final int known;

  /// Answered at least once in a session ("started" if more than 0).
  final int answered;

  /// Never answered, with audio, not known: what Learn would play.
  final int toLearn;

  /// Due for review now.
  final int due;

  /// Marked "to practise" and not gone over yet.
  final int toPractise;

  bool get started => answered > 0;
  bool get finished => cards > 0 && learned >= cards;
}

class CourseStore {
  CourseStore(this._db);

  final Database _db;

  /// Saves a new course with [deckIds] as its decks, in that order, and
  /// returns its id. Progress is measured from [now], counting any of those
  /// decks' words already learned.
  Future<int> create({
    required String title,
    required String languageCode,
    String description = '',
    bool onHome = true,
    double? dailyGoal,
    DateTime? endDate,
    List<int> deckIds = const [],
    required DateTime now,
  }) async {
    final id = await _db.insert('courses', {
      'title': title,
      'language_code': languageCode,
      'description': description,
      'on_home': onHome ? 1 : 0,
      'daily_goal': dailyGoal,
      'end_date': endDate == null ? null : toDbDate(endDate),
      'base_date': toDbDate(now),
      'created_at': toDbTime(now),
    });
    await setDecks(id, deckIds);
    await rebase(id, now);
    return id;
  }

  Future<Course?> course(int id) async {
    final rows = await _db.query('courses', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Course.fromRow(rows.single);
  }

  /// Courses, oldest first; only those on Home (or not) if [onHome] is set.
  Future<List<Course>> courses({bool? onHome}) async {
    final rows = await _db.query(
      'courses',
      where: onHome == null ? null : 'on_home = ?',
      whereArgs: onHome == null ? null : [onHome ? 1 : 0],
      orderBy: 'id',
    );
    return rows.map(Course.fromRow).toList();
  }

  Future<void> _update(int id, Map<String, Object?> values) =>
      _db.update('courses', values, where: 'id = ?', whereArgs: [id]);

  Future<void> setTitle(int id, String title) => _update(id, {'title': title});

  Future<void> setDescription(int id, String description) =>
      _update(id, {'description': description});

  /// A new pace and end date. Progress is measured afresh from [now], so
  /// the colour reflects the new plan rather than jumping.
  Future<void> setPace(
    int id, {
    required double? dailyGoal,
    required DateTime? endDate,
    required DateTime now,
  }) async {
    await _update(id, {
      'daily_goal': dailyGoal,
      'end_date': endDate == null ? null : toDbDate(endDate),
      'snoozed_until': null,
    });
    await rebase(id, now);
  }

  /// Progress is measured from today, from what's learned now.
  Future<void> rebase(int id, DateTime now) async {
    await _update(id, {
      'base_date': toDbDate(now),
      'base_learned': await learnedCount(id),
    });
  }

  /// "Add to Home screen" (the AI app's planner): the course starts now.
  Future<void> putOnHome(int id, DateTime now) async {
    await _update(id, {'on_home': 1});
    await rebase(id, now);
  }

  /// "Not now" on the off-track message.
  Future<void> snooze(int id, DateTime until) =>
      _update(id, {'snoozed_until': toDbTime(until)});

  /// The course's decks, in order, with their card counts.
  Future<List<Deck>> decks(int courseId) async {
    final rows = await _db.rawQuery('''
      SELECT d.*, COUNT(c.id) AS card_count,
        SUM(CASE WHEN c.id IS NOT NULL
          AND (c.prompt_audio_path = '' OR c.answer_audio_path = '')
          THEN 1 ELSE 0 END) AS without_audio
      FROM decks d LEFT JOIN cards c ON c.deck_id = d.id
      WHERE d.course_id = ?
      GROUP BY d.id
      ORDER BY d.course_position, d.id''', [courseId]);
    return rows.map(Deck.fromRow).toList();
  }

  /// Makes [deckIds] the course's decks, in that order. Decks no longer in
  /// the list leave the course (they stay as decks of their own).
  Future<void> setDecks(int courseId, List<int> deckIds) =>
      _db.transaction((txn) async {
        await txn.update('decks', {'course_id': null, 'course_position': 0},
            where: 'course_id = ?', whereArgs: [courseId]);
        for (final (i, deckId) in deckIds.indexed) {
          await txn.update(
              'decks', {'course_id': courseId, 'course_position': i},
              where: 'id = ?', whereArgs: [deckId]);
        }
      });

  /// Adds a deck at the end of the course.
  Future<void> addDeck(int courseId, int deckId) async {
    final last = Sqflite.firstIntValue(await _db.rawQuery(
        'SELECT MAX(course_position) FROM decks WHERE course_id = ?',
        [courseId]));
    await _db.update(
        'decks', {'course_id': courseId, 'course_position': (last ?? -1) + 1},
        where: 'id = ?', whereArgs: [deckId]);
  }

  /// Deletes the course. Its decks stay, as decks of their own (to delete
  /// them too, delete them first through DeckLibrary).
  Future<void> delete(int id) =>
      _db.delete('courses', where: 'id = ?', whereArgs: [id]);

  /// Every card in the course.
  Future<int> cardCount(int courseId) async =>
      Sqflite.firstIntValue(await _db.rawQuery(
          'SELECT COUNT(*) FROM cards c JOIN decks d ON d.id = c.deck_id '
          'WHERE d.course_id = ?',
          [courseId])) ??
      0;

  /// Cards answered at least once, or marked "I know this".
  Future<int> learnedCount(int courseId) async =>
      Sqflite.firstIntValue(await _db.rawQuery(
          'SELECT COUNT(*) FROM cards c JOIN decks d ON d.id = c.deck_id '
          "WHERE d.course_id = ? AND (c.fsrs_due IS NOT NULL OR c.mark = 'known')",
          [courseId])) ??
      0;

  /// Each deck's progress: {deck id: progress}.
  Future<Map<int, DeckProgress>> deckProgress(int courseId, DateTime now) async {
    final rows = await _db.rawQuery('''
      SELECT d.id,
        COUNT(c.id) AS cards,
        SUM(CASE WHEN c.fsrs_due IS NOT NULL OR c.mark = 'known'
          THEN 1 ELSE 0 END) AS learned,
        SUM(CASE WHEN c.mark = 'known' THEN 1 ELSE 0 END) AS known,
        SUM(CASE WHEN EXISTS (SELECT 1 FROM reviews r WHERE r.card_id = c.id
          AND r.input_method != 'marked') THEN 1 ELSE 0 END) AS answered,
        SUM(CASE WHEN c.fsrs_due IS NULL AND c.prompt_audio_path != ''
          AND c.answer_audio_path != ''
          AND (c.mark IS NULL OR c.mark != 'known') THEN 1 ELSE 0 END)
          AS to_learn,
        SUM(CASE WHEN c.fsrs_due IS NOT NULL AND c.fsrs_due <= ?
          AND (c.mark IS NULL OR c.mark != 'known') THEN 1 ELSE 0 END) AS due,
        SUM(CASE WHEN c.mark = 'practise' AND c.fsrs_due IS NULL
          THEN 1 ELSE 0 END) AS to_practise
      FROM decks d LEFT JOIN cards c ON c.deck_id = d.id
      WHERE d.course_id = ?
      GROUP BY d.id''', [toDbTime(now), courseId]);
    int n(Object? v) => (v as int?) ?? 0;
    return {
      for (final row in rows)
        row['id'] as int: DeckProgress(
          cards: n(row['cards']),
          learned: n(row['learned']),
          known: n(row['known']),
          answered: n(row['answered']),
          toLearn: n(row['to_learn']),
          due: n(row['due']),
          toPractise: n(row['to_practise']),
        ),
    };
  }

  /// When each learned card in the course was learned: its first answer,
  /// or (never answered) when it was marked "I know this". For the progress
  /// graph.
  Future<List<DateTime>> learnedTimes(int courseId) async {
    final rows = await _db.rawQuery('''
      SELECT c.mark, c.marked_at, MIN(r.reviewed_at) AS first_review
      FROM cards c JOIN decks d ON d.id = c.deck_id
        LEFT JOIN reviews r ON r.card_id = c.id
      WHERE d.course_id = ?
      GROUP BY c.id''', [courseId]);
    return [
      for (final row in rows)
        if (row['first_review'] case final String first)
          DateTime.parse(first)
        else if (row['mark'] == 'known' && row['marked_at'] is String)
          DateTime.parse(row['marked_at'] as String),
    ];
  }

  /// The share of answers marked correct in the course since [since] (null
  /// if none), for the AI planner's progress report.
  Future<double?> accuracySince(int courseId, DateTime since) async {
    final rows = await _db.rawQuery('''
      SELECT COUNT(*) AS n, SUM(CASE WHEN r.rating > 1 THEN 1 ELSE 0 END) AS ok
      FROM reviews r JOIN cards c ON c.id = r.card_id
        JOIN decks d ON d.id = c.deck_id
      WHERE d.course_id = ? AND r.reviewed_at >= ? AND r.input_method != 'marked'
      ''', [courseId, toDbTime(since)]);
    final n = rows.single['n'] as int? ?? 0;
    return n == 0 ? null : (rows.single['ok'] as int? ?? 0) / n;
  }
}
