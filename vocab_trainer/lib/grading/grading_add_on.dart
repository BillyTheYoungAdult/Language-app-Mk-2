// Pronunciation grading, as an add-on that both apps run with: it joins
// sessions (pronunciation_grader.dart), adds its section to Settings, and
// lets "Done speaking" have a button. An add-on because it plugs into the
// same places the AI add-on does, not because it's optional.

import 'package:flutter/widgets.dart';

import '../add_ons/add_on.dart';
import '../controls/button_mapping.dart';
import '../session/session_controller.dart';
import '../speech/azure_speech.dart';
import 'grading_section.dart';
import 'grading_settings.dart';
import 'microphone.dart';
import 'pronunciation_grader.dart';

class GradingAddOn extends AddOn {
  late final GradingSettings _settings;
  AzureSpeech? _azure;
  final Microphone _mic = PhoneMicrophone();

  @override
  Future<void> start(AppServices app) async {
    _settings = await GradingSettings.load(app.library.store);
    _azure = app.azure;
  }

  @override
  List<ControlAction> get extraControls => const [ControlAction.doneSpeaking];

  @override
  Widget? buildSettings(BuildContext context) =>
      GradingSection(settings: _settings, mic: _mic);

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
