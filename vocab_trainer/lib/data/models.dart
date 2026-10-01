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

/// One imported deck. One import = one deck.
class Deck {
  Deck({
    required this.id,
    required this.name,
    required this.languageCode,
    required this.createdAt,
    required this.cardCount,
  });

  /// Builds a Deck from a database row (a map of column name to value).
  /// `cardCount` comes from a COUNT in the query, not from a column.
  factory Deck.fromRow(Map<String, Object?> row) => Deck(
        id: row['id'] as int,
        name: row['name'] as String,
        languageCode: row['language_code'] as String,
        createdAt: DateTime.parse(row['created_at'] as String),
        cardCount: row['card_count'] as int? ?? 0,
      );

  final int id;
  final String name;

  /// BCP-47 language code, e.g. `fr-FR`.
  final String languageCode;
  final DateTime createdAt;
  final int cardCount;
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
}
