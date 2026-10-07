// The course overview Claude writes when you press "Create overview" (or,
// when editing a course, "Update overview"): the course as data (title, the
// description for you, the brief for Claude, pace, end date, and its decks),
// plus the JSON schema that guarantees Claude's reply has exactly this shape.

import 'dart:convert';

import '../../data/models.dart' show parseDbDate, toDbDate;

/// One deck in the plan.
class PlannedDeck {
  const PlannedDeck({
    required this.title,
    required this.topic,
    required this.targetWords,
    required this.mix,
    required this.instructions,
    this.existingDeckId = 0,
    this.rewrite = false,
    this.remark = false,
  });

  final String title;
  final String topic;

  /// A projected count, not a limit.
  final int targetWords;

  /// The balance of words and phrases, e.g. "mostly short phrases".
  final String mix;

  /// What the deck's writer should include and avoid.
  final String instructions;

  /// When editing a course: the deck already in it that this is (0 for a
  /// new deck).
  final int existingDeckId;

  /// When editing a course: replace the words you haven't learned yet in
  /// that existing deck with new ones (your learned words stay).
  final bool rewrite;

  /// When editing a course: re-choose which of that existing deck's words
  /// you haven't learned yet are "to practise" (the words stay).
  final bool remark;

  bool get isNew => existingDeckId == 0;

  Map<String, Object> toJson() => {
    'title': title,
    'topic': topic,
    'target_words': targetWords,
    'mix': mix,
    'instructions': instructions,
    if (existingDeckId != 0) 'existing_deck_id': existingDeckId,
    if (rewrite) 'rewrite': true,
    if (remark) 'remark': true,
  };

  factory PlannedDeck.fromJson(Map json) => PlannedDeck(
    title: '${json['title'] ?? ''}'.trim(),
    topic: '${json['topic'] ?? ''}'.trim(),
    targetWords: ((json['target_words'] as num?)?.toInt() ?? 20).clamp(1, 500),
    mix: '${json['mix'] ?? ''}'.trim(),
    instructions: '${json['instructions'] ?? ''}'.trim(),
    existingDeckId: (json['existing_deck_id'] as num?)?.toInt() ?? 0,
    rewrite: json['rewrite'] == true,
    remark: json['remark'] == true,
  );
}

class CourseOverview {
  const CourseOverview({
    required this.title,
    required this.languageCode,
    required this.languageName,
    required this.description,
    required this.brief,
    required this.timeframe,
    required this.pace,
    required this.newWordsPerWeek,
    required this.totalWords,
    required this.decks,
    this.endDate,
  });

  final String title;

  /// BCP-47 with a region, e.g. `es-ES`.
  final String languageCode;
  final String languageName;

  /// For you: a short summary of the course. It stays on the phone.
  final String description;

  /// For Claude: the detail that steers every deck (your level, the variety
  /// of the language, how formal, what to include or avoid). Sent with each
  /// deck's request.
  final String brief;

  /// e.g. "3 weeks".
  final String timeframe;

  /// e.g. "15 new words a day, 5 days a week".
  final String pace;
  final int newWordsPerWeek;

  /// What the pace allows in the timeframe: a guide, not a limit.
  final int totalWords;

  /// When the course should be finished, if there's a date.
  final DateTime? endDate;

  /// In learning order.
  final List<PlannedDeck> decks;

  /// The decks' projected words added up.
  int get plannedWords => decks.fold(0, (sum, d) => sum + d.targetWords);

  /// The pace as new words a day (a week's worth spread over 7 days), for
  /// tracking progress; null without a pace.
  double? get dailyGoal => newWordsPerWeek > 0 ? newWordsPerWeek / 7 : null;

  CourseOverview copyWith({
    String? title,
    String? description,
    String? brief,
    List<PlannedDeck>? decks,
  }) =>
      CourseOverview(
        title: title ?? this.title,
        languageCode: languageCode,
        languageName: languageName,
        description: description ?? this.description,
        brief: brief ?? this.brief,
        timeframe: timeframe,
        pace: pace,
        newWordsPerWeek: newWordsPerWeek,
        totalWords: totalWords,
        decks: decks ?? this.decks,
        endDate: endDate,
      );

