// The home screen: the list of decks, an Import button, and a menu entry for
// the controls probe.

import 'package:flutter/material.dart';

import '../data/deck_library.dart';
import '../data/models.dart';
import 'deck_screen.dart';
import 'import_screen.dart';

class DecksScreen extends StatefulWidget {
  const DecksScreen({
    super.key,
    required this.library,
    required this.buildProbe,
    required this.buildSession,
  });

  final DeckLibrary library;

  /// Builds the controls probe and session screens. Passed in from
  /// main.dart, so the deck screens don't need to know about the audio
  /// handler.
  final WidgetBuilder buildProbe;
  final SessionBuilder buildSession;

  @override
  State<DecksScreen> createState() => _DecksScreenState();
}

class _DecksScreenState extends State<DecksScreen> {
  /// The decks, loading in the background. A Future is a value that arrives
  /// later, like an asyncio Task; FutureBuilder below draws a spinner until
  /// it's ready.
  late Future<List<Deck>> _decks = widget.library.store.decks();

  void _reload() {
    // Braces, not `=>`: an arrow would return the new Future from the
    // callback, and setState refuses callbacks that return a Future.
    setState(() {
      _decks = widget.library.store.decks();
    });
  }

  Future<void> _openImport() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ImportScreen(library: widget.library),
    ));
    _reload();
  }

  Future<void> _openDeck(Deck deck) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => DeckScreen(
        library: widget.library,
        deck: deck,
        buildSession: widget.buildSession,
      ),
    ));
    _reload(); // The deck may have been deleted.
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Decks'),
        actions: [
          PopupMenuButton<void>(
            itemBuilder: (_) => [
              PopupMenuItem(
                child: const Text('Controls probe'),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: widget.buildProbe)),
              ),
            ],
          ),
        ],
      ),
      body: FutureBuilder<List<Deck>>(
        future: _decks,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('Couldn\'t load decks: ${snapshot.error}'));
          }
          final decks = snapshot.data;
          if (decks == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (decks.isEmpty) {
            return const Center(child: Text('No decks yet. Tap Import.'));
          }
          return ListView(
            children: [
              for (final deck in decks)
                ListTile(
                  title: Text(deck.name),
                  subtitle: Text('${deck.languageCode} · '
                      '${deck.cardCount} card${deck.cardCount == 1 ? '' : 's'}'),
                  onTap: () => _openDeck(deck),
                ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openImport,
        icon: const Icon(Icons.folder_open),
        label: const Text('Import'),
      ),
    );
  }
}
