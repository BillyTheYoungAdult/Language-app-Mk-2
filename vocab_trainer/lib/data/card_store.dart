// All SQL for decks and cards lives here (and courses' in course_store.dart),
// so the rest of the app never writes SQL directly.

import 'package:sqflite/sqflite.dart';

import 'models.dart';

/// A card ready to be saved: its audio is already in app storage, or (text
/// only, waiting for Generate) its audio paths are empty.
class NewCardRow {
  NewCardRow({
    this.promptAudioPath = '',
    this.answerAudioPath = '',
    this.promptText,
    this.answerText,
    this.mark,
  });

  final String promptAudioPath;
  final String answerAudioPath;
  final String? promptText;
  final String? answerText;

  /// I know this / Practise this, already decided (e.g. Claude's guess).
  final CardMark? mark;
}

/// SQL conditions on `cards c`, shared by the queries below.
///
/// A card can be played once it has audio; a card marked "I know this" is
/// never drilled.
const _hasAudio = "c.prompt_audio_path != '' AND c.answer_audio_path != ''";
const _notKnown = "(c.mark IS NULL OR c.mark != 'known')";

/// The columns of a deck plus its card counts, for `decks d LEFT JOIN cards
/// c ... GROUP BY d.id`.
const _deckColumns = '''d.*, COUNT(c.id) AS card_count,
  SUM(CASE WHEN c.id IS NOT NULL
    AND (c.prompt_audio_path = '' OR c.answer_audio_path = '')
    THEN 1 ELSE 0 END) AS without_audio''';

class CardStore {
  CardStore(this._db);

  final Database _db;

  /// The database itself, for the course store and for add-ons that keep
  /// tables of their own (the AI app's course planner).
  Database get database => _db;

  /// Saves a new deck and returns its id.
  Future<int> insertDeck({
    required String name,
    required String languageCode,
    required DateTime createdAt,
  }) =>
      _db.insert('decks', {
        'name': name,
        'language_code': languageCode,
        'created_at': createdAt.toUtc().toIso8601String(),
      });

  Future<void> renameDeck(int deckId, String name) => _db.update(
      'decks', {'name': name},
      where: 'id = ?', whereArgs: [deckId]);

  /// Saves all of a deck's cards in one transaction: either every card is
  /// saved or, if anything fails, none are.
  Future<void> insertCards({
    required int deckId,
    required String languageCode,
    required CardOrigin origin,
    required List<NewCardRow> cards,
    required DateTime createdAt,
  }) async {
    final created = createdAt.toUtc().toIso8601String();
    await _db.transaction((txn) async {
      // A batch sends all the inserts to SQLite in one go, which is much
      // faster than one round trip per card.
      final batch = txn.batch();
      for (final card in cards) {
        batch.insert('cards', {
          'deck_id': deckId,
          'prompt_audio_path': card.promptAudioPath,
          'answer_audio_path': card.answerAudioPath,
          'prompt_text': card.promptText,
          'answer_text': card.answerText,
          'language_code': languageCode,
          'source': origin.dbValue,
          'created_at': created,
          'mark': card.mark?.name,
          'marked_at': card.mark == null ? null : created,
        });
      }
      await batch.commit(noResult: true);
    });
  }

  /// All decks, newest first, each with its number of cards.
  Future<List<Deck>> decks() async {
    final rows = await _db.rawQuery('''
      SELECT $_deckColumns
      FROM decks d LEFT JOIN cards c ON c.deck_id = d.id
      GROUP BY d.id
      ORDER BY d.created_at DESC, d.id DESC''');
    return rows.map(Deck.fromRow).toList();
  }

  /// One deck as it is now, or null if it's been deleted.
  Future<Deck?> deck(int deckId) async {
    final rows = await _db.rawQuery('''
      SELECT $_deckColumns
      FROM decks d LEFT JOIN cards c ON c.deck_id = d.id
      WHERE d.id = ?
      GROUP BY d.id''', [deckId]);
    return rows.isEmpty ? null : Deck.fromRow(rows.single);
  }

  /// A deck's cards in the order they were imported.
  Future<List<VocabCard>> cardsInDeck(int deckId) async {
    final rows = await _db.query(
      'cards',
      where: 'deck_id = ?',
      whereArgs: [deckId],
      orderBy: 'id',
    );
    return rows.map(VocabCard.fromRow).toList();
  }

