// The plain app: everything except what uses Claude (courses, making audio
// and pronunciation grading included). Built with the "plain" flavor (the
// default) and the Azure key:
//   flutter run --dart-define-from-file=ai_keys.json
// (or "Vocab Trainer (dev)" in VS Code's Run menu). It never refers to
// lib/ai/, so none of the AI code is compiled into it; a test checks that.
//
// The AI app starts from main_ai.dart instead.

import 'app.dart';

Future<void> main() => runVocabApp(flavor: 'plain');
