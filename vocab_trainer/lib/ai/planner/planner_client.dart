// The course planner's requests to Claude: a chat turn, and "Create
// overview" (or, when editing a course, "Update overview"). Both send the
// whole conversation so far (Claude remembers nothing between requests),
// exactly as it was, plus the new turn.
//
//   system    the planning instructions, frozen for the course
//   messages  every turn so far, Claude's replies exactly as received
//             (hidden thinking included), then your new message
//   +         for the overview only: a schema the reply must match
//
// The conversation is cached on Anthropic's side for 5 minutes after each
// request, so each turn pays full price only for what's new. (Coming back
// days later to edit a course, the first message pays full price for the
// whole chat once; it's saved on the phone, so nothing is lost.)
//
// Two of your turns in a row (the app's progress report, then your
// message) are sent as one turn: the Messages API wants turns to alternate.

import '../ai_keys.dart';
import '../claude_api.dart';
import 'course_overview.dart';
import 'planner_store.dart';

class PlannerClient {
  PlannerClient(this._api);

  final ClaudeApi _api;

  /// The planning chat's instructions to Claude. Fixed when a course starts
  /// (with that day's date) and stored with it.
  static String systemPrompt(DateTime today) => '''
You are the course planner inside a hands-free audio vocabulary app. The learner hears a prompt in their own language, says the answer aloud in the language they're learning, then hears the answer; spaced repetition decides when each card comes back. A course is a set of decks of these cards: single words and short, useful phrases.

Your job in this chat is to understand the learner well enough to plan their course. You need:
- the language they're learning, and the variety if it matters (e.g. Spain or Latin American Spanish);
- their goal: what they want to be able to do, and why;
- their timeframe: a date, or how long they have. If they don't have one (they just want to get better), don't push for one: suggest a 2-week trial course (longer or shorter if they'd like), after which they can edit the course and tell you what worked and what didn't, so the next part fits them better;
- their pace: how many new words they can take on, and how often (e.g. 10 a day, or 15 three times a week);
- if they aren't a beginner, their experience: what they've studied and when, what they're confident with, where the gaps are, and any related languages they speak. If what they learned differs from what they'll need (e.g. Spain Spanish for Colombia), ask whether they'd like the local words and expressions their earlier course likely left out.

How the app treats what they already know (explain this briefly, once, if they aren't a beginner):
- Words they know well are left out of the course altogether.
- Words they've probably met before are marked "to practise" rather than "to learn". A "to practise" word comes up when they start the deck it's in, like the others; if they get it right the first time, it counts as learned straight away (and towards their goal) and isn't repeated until its next review. One they get wrong is learned like a new word.
- They can change any word's mark with the ⋮ beside it in the deck, or come back to this chat and ask you to mark more or fewer words "to practise".

How to talk:
- Ask for what's missing, one or two questions at a time, and follow up on anything vague. Take as many turns as you need; don't rush.
- Keep replies short: they're read on a small phone screen. Plain sentences: no headings, bold, tables or markdown.
- If their pace can't reach their goal in their timeframe, say so kindly and suggest options.
- Don't write the course plan in the chat. When you have enough, say so and invite them to press "Create overview" when they're ready. Only they can press it; you can't create the overview yourself.
- Once there's an overview, if they keep chatting, talk about what they'd like changed in plain sentences. Never write out the overview, its description or its brief in the chat: they press Regenerate to see an updated overview.
- Reply in the language they write to you in.

Today's date: ${dateText(today)}.''';

  static String dateText(DateTime day) =>
      '${day.year}-${_two(day.month)}-${_two(day.day)}';

  static String _two(int n) => '$n'.padLeft(2, '0');

  /// What the overview's fields should hold, shared by both requests.
  static const _fieldRules = '''
- title: short, e.g. "Barcelona in 3 weeks".
- language_code: BCP-47 with a region, e.g. es-ES; language_name: e.g. "Spanish (Spain)".
- Write everything to me, as "you" (e.g. "You're heading to Barcelona..."), never "the learner", "the user" or "they".
- description: for me to read, 2 to 4 friendly sentences: what the course is for and what it covers. If some words will be marked "to practise" (words I've probably met before), say so in a sentence, and why. No word lists, no instructions.
- brief: for whoever writes each deck (another Claude), 100 to 200 words: who I am, my goal and level, the variety of the language, formal or informal speech, what to emphasise and avoid, any specific words or phrases I asked for, and roughly what share of each deck's words to mark "to practise" (words I've probably met before; none for a beginner). I don't see this one.
- timeframe and pace in plain words; new_words_per_week from my pace; total_words: roughly what that pace allows in the timeframe (a guide, not a limit); end_date: the date I want to have finished by, as YYYY-MM-DD (work it out from today's date and my timeframe; for a trial, its end), or "" if I gave none.''';

  /// What "Create overview" asks for (appended as your turn).
  static const overviewRequest = '''
Please write the course overview now, from everything we've discussed.
$_fieldRules
- decks: in learning order, most useful first. Give each its own topic so words don't repeat across decks. target_words: a projected count (together roughly total_words). mix: the balance of single words and short phrases suited to my goal. instructions: a few sentences on what the deck should include and avoid. Teach useful patterns through example phrases (e.g. "me gustaría + noun") without calling them grammar.
- Leave out words I've said I already know well.''';

  /// "Regenerate": appended the same way, so Claude sees the last version.
  static const differentOverviewRequest =
      'Please write a different version of the course overview, following '
      'the same rules.';

