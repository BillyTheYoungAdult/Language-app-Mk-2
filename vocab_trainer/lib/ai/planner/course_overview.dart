// The course overview Claude writes when you press "Create overview": the
// course as data (title, description, pace, and its decks), plus the JSON
// schema that guarantees Claude's reply has exactly this shape.

import 'dart:convert';

/// One deck in the plan.
class PlannedDeck {
  const PlannedDeck({
    required this.title,
    required this.topic,
    required this.targetWords,
    required this.mix,
    required this.instructions,
  });

  final String title;
  final String topic;

  /// A projected count, not a limit.
  final int targetWords;

  /// The balance of words and phrases, e.g. "mostly short phrases".
  final String mix;

  /// What the deck's writer should include and avoid.
  final String instructions;

  Map<String, Object> toJson() => {
    'title': title,
    'topic': topic,
    'target_words': targetWords,
    'mix': mix,
    'instructions': instructions,
  };

  factory PlannedDeck.fromJson(Map json) => PlannedDeck(
    title: '${json['title'] ?? ''}'.trim(),
    topic: '${json['topic'] ?? ''}'.trim(),
    targetWords: ((json['target_words'] as num?)?.toInt() ?? 20).clamp(1, 500),
    mix: '${json['mix'] ?? ''}'.trim(),
    instructions: '${json['instructions'] ?? ''}'.trim(),
  );
}

class CourseOverview {
  const CourseOverview({
    required this.title,
    required this.languageCode,
    required this.languageName,
    required this.description,
    required this.timeframe,
    required this.pace,
    required this.newWordsPerWeek,
    required this.totalWords,
    required this.decks,
  });

  final String title;

  /// BCP-47 with a region, e.g. `es-ES`.
  final String languageCode;
  final String languageName;

  /// For you, and as context for whoever writes each deck: who the course is
  /// for, the goal, the level, what to emphasise.
  final String description;

  /// e.g. "3 weeks".
  final String timeframe;

  /// e.g. "15 new words a day, 5 days a week".
  final String pace;
  final int newWordsPerWeek;

  /// What the pace allows in the timeframe: a guide, not a limit.
  final int totalWords;

  /// In learning order.
  final List<PlannedDeck> decks;

  /// The decks' projected words added up.
  int get plannedWords => decks.fold(0, (sum, d) => sum + d.targetWords);

  Map<String, Object> toJson() => {
    'title': title,
    'language_code': languageCode,
    'language_name': languageName,
    'description': description,
    'timeframe': timeframe,
    'pace': pace,
    'new_words_per_week': newWordsPerWeek,
    'total_words': totalWords,
    'decks': [for (final d in decks) d.toJson()],
  };

  String encode() => jsonEncode(toJson());

  /// Reads Claude's reply (or a saved copy). Throws [FormatException] if
  /// it's not an overview with at least one deck.
  factory CourseOverview.fromJson(Map json) {
    final decks = [
      for (final d in json['decks'] as List? ?? const [])
        if (d is Map) PlannedDeck.fromJson(d),
    ].where((d) => d.title.isNotEmpty).toList();
    if (decks.isEmpty) throw const FormatException('No decks in the overview');
    return CourseOverview(
      title: '${json['title'] ?? ''}'.trim(),
      languageCode: '${json['language_code'] ?? ''}'.trim(),
      languageName: '${json['language_name'] ?? ''}'.trim(),
      description: '${json['description'] ?? ''}'.trim(),
      timeframe: '${json['timeframe'] ?? ''}'.trim(),
      pace: '${json['pace'] ?? ''}'.trim(),
      newWordsPerWeek: (json['new_words_per_week'] as num?)?.toInt() ?? 0,
      totalWords: (json['total_words'] as num?)?.toInt() ?? 0,
      decks: decks,
    );
  }

  static CourseOverview decode(String text) =>
      CourseOverview.fromJson(jsonDecode(text) as Map);

  /// The shape Claude's reply must have (structured outputs need every
  /// object to say `additionalProperties: false` and list what's required).
  static const schema = {
    'type': 'object',
    'properties': {
      'title': {'type': 'string'},
      'language_code': {'type': 'string'},
      'language_name': {'type': 'string'},
      'description': {'type': 'string'},
      'timeframe': {'type': 'string'},
      'pace': {'type': 'string'},
      'new_words_per_week': {'type': 'integer'},
      'total_words': {'type': 'integer'},
      'decks': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'title': {'type': 'string'},
            'topic': {'type': 'string'},
            'target_words': {'type': 'integer'},
            'mix': {'type': 'string'},
            'instructions': {'type': 'string'},
          },
          'required': ['title', 'topic', 'target_words', 'mix', 'instructions'],
          'additionalProperties': false,
        },
      },
    },
    'required': [
      'title',
      'language_code',
      'language_name',
      'description',
      'timeframe',
      'pace',
      'new_words_per_week',
      'total_words',
      'decks',
    ],
    'additionalProperties': false,
  };
}
