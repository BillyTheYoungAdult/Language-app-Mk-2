// Asks Claude to write one deck of an accepted course. A single question,
// not a conversation, laid out so the part that's the same for every deck
// comes first and is cached:
//
//   system  the deck-writing rules                          (same every deck)
//   user    ① the course's brief + the words you already have
//             in this language, outside the course           (same, cached)
//           ② words already in the course (its other decks, and
//             this one's learned words when it's rewritten)   (grows)
//           ③ this deck: title, topic, about N words, mix, instructions
//   format  {words: [{prompt, answer, kind, guess}]}
//
// After the first deck, ① is read back from the cache at about a tenth of
// the price.

import 'dart:convert';

import '../ai_keys.dart';
import '../claude_api.dart';
import 'course_overview.dart';
import 'effort.dart';
import 'planner_store.dart';

class DeckWriter {
  DeckWriter(this._api);

  final ClaudeApi _api;

  static const system = '''
You write one deck of a language course for a hands-free audio flashcard app. For each card the learner hears the prompt in their own language, says the answer aloud in the language they're learning, then hears the answer. Both are read aloud by text-to-speech, exactly as written.

Rules:
- Write about the number of cards asked for. A few more or fewer is fine if it suits the topic.
- Follow the course brief and this deck's instructions: the learner's goal and level, the variety of the language, and how formal to be.
- Never repeat a word or phrase from the lists of words they already have.
- prompt: in the learner's own language, unambiguous. If a word could be translated several ways, add a short hint, e.g. "you (formal)" or "bank (of a river)".
- answer: what a native speaker would naturally say. No brackets, notes, alternatives or transliteration.
- Articles: only if the language has them. If it does, include the article with nouns (French "la cuisine", German "die Küche"). Many languages have none, e.g. Slovenian, Polish, Russian, Japanese, Chinese: never add one to them.
- kind: "word" for a single word (with its article, if the language has articles), "phrase" for anything longer.
- guess: "practise" if the learner has probably met this word before, going by the course brief (which says roughly what share to mark), otherwise "new". For a beginner, everything is "new".''';

  /// The rules for re-choosing which words are "to practise".
  static const remarkSystem = '''
You help with a language course in a hands-free audio flashcard app. Some words are marked "to practise" (the learner has probably met them before) rather than "to learn". Going by the course brief, which describes the learner's experience and roughly what share to mark, choose which of this deck's words should be "to practise". List them by their answers, exactly as given; leave the rest out.''';

  static const remarkSchema = {
    'type': 'object',
    'properties': {
      'practise': {
        'type': 'array',
        'items': {'type': 'string'},
      },
    },
    'required': ['practise'],
    'additionalProperties': false,
  };

