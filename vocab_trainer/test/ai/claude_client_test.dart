// Tests the Claude client against a fake web server (package:http's
// MockClient), so nothing goes online.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocab_trainer/ai/ai_keys.dart';
import 'package:vocab_trainer/ai/claude_api.dart';
import 'package:vocab_trainer/ai/claude_client.dart';

/// A reply as Claude sends it: a thinking block (empty, as by default), then
/// the list as JSON text. [content] replaces the blocks for odd cases.
http.Response listReply(
  Map<String, Object?> list, {
  String stopReason = 'end_turn',
  List<Map<String, Object?>>? content,
}) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'stop_reason': stopReason,
      'content':
          content ??
          [
            {'type': 'thinking', 'thinking': '', 'signature': 'x'},
            {'type': 'text', 'text': jsonEncode(list)},
          ],
    }),
  ),
  200,
  headers: {'content-type': 'application/json'},
);

/// The client, talking to [client] (a fake server) with the key 'test-key'.
ClaudeClient claudeWith(http.Client client) => ClaudeClient(
  api: ClaudeApi(apiKey: 'test-key', client: client),
);

void main() {
  test('sends the request and reads the list', () async {
    late Map<String, dynamic> sent;
    late http.Request request;
    final claude = claudeWith(
      MockClient((r) async {
        request = r;
        sent = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        return listReply({
          'title': 'Kitchen words',
          'cards': [
            {'prompt': 'the kitchen', 'answer': 'la cuisine'},
            {'prompt': 'the fork', 'answer': ' la fourchette '},
            {'prompt': 'the kitchen again', 'answer': 'La cuisine'}, // Repeat.
            {'prompt': '', 'answer': 'le vide'}, // No prompt.
          ],
        });
      }),
    );

    final list = await claude.writeList(
      request: '2 kitchen words',
      language: 'French (fr-FR)',
      yourLanguage: 'English (UK) (en-GB)',
    );

    expect(request.url.toString(), 'https://api.anthropic.com/v1/messages');
    expect(request.headers['x-api-key'], 'test-key');
    expect(sent['model'], ClaudeModel.sonnet.id);
    // Structured output, not a forced tool (current models refuse those).
    expect(sent.containsKey('tool_choice'), isFalse);
    final format = (sent['output_config'] as Map)['format'] as Map;
    expect(format['type'], 'json_schema');
    final schema = format['schema'] as Map;
    expect(schema['additionalProperties'], isFalse);
    expect(schema['required'], ['title', 'cards']);
    final card = (schema['properties'] as Map)['cards']['items'] as Map;
    expect(card['additionalProperties'], isFalse);
    // The refusal fallback, with the header that allows it.
    expect(sent['fallbacks'], 'default');
    expect(
      request.headers['anthropic-beta'],
      'server-side-fallback-2026-07-01',
    );
    final message = (sent['messages'] as List).single['content'] as String;
    expect(message, contains('Language being learned: French (fr-FR)'));
    expect(message, contains('Request: 2 kitchen words'));
    expect(message, isNot(contains('different list')));

    expect(list.title, 'Kitchen words');
    expect(
      [for (final p in list.pairs) '${p.prompt} → ${p.answer}'],
      ['the kitchen → la cuisine', 'the fork → la fourchette'],
    );
  });

  test('Regenerate tells Claude what not to repeat', () async {
    late String message;
    final claude = claudeWith(
      MockClient((r) async {
        final sent = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
        message = (sent['messages'] as List).single['content'] as String;
        return listReply({
          'title': 'T',
          'cards': [
            {'prompt': 'a', 'answer': 'b'},
          ],
        });
      }),
    );
    await claude.writeList(
      request: 'r',
      language: 'L',
      yourLanguage: 'Y',
      notThese: const [VocabPair('the kitchen', 'la cuisine')],
    );
    expect(message, contains('different list'));
    expect(message, contains('- the kitchen → la cuisine'));
  });

  Future<String> problemFor(http.Response reply) async {
    final claude = claudeWith(MockClient((_) async => reply));
    try {
      await claude.writeList(request: 'r', language: 'L', yourLanguage: 'Y');
    } on AiException catch (e) {
      return e.message;
    }
    fail('expected an AiException');
  }

  test('errors become messages for the user', () async {
    expect(
      await problemFor(http.Response('{}', 401)),
      contains('didn\'t accept the API key'),
    );
    expect(await problemFor(http.Response('{}', 529)), contains('busy'));
    expect(
      await problemFor(
        http.Response(
          jsonEncode({
            'type': 'error',
            'error': {'message': 'Your credit balance is too low'},
          }),
          400,
        ),
      ),
      contains('Your credit balance is too low'),
    );
    expect(
      await problemFor(http.Response('not json', 200)),
      contains('couldn\'t be read'),
    );
    expect(
      await problemFor(listReply({'title': 'T', 'cards': []})),
      contains('didn\'t send any words'),
    );
    expect(
      await problemFor(listReply({}, stopReason: 'refusal', content: [])),
      contains('declined'),
    );
    expect(
      await problemFor(listReply({'title': 'T'}, stopReason: 'max_tokens')),
      contains('too long'),
    );
  });

  test('after a fallback, reads the second model\'s answer', () async {
    final claude = claudeWith(
      MockClient(
        (_) async => listReply(
          {},
          content: [
            {
              'type': 'fallback',
              'from': {'model': 'claude-sonnet-5-5'},
              'to': {'model': 'claude-sonnet-5'},
            },
            {
              'type': 'text',
              'text': jsonEncode({
                'title': 'T',
                'cards': [
                  {'prompt': 'a', 'answer': 'b'},
                ],
              }),
            },
          ],
        ),
      ),
    );
    final list = await claude.writeList(
      request: 'r',
      language: 'L',
      yourLanguage: 'Y',
    );
    expect(list.pairs.single.answer, 'b');
  });

  test('never more than 50 cards', () async {
    final claude = claudeWith(
      MockClient(
        (_) async => listReply({
          'title': 'T',
          'cards': [
            for (var i = 0; i < 60; i++) {'prompt': 'p$i', 'answer': 'a$i'},
          ],
        }),
      ),
    );
    final list = await claude.writeList(
      request: 'r',
      language: 'L',
      yourLanguage: 'Y',
    );
    expect(list.pairs, hasLength(ClaudeClient.maxCards));
  });

  test('no network becomes a message too', () async {
    final claude = claudeWith(
      MockClient((_) async => throw http.ClientException('offline')),
    );
    expect(
      () => claude.writeList(request: 'r', language: 'L', yourLanguage: 'Y'),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          contains('Couldn\'t reach'),
        ),
      ),
    );
  });
}
