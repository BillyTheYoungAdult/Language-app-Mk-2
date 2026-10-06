// The duplicate check: plain code, no AI. A new word is a duplicate if its
// answer matches one you already have once capitals, punctuation and a
// leading article are ignored ("La cuisine." matches "cuisine"). Accents
// still count: "sí" (yes) and "si" (if) are different words.
//
// It's a set lookup (like a Python `set`), so checking a deck against
// thousands of words is instant.

import '../../data/languages.dart' show baseLanguage;

/// Articles ignored at the start of an answer, per base language. Per
/// language because one language's article is another's preposition:
/// Dutch "de" is "the", but Spanish "de nada" isn't "nada".
const _articles = {
  'es': {'el', 'la', 'los', 'las', 'un', 'una', 'unos', 'unas'},
  'ca': {'el', 'la', 'els', 'les', 'un', 'una'},
  'fr': {'le', 'la', 'les', 'un', 'une', 'des'},
  'it': {'il', 'lo', 'la', 'i', 'gli', 'le', 'un', 'uno', 'una'},
  'pt': {'o', 'a', 'os', 'as', 'um', 'uma'},
  'de': {'der', 'die', 'das', 'ein', 'eine'},
  'nl': {'de', 'het', 'een'},
  'en': {'the', 'a', 'an'},
};

/// [answer] reduced to what makes it the same word: lower case, no
/// punctuation, and no leading article for [language] (a code such as
/// `es-ES`; French and Italian l' too).
String duplicateKey(String answer, {String? language}) {
  final base = language == null ? null : baseLanguage(language);
  var text = answer.toLowerCase().trim();
  if (base == 'fr' || base == 'it' || base == 'ca') {
    text = text.replaceFirst(RegExp(r"^l['’]\s*"), ''); // l'eau → eau
  }
  // Anything that isn't a letter, digit or space (¿ ¡ ? ! . , …) goes.
  text = text.replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ');
  final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final articles = _articles[base] ?? const <String>{};
  if (words.length > 1 && articles.contains(words.first)) words.removeAt(0);
  return words.join(' ');
}

/// Remembers every answer seen so far, and says whether a new one is new.
class DuplicateFilter {
  DuplicateFilter(Iterable<String> existing, {this.language})
    : _seen = {
        for (final answer in existing) duplicateKey(answer, language: language),
      };

  /// The course's language (e.g. `es-ES`), for its articles.
  final String? language;
  final Set<String> _seen;

  /// True (and remembers it) if [answer] hasn't been seen before; false if
  /// it's a duplicate.
  bool add(String answer) =>
      _seen.add(duplicateKey(answer, language: language));
}
