// Writes an accepted course's words, one deck at a time, first to last.
//
// For each deck: mark it "writing" → gather the words you already have in
// the language (your decks) and in the course's other decks → DeckWriter
// asks Claude → the duplicate check leaves out any word already there →
// save the rest (text only; audio is stage 3) with what it cost.
//
// It belongs to the AI add-on rather than a screen, so writing carries on
// while you look at a deck or switch tabs; screens listen to it to redraw.
// If the app is closed part-way, the planner calls writeAll again when it
// opens, and it carries on with the decks still waiting.

import 'package:flutter/foundation.dart';

import '../../data/deck_library.dart';
import '../../data/languages.dart';
import '../ai_keys.dart';
import '../ai_settings.dart';
import '../claude_api.dart';
import 'deck_writer.dart';
import 'duplicates.dart';
import 'planner_store.dart';

class CourseWriter extends ChangeNotifier {
  CourseWriter({
    required this._store,
    required this._writer,
    required this._library,
    required this._settings,
  });

  final PlannerStore _store;

  /// Null without a Claude key.
  final DeckWriter? _writer;
  final DeckLibrary _library;
  final AiSettings _settings;

  bool _running = false;

  /// Whether a deck is being written right now.
  bool get running => _running;

  bool get canWrite => _writer != null;

  /// Writes every deck still waiting (or interrupted), first to last.
  Future<void> writeAll(Course course) async {
    if (_running || _writer == null || course.overview == null) return;
    _running = true;
    notifyListeners();
    try {
      for (final deck in await _store.courseDecks(course.id)) {
        if (deck.status == DeckStatus.planned ||
            deck.status == DeckStatus.writing) {
          await _write(course, deck);
        }
      }
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  /// "Rewrite this deck", or Retry after a failure. Checked against every
  /// other deck, so it can't repeat their words.
  Future<void> rewrite(Course course, CourseDeck deck) async {
    if (_running || _writer == null || course.overview == null) return;
    _running = true;
    notifyListeners();
    try {
      await _write(course, deck);
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  Future<void> _write(Course course, CourseDeck deck) async {
    final overview = course.overview!;
    await _store.setDeckStatus(deck.id, DeckStatus.writing);
    notifyListeners();
    try {
      final alreadyHave = await _wordsYouHave(overview.languageCode);
      final otherDecks = await _store.courseAnswers(
        course.id,
        exceptDeckId: deck.id,
      );
      final (reply, words) = await _writer!.write(
        overview: overview,
        deck: deck,
        yourLanguage: _describe(_settings.yourLanguage),
        alreadyHave: alreadyHave,
        otherDecks: otherDecks,
        effort: course.effort,
      );
      // Claude was told to avoid these; this catches any it didn't.
      final filter = DuplicateFilter([
        ...alreadyHave,
        ...otherDecks,
      ], language: overview.languageCode);
      final kept = [
        for (final word in words)
          if (filter.add(word.answer)) word,
      ];
      await _store.saveDeckWords(
        deck.id,
        kept,
        model: ClaudeModel.byId(reply.model),
        usage: reply.usage,
        duplicatesRemoved: words.length - kept.length,
      );
    } on AiException catch (e) {
      await _store.setDeckStatus(deck.id, DeckStatus.failed, error: e.message);
    } on Object catch (e) {
      await _store.setDeckStatus(deck.id, DeckStatus.failed, error: '$e');
    }
    notifyListeners();
  }

  /// The answers on every card you already have in [languageCode]'s
  /// language (cards imported without text can't be listed).
  Future<List<String>> _wordsYouHave(String languageCode) async {
    final base = baseLanguage(languageCode);
    final store = _library.store;
    final answers = <String>[];
    for (final deck in await store.decks()) {
      if (baseLanguage(deck.languageCode) != base) continue;
      for (final card in await store.cardsInDeck(deck.id)) {
        final answer = card.answerText?.trim();
        if (answer != null && answer.isNotEmpty) answers.add(answer);
      }
    }
    return answers;
  }

  /// e.g. "English (UK) (en-GB)".
  static String _describe(String code) =>
      commonLanguages.where((o) => o.code == code).firstOrNull?.label ?? code;
}
