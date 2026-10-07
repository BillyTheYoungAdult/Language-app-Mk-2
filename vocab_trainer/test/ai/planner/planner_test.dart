// Tests the course planner's saved data, its requests to Claude (against a
// fake server) and its estimates.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/ai/ai_keys.dart';
import 'package:vocab_trainer/ai/claude_api.dart';
import 'package:vocab_trainer/ai/planner/course_overview.dart';
import 'package:vocab_trainer/ai/planner/effort.dart';
import 'package:vocab_trainer/ai/planner/estimates.dart';
import 'package:vocab_trainer/ai/planner/planner_client.dart';
import 'package:vocab_trainer/ai/planner/planner_store.dart';
import 'package:vocab_trainer/data/course_store.dart';
import 'package:vocab_trainer/data/database.dart';

/// Claude's content blocks for a reply: hidden thinking (with a signature
/// that must come back unchanged), then the text.
List<Map<String, Object?>> blocks(String text) => [
  {'type': 'thinking', 'thinking': '', 'signature': 'sig-$text'},
  {'type': 'text', 'text': text},
];

http.Response reply(
  String text, {
  String model = 'claude-opus-5-5',
  String stopReason = 'end_turn',
}) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'model': model,
      'stop_reason': stopReason,
      'content': blocks(text),
      'usage': {
        'input_tokens': 1000,
        'output_tokens': 200,
        'cache_read_input_tokens': 5000,
        'cache_creation_input_tokens': 0,
      },
    }),
  ),
  200,
);

