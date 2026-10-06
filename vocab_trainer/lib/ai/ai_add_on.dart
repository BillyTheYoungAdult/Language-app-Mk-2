// The AI add-on: everything the AI app has that the plain app doesn't.
// Plugged in by main_ai.dart; nothing outside lib/ai/ refers to this folder
// (test/architecture_test.dart checks).
//
//   Home screen      "Create with AI" (create_screen.dart)
//   Navigation bar   "Course planner" (planner/planner_screen.dart)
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
import 'azure_speech.dart';
import 'claude_api.dart';
import 'claude_client.dart';
import 'create_screen.dart';
import 'microphone.dart';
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
  final Microphone _mic = PhoneMicrophone();

  /// Null when ai_keys.json has no key for them.
  ClaudeClient? _claude;
  PlannerClient? _plannerClient;
  AzureSpeech? _azure;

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
    }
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
        library: _app.library,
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
        azure: _azure,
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
