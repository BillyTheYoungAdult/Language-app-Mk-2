// The AI add-on: everything the AI app has that the plain app doesn't.
// Plugged in by main_ai.dart; nothing outside lib/ai/ refers to this folder
// (test/architecture_test.dart checks).
//
//   Home screen      "Create with AI" (create_screen.dart)
//   Navigation bar   "Course planner" (planner/planner_screen.dart)
//   Home screen      courses as deck groups, once added to Home
//   Settings         "AI features" (ai_settings_section.dart)
//   Sessions         the pronunciation grader (pronunciation_grader.dart)
//   Buttons          "Done speaking" can be given a button

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';
import '../controls/button_mapping.dart';
import '../session/session_controller.dart';
import 'ai_keys.dart';
import 'ai_settings.dart';
import 'ai_settings_section.dart';
import 'audio_maker.dart';
import 'azure_speech.dart';
import 'background_work.dart';
import 'claude_api.dart';
import 'claude_client.dart';
import 'create_screen.dart';
import 'microphone.dart';
import 'planner/course_audio.dart';
import 'planner/course_overview.dart';
import 'planner/course_writer.dart';
import 'planner/deck_writer.dart';
import 'planner/planner_client.dart';
import 'planner/planner_screen.dart';
import 'planner/planner_store.dart';
import 'pronunciation_grader.dart';

class AiAddOn extends AddOn {
  late final AppServices _app;
  late final AiSettings _settings;
  late final PlannerStore _planner;
  late final CourseWriter _courseWriter;
  late final CourseAudio _courseAudio;
  final Microphone _mic = PhoneMicrophone();

  /// Bumped when Home needs to reload (a course deck's audio is made, a
  /// course added to Home).
  final _homeChanges = ValueNotifier(0);

  /// Null when ai_keys.json has no key for them.
  ClaudeClient? _claude;
  PlannerClient? _plannerClient;
  AzureSpeech? _azure;
  AudioMaker? _audioMaker;

  @override
  Future<void> start(AppServices app) async {
    _app = app;
    _settings = await AiSettings.load(app.library.store);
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
      store: _planner,
      writer: deckWriter,
      library: app.library,
      settings: _settings,
    );
    if (azureSpeechKey.isNotEmpty && azureSpeechRegion.isNotEmpty) {
      _azure = AzureSpeech(key: azureSpeechKey, region: azureSpeechRegion);
      _audioMaker = AudioMaker(_azure!, app.library);
    }
    // Also lives as long as the app, so audio is made whatever's showing.
    _courseAudio = CourseAudio(
      store: _planner,
      maker: _audioMaker,
      settings: _settings,
      work: AndroidBackgroundWork(),
      onDeckMade: _homeChanged,
    );
  }

  void _homeChanged() => _homeChanges.value++;

  @override
  Listenable get homeChanges => _homeChanges;

  /// Each accepted course as a group of its decks that have audio. Hidden
  /// until "Add to Home screen".
  @override
  Future<List<DeckGroup>> deckGroups() async => [
    for (final course in await _planner.acceptedCourses())
      if (course.overview case final overview?) await _group(course, overview),
  ];

  Future<DeckGroup> _group(Course course, CourseOverview overview) async {
    final decks = await _planner.courseDecks(course.id);
    final ready = [
      for (final deck in decks)
        if (deck.status == DeckStatus.ready) ?deck.deckId,
    ];
    return DeckGroup(
      title: overview.title,
      subtitle: '${ready.length} of ${decks.length} decks ready',
      languageCode: overview.languageCode,
      deckIds: ready,
      description: overview.description,
      visible: course.onHome,
    );
  }

  @override
  List<AppTab> get tabs => [
    AppTab(
      label: 'Course planner',
      icon: Icons.auto_stories,
      build: (_) => PlannerScreen(
        store: _planner,
        client: _plannerClient,
        writer: _courseWriter,
        audio: _courseAudio,
        library: _app.library,
        onHomeChanged: _homeChanged,
      ),
    ),
  ];

  @override
  List<HomeAction> get homeActions => [
    HomeAction(
      label: 'Create with AI',
      icon: Icons.auto_awesome,
      buildScreen: (_) => CreateWithAiScreen(
        library: _app.library,
        settings: _app.settings,
        aiSettings: _settings,
        claude: _claude,
        audio: _audioMaker,
      ),
    ),
  ];

  @override
  List<ControlAction> get extraControls => const [ControlAction.doneSpeaking];

  @override
  Widget? buildSettings(BuildContext context) =>
      AiSettingsSection(settings: _settings, mic: _mic);

  @override
  SessionAddOn? joinSession(SessionController session) {
    if (!_settings.grading) return null;
    final azure = _azure;
    return PronunciationGrader(
      session: session,
      settings: _settings,
      mic: _mic,
      assess: azure == null
          ? null
          : (wav, text, locale) =>
                azure.assess(wav: wav, text: text, locale: locale),
    );
  }
}