const overview = CourseOverview(
  title: 'Barcelona in 3 weeks',
  languageCode: 'es-ES',
  languageName: 'Spanish (Spain)',
  description: 'You\'re off to Barcelona for a week.',
  brief: 'A beginner going on holiday to Barcelona; informal Spain Spanish.',
  timeframe: '3 weeks',
  pace: '15 new words a day',
  newWordsPerWeek: 105,
  totalWords: 300,
  decks: [
    PlannedDeck(
      title: 'Survival basics',
      topic: 'greetings',
      targetWords: 40,
      mix: 'mostly phrases',
      instructions: 'Greetings and please/thank you.',
    ),
    PlannedDeck(
      title: 'Eating out',
      topic: 'restaurants',
      targetWords: 60,
      mix: 'half and half',
      instructions: 'Ordering, allergies, paying.',
    ),
  ],
);

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory temp;
  late Database db;
  late PlannerStore store;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('planner_test');
    db = await openAppDatabase(
      factory: databaseFactoryFfi,
      path: p.join(temp.path, 'test.db'),
    );
    store = await PlannerStore.open(db);
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  Future<PlannedCourse> newCourse([
    EffortLevel effort = EffortLevel.balanced,
  ]) =>
      store.startCourse(
        effort: effort,
        systemPrompt: PlannerClient.systemPrompt(DateTime(2026, 10, 6)),
      );

  group('store', () {
    test('a course and its chat are saved; it stays in the planner until '
        'it\'s on Home', () async {
      // Opening again doesn't try to create the tables twice.
      store = await PlannerStore.open(db);
      expect(await store.plannerCourses(), isEmpty);

      final course = await newCourse();
      expect(course.status, PlanStatus.planning);
      expect(course.systemPrompt, contains('Today\'s date: 2026-10-06'));

      await store.addMessage(
        courseId: course.id,
        role: 'user',
        kind: MessageKind.chat,
        content: 'Barcelona in 3 weeks',
        text: 'Barcelona in 3 weeks',
      );
      await store.addMessage(
        courseId: course.id,
        role: 'assistant',
        kind: MessageKind.chat,
        content: blocks('How many words a day?'),
        text: 'How many words a day?',
        model: ClaudeModel.opus,
        usage: const ClaudeUsage(inputTokens: 1000, outputTokens: 100),
      );
      final messages = await store.messages(course.id);
      expect([for (final m in messages) m.role], ['user', 'assistant']);
      // Claude's turn comes back exactly as received, thinking included.
      expect(messages[1].content, blocks('How many words a day?'));
      expect(PlannerClient.apiMessages(messages)[1], {
        'role': 'assistant',
        'content': blocks('How many words a day?'),
      });
      expect(messages[1].cost, closeTo((1000 * 4 + 100 * 20) / 1e6, 1e-9));

      final courses = CourseStore(db);
      final real = await courses.create(
        title: overview.title,
        languageCode: overview.languageCode,
        onHome: false,
        now: DateTime(2026, 10, 6),
      );
      await store.accept(course.id, overview, real);
      final accepted = (await store.course(course.id))!;
      expect(accepted.status, PlanStatus.accepted);
      expect(accepted.courseId, real);
      expect(accepted.overview!.brief, overview.brief);
      expect((await store.courseFor(real))!.id, course.id);
      expect([for (final c in await store.plannerCourses()) c.id], [course.id]);

      // On Home, it leaves the planner.
      await courses.putOnHome(real, DateTime(2026, 10, 7));
      expect(await store.plannerCourses(), isEmpty);
    });

    test('an old overview, from before the brief, uses its description for '
        'both', () {
      final json = overview.toJson()..remove('brief');
      final old = CourseOverview.fromJson(json);
      expect(old.brief, old.description);
      expect(old.endDate, isNull);
    });

    test('only an unanswered message of yours can be taken back', () async {
      final course = await newCourse();
      final claude = await store.addMessage(
        courseId: course.id,
        role: 'assistant',
        kind: MessageKind.chat,
        content: blocks('Hi'),
        text: 'Hi',
      );
      final mine = await store.addMessage(
        courseId: course.id,
        role: 'user',
        kind: MessageKind.chat,
        content: 'Hello',
        text: 'Hello',
      );
      await store.removeUnanswered(claude); // Not yours: stays.
      await store.removeUnanswered(mine);
      expect([for (final m in await store.messages(course.id)) m.text], ['Hi']);
    });
  });

  group('requests', () {
    late List<Map<String, dynamic>> sent;
    late List<http.Request> requests;
    late List<http.Response> replies;

    PlannerClient client() => PlannerClient(
      ClaudeApi(
        apiKey: 'k',
        client: MockClient((r) async {
          requests.add(r);
          sent.add(
            jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>,
          );
          return replies.removeAt(0);
        }),
      ),
    );

    setUp(() {
      sent = [];
      requests = [];
      replies = [];
    });

    test('each turn sends the frozen system prompt and the whole chat, '
        'Claude\'s turns exactly as received', () async {
      final course = await newCourse();
      final planner = client();
      replies.addAll([reply('How long do you have?'), reply('And your pace?')]);

      Future<void> say(String text) async {
        await store.addMessage(
          courseId: course.id,
          role: 'user',
          kind: MessageKind.chat,
          content: text,
          text: text,
        );
        final answer = await planner.chat(
          course: course,
          history: await store.messages(course.id),
        );
        await store.addMessage(
          courseId: course.id,
          role: 'assistant',
          kind: MessageKind.chat,
          content: answer.content,
          text: answer.text,
          model: ClaudeModel.byId(answer.model),
          usage: answer.usage,
        );
      }

      await say('Spanish for Barcelona');
      await say('3 weeks');

      final first = sent[0];
      final second = sent[1];
      expect(first['model'], 'claude-opus-5-5'); // Balanced plans with Opus.
      expect(first['output_config'], {'effort': 'medium'});
      expect(second['system'], first['system']); // Never changes.
      // The second request starts with the first one's messages, unchanged.
      final firstMessages = first['messages'] as List;
      final secondMessages = second['messages'] as List;
      expect(secondMessages.take(firstMessages.length), firstMessages);
      expect(secondMessages, [
        {'role': 'user', 'content': 'Spanish for Barcelona'},
        {'role': 'assistant', 'content': blocks('How long do you have?')},
        {'role': 'user', 'content': '3 weeks'},
      ]);
      // Caching, fallback, and leaving out unusable thinking instead of
      // failing.
      expect(first['cache_control'], {'type': 'ephemeral'});
      expect(first['fallbacks'], 'default');
      expect(first['thinking'], {
        'type': 'adaptive',
        'block_binding': {'prefix_mismatch_behavior': 'drop_block'},
      });
      expect(
        requests.first.headers['anthropic-beta'],
        'server-side-fallback-2026-07-01,thinking-binding-controls-2026-08-01',
      );
    });

    test('Quick uses Sonnet with low effort', () async {
      final course = await newCourse(EffortLevel.quick);
      replies.add(reply('Hi', model: 'claude-sonnet-5-5'));
      await store.addMessage(
        courseId: course.id,
        role: 'user',
        kind: MessageKind.chat,
        content: 'Hi',
        text: 'Hi',
      );
      await client().chat(
        course: course,
        history: await store.messages(course.id),
      );
      expect(sent.single['model'], 'claude-sonnet-5-5');
      expect(sent.single['output_config'], {'effort': 'low'});
    });

    test('the progress report and your message go as one turn', () {
      PlannerMessage message(int id, String role, Object content,
              [MessageKind kind = MessageKind.chat]) =>
          PlannerMessage(
            id: id,
            role: role,
            kind: kind,
            content: content,
            text: '',
          );
      final turns = PlannerClient.apiMessages([
        message(1, 'user', 'Barcelona'),
        message(2, 'assistant', blocks('Got it')),
        message(3, 'user', 'REPORT', MessageKind.progress),
        message(4, 'user', 'I have less time now'),
      ]);
      expect(turns, [
        {'role': 'user', 'content': 'Barcelona'},
        {'role': 'assistant', 'content': blocks('Got it')},
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'REPORT'},
            {'type': 'text', 'text': 'I have less time now'},
          ],
        },
      ]);
    });

    test('after an overview, a chat message carries the app\'s note', () {
      // Before: just your words, as always.
      expect(PlannerClient.chatContent('Hi', afterOverview: false), 'Hi');
      // After: your words, then the note asking for plain sentences rather
      // than another overview.
      final content =
          PlannerClient.chatContent('More food words', afterOverview: true)
              as List;
      expect(content[0], {'type': 'text', 'text': 'More food words'});
      expect(content[1]['text'], contains('not a request for the overview'));
    });

    test('the planning instructions cover no deadline, and what you know', () {
      final prompt = PlannerClient.systemPrompt(DateTime(2026, 10, 7));
      expect(prompt, contains('2-week trial'));
      expect(prompt, contains('"to practise"'));
      expect(prompt, contains('Never write out the overview'));
      expect(PlannerClient.revisedOverviewRequest, contains('remark'));
    });

    test('Update overview asks which deck each one is', () async {
      final course = await newCourse();
      final revised = CourseOverview.fromJson({
        ...overview.toJson(),
        'end_date': '2026-11-01',
        'decks': [
          {
            ...overview.decks[0].toJson(),
            'existing_deck_id': 12,
            'rewrite': false,
          },
          {
            ...overview.decks[1].toJson(),
            'existing_deck_id': 0,
            'rewrite': false,
          },
        ],
      });
      replies.add(reply(revised.encode()));
      await store.addMessage(
        courseId: course.id,
        role: 'user',
        kind: MessageKind.overviewRequest,
        content: PlannerClient.revisedOverviewRequest,
        text: '',
      );
      final (_, written) = await client().overview(
        course: course,
        history: await store.messages(course.id),
        revision: true,
      );
      final format = (sent.single['output_config'] as Map)['format'] as Map;
      final deckSchema =
          (((format['schema'] as Map)['properties'] as Map)['decks']
                  as Map)['items']
              as Map;
      expect(deckSchema['required'], contains('existing_deck_id'));
      expect(written.decks[0].existingDeckId, 12);
      expect(written.decks[1].isNew, isTrue);
      expect(written.endDate, DateTime(2026, 11, 1));
      expect(written.dailyGoal, 15);
    });

    test('the overview request carries the schema and is read back', () async {
      final course = await newCourse();
      replies.add(reply(overview.encode()));
      await store.addMessage(
        courseId: course.id,
        role: 'user',
        kind: MessageKind.overviewRequest,
        content: PlannerClient.overviewRequest,
        text: 'You asked for the course overview.',
      );
      final (_, written) = await client().overview(
        course: course,
        history: await store.messages(course.id),
      );
      final format = (sent.single['output_config'] as Map)['format'] as Map;
      expect(format['type'], 'json_schema');
      expect((format['schema'] as Map)['additionalProperties'], isFalse);
      expect(written.title, 'Barcelona in 3 weeks');
      expect([for (final d in written.decks) d.targetWords], [40, 60]);
      expect(written.plannedWords, 100);
    });

    test(
      'a refusal, a cut-off reply or a non-overview becomes a message',
      () async {
        final course = await newCourse();
        final history = [
          await store.addMessage(
            courseId: course.id,
            role: 'user',
            kind: MessageKind.chat,
            content: 'Hi',
            text: 'Hi',
          ),
        ];
        Future<String> problem(Future<Object?> Function() call) async {
          try {
            await call();
          } on AiException catch (e) {
            return e.message;
          }
          fail('expected an AiException');
        }

        replies.add(reply('', stopReason: 'refusal'));
        expect(
          await problem(() => client().chat(course: course, history: history)),
          contains('declined'),
        );
        replies.add(reply('Hello', stopReason: 'max_tokens'));
        expect(
          await problem(() => client().chat(course: course, history: history)),
          contains('cut off'),
        );
        replies.add(reply('not an overview'));
        expect(
          await problem(
            () => client().overview(course: course, history: history),
          ),
          contains('couldn\'t be read'),
        );
      },
    );
  });

  group('estimates', () {
    test('cost ranges, audio time and the free-tier share', () {
      final estimate = CourseEstimate.of(
        overview: overview,
        effort: EffortLevel.balanced,
        planningSoFar: 0.042,
      );
      expect(estimate.decks, hasLength(2));
      for (final deck in estimate.decks) {
        expect(deck.low, lessThan(deck.high));
        expect(deck.high, lessThan(0.10)); // A deck costs pennies.
      }
      // 100 cards = 200 clips at 20 a minute.
      expect(estimate.audioMinutes, 10);
      expect(estimate.audioShareOfFreeTier, closeTo(0.007, 0.001));
      // Thorough writes the words with Opus, so it costs more.
      final thorough = CourseEstimate.of(
        overview: overview,
        effort: EffortLevel.thorough,
        planningSoFar: 0,
      );
      expect(thorough.wordsHigh, greaterThan(estimate.wordsHigh));
    });

    test('money is shown simply', () {
      expect(formatDollars(0.004), 'under \$0.01');
      expect(formatDollars(0.123), '\$0.12');
      expect(formatDollarRange(0.08, 0.2), '\$0.08–\$0.20');
      expect(formatDollarRange(0.001, 0.004), 'under \$0.01');
    });
  });
}