  Future<VocabCard?> card(int cardId) async {
    final rows =
        await _db.query('cards', where: 'id = ?', whereArgs: [cardId]);
    return rows.isEmpty ? null : VocabCard.fromRow(rows.single);
  }

  /// A deck's cards that have no audio yet, in order.
  Future<List<VocabCard>> cardsWithoutAudio(int deckId) async {
    final rows = await _db.query(
      'cards',
      where: "deck_id = ? AND (prompt_audio_path = '' OR answer_audio_path = '')",
      whereArgs: [deckId],
      orderBy: 'id',
    );
    return rows.map(VocabCard.fromRow).toList();
  }

  /// A card's audio has been made.
  Future<void> setCardAudio(int cardId,
          {required String prompt, required String answer}) =>
      _db.update(
          'cards', {'prompt_audio_path': prompt, 'answer_audio_path': answer},
          where: 'id = ?', whereArgs: [cardId]);

  /// Deletes one card (and its reviews). Its audio files are removed by
  /// DeckLibrary.deleteCard.
  Future<void> deleteCard(int cardId) =>
      _db.delete('cards', where: 'id = ?', whereArgs: [cardId]);

  /// How many cards in [deckId] use the audio file at [path].
  Future<int> cardsUsingAudio(int deckId, String path) async {
    final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM cards WHERE deck_id = ? '
        'AND (prompt_audio_path = ? OR answer_audio_path = ?)',
        [deckId, path, path]);
    return rows.single['n'] as int;
  }

  /// I know this / Practise this, or (null) neither.
  Future<void> setMark(int cardId, CardMark? mark, DateTime at) => _db.update(
      'cards', {'mark': mark?.name, 'marked_at': mark == null ? null : toDbTime(at)},
      where: 'id = ?', whereArgs: [cardId]);

  /// Undoes "Practise this": deletes its recorded Hard answer and, if you
  /// haven't answered it since, its schedule, so it's a new card again.
  Future<void> clearMarkedReviews(int cardId) => _db.transaction((txn) async {
        await txn.delete('reviews',
            where: 'card_id = ? AND input_method = ?',
            whereArgs: [cardId, markedInput]);
        final left = Sqflite.firstIntValue(await txn.rawQuery(
                'SELECT COUNT(*) FROM reviews WHERE card_id = ?', [cardId])) ??
            0;
        if (left == 0) {
          await txn.update('cards', CardSchedule.cleared,
              where: 'id = ?', whereArgs: [cardId]);
        }
      });

  /// The `input_method` of a "Practise this" card's recorded Hard answer.
  static const markedInput = 'marked';

  /// Logs one graded attempt. [rating] is the FSRS rating's number
  /// (1 = again ... 4 = easy); [inputMethod] is e.g. 'button'; [aiScore] is
  /// an automatic grader's score for the attempt (0–100), if there was one.
  ///
  /// [executor] lets [recordReview] run this inside its transaction.
  Future<void> insertReview({
    required int cardId,
    required int rating,
    required DateTime reviewedAt,
    required String inputMethod,
    double? aiScore,
    DatabaseExecutor? executor,
  }) =>
      (executor ?? _db).insert('reviews', {
        'card_id': cardId,
        'rating': rating,
        'reviewed_at': toDbTime(reviewedAt),
        'input_method': inputMethod,
        'ai_score': aiScore,
      });

  /// Logs a review and saves the card's new schedule together: both or
  /// neither, so the log and the schedule can never disagree.
  Future<void> recordReview({
    required int cardId,
    required int rating,
    required DateTime reviewedAt,
    required String inputMethod,
    double? aiScore,
    required CardSchedule schedule,
  }) =>
      _db.transaction((txn) async {
        await insertReview(
          cardId: cardId,
          rating: rating,
          reviewedAt: reviewedAt,
          inputMethod: inputMethod,
          aiScore: aiScore,
          executor: txn,
        );
        await txn.update('cards', schedule.toColumns(),
            where: 'id = ?', whereArgs: [cardId]);
      });

  /// The SQL condition (and its arguments) for "due at [now]" over
  /// `cards c JOIN decks d`. Shared by [dueCards] and [countDue].
  ///
  /// With [deckId]: that deck only. With [courseId]: that course's decks.
  /// Without either: the home screen's "Review" set, meaning every deck
  /// included in Review, in [language] if given (a base language such as
  /// `fr`, which also matches `fr-FR`, `fr-CA`, ...). Cards marked "I know
  /// this" never count.
  (String, List<Object>) _dueWhere({
    int? deckId,
    int? courseId,
    String? language,
    required DateTime now,
  }) {
    final where = [
      'c.fsrs_due IS NOT NULL',
      'c.fsrs_due <= ?',
      _notKnown,
      _hasAudio,
    ];
    final args = <Object>[toDbTime(now)];
    if (deckId != null) {
      where.add('c.deck_id = ?');
      args.add(deckId);
    } else if (courseId != null) {
      where.add('d.course_id = ?');
      args.add(courseId);
    } else {
      where.add('d.in_review_all = 1');
      if (language != null) {
        where.add('(lower(d.language_code) = ? OR lower(d.language_code) LIKE ?)');
        args.addAll([language.toLowerCase(), '${language.toLowerCase()}-%']);
      }
    }
    return (where.join(' AND '), args);
  }

  /// Cards already seen whose review is due at [now], in [order]. See
  /// [_dueWhere] for which decks are covered.
  Future<List<VocabCard>> dueCards({
    int? deckId,
    int? courseId,
    String? language,
    required DateTime now,
    ReviewOrder order = ReviewOrder.mostOverdue,
    int? limit,
  }) async {
    final (where, args) = _dueWhere(
        deckId: deckId, courseId: courseId, language: language, now: now);
    final orderBy = switch (order) {
      ReviewOrder.mostOverdue => 'c.fsrs_due, c.id',
      // SQLite picks a fresh random order each time.
      ReviewOrder.shuffled => 'RANDOM()',
      // FSRS difficulty runs from 1 (easy) to 10 (hard).
      ReviewOrder.hardestFirst => 'c.fsrs_difficulty DESC, c.fsrs_due, c.id',
    };
    final rows = await _db.rawQuery(
        'SELECT c.* FROM cards c JOIN decks d ON d.id = c.deck_id '
        'WHERE $where ORDER BY $orderBy'
        '${limit == null ? '' : ' LIMIT $limit'}',
        args);
    return rows.map(VocabCard.fromRow).toList();
  }

  Future<int> countDue({
    int? deckId,
    int? courseId,
    String? language,
    required DateTime now,
  }) async {
    final (where, args) = _dueWhere(
        deckId: deckId, courseId: courseId, language: language, now: now);
    final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM cards c JOIN decks d ON d.id = c.deck_id '
        'WHERE $where',
        args);
    return rows.single['n'] as int;
  }

  /// Includes a deck in, or leaves it out of, the home screen's "Review".
  Future<void> setDeckInReviewAll(int deckId, bool included) => _db.update(
      'decks', {'in_review_all': included ? 1 : 0},
      where: 'id = ?', whereArgs: [deckId]);

  /// Cards that can be learned: never answered, with audio, and not marked
  /// "I know this".
  static const _learnable = 'c.fsrs_due IS NULL AND $_hasAudio AND $_notKnown';

  /// Up to [limit] cards to learn from a deck, in import order.
  Future<List<VocabCard>> newCards({
    required int deckId,
    required int limit,
  }) async {
    final rows = await _db.rawQuery(
        'SELECT c.* FROM cards c WHERE c.deck_id = ? AND $_learnable '
        'ORDER BY c.id LIMIT ?',
        [deckId, limit]);
    return rows.map(VocabCard.fromRow).toList();
  }

  Future<int> countNew(int deckId) async {
    final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM cards c WHERE c.deck_id = ? AND $_learnable',
        [deckId]);
    return rows.single['n'] as int;
  }

  /// Up to [limit] cards to learn from a course: the next ones in course
  /// order (its decks in order, each deck's cards in order).
  Future<List<VocabCard>> newCardsInCourse({
    required int courseId,
    required int limit,
  }) async {
    final rows = await _db.rawQuery(
        'SELECT c.* FROM cards c JOIN decks d ON d.id = c.deck_id '
        'WHERE d.course_id = ? AND $_learnable '
        'ORDER BY d.course_position, d.id, c.id LIMIT ?',
        [courseId, limit]);
    return rows.map(VocabCard.fromRow).toList();
  }

  Future<int> countNewInCourse(int courseId) async {
    final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM cards c JOIN decks d ON d.id = c.deck_id '
        'WHERE d.course_id = ? AND $_learnable',
        [courseId]);
    return rows.single['n'] as int;
  }

  /// For the workload forecast: the due times of scheduled cards due before
  /// [until], in decks included in Review, in [language] (a base language
  /// such as `fr`). Decks left out of Review don't count: if you've retired
  /// a deck, its cards aren't part of your workload. Nor do cards marked "I
  /// know this".
  Future<List<DateTime>> dueTimesBefore(
    DateTime until, {
    required String language,
  }) async {
    final base = language.toLowerCase();
    final rows = await _db.rawQuery('''
      SELECT c.fsrs_due FROM cards c JOIN decks d ON d.id = c.deck_id
      WHERE c.fsrs_due IS NOT NULL AND c.fsrs_due < ? AND $_notKnown
        AND d.in_review_all = 1
        AND (lower(d.language_code) = ? OR lower(d.language_code) LIKE ?)''',
        [toDbTime(until), base, '$base-%']);
    return [for (final row in rows) DateTime.parse(row['fsrs_due'] as String)];
  }

  /// A saved setting, or null if it has never been set.
  Future<String?> getSetting(String key) async {
    final rows = await _db.query('settings',
        columns: ['value'], where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.single['value'] as String;
  }

  Future<void> setSetting(String key, String value) => _db.insert(
        'settings',
        {'key': key, 'value': value},
        // Overwrite the old value if the key already exists.
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  /// Every rating of every reviewed card in a deck, oldest first, as
  /// {card id: [rating, rating, ...]}, for the history strip. Cards never
  /// reviewed are left out.
  Future<Map<int, List<int>>> reviewHistory(int deckId) async {
    final rows = await _db.rawQuery('''
      SELECT r.card_id, r.rating
      FROM reviews r JOIN cards c ON c.id = r.card_id
      WHERE c.deck_id = ?
      ORDER BY r.card_id, r.reviewed_at, r.id''', [deckId]);
    final history = <int, List<int>>{};
    for (final row in rows) {
      // putIfAbsent is like Python's dict.setdefault.
      history
          .putIfAbsent(row['card_id'] as int, () => [])
          .add(row['rating'] as int);
    }
    return history;
  }

  /// The cards in a deck you've answered in a session (not counting a
  /// "Practise this" card's recorded answer).
  Future<Set<int>> answeredCards(int deckId) async {
    final rows = await _db.rawQuery('''
      SELECT DISTINCT r.card_id
      FROM reviews r JOIN cards c ON c.id = r.card_id
      WHERE c.deck_id = ? AND r.input_method != ?''', [deckId, markedInput]);
    return {for (final row in rows) row['card_id'] as int};
  }

  /// Deletes a deck. Its cards and their reviews go with it (ON DELETE
  /// CASCADE). The audio files are removed by DeckLibrary.deleteDeck.
  Future<void> deleteDeck(int deckId) =>
      _db.delete('decks', where: 'id = ?', whereArgs: [deckId]);

  // ---- Making audio: a queue of decks, kept in the database so it carries
  // on after the app is closed. `audio_queued` holds when a deck was queued,
  // so decks are made in turn.

  /// Generate / Generate all: these decks wait for their audio.
  Future<void> queueAudio(Iterable<int> deckIds, DateTime at) =>
      _db.transaction((txn) async {
        for (final id in deckIds) {
          await txn.update(
              'decks', {'audio_queued': at.millisecondsSinceEpoch, 'audio_error': null},
              where: 'id = ? AND audio_queued = 0', whereArgs: [id]);
        }
      });

  /// The next deck waiting for audio, or null.
  Future<Deck?> nextQueuedDeck() async {
    final rows = await _db.rawQuery('''
      SELECT $_deckColumns
      FROM decks d LEFT JOIN cards c ON c.deck_id = d.id
      WHERE d.audio_queued > 0
      GROUP BY d.id
      ORDER BY d.audio_queued, d.course_position, d.id
      LIMIT 1''');
    return rows.isEmpty ? null : Deck.fromRow(rows.single);
  }

  Future<int> queuedDeckCount() async =>
      Sqflite.firstIntValue(await _db
          .rawQuery('SELECT COUNT(*) FROM decks WHERE audio_queued > 0')) ??
      0;

  /// A deck is done (or, with [error], failed): out of the queue.
  Future<void> finishAudio(int deckId, {String? error}) => _db.update(
      'decks', {'audio_queued': 0, 'audio_error': error},
      where: 'id = ?', whereArgs: [deckId]);

  /// "Stop generating": the queue empties.
  Future<void> unqueueAllAudio() =>
      _db.update('decks', {'audio_queued': 0}, where: 'audio_queued > 0');
}
