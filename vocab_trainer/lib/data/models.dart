// Plain data classes for rows in the database. They hold values and do
// nothing else, like Python dataclasses.

/// Where a card came from. Stored in the `source` column of `cards`.
enum CardOrigin {
  // `import` is a reserved word in Dart, hence `imported`. The database value
  // is still 'import', as in CLAUDE.md.
  imported('import'),
  recorded('recorded'),
  ai('ai');

  const CardOrigin(this.dbValue);

  /// The text stored in the database.
  final String dbValue;

  static CardOrigin fromDb(String value) =>
      values.firstWhere((origin) => origin.dbValue == value);
}

/// The order Review plays due cards in (a setting). Cards that come back
/// within a session always return in due order.
enum ReviewOrder {
  mostOverdue('Most overdue first'),
  shuffled('Shuffled'),
  hardestFirst('Hardest first');

  const ReviewOrder(this.label);

  final String label;
}

/// One imported deck. One import = one deck.
class Deck {
  Deck({
    required this.id,
    required this.name,
    required this.languageCode,
    required this.createdAt,
    required this.cardCount,
    this.inReviewAll = true,
  });

  /// Builds a Deck from a database row (a map of column name to value).
  /// `cardCount` comes from a COUNT in the query, not from a column.
  factory Deck.fromRow(Map<String, Object?> row) => Deck(
        id: row['id'] as int,
        name: row['name'] as String,
        languageCode: row['language_code'] as String,
        createdAt: DateTime.parse(row['created_at'] as String),
        cardCount: row['card_count'] as int? ?? 0,
        inReviewAll: (row['in_review_all'] as int? ?? 1) == 1,
      );

  final int id;
  final String name;

  /// BCP-47 language code, e.g. `fr-FR`.
  final String languageCode;
  final DateTime createdAt;
  final int cardCount;

  /// Whether the home screen's "Review" includes this deck. Excluded decks
  /// can still be reviewed from their own screen.
  final bool inReviewAll;
}

/// One card: a prompt/answer pair of audio files.
///
/// Called VocabCard rather than Card because Flutter already has a `Card`
/// widget (and the fsrs package has a `Card` class). Everywhere else we still
/// just say "card".
class VocabCard {
  VocabCard({
    required this.id,
    required this.deckId,
    required this.promptAudioPath,
    required this.answerAudioPath,
    required this.promptText,
    required this.answerText,
    required this.languageCode,
    required this.origin,
    required this.createdAt,
    this.schedule,
  });

  factory VocabCard.fromRow(Map<String, Object?> row) => VocabCard(
        id: row['id'] as int,
        deckId: row['deck_id'] as int,
        promptAudioPath: row['prompt_audio_path'] as String,
        answerAudioPath: row['answer_audio_path'] as String,
        promptText: row['prompt_text'] as String?,
        answerText: row['answer_text'] as String?,
        languageCode: row['language_code'] as String,
        origin: CardOrigin.fromDb(row['source'] as String),
        createdAt: DateTime.parse(row['created_at'] as String),
        schedule: CardSchedule.fromRow(row),
      );

  /// The same card with a new schedule (after a review).
  VocabCard withSchedule(CardSchedule schedule) => VocabCard(
        id: id,
        deckId: deckId,
        promptAudioPath: promptAudioPath,
        answerAudioPath: answerAudioPath,
        promptText: promptText,
        answerText: answerText,
        languageCode: languageCode,
        origin: origin,
        createdAt: createdAt,
        schedule: schedule,
      );

  final int id;
  final int deckId;

  /// Paths relative to the app's documents folder, always with `/`
  /// separators, e.g. `decks/3/bonjour.mp3`. See DeckLibrary.audioFile.
  final String promptAudioPath;
  final String answerAudioPath;

  /// Optional. Imported cards often leave these blank, but AI text-to-speech
  /// and pronunciation grading will need them later.
  final String? promptText;
  final String? answerText;

  final String languageCode;
  final CardOrigin origin;
  final DateTime createdAt;

  /// When FSRS wants to see this card again, and the numbers it uses to
  /// decide. Null for a new card that has never been graded.
  final CardSchedule? schedule;

  bool get isNew => schedule == null;
}

/// A card's FSRS scheduling state, stored in the `fsrs_*` columns of `cards`.
/// The scheduling code converts it to and from the fsrs package's own Card.
class CardSchedule {
  CardSchedule({
    required this.state,
    required this.step,
    required this.stability,
    required this.difficulty,
    required this.due,
    required this.lastReview,
  });

  /// Null when the row has no schedule (a new card).
  static CardSchedule? fromRow(Map<String, Object?> row) {
    final due = row['fsrs_due'] as String?;
    if (due == null) return null;
    final lastReview = row['fsrs_last_review'] as String?;
    return CardSchedule(
      state: row['fsrs_state'] as int,
      step: row['fsrs_step'] as int?,
      // SQLite may hand back a whole number as an int, hence `num`.
      stability: (row['fsrs_stability'] as num?)?.toDouble(),
      difficulty: (row['fsrs_difficulty'] as num?)?.toDouble(),
      due: DateTime.parse(due),
      lastReview: lastReview == null ? null : DateTime.parse(lastReview),
    );
  }

  /// FSRS's state number: 1 = learning, 2 = review, 3 = relearning.
  final int state;

  /// Which learning step the card is on (null once it's in review).
  final int? step;
  final double? stability;
  final double? difficulty;
  final DateTime due;
  final DateTime? lastReview;

  /// The values for the database's `fsrs_*` columns.
  Map<String, Object?> toColumns() => {
        'fsrs_state': state,
        'fsrs_step': step,
        'fsrs_stability': stability,
        'fsrs_difficulty': difficulty,
        'fsrs_due': toDbTime(due),
        'fsrs_last_review': lastReview == null ? null : toDbTime(lastReview!),
      };
}

/// Formats a time for the database: UTC, to the millisecond, e.g.
/// `2026-10-01T12:00:00.000Z`. Always the same length, so times compare
/// correctly as text in SQL (`fsrs_due <= ?`).
String toDbTime(DateTime time) => DateTime.fromMillisecondsSinceEpoch(
      time.millisecondsSinceEpoch,
      isUtc: true,
    ).toIso8601String();
