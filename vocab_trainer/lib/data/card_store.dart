// All SQL for decks and cards lives here, so the rest of the app never writes
// SQL directly.

import 'package:sqflite/sqflite.dart';

import 'models.dart';

/// A card ready to be saved: its audio is already in app storage.
class NewCardRow {
  NewCardRow({
    required this.promptAudioPath,
    required this.answerAudioPath,
    this.promptText,
    this.answerText,
  });

  final String promptAudioPath;
  final String answerAudioPath;
  final String? promptText;
  final String? answerText;
}

class CardStore {
  CardStore(this._db);

  final Database _db;

  /// The database itself, for add-ons that keep tables of their own (the
  /// AI app's course planner). The core app's own SQL stays in this file.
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
        });
      }
      await batch.commit(noResult: true);
    });
  }

  /// All decks, newest first, each with its number of cards.
  Future<List<Deck>> decks() async {
    final rows = await _db.rawQuery('''
      SELECT d.*, COUNT(c.id) AS card_count
      FROM decks d LEFT JOIN cards c ON c.deck_id = d.id
      GROUP BY d.id
      ORDER BY d.created_at DESC, d.id DESC''');
    return rows.map(Deck.fromRow).toList();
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
  /// With [deckId]: that deck only. Without: the home screen's "Review" set,
  /// meaning every deck included in Review, in [language] if given (a base
  /// language such as `fr`, which also matches `fr-FR`, `fr-CA`, ...).
  (String, List<Object>) _dueWhere({
    int? deckId,
    String? language,
    required DateTime now,
  }) {
    final where = ['c.fsrs_due IS NOT NULL', 'c.fsrs_due <= ?'];
    final args = <Object>[toDbTime(now)];
    if (deckId != null) {
      where.add('c.deck_id = ?');
      args.add(deckId);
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
    String? language,
    required DateTime now,
    ReviewOrder order = ReviewOrder.mostOverdue,
    int? limit,
  }) async {
    final (where, args) =
        _dueWhere(deckId: deckId, language: language, now: now);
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
    String? language,
    required DateTime now,
  }) async {
    final (where, args) =
        _dueWhere(deckId: deckId, language: language, now: now);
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

  /// Up to [limit] never-graded cards from a deck, in import order.
  Future<List<VocabCard>> newCards({
    required int deckId,
    required int limit,
  }) async {
    final rows = await _db.query(
      'cards',
      where: 'deck_id = ? AND fsrs_due IS NULL',
      whereArgs: [deckId],
      orderBy: 'id',
      limit: limit,
    );
    return rows.map(VocabCard.fromRow).toList();
  }

  Future<int> countNew(int deckId) async {
    final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM cards WHERE deck_id = ? AND fsrs_due IS NULL',
        [deckId]);
    return rows.single['n'] as int;
  }

  /// For the workload forecast: the due times of scheduled cards due before
  /// [until], in decks included in Review, in [language] (a base language
  /// such as `fr`). Decks left out of Review don't count: if you've retired
  /// a deck, its cards aren't part of your workload.
  Future<List<DateTime>> dueTimesBefore(
    DateTime until, {
    required String language,
  }) async {
    final base = language.toLowerCase();
    final rows = await _db.rawQuery('''
      SELECT c.fsrs_due FROM cards c JOIN decks d ON d.id = c.deck_id
      WHERE c.fsrs_due IS NOT NULL AND c.fsrs_due < ?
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

  /// Deletes a deck. Its cards and their reviews go with it (ON DELETE
  /// CASCADE). The audio files are removed by DeckLibrary.deleteDeck.
  Future<void> deleteDeck(int deckId) =>
      _db.delete('decks', where: 'id = ?', whereArgs: [deckId]);
}
