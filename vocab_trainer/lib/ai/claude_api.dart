// The one place that talks to Claude (Anthropic's Messages API): sends a
// request, turns failures into messages for the user, and reads the reply
// and what it cost. Create with AI (claude_client.dart) and the course
// planner (planner/) both build their requests and hand them to [ClaudeApi].

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'ai_keys.dart';

/// The Claude models the app uses, with their prices in US dollars per
/// million tokens (a token is roughly ¾ of a word). Used for estimates and
/// for showing what's been spent.
enum ClaudeModel {
  sonnet(
    'claude-sonnet-5-5',
    'Sonnet',
    input: 2,
    output: 10,
    cacheWrite: 2.5,
    cacheRead: 0.2,
  ),
  opus(
    'claude-opus-5-5',
    'Opus',
    input: 4,
    output: 20,
    cacheWrite: 5,
    cacheRead: 0.2,
  );

  const ClaudeModel(
    this.id,
    this.label, {
    required this.input,
    required this.output,
    required this.cacheWrite,
    required this.cacheRead,
  });

  final String id;
  final String label;
  final double input;
  final double output;

  /// Saving a prompt to the cache (for 5 minutes) costs a bit more than
  /// plain input...
  final double cacheWrite;

  /// ...and reading it back costs far less.
  final double cacheRead;

  static ClaudeModel? byId(String id) =>
      values.where((m) => m.id == id).firstOrNull;
}

/// What one reply used, from its `usage` field.
class ClaudeUsage {
  const ClaudeUsage({
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.cacheReadTokens = 0,
    this.cacheWriteTokens = 0,
  });

  factory ClaudeUsage.fromJson(Map? json) {
    int read(String key) => (json?[key] as num?)?.toInt() ?? 0;
    return ClaudeUsage(
      inputTokens: read('input_tokens'),
      outputTokens: read('output_tokens'),
      cacheReadTokens: read('cache_read_input_tokens'),
      cacheWriteTokens: read('cache_creation_input_tokens'),
    );
  }

  final int inputTokens;
  final int outputTokens;
  final int cacheReadTokens;
  final int cacheWriteTokens;

  /// In US dollars, at [model]'s prices.
  double cost(ClaudeModel model) =>
      (inputTokens * model.input +
          outputTokens * model.output +
          cacheReadTokens * model.cacheRead +
          cacheWriteTokens * model.cacheWrite) /
      1e6;
}

/// Claude's reply.
class ClaudeReply {
  ClaudeReply({
    required this.content,
    required this.stopReason,
    required this.model,
    required this.usage,
  });

  /// The content blocks exactly as received (Claude's hidden thinking, the
  /// text, and after a fallback a marker block). A conversation must send
  /// them back unchanged on its next turn.
  final List<Map<String, dynamic>> content;

  /// `end_turn` normally; `refusal` if Claude declined; `max_tokens` if the
  /// reply was cut off.
  final String? stopReason;

  /// The model that actually answered (a fallback may have stepped in).
  final String model;
  final ClaudeUsage usage;

  /// The visible text. After a fallback, only the second model's answer
  /// (the blocks after the last fallback marker).
  String get text {
    final lastFallback = content.lastIndexWhere((b) => b['type'] == 'fallback');
    return [
      for (final block in content.skip(lastFallback + 1))
        if (block['type'] == 'text') block['text'] as String,
    ].join();
  }

  /// What this reply cost, in US dollars.
  double get cost => usage.cost(ClaudeModel.byId(model) ?? ClaudeModel.opus);
}

class ClaudeApi {
  ClaudeApi({required this.apiKey, http.Client? client})
    : _client = client ?? http.Client();

  final String apiKey;
  final http.Client _client;

  static final _url = Uri.parse('https://api.anthropic.com/v1/messages');

  /// Sends [body] (a Messages API request) and returns the reply. [betas]
  /// switches on newer API features; [doing] finishes "Claude couldn't …"
  /// in error messages (e.g. "write the list"). Throws [AiException] with a
  /// message for the user if Claude can't be reached or says no.
  Future<ClaudeReply> send(
    Map<String, Object?> body, {
    List<String> betas = const [],
    String doing = 'answer',
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            _url,
            headers: {
              'x-api-key': apiKey,
              'anthropic-version': '2023-06-01',
              if (betas.isNotEmpty) 'anthropic-beta': betas.join(','),
              'content-type': 'application/json',
            },
            // Encoded by hand, so accented letters always go as UTF-8.
            body: utf8.encode(jsonEncode(body)),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw AiException('Claude took too long to answer. Try again.');
    } on Exception catch (e) {
      throw AiException(
        'Couldn\'t reach Claude. Check the phone is online. ($e)',
      );
    }

    if (response.statusCode != 200) {
      throw AiException(_problem(response, doing));
    }
    try {
      // Decoded as UTF-8 by hand: the reply's header may not say so.
      final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      final reply = ClaudeReply(
        content: [
          for (final block in json['content'] as List)
            (block as Map).cast<String, dynamic>(),
        ],
        stopReason: json['stop_reason'] as String?,
        model: json['model'] as String? ?? '${body['model']}',
        usage: ClaudeUsage.fromJson(json['usage'] as Map?),
      );
      // Shows in VS Code's Debug Console: tokens used, i.e. what this cost.
      debugPrint(
        'Claude (${reply.model}): ${json['usage']} = '
        '\$${reply.cost.toStringAsFixed(4)}',
      );
      return reply;
    } on Object {
      throw AiException('Claude\'s answer couldn\'t be read. Try again.');
    }
  }

  /// A message for an error response.
  static String _problem(http.Response response, String doing) {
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
        'Claude couldn\'t $doing (error ${response.statusCode})'
            '${detail == null ? '.' : ': $detail'}',
    };
  }
}
