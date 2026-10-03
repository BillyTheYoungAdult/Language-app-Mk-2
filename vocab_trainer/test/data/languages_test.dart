// Tests the language list, display names and the guess from a deck's name.

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/data/languages.dart';

void main() {
  test('base language and display names', () {
    expect(baseLanguage('fr-FR'), 'fr');
    expect(baseLanguage('PT-br'), 'pt');
    expect(languageName('fr'), 'French');
    expect(languageName('pt'), 'Portuguese'); // Region dropped.
    expect(languageName('zh'), 'Chinese');
    expect(languageName('gd'), 'gd'); // Not in the list: shown as is.
  });

  test('every listed code is valid and appears once', () {
    final codes = [for (final l in commonLanguages) l.code];
    expect(codes.toSet(), hasLength(codes.length));
    for (final code in codes) {
      expect(code, matches(RegExp(r'^[a-z]{2,3}(-[A-Z]{2})?$')), reason: code);
    }
  });

  String? guess(String name) => suggestLanguage(name)?.code;

  test('guesses from English names', () {
    expect(guess('French basics'), 'fr-FR');
    expect(guess('GERMAN verbs 2'), 'de-DE');
    expect(guess('spanish_food'), 'es-ES');
    expect(guess('Brazilian Portuguese'), 'pt-PT'); // First listed match.
  });

  test('guesses from the language\'s own name', () {
    expect(guess('Vocabulario español'), 'es-ES');
    expect(guess('Wortschatz Deutsch'), 'de-DE');
    expect(guess('日本語 N5'), 'ja-JP');
    expect(guess('中文 HSK1'), 'zh-CN');
  });

  test('only whole words count, and nothing matches nonsense', () {
    expect(guess('Frenchay trip'), isNull);
    expect(guess('Holiday words'), isNull);
    expect(guess(''), isNull);
  });
}
