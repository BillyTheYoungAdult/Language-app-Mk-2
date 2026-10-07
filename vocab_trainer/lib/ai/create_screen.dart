// "Create with AI": ask for a word list, check what Claude wrote, then save
// it as a deck.
//
//   asking    language + request → "Write my list"
//   writing   Claude is writing…
//   checking  the list, with ✕ on each pair; Import / Regenerate / Change
//             prompt
//   done      saved as a deck of text-only cards; Azure reads them aloud in
//             the background (like Generate on any deck), and the deck can
//             be learned as soon as that's done

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';
import '../data/card_store.dart';
import '../data/deck_library.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../speech/audio_estimate.dart';
import '../speech/azure_speech.dart' show speechLocale;
import '../ui/language_picker.dart';
import 'ai_keys.dart';
import 'claude_client.dart';

class CreateWithAiScreen extends StatefulWidget {
  const CreateWithAiScreen({
    super.key,
    required this.library,
    required this.settings,
    required this.claude,
    required this.ui,
    required this.canMakeAudio,
  });

  final DeckLibrary library;
  final Settings settings;

  /// Null without a Claude key (the screen says so).
  final ClaudeClient? claude;

  /// Makes the deck's audio in the background.
  final CoreUi ui;

  /// False without an Azure key.
  final bool canMakeAudio;

  @override
  State<CreateWithAiScreen> createState() => _CreateWithAiScreenState();
}

enum _Stage { asking, writing, checking, done }

class _CreateWithAiScreenState extends State<CreateWithAiScreen> {
  final _language = TextEditingController();
  final _request = TextEditingController();
  final _deckName = TextEditingController();

  _Stage _stage = _Stage.asking;
  List<VocabPair> _pairs = [];
  String? _error;

  /// How many cards were saved.
  int _saved = 0;

  @override
  void initState() {
    super.initState();
    // Start with the home screen's language, if there's one.
    final home = widget.settings.homeLanguage;
    final option = languageOptions(
      widget.settings,
    ).where((o) => o.base == home).firstOrNull;
    if (option != null) _language.text = option.label;
    for (final c in [_language, _request, _deckName]) {
      c.addListener(_redraw);
    }
  }

  void _redraw() => setState(() {});

  @override
  void dispose() {
    for (final c in [_language, _request, _deckName]) {
      c
        ..removeListener(_redraw)
        ..dispose();
    }
    super.dispose();
  }

  String? get _code => languageCodeFromText(_language.text, widget.settings);

  /// e.g. "French (fr-FR)", for Claude.
  String _describe(String code) =>
      languageOptions(
        widget.settings,
      ).where((o) => o.code == code).firstOrNull?.label ??
      code;

  Future<void> _write({bool again = false}) async {
    final claude = widget.claude!;
    final code = _code!;
    final notThese = again ? _pairs : const <VocabPair>[];
    setState(() {
      _stage = _Stage.writing;
      _error = null;
    });
    try {
      final list = await claude.writeList(
        request: _request.text.trim(),
        language: _describe(code),
        yourLanguage: _describe(widget.settings.yourLanguage),
        notThese: notThese,
      );
      if (!mounted) return;
      setState(() {
        _pairs = list.pairs;
        _deckName.text = list.title;
        _stage = _Stage.checking;
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _stage = again ? _Stage.checking : _Stage.asking;
      });
    }
  }

  /// Saves the list as a deck of text-only cards, and starts making its
  /// audio in the background.
  Future<void> _import() async {
    final pairs = List.of(_pairs);
    final deckId = await widget.library.createTextDeck(
      name: _deckName.text.trim(),
      languageCode: _code!,
      origin: CardOrigin.ai,
      cards: [
        for (final p in pairs)
          NewCardRow(promptText: p.prompt, answerText: p.answer),
      ],
    );
    final deck = await widget.library.store.deck(deckId);
    if (!mounted) return;
    setState(() {
      _saved = pairs.length;
      _stage = _Stage.done;
    });
    if (deck != null) await widget.ui.generate(context, [deck]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create with AI')),
      body: switch (_stage) {
        _Stage.asking => _buildAsking(context),
        _Stage.writing => _busy('Claude is writing your list…'),
        _Stage.checking => _buildChecking(context),
        _Stage.done => _buildDone(context),
      },
    );
  }

  Widget _buildAsking(BuildContext context) {
    final claude = widget.claude;
    final code = _code;
    final canWrite =
        claude != null && code != null && _request.text.trim().isNotEmpty;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Say what you\'d like to learn, and Claude will write the '
          'words. You can check them before anything is saved.',
        ),
        const SizedBox(height: 16),
        LanguagePicker(controller: _language, settings: widget.settings),
        if (code != null && speechLocale(code) == null) ...[
          const SizedBox(height: 4),
          _errorText(
            context,
            'This language has no real code, so the '
            'audio can\'t be made. Add one with Custom… (e.g. gd).',
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _request,
          minLines: 2,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'What would you like to learn?',
            hintText: 'e.g. 20 kitchen words for a beginner',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Prompts will be in ${_describe(widget.settings.yourLanguage)} '
          '(Settings → Your language).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: canWrite ? _write : null,
          child: const Text('Write my list'),
        ),
        if (claude == null) ...[
          const SizedBox(height: 12),
          _errorText(
            context,
            'Add your Claude key to ai_keys.json first '
            '(see NOTES.md, "AI: accounts and keys").',
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          _errorText(context, _error!),
        ],
      ],
    );
  }

  Widget _buildChecking(BuildContext context) {
    final theme = Theme.of(context);
    final count = _pairs.length;
    final canImport =
        count > 0 &&
        _deckName.text.trim().isNotEmpty &&
        speechLocale(_code ?? '') != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _deckName,
            decoration: const InputDecoration(labelText: 'Deck name'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '$count word${count == 1 ? '' : 's'} · tap ✕ to drop one',
            style: theme.textTheme.bodySmall,
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final pair in _pairs)
                ListTile(
                  title: Text(pair.answer),
                  subtitle: Text(pair.prompt),
                  trailing: IconButton(
                    tooltip: 'Drop this one',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _pairs.remove(pair)),
                  ),
                ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: _errorText(context, _error!),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                onPressed: canImport ? _import : null,
                child: const Text('Import'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _write(again: true),
                      child: const Text('Regenerate'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextButton(
                      onPressed: () => setState(() {
                        _error = null;
                        _stage = _Stage.asking;
                      }),
                      child: const Text('Change prompt'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDone(BuildContext context) {
    final (:minutes, share: _) = audioEstimate(_saved);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Created "${_deckName.text.trim()}" with $_saved '
          'card${_saved == 1 ? '' : 's'}.',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          widget.canMakeAudio
              ? 'Its audio is being made now (about $minutes '
                    'minute${minutes == 1 ? '' : 's'}; it carries on with the '
                    'screen off). The deck is on Home, and can be learned as '
                    'soon as its audio is done.'
              : 'Add your Azure key to ai_keys.json to make its audio (see '
                    'NOTES.md, "AI: accounts and keys"), then press Generate '
                    'on the deck.',
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }

  Widget _busy(String text) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(text),
      ],
    ),
  );

  Widget _errorText(BuildContext context, String text) =>
      Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error));
}
