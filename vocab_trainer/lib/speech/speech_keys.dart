// The Azure Speech key, built into the app from ai_keys.json (git-ignored) by
// --dart-define-from-file (see "Commands" in CLAUDE.md). Both apps use it to
// read cards aloud. It's fixed when the app is built: after editing
// ai_keys.json, stop the app and start it again; hot reload won't pick it up.
//
// Only the keys the app's code reads end up inside it, so the plain app holds
// these two and not the Claude key. Anyone determined could dig them out of a
// copy, so keep Azure on its free tier (NOTES.md, "AI: accounts and keys"),
// and move the keys behind a server before any public release.

/// For Azure AI Speech: reading cards aloud (and, in the AI app, grading
/// pronunciation).
const azureSpeechKey = String.fromEnvironment('AZURE_SPEECH_KEY');

/// The Azure Speech resource's region, e.g. `uksouth`.
const azureSpeechRegion = String.fromEnvironment('AZURE_SPEECH_REGION');

/// Whether both are there.
const hasAzureKey = azureSpeechKey != '' && azureSpeechRegion != '';
