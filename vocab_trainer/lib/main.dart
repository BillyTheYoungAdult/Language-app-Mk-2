// The plain app: everything except the AI features. Built with the "plain"
// flavor (the default, so plain `flutter run` gives this). It never refers to
// lib/ai/, so none of the AI code is compiled into it; a test checks that.
//
// The AI app starts from main_ai.dart instead.

import 'app.dart';

Future<void> main() => runVocabApp(flavor: 'plain');
