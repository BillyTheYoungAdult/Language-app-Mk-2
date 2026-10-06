// Asks Claude (Anthropic's Messages API) to write a vocabulary list.
//
// The request includes a JSON schema ("structured outputs",
// `output_config.format`), so the reply is guaranteed to be JSON in exactly
// that shape (a title and prompt/answer pairs) rather than prose to pick
// apart. (Forcing Claude to call a tool, the older way to get this, isn't
// accepted by current models.) The request goes through claude_api.dart.
// Tested with a fake web client in test/ai/claude_client_test.dart.

import 'dart:convert';

import 'ai_keys.dart';
import 'claude_api.dart';

/// One card's text: the prompt in your language, the answer in the one
/// you're learning.
class VocabPair {
  const VocabPair(this.prompt, this.answer);

  final String prompt;
  final String answer;
}

/// What Claude wrote: a suggested deck name and the pairs.
class VocabList {
  const VocabList(this.title, this.pairs);

  final String title;
  final List<VocabPair> pairs;
}

class ClaudeClient {
  ClaudeClient({required this._api, this.model = ClaudeModel.sonnet});

  final ClaudeApi _api;

  /// Sonnet: good at languages, and a list costs a few cents at most.
  final ClaudeModel model;

  /// The most cards in one list (the schema can't limit an array's length,
  /// so the prompt asks and [_parse] makes sure).
  static const maxCards = 50;

  static const _system = '''
You write vocabulary lists for a hands-free audio flashcard app. For each card the learner hears the prompt in their own language, says the answer out loud in the language they're learning, then hears the answer. Both are read aloud by text-to-speech, exactly as written.

Rules:
- Follow the learner's request for topic, level and number of cards. If they don't give a number, make 20. Never more than 50.
- Prompt: in the learner's own language. Make it unambiguous: if a word could be translated several ways, add a short hint, e.g. "you (formal)" or "bank (of a river)".
- Answer: the most natural translation, as a native speaker would say it. No brackets, notes, alternatives or transliteration.
- Articles: only if the language has them. If it does, include the article with nouns (French "la cuisine", German "die Küche"). Many languages have none, e.g. Slovenian, Polish, Russian, Japanese, Chinese: never add one to them.
- No duplicates.
- Title: a short deck name in the learner's own language, e.g. "Kitchen words".''';

  /// The shape of the reply. Structured outputs need every object to say
  /// `additionalProperties: false` and list what's `required`.
  static const _schema = {
    'type': 'object',
    'properties': {
      'title': {'type': 'string'},
      'cards': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'prompt': {'type': 'string'},
            'answer': {'type': 'string'},
          },
          'required': ['prompt', 'answer'],
          'additionalProperties': false,
        },
      },
    },
    'required': ['title', 'cards'],
    'additionalProperties': false,
  };

  /// Writes a list for [request] ("20 kitchen words for a beginner").
  /// [language] and [yourLanguage] name the languages, e.g. "French (fr-FR)".
  /// [notThese] is a list the learner asked to regenerate, so Claude makes
  /// a different one. Throws [AiException] with a message for the user.
  Future<VocabList> writeList({
    required String request,
    required String language,
    required String yourLanguage,
    List<VocabPair> notThese = const [],
  }) async {
    final message = StringBuffer()
      ..writeln('Language being learned: $language')
      ..writeln('Learner\'s own language: $yourLanguage')
      ..writeln('Request: $request');
    if (notThese.isNotEmpty) {
      message.writeln(
        '\nThe learner asked for a different list from this '
        'one, so don\'t just repeat it:',
      );
      for (final pair in notThese) {
        message.writeln('- ${pair.prompt} → ${pair.answer}');
      }
    }

    final reply = await _api.send(
      {
        'model': model.id,
        // Room for Claude's thinking as well as the list, so a long list
        // isn't cut off.
        'max_tokens': 16000,
        'system': _system,
        'messages': [
          {'role': 'user', 'content': message.toString()},
        ],
        'output_config': {
          // The reply must be JSON matching _schema.
          'format': {'type': 'json_schema', 'schema': _schema},
          // How hard Claude thinks first: a word list doesn't need much,
          // and less is quicker and cheaper.
          'effort': 'low',
        },
        // If Claude's safety checks wrongly decline a request, the API
        // retries it on another model instead of failing.
        'fallbacks': 'default',
      },
      betas: const ['server-side-fallback-2026-07-01'],
      doing: 'write the list',
    );
    return _parse(reply);
  }

  static VocabList _parse(ClaudeReply reply) {
    switch (reply.stopReason) {
      case 'refusal':
        throw AiException(
          'Claude declined to write this list. Try rewording your request.',
        );
      case 'max_tokens':
        throw AiException(
          'The list was too long to finish. Ask for fewer words.',
        );
    }
    final Map<String, dynamic> input;
    try {
      // The JSON is the reply's text (after any fallback marker: see
      // ClaudeReply.text).
      input = (jsonDecode(reply.text) as Map).cast<String, dynamic>();
    } on Object {
      throw AiException('Claude\'s answer wasn\'t a word list. Try again.');
    }

    final seen = <String>{};
    final pairs = <VocabPair>[];
    for (final card in input['cards'] as List? ?? const []) {
      if (card is! Map) continue;
      final prompt = '${card['prompt'] ?? ''}'.trim();
      final answer = '${card['answer'] ?? ''}'.trim();
      // Skip blanks and repeats.
      if (prompt.isEmpty || answer.isEmpty) continue;
      if (!seen.add(answer.toLowerCase())) continue;
      pairs.add(VocabPair(prompt, answer));
      if (pairs.length == maxCards) break;
    }
    if (pairs.isEmpty) {
      throw AiException(
        'Claude didn\'t send any words. Try rewording your '
        'request.',
      );
    }
    final title = '${input['title'] ?? ''}'.trim();
    return VocabList(title.isEmpty ? 'New words' : title, pairs);
  }
}
