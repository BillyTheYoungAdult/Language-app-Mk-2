// AI-made cards as a CardSource: the cards' audio is already in memory (from
// text-to-speech), and DeckLibrary saves them like any import.

import 'dart:io';
import 'dart:typed_data';

import '../data/models.dart';
import '../import/card_source.dart';

/// Audio held in memory, e.g. a clip just made by text-to-speech.
class BytesSourceFile implements SourceFile {
  BytesSourceFile(this.name, this.bytes);

  @override
  final String name;

  final Uint8List bytes;

  @override
  Future<Uint8List> readBytes() async => bytes;

  @override
  Future<void> copyTo(String destPath) => File(destPath).writeAsBytes(bytes);
}

/// Cards made by the AI features (saved with source `ai`).
class AiCardSource implements CardSource {
  AiCardSource(this.cards);

  final List<NewCard> cards;

  @override
  CardOrigin get origin => CardOrigin.ai;

  @override
  Future<CardBatch> load() async => CardBatch(cards: cards, problems: []);
}
