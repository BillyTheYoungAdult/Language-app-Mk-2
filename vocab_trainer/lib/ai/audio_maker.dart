// Makes a deck's audio with Azure's text-to-speech and saves it as a normal
// deck. Shared by Create with AI and the course planner's Generate.
//
// For each card: the prompt read by a voice for your language, the answer by
// a voice for the language you're learning. Nothing is saved until every
// clip is made, so a stopped or failed deck never ends up half made; then
// it's saved through DeckLibrary like any import (including the check that
// the audio plays).

import '../data/deck_library.dart';
import '../data/languages.dart';
import '../import/card_source.dart';
import 'ai_card_source.dart';
import 'ai_keys.dart';
import 'azure_speech.dart';

/// One card's text.
typedef CardText = ({String prompt, String answer});

class AudioMaker {
  AudioMaker(this._azure, this._library);

  final AzureSpeech _azure;
  final DeckLibrary _library;

  /// Reads every card in [cards] aloud and saves them as a deck called
  /// [name] in [languageCode]. [yourLanguage] is the prompts' language code
  /// (e.g. `en-GB`). [onClip] hears about each clip made (of two per card);
  /// [stopped] is asked between clips, and if it says yes, nothing is saved
  /// and null is returned. Throws [AiException] if Azure can't do it.
  Future<ImportResult?> makeDeck({
    required String name,
    required String languageCode,
    required String yourLanguage,
    required List<CardText> cards,
    void Function(int made, int total)? onClip,
    bool Function()? stopped,
  }) async {
    final voices = await _azure.voices();
    final answerVoice =
        AzureSpeech.pickVoice(voices, languageCode) ??
        (throw AiException(
          'Azure has no voice for ${_describe(languageCode)}, so it can\'t '
          'read the answers aloud.',
        ));
    final promptVoice =
        AzureSpeech.pickVoice(voices, yourLanguage) ??
        (throw AiException(
          'Azure has no voice for ${_describe(yourLanguage)} (Settings → AI '
          'features → Your language).',
        ));

    final total = cards.length * 2;
    var made = 0;
    final newCards = <NewCard>[];
    for (final (i, card) in cards.indexed) {
      final n = '${i + 1}'.padLeft(3, '0');
      if (stopped?.call() ?? false) return null;
      final prompt = await _azure.speak(card.prompt, promptVoice);
      onClip?.call(++made, total);
      if (stopped?.call() ?? false) return null;
      final answer = await _azure.speak(card.answer, answerVoice);
      onClip?.call(++made, total);
      newCards.add(
        NewCard(
          promptAudio: BytesSourceFile('card_${n}_prompt.mp3', prompt),
          answerAudio: BytesSourceFile('card_${n}_answer.mp3', answer),
          promptText: card.prompt,
          answerText: card.answer,
        ),
      );
    }
    if (stopped?.call() ?? false) return null;

    // Saved like an import, including the check that the audio plays.
    final prepared = await _library.prepareImport(
      name: name,
      languageCode: languageCode,
      source: AiCardSource(newCards),
    );
    return prepared.commit();
  }

  /// e.g. "French (fr-FR)".
  static String _describe(String code) =>
      commonLanguages.where((o) => o.code == code).firstOrNull?.label ?? code;
}
