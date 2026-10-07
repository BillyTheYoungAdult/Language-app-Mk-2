// The AI add-on: everything the AI app has that the plain app doesn't, which
// is everything that uses Claude. Plugged in by main_ai.dart; nothing outside
// lib/ai/ refers to this folder (test/architecture_test.dart checks).
//
//   Add menu         "Create with AI" (create_screen.dart)
//   Navigation bar   "Course planner" (planner/planner_screen.dart)
//   Courses          "Edit course" and "Claude's brief" in a planned course's
//                    ⋮ menu; notes on decks being written
//   Deck screens     a planned deck's instructions, Edit deck and Rewrite
//   Settings         "AI features": whether the Claude key is there
//
// Making audio, courses, progress and pronunciation grading are in the core
// app: both apps have them.

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';
import '../data/models.dart';
import '../ui/settings_screen.dart';
import 'ai_keys.dart';
import 'claude_api.dart';
import 'claude_client.dart';
import 'create_screen.dart';
import 'planner/course_writer.dart';
import 'planner/deck_header.dart';
import 'planner/deck_writer.dart';
import 'planner/plan_actions.dart';
import 'planner/planner_client.dart';
import 'planner/planner_screen.dart';
import 'planner/planner_store.dart';

class AiAddOn extends AddOn {
  static const plannerTab = 'Course planner';

  late final AppServices _app;
  late final PlannerStore _planner;
  late final CourseWriter _courseWriter;
  late final PlanActions _actions;

  /// Bumped when Home and course screens need to reload (a deck written, a
  /// course accepted, added to Home or changed).
  final _homeChanges = ValueNotifier(0);

  /// "Edit course" on Home: the planner's course for the planner to show.
  final _select = ValueNotifier<int?>(null);

  /// Null when ai_keys.json has no Claude key.
  ClaudeClient? _claude;
  PlannerClient? _plannerClient;

  @override
  Future<void> start(AppServices app) async {
    _app = app;
    _planner = await PlannerStore.open(app.library.store.database);
    DeckWriter? deckWriter;
    if (anthropicApiKey.isNotEmpty) {
      // One connection to Claude, shared by everything that asks it things.
      final api = ClaudeApi(apiKey: anthropicApiKey);
      _claude = ClaudeClient(api: api);
      _plannerClient = PlannerClient(api);
      deckWriter = DeckWriter(api);
    }
    // Lives as long as the app, so writing a course's decks carries on
    // whichever screen is showing.
    _courseWriter = CourseWriter(
      planner: _planner,
      writer: deckWriter,
      library: app.library,
      settings: app.settings,
      onDeckWritten: _deckWritten,
    );
    _actions = PlanActions(
      planner: _planner,
      courses: app.courses,
      library: app.library,
      writer: _courseWriter,
      onChanged: _homeChanged,
    );
  }

  void _homeChanged() => _homeChanges.value++;

  /// A deck's words are written: Home reloads, and if the course is on Home
  /// already (a deck rewritten), its audio gets made.
  Future<void> _deckWritten(PlannedCourse course) async {
    _homeChanged();
    final id = course.courseId;
    if (id == null) return;
    final real = await _app.courses.course(id);
    if (real != null && real.onHome && _app.settings.keepNextDeckReady) {
      await _app.audio.keepAhead(id);
    }
  }

  /// Home and course screens reload when something here changes, or the
  /// writer starts or finishes a deck (for its "Claude is writing it…").
  @override
  Listenable get homeChanges => Listenable.merge([_homeChanges, _courseWriter]);

  @override
  List<AppTab> get tabs => [
    AppTab(
      label: plannerTab,
      icon: Icons.auto_stories,
      build: (_) => PlannerScreen(
        store: _planner,
        client: _plannerClient,
        writer: _courseWriter,
        actions: _actions,
        cards: _app.library.store,
        ui: _app.ui,
        select: _select,
      ),
    ),
  ];

  @override
  List<HomeAction> get homeActions => [
    HomeAction(
      label: 'Create with AI',
      icon: Icons.auto_awesome,
      description: 'Claude writes a deck from what you ask for.',
      buildScreen: (_) => CreateWithAiScreen(
        library: _app.library,
        settings: _app.settings,
        claude: _claude,
        ui: _app.ui,
        canMakeAudio: _app.audio.canMakeAudio,
      ),
    ),
  ];

  @override
  Future<Map<int, DeckNote>> deckNotes(int courseId) async {
    final course = await _planner.courseFor(courseId);
    if (course == null) return const {};
    return {
      for (final deck in await _planner.courseDecks(course.id))
        deck.deckId: ?_note(course, deck),
    };
  }

  DeckNote? _note(PlannedCourse course, CourseDeck deck) => switch (deck
      .status) {
    DeckStatus.planned => const DeckNote('Waiting for Claude to write it'),
    DeckStatus.writing => const DeckNote('Claude is writing it…', busy: true),
    DeckStatus.failed => DeckNote(
      'Couldn\'t write it: ${deck.error ?? 'unknown error'}',
      isError: true,
      action: MenuAction(
        label: 'Retry',
        run: (_) => _courseWriter.rewrite(course, deck),
      ),
    ),
    DeckStatus.remark => const DeckNote('Re-choosing its words to practise…'),
    DeckStatus.written => null,
  };

  @override
  Future<List<MenuAction>> courseActions(Course course) async {
    final planned = await _planner.courseFor(course.id);
    if (planned == null || !course.onHome) return const [];
    return [
      MenuAction(
        label: 'Edit course',
        offerWhenBehind: true,
        run: (context) => _editCourse(context, planned),
      ),
      if (planned.overview case final overview?)
        MenuAction(
          label: 'Claude\'s brief',
          run: (context) => showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Claude\'s brief'),
              content: SingleChildScrollView(
                child: Text('${overview.brief}\n\n$briefInfo'),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        ),
    ];
  }

  /// "Edit course": the progress report goes into the chat, and the planner
  /// opens on the course (it stays on Home meanwhile).
  Future<void> _editCourse(BuildContext context, PlannedCourse course) async {
    await _actions.startEditing(course);
    if (!context.mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _app.tabs.show(plannerTab);
    // Null first, so choosing the same course again still notifies.
    _select.value = null;
    _select.value = course.id;
  }

  @override
  Widget? buildDeckHeader(BuildContext context, Deck deck) =>
      deck.courseId == null
      ? null
      : PlannerDeckHeader(
          planner: _planner,
          writer: _courseWriter,
          deckId: deck.id,
        );

  @override
  Widget? buildSettings(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SettingsHeading('AI features'),
      ListTile(
        title: const Text('Claude (writes word lists and plans courses)'),
        subtitle: Text(
          anthropicApiKey.isNotEmpty
              ? 'Key added'
              : 'No key yet: add it to ai_keys.json',
        ),
      ),
    ],
  );
}