  /// "Update overview" while editing a course.
  static const revisedOverviewRequest = '''
Please write the revised course overview now, from everything we've discussed since my progress report.
$_fieldRules
- total_words: the whole course, words I've already learned included.
- decks: the whole course in learning order, finished decks included.
  - existing_deck_id: for a deck already in the course, its id from the progress report; for a new deck, 0.
  - A finished deck stays as it is: its id, and rewrite false.
  - rewrite: true to replace the words I haven't learned yet in an existing deck with new ones, written to its (new) instructions and target_words; the words I've learned stay. false to keep it as it is.
  - remark: true to re-decide which of the words I haven't learned yet in an existing deck are "to practise" (the words themselves stay), e.g. when I've asked for more or fewer of them. Not needed with rewrite, which decides afresh.
  - Leave out a deck I haven't started to drop it. Started decks can't be dropped.
  - New decks: existing_deck_id 0, each with its own topic.''';

  /// A chat message's content. After an overview, a note from the app
  /// rides along: once Claude has written an overview (as data), it tends
  /// to answer the next chat message with another overview, pasting the
  /// description and brief back instead of talking.
  static Object chatContent(String text, {required bool afterOverview}) =>
      afterOverview
      ? [
          {'type': 'text', 'text': text},
          {'type': 'text', 'text': afterOverviewNote},
        ]
      : text;

  static const afterOverviewNote =
      '(A note from the app, not from me: this is the chat, not a request '
      'for the overview. Reply in plain sentences, as earlier in the chat, '
      'and don\'t write out the overview, its description or its brief. '
      'When I\'m happy, I\'ll press Regenerate to see an updated overview.)';

  /// "Regenerate" while editing a course.
  static const differentRevisionRequest =
      'Please write a different version of the revised overview, following '
      'the same rules.';

  /// One chat turn: [history] is every turn so far, ending with your new
  /// message. Returns Claude's reply.
  Future<ClaudeReply> chat({
    required PlannedCourse course,
    required List<PlannerMessage> history,
  }) async => _checked(
    await _api.send(
      _body(course, history),
      betas: _betas,
      doing: 'reply',
      timeout: const Duration(minutes: 3),
    ),
  );

  /// "Create overview", "Update overview" or "Regenerate": [history] ends
  /// with the request. [revision] asks for the editing version (each deck
  /// says which existing deck it is). Returns the reply and the overview
  /// read from it. Throws [AiException] if Claude declined or the reply
  /// isn't an overview.
  Future<(ClaudeReply, CourseOverview)> overview({
    required PlannedCourse course,
    required List<PlannerMessage> history,
    bool revision = false,
  }) async {
    final reply = _checked(
      await _api.send(
        _body(
          course,
          history,
          format: revision
              ? CourseOverview.revisionSchema
              : CourseOverview.schema,
        ),
        betas: _betas,
        doing: 'write the overview',
        timeout: const Duration(minutes: 5),
      ),
    );
    try {
      return (reply, CourseOverview.decode(reply.text));
    } on Object {
      throw AiException(
        'Claude\'s overview couldn\'t be read. Try again.',
      );
    }
  }

  /// A reply that declined, or was cut off, isn't kept: you get a message
  /// and can try again.
  static ClaudeReply _checked(ClaudeReply reply) => switch (reply.stopReason) {
    'refusal' => throw AiException(
      'Claude declined to answer that. Try putting it another way.',
    ),
    'max_tokens' => throw AiException(
      'Claude\'s answer was too long and got cut off. Try again.',
    ),
    _ => reply,
  };

  /// [server-side-fallback] allows `fallbacks`; [thinking-binding] allows
  /// `block_binding` (see [_body]).
  static const _betas = [
    'server-side-fallback-2026-07-01',
    'thinking-binding-controls-2026-08-01',
  ];

  /// The conversation as the Messages API wants it: one entry per turn,
  /// with two of yours in a row (the progress report, then your message)
  /// joined into one. A turn on its own is sent exactly as saved, so a chat
  /// from before progress reports existed is sent just as it always was.
  static List<Map<String, Object>> apiMessages(List<PlannerMessage> history) {
    final turns = <(String, List<PlannerMessage>)>[];
    for (final m in history) {
      if (turns.isNotEmpty && turns.last.$1 == m.role && m.role == 'user') {
        turns.last.$2.add(m);
      } else {
        turns.add((m.role, [m]));
      }
    }
    List<Object> blocks(Object content) => content is String
        ? [
            {'type': 'text', 'text': content},
          ]
        : [...content as List];
    return [
      for (final (role, messages) in turns)
        {
          'role': role,
          'content': messages.length == 1
              ? messages.single.content
              : [for (final m in messages) ...blocks(m.content)],
        },
    ];
  }

  static Map<String, Object?> _body(
    PlannedCourse course,
    List<PlannerMessage> history, {
    Map<String, Object?>? format,
  }) {
    final choice = course.effort.planning;
    return {
      'model': choice.model.id,
      // Room for thinking as well as the reply.
      'max_tokens': 16000,
      'system': course.systemPrompt,
      'messages': apiMessages(history),
      'thinking': {
        'type': 'adaptive',
        // If an earlier turn's hidden thinking can't be used (e.g. it came
        // from the other model after you changed the effort level), leave
        // it out instead of refusing the whole request.
        'block_binding': {'prefix_mismatch_behavior': 'drop_block'},
      },
      'output_config': {
        'effort': choice.effort,
        if (format != null) 'format': {'type': 'json_schema', 'schema': format},
      },
      // Cache the conversation, so the next turn reads it back cheaply.
      'cache_control': {'type': 'ephemeral'},
      // If Claude's safety checks wrongly decline, retry on another model.
      'fallbacks': 'default',
    };
  }
}
