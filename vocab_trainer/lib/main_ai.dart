// The AI app: the plain app plus the AI add-on (lib/ai/). Built with the
// "ai" flavor and the API keys:
//   flutter run --flavor ai -t lib/main_ai.dart --dart-define-from-file=ai_keys.json
// (or "Vocab Trainer AI (dev)" in VS Code's Run menu).

import 'ai/ai_add_on.dart';
import 'app.dart';

Future<void> main() => runVocabApp(flavor: 'ai', addOns: [AiAddOn()]);
