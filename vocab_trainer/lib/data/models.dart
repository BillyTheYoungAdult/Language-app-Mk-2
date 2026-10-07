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

/// I know this / Practise this, on a card (stored in `cards.mark`). A card
/// with neither is an ordinary one ("Don't know").
enum CardMark {
  /// Never drilled, and counts as learned.
  known,

  /// Already met: its first answer is recorded as Hard (once it has audio),
  /// so it skips the learning steps and comes back in a day or two.
  practise;

  static CardMark? fromDb(Object? value) =>
      values.where((m) => m.name == value).firstOrNull;
}

/// One deck: one import, one AI-made list, or one deck of a course.
class Deck {
  Deck({
    required this.id,
    required this.name,
    required this.languageCode,
    required this.createdAt,
    required this.cardCount,
    this.inReviewAll = true,
    this.courseId,
    this.coursePosition = 0,
    this.withoutAudio = 0,
    this.audioQueued = false,
    this.audioError,
  });

  /// Builds a Deck from a database row (a map of column name to value).
  /// `cardCount` and `withoutAudio` come from COUNTs in the query, not from
  /// columns.
  factory Deck.fromRow(Map<String, Object?> row) => Deck(
        id: row['id'] as int,
        name: row['name'] as String,
        languageCode: row['language_code'] as String,
        createdAt: DateTime.parse(row['created_at'] as String),
        cardCount: row['card_count'] as int? ?? 0,
        inReviewAll: (row['in_review_all'] as int? ?? 1) == 1,
        courseId: row['course_id'] as int?,
        coursePosition: row['course_position'] as int? ?? 0,
        withoutAudio: row['without_audio'] as int? ?? 0,
        audioQueued: (row['audio_queued'] as int? ?? 0) > 0,
        audioError: row['audio_error'] as String?,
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

  /// The course it belongs to, if any, and its place there (0 = first).
  final int? courseId;
  final int coursePosition;

  /// How many of its cards have no audio yet (text only, waiting for
  /// Generate).
  final int withoutAudio;

  /// Waiting for its audio to be made (or being made).
  final bool audioQueued;

  /// Why making its audio failed last time, if it did.
  final String? audioError;

  bool get needsAudio => withoutAudio > 0;
}

/// A set of decks learned in order, towards a goal: shown on Home as one
/// tile. Made by hand, imported from a folder, or (in the AI app) planned
/// with Claude.
class Course {
  Course({
    required this.id,
    required this.title,
    required this.languageCode,
    required this.description,
    required this.onHome,
    required this.createdAt,
    this.dailyGoal,
    this.endDate,
    this.baseDate,
    this.baseLearned = 0,
    this.snoozedUntil,
  });

  factory Course.fromRow(Map<String, Object?> row) => Course(
        id: row['id'] as int,
        title: row['title'] as String,
        languageCode: row['language_code'] as String,
        description: row['description'] as String? ?? '',
        onHome: row['on_home'] == 1,
        createdAt: DateTime.parse(row['created_at'] as String),
        dailyGoal: (row['daily_goal'] as num?)?.toDouble(),
        endDate: parseDbDate(row['end_date']),
        baseDate: parseDbDate(row['base_date']),
        baseLearned: row['base_learned'] as int? ?? 0,
        snoozedUntil: row['snoozed_until'] == null
            ? null
            : DateTime.parse(row['snoozed_until'] as String),
      );

  final int id;
  final String title;

  /// BCP-47, e.g. `es-CO`: the course shows under that language on Home.
  final String languageCode;

  /// For you: what the course is about. It stays on the phone.
  final String description;

  /// False while the AI app's planner is still working on it.
  final bool onHome;
  final DateTime createdAt;

  /// New words a day to stay on track (null: progress isn't tracked).
  final double? dailyGoal;

  /// When you'd like to have finished (a calendar day), if you've said.
  final DateTime? endDate;

  /// Progress is measured from this day, starting from [baseLearned] words
  /// learned. Both move on when the pace changes, so the colour doesn't jump.
  final DateTime? baseDate;
  final int baseLearned;

  /// "Not now" on the off-track message: not again until then.
  final DateTime? snoozedUntil;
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
    this.mark,
    this.markedAt,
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
        mark: CardMark.fromDb(row['mark']),
        markedAt: row['marked_at'] == null
            ? null
            : DateTime.parse(row['marked_at'] as String),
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
        mark: mark,
        markedAt: markedAt,
      );

  final int id;
  final int deckId;

  /// Paths relative to the app's documents folder, always with `/`
  /// separators, e.g. `decks/3/bonjour.mp3`. See DeckLibrary.audioFile.
  /// Empty ('') while the card is text only, waiting for its audio.
  final String promptAudioPath;
  final String answerAudioPath;

  /// Optional. Imported cards often leave these blank; text-to-speech and
  /// pronunciation grading need them.
  final String? promptText;
  final String? answerText;

  final String languageCode;
  final CardOrigin origin;
  final DateTime createdAt;

  /// When FSRS wants to see this card again, and the numbers it uses to
  /// decide. Null for a new card that has never been graded.
  final CardSchedule? schedule;

  /// I know this / Practise this, or null.
  final CardMark? mark;
  final DateTime? markedAt;

  bool get isNew => schedule == null;

  /// Whether it can be played (a text-only card waits for Generate).
  bool get hasAudio =>
      promptAudioPath.isNotEmpty && answerAudioPath.isNotEmpty;

  bool get isKnown => mark == CardMark.known;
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

  /// The columns of a card with no schedule (never answered).
  static const Map<String, Object?> cleared = {
    'fsrs_state': null,
    'fsrs_step': null,
    'fsrs_stability': null,
    'fsrs_difficulty': null,
    'fsrs_due': null,
    'fsrs_last_review': null,
  };
}

/// Formats a time for the database: UTC, to the millisecond, e.g.
/// `2026-10-01T12:00:00.000Z`. Always the same length, so times compare
/// correctly as text in SQL (`fsrs_due <= ?`).
String toDbTime(DateTime time) => DateTime.fromMillisecondsSinceEpoch(
      time.millisecondsSinceEpoch,
      isUtc: true,
    ).toIso8601String();

/// A calendar day for the database, e.g. `2026-10-06`: the phone's own day,
/// not UTC (an end date is a day, not a moment).
String toDbDate(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// Reads a [toDbDate] value back as midnight on that day; null stays null.
DateTime? parseDbDate(Object? value) {
  if (value is! String || value.isEmpty) return null;
  final parsed = DateTime.tryParse(value);
  return parsed == null ? null : DateTime(parsed.year, parsed.month, parsed.day);
}
