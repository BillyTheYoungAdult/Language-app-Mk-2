// The AI add-on: everything the AI app has that the plain app doesn't.
// Plugged in by main_ai.dart; nothing outside lib/ai/ refers to this folder
// (test/architecture_test.dart checks).
//
//   Home screen      "Create with AI" (create_screen.dart)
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
import 'claude_client.dart';
import 'create_screen.dart';
import 'microphone.dart';
import 'pronunciation_grader.dart';

class AiAddOn extends AddOn {
  late final AppServices _app;
  late final AiSettings _settings;
  final Microphone _mic = PhoneMicrophone();

  /// Null when ai_keys.json has no key for them.
  ClaudeClient? _claude;
  AzureSpeech? _azure;

  @override
  Future<void> start(AppServices app) async {
    _app = app;
    _settings = await AiSettings.load(app.library.store);
    if (anthropicApiKey.isNotEmpty) {
      _claude = ClaudeClient(apiKey: anthropicApiKey);
    }
    if (azureSpeechKey.isNotEmpty && azureSpeechRegion.isNotEmpty) {
      _azure = AzureSpeech(key: azureSpeechKey, region: azureSpeechRegion);
    }
  }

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
