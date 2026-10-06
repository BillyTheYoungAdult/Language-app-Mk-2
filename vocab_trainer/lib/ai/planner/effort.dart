// How much thinking (and money) the course planner puts in: which Claude
// model and effort setting each step uses. Agreed in COURSE_PLANNER.md,
// "Effort levels".

import '../claude_api.dart';

/// One step's choice: a model and its effort setting.
typedef ModelChoice = ({ClaudeModel model, String effort});

enum EffortLevel {
  quick(
    'Quick',
    'Fastest and cheapest',
    planning: (model: ClaudeModel.sonnet, effort: 'low'),
    words: (model: ClaudeModel.sonnet, effort: 'low'),
  ),
  balanced(
    'Balanced',
    'Opus plans, Sonnet writes the words',
    planning: (model: ClaudeModel.opus, effort: 'medium'),
    words: (model: ClaudeModel.sonnet, effort: 'medium'),
  ),
  thorough(
    'Thorough',
    'Opus for everything, thinking harder',
    planning: (model: ClaudeModel.opus, effort: 'high'),
    words: (model: ClaudeModel.opus, effort: 'medium'),
  );

  const EffortLevel(
    this.label,
    this.description, {
    required this.planning,
    required this.words,
  });

  final String label;
  final String description;

  /// The chat and the course overview.
  final ModelChoice planning;

  /// Writing each deck's words (stage 2).
  final ModelChoice words;

  static EffortLevel byName(String? name) =>
      values.where((e) => e.name == name).firstOrNull ?? balanced;
}