  Map<String, Object> toJson() => {
    'title': title,
    'language_code': languageCode,
    'language_name': languageName,
    'description': description,
    'brief': brief,
    'timeframe': timeframe,
    'pace': pace,
    'new_words_per_week': newWordsPerWeek,
    'total_words': totalWords,
    'end_date': endDate == null ? '' : toDbDate(endDate!),
    'decks': [for (final d in decks) d.toJson()],
  };

  String encode() => jsonEncode(toJson());

  /// Reads Claude's reply (or a saved copy). Throws [FormatException] if
  /// it's not an overview with at least one deck. Overviews from before the
  /// brief existed used their description for both.
  factory CourseOverview.fromJson(Map json) {
    final decks = [
      for (final d in json['decks'] as List? ?? const [])
        if (d is Map) PlannedDeck.fromJson(d),
    ].where((d) => d.title.isNotEmpty).toList();
    if (decks.isEmpty) throw const FormatException('No decks in the overview');
    final description = '${json['description'] ?? ''}'.trim();
    final brief = '${json['brief'] ?? ''}'.trim();
    return CourseOverview(
      title: '${json['title'] ?? ''}'.trim(),
      languageCode: '${json['language_code'] ?? ''}'.trim(),
      languageName: '${json['language_name'] ?? ''}'.trim(),
      description: description,
      brief: brief.isEmpty ? description : brief,
      timeframe: '${json['timeframe'] ?? ''}'.trim(),
      pace: '${json['pace'] ?? ''}'.trim(),
      newWordsPerWeek: (json['new_words_per_week'] as num?)?.toInt() ?? 0,
      totalWords: (json['total_words'] as num?)?.toInt() ?? 0,
      endDate: parseDbDate('${json['end_date'] ?? ''}'.trim()),
      decks: decks,
    );
  }

  static CourseOverview decode(String text) =>
      CourseOverview.fromJson(jsonDecode(text) as Map);

  static const _deckProperties = {
    'title': {'type': 'string'},
    'topic': {'type': 'string'},
    'target_words': {'type': 'integer'},
    'mix': {'type': 'string'},
    'instructions': {'type': 'string'},
  };

  static const _properties = {
    'title': {'type': 'string'},
    'language_code': {'type': 'string'},
    'language_name': {'type': 'string'},
    'description': {'type': 'string'},
    'brief': {'type': 'string'},
    'timeframe': {'type': 'string'},
    'pace': {'type': 'string'},
    'new_words_per_week': {'type': 'integer'},
    'total_words': {'type': 'integer'},
    'end_date': {'type': 'string'},
  };

  static const _required = [
    'title',
    'language_code',
    'language_name',
    'description',
    'brief',
    'timeframe',
    'pace',
    'new_words_per_week',
    'total_words',
    'end_date',
    'decks',
  ];

  /// The shape Claude's reply must have (structured outputs need every
  /// object to say `additionalProperties: false` and list what's required).
  static const schema = {
    'type': 'object',
    'properties': {
      ..._properties,
      'decks': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': _deckProperties,
          'required': ['title', 'topic', 'target_words', 'mix', 'instructions'],
          'additionalProperties': false,
        },
      },
    },
    'required': _required,
    'additionalProperties': false,
  };

  /// "Update overview" when editing a course: each deck also says which
  /// existing deck it is (0 for new) and whether to rewrite its unlearned
  /// words.
  static const revisionSchema = {
    'type': 'object',
    'properties': {
      ..._properties,
      'decks': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            ..._deckProperties,
            'existing_deck_id': {'type': 'integer'},
            'rewrite': {'type': 'boolean'},
            'remark': {'type': 'boolean'},
          },
          'required': [
            'title',
            'topic',
            'target_words',
            'mix',
            'instructions',
            'existing_deck_id',
            'rewrite',
            'remark',
          ],
          'additionalProperties': false,
        },
      },
    },
    'required': _required,
    'additionalProperties': false,
  };
}