  static const schema = {
    'type': 'object',
    'properties': {
      'words': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'prompt': {'type': 'string'},
            'answer': {'type': 'string'},
            'kind': {
              'type': 'string',
              'enum': ['word', 'phrase'],
            },
            'guess': {
              'type': 'string',
              'enum': ['new', 'practise'],
            },
          },
          'required': ['prompt', 'answer', 'kind', 'guess'],
          'additionalProperties': false,
        },
      },
    },
    'required': ['words'],
    'additionalProperties': false,
  };

  /// Writes [deck]. [yourLanguage] names the language of the prompts (e.g.
  /// "English (UK) (en-GB)"). [alreadyHave]: answers already in your decks
  /// in this language, outside the course; [inCourse]: answers already in
  /// the course (its other decks, and this deck's learned words when it's
  /// rewritten). [count] is how many to write (the deck's target if not
  /// given). Returns the reply and its words (blank ones and repeats within
  /// the deck left out). Throws [AiException] with a message for the user.
  Future<(ClaudeReply, List<WordDraft>)> write({
    required CourseOverview overview,
    required CourseDeck deck,
    required String yourLanguage,
    required List<String> alreadyHave,
    required List<String> inCourse,
    required EffortLevel effort,
    int? count,
  }) async {
    final choice = effort.words;
    String list(List<String> words) =>
        words.isEmpty ? '(none)' : words.map((w) => '- $w').join('\n');
    final reply = await _api.send(
      {
        'model': choice.model.id,
        'max_tokens': 16000,
        'system': system,
        'messages': [
          {
            'role': 'user',
            'content': [
              {
                'type': 'text',
                'text':
                    'THE COURSE\n${overview.brief}\n\n'
                    'Language being learned: ${overview.languageName} '
                    '(${overview.languageCode})\n'
                    'Learner\'s own language: $yourLanguage\n\n'
                    'WORDS THEY ALREADY HAVE (don\'t repeat these)\n'
                    '${list(alreadyHave)}',
                // The same for every deck of the course: cache it.
                'cache_control': {'type': 'ephemeral'},
              },
              {
                'type': 'text',
                'text':
                    'WORDS ALREADY IN THE COURSE (don\'t repeat these)\n'
                    '${list(inCourse)}',
              },
              {
                'type': 'text',
                'text':
                    'THIS DECK\nTitle: ${deck.title}\nTopic: ${deck.topic}\n'
                    'About ${count ?? deck.targetWords} cards\nMix: ${deck.mix}\n'
                    'Instructions: ${deck.instructions}',
              },
            ],
          },
        ],
        'output_config': {
          'format': {'type': 'json_schema', 'schema': schema},
          'effort': choice.effort,
        },
        // If Claude's safety checks wrongly decline, retry on another model.
        'fallbacks': 'default',
      },
      betas: const ['server-side-fallback-2026-07-01'],
      doing: 'write the deck',
      timeout: const Duration(minutes: 3),
    );
    switch (reply.stopReason) {
      case 'refusal':
        throw AiException('Claude declined to write this deck.');
      case 'max_tokens':
        throw AiException(
          'The deck was too long to finish. Ask for fewer '
          'words.',
        );
    }
    final List<Object?> items;
    try {
      items = (jsonDecode(reply.text) as Map)['words'] as List;
    } on Object {
      throw AiException('Claude\'s answer wasn\'t a list of words. Try again.');
    }
    final seen = <String>{};
    final words = <WordDraft>[];
    for (final item in items) {
      if (item is! Map) continue;
      final prompt = '${item['prompt'] ?? ''}'.trim();
      final answer = '${item['answer'] ?? ''}'.trim();
      if (prompt.isEmpty || answer.isEmpty) continue;
      if (!seen.add(answer.toLowerCase())) continue;
      words.add(
        WordDraft(
          prompt: prompt,
          answer: answer,
          kind: item['kind'] == 'phrase' ? 'phrase' : 'word',
          guess: item['guess'] == 'new' ? 'new' : 'practise',
        ),
      );
    }
    if (words.isEmpty) {
      throw AiException('Claude didn\'t write any words for this deck.');
    }
    return (reply, words);
  }

  /// Re-chooses which of [words] (prompt, answer) are "to practise",
  /// following the brief. Returns the answers to mark. Throws
  /// [AiException] with a message for the user.
  Future<Set<String>> remark({
    required CourseOverview overview,
    required CourseDeck deck,
    required List<({String prompt, String answer})> words,
    required EffortLevel effort,
  }) async {
    final reply = await _api.send(
      {
        'model': effort.words.model.id,
        'max_tokens': 8000,
        'system': remarkSystem,
        'messages': [
          {
            'role': 'user',
            'content':
                'THE COURSE\n${overview.brief}\n\n'
                'Language being learned: ${overview.languageName} '
                '(${overview.languageCode})\n\n'
                'THE DECK: ${deck.title}\n'
                '${words.map((w) => '- ${w.prompt} → ${w.answer}').join('\n')}',
          },
        ],
        'output_config': {
          'format': {'type': 'json_schema', 'schema': remarkSchema},
          'effort': 'low',
        },
        'fallbacks': 'default',
      },
      betas: const ['server-side-fallback-2026-07-01'],
      doing: 'choose the words to practise',
      timeout: const Duration(minutes: 2),
    );
    if (reply.stopReason == 'refusal') {
      throw AiException('Claude declined to mark this deck.');
    }
    try {
      final list = (jsonDecode(reply.text) as Map)['practise'] as List;
      return {for (final answer in list) '$answer'.trim()};
    } on Object {
      throw AiException('Claude\'s answer couldn\'t be read. Try again.');
    }
  }
}
