// The API keys, built into the AI app from ai_keys.json (git-ignored) by
// --dart-define-from-file (see "Commands" in CLAUDE.md). They're fixed when
// the app is built: after editing ai_keys.json, stop the app and start it
// again; hot reload won't pick them up.
//
// They end up inside the app, so anyone determined could dig them out of a
// copy. Keep the spending caps on (NOTES.md, "AI: accounts and keys"), and
// move the keys behind a server before any public release.

/// For Claude, which writes the word lists. From console.anthropic.com.
const anthropicApiKey = String.fromEnvironment('ANTHROPIC_API_KEY');

/// For Azure AI Speech: text-to-speech and pronunciation grading.
const azureSpeechKey = String.fromEnvironment('AZURE_SPEECH_KEY');

/// The Azure Speech resource's region, e.g. `uksouth`.
const azureSpeechRegion = String.fromEnvironment('AZURE_SPEECH_REGION');

/// A problem talking to an AI service, with a message meant for the user.
class AiException implements Exception {
  AiException(this.message);

  final String message;

  @override
  String toString() => message;
}
