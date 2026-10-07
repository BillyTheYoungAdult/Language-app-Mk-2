// The Claude key, built into the AI app from ai_keys.json (git-ignored) by
// --dart-define-from-file (see "Commands" in CLAUDE.md). It's fixed when the
// app is built: after editing ai_keys.json, stop the app and start it again;
// hot reload won't pick it up. (The Azure key, which both apps use, is in
// lib/speech/speech_keys.dart.)
//
// It ends up inside the app, so anyone determined could dig it out of a copy.
// Keep the spending cap on (NOTES.md, "AI: accounts and keys"), and move the
// keys behind a server before any public release.

import '../support/service_exception.dart';

export '../speech/speech_keys.dart';

/// For Claude, which writes the word lists. From console.anthropic.com.
const anthropicApiKey = String.fromEnvironment('ANTHROPIC_API_KEY');

/// A problem talking to an AI service, with a message meant for the user.
/// The same thing as the core app's [ServiceException], under the name the
/// AI code has always used.
typedef AiException = ServiceException;
