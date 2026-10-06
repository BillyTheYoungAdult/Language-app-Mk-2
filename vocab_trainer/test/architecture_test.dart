// Keeps the AI features separable: nothing outside lib/ai/ may refer to it,
// except main_ai.dart (the AI app's starting file). Then the plain app
// (main.dart) can't contain any AI code, and lib/ai/ could be lifted out
// whole. See "Two apps" in CLAUDE.md.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('only main_ai.dart uses lib/ai/', () {
    final aiFolder = p.normalize('lib/ai');
    final offenders = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    for (final file in files) {
      final path = p.normalize(file.path);
      if (p.isWithin(aiFolder, path) ||
          path == p.normalize('lib/main_ai.dart')) {
        continue;
      }
      final directives = RegExp(
        r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''',
        multiLine: true,
      );
      for (final match in directives.allMatches(file.readAsStringSync())) {
        final uri = match.group(1)!;
        final String target;
        if (uri.startsWith('package:vocab_trainer/')) {
          target = p.join(
            'lib',
            uri.substring('package:vocab_trainer/'.length),
          );
        } else if (uri.contains(':')) {
          continue; // dart: or another package.
        } else {
          target = p.join(p.dirname(path), uri);
        }
        if (p.isWithin(aiFolder, p.normalize(target))) {
          offenders.add('$path imports $uri');
        }
      }
    }
    expect(offenders, isEmpty);
  });
}
