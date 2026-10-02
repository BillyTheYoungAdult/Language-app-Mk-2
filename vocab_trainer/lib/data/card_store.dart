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
  /// (1 = again ... 4 = easy); [inputMethod] is e.g. 'button'.
  ///
  /// [executor] lets [recordReview] run this inside its transaction.
  Future<void> insertReview({
    required int cardId,
    required int rating,
    required DateTime reviewedAt,
    required String inputMethod,
    DatabaseExecutor? executor,
  }) =>
      (executor ?? _db).insert('reviews', {
        'card_id': cardId,
        'rating': rating,
        'reviewed_at': toDbTime(reviewedAt),
        'input_method': inputMethod,
      });

  /// Logs a review and saves the card's new schedule together: both or
  /// neither, so the log and the schedule can never disagree.
  Future<void> recordReview({
    required int cardId,
    required int rating,
    required DateTime reviewedAt,
    required String inputMethod,
    required CardSchedule schedule,
  }) =>
      _db.transaction((txn) async {
        await insertReview(
          cardId: cardId,
          rating: rating,
          reviewedAt: reviewedAt,
          inputMethod: inputMethod,
          executor: txn,
        );
        await txn.update('cards', schedule.toColumns(),
            where: 'id = ?', whereArgs: [cardId]);
      });

  /// The SQL condition (and its arguments) for "due at [now]", optionally
  /// limited to one deck. Shared by [dueCards] and [countDue].
  (String, List<Object>) _dueWhere(int? deckId, DateTime now) => (
        'fsrs_due IS NOT NULL AND fsrs_due <= ?'
            '${deckId == null ? '' : ' AND deck_id = ?'}',
        // `?deckId` adds deckId to the list only if it isn't null.
        [toDbTime(now), ?deckId],
      );

  /// Cards already seen whose review is due at [now], most overdue first.
  /// All decks when [deckId] is null.
  Future<List<VocabCard>> dueCards({
    int? deckId,
    required DateTime now,
    int? limit,
  }) async {
    final (where, args) = _dueWhere(deckId, now);
    final rows = await _db.query('cards',
        where: where, whereArgs: args, orderBy: 'fsrs_due, id', limit: limit);
    return rows.map(VocabCard.fromRow).toList();
  }

  Future<int> countDue({int? deckId, required DateTime now}) async {
    final (where, args) = _dueWhere(deckId, now);
    final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM cards WHERE $where', args);
    return rows.single['n'] as int;
  }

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

  /// The due times of every scheduled card (all decks) due before [until],
  /// for the workload forecast.
  Future<List<DateTime>> dueTimesBefore(DateTime until) async {
    final rows = await _db.query('cards',
        columns: ['fsrs_due'],
        where: 'fsrs_due IS NOT NULL AND fsrs_due < ?',
        whereArgs: [toDbTime(until)]);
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

  /// The most recent rating of each reviewed card in a deck, as
  /// {card id: rating}. Cards never reviewed are left out.
  Future<Map<int, int>> lastRatings(int deckId) async {
    // For each card, pick the review with the latest time (the highest id
    // breaks ties, e.g. two reviews within the same millisecond).
    final rows = await _db.rawQuery('''
      SELECT r.card_id, r.rating
      FROM reviews r JOIN cards c ON c.id = r.card_id
      WHERE c.deck_id = ?
        AND r.id = (SELECT r2.id FROM reviews r2
                    WHERE r2.card_id = r.card_id
                    ORDER BY r2.reviewed_at DESC, r2.id DESC LIMIT 1)''',
        [deckId]);
    return {for (final row in rows) row['card_id'] as int: row['rating'] as int};
  }

  /// Deletes a deck. Its cards and their reviews go with it (ON DELETE
  /// CASCADE). The audio files are removed by DeckLibrary.deleteDeck.
  Future<void> deleteDeck(int deckId) =>
      _db.delete('decks', where: 'id = ?', whereArgs: [deckId]);
}
