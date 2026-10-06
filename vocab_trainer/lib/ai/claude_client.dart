// Asks Claude (Anthropic's Messages API) to write a vocabulary list.
//
// The request includes a JSON schema ("structured outputs",
// `output_config.format`), so the reply is guaranteed to be JSON in exactly
// that shape (a title and prompt/answer pairs) rather than prose to pick
// apart. (Forcing Claude to call a tool, the older way to get this, isn't
// accepted by current models.) Tested with a fake web client in
// test/ai/claude_client_test.dart.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'ai_keys.dart';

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
  ClaudeClient({
    required this.apiKey,
    http.Client? client,
    this.model = defaultModel,
  }) : _client = client ?? http.Client();

  final String apiKey;
  final String model;
  final http.Client _client;

  /// Good at languages, and a list costs a few cents at most.
  static const defaultModel = 'claude-sonnet-5-5';

  static final _url = Uri.parse('https://api.anthropic.com/v1/messages');

  /// The most cards in one list (the schema can't limit an array's length,
  /// so the prompt asks and [_parse] makes sure).
  static const maxCards = 50;

  static const _system = '''
You write vocabulary lists for a hands-free audio flashcard app. For each card the learner hears the prompt in their own language, says the answer out loud in the language they're learning, then hears the answer. Both are read aloud by text-to-speech, exactly as written.

Rules:
- Follow the learner's request for topic, level and number of cards. If they don't give a number, make 20. Never more than 50.
- Prompt: in the learner's own language. Make it unambiguous: if a word could be translated several ways, add a short hint, e.g. "you (formal)" or "bank (of a river)".
- Answer: the most natural translation, as a native speaker would say it. Include the article with nouns where the language uses one (e.g. "la cuisine"). No brackets, notes, alternatives or transliteration.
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

    final http.Response response;
    try {
      response = await _client
          .post(
            _url,
            headers: {
              'x-api-key': apiKey,
              'anthropic-version': '2023-06-01',
              // Allows "fallbacks" below.
              'anthropic-beta': 'server-side-fallback-2026-07-01',
              'content-type': 'application/json',
            },
            // Encoded by hand, so accented letters always go as UTF-8.
            body: utf8.encode(
              jsonEncode({
                'model': model,
                // Room for Claude's thinking as well as the list, so a long
                // list isn't cut off.
                'max_tokens': 16000,
                'system': _system,
                'messages': [
                  {'role': 'user', 'content': message.toString()},
                ],
                'output_config': {
                  // The reply must be JSON matching _schema.
                  'format': {'type': 'json_schema', 'schema': _schema},
                  // How hard Claude thinks first: a word list doesn't need
                  // much, and less is quicker and cheaper.
                  'effort': 'low',
                },
                // If Claude's safety checks wrongly decline a request, the
                // API retries it on another model instead of failing.
                'fallbacks': 'default',
              }),
            ),
          )
          .timeout(const Duration(seconds: 90));
    } on TimeoutException {
      throw AiException('Claude took too long to answer. Try again.');
    } on Exception catch (e) {
      throw AiException(
        'Couldn\'t reach Claude. Check the phone is online. ($e)',
      );
    }

    if (response.statusCode != 200) throw AiException(_problem(response));
    return _parse(response);
  }

  /// A message for an error response.
  static String _problem(http.Response response) {
    String? detail;
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      detail = (json['error'] as Map)['message'] as String?;
    } on Object {
      // Not the usual error format: the status code will have to do.
    }
    return switch (response.statusCode) {
      401 =>
        'Claude didn\'t accept the API key. Check ANTHROPIC_API_KEY in '
            'ai_keys.json.',
      429 || 529 => 'Claude is busy right now. Try again in a minute.',
      _ =>
        'Claude couldn\'t write the list (error ${response.statusCode})'
            '${detail == null ? '.' : ': $detail'}',
    };
  }

  static VocabList _parse(http.Response response) {
    final Map<String, dynamic> input;
    try {
      // Decoded as UTF-8 by hand: the reply's header may not say so.
      final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      // Shows in VS Code's Debug Console: tokens used, i.e. what this cost.
      debugPrint('Claude usage: ${json['usage']}');
      switch (json['stop_reason']) {
        case 'refusal':
          throw AiException(
            'Claude declined to write this list. Try rewording your '
            'request.',
          );
        case 'max_tokens':
          throw AiException(
            'The list was too long to finish. Ask for fewer words.',
          );
      }
      // The reply's content is a list of blocks: Claude's thinking (empty
      // here), then the JSON as text. After a fallback there's a marker
      // block and the second model's answer, so the last text block is
      // the one to read.
      final text = (json['content'] as List).cast<Map>().lastWhere(
        (block) => block['type'] == 'text',
      );
      input = (jsonDecode(text['text'] as String) as Map)
          .cast<String, dynamic>();
    } on AiException {
      rethrow;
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
