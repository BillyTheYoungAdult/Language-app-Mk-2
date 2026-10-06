// "Create with AI": ask for a word list, check what Claude wrote, then make
// the audio and save it as a deck.
//
//   asking       language + request → "Write my list"
//   writing      Claude is writing…
//   checking     the list, with ✕ on each pair; Import / Regenerate /
//                Change prompt
//   makingAudio  Azure reads each prompt and answer aloud (Cancel stops it
//                and saves nothing)
//   done         what was saved

import 'package:flutter/material.dart';

import '../data/deck_library.dart';
import '../data/settings.dart';
import '../import/card_source.dart';
import '../ui/language_picker.dart';
import 'ai_card_source.dart';
import 'ai_keys.dart';
import 'ai_settings.dart';
import 'azure_speech.dart';
import 'claude_client.dart';

class CreateWithAiScreen extends StatefulWidget {
  const CreateWithAiScreen({
    super.key,
    required this.library,
    required this.settings,
    required this.aiSettings,
    required this.claude,
    required this.azure,
  });

  final DeckLibrary library;
  final Settings settings;
  final AiSettings aiSettings;

  /// Null without a Claude key (the screen says so).
  final ClaudeClient? claude;

  /// Null without an Azure key.
  final AzureSpeech? azure;

  @override
  State<CreateWithAiScreen> createState() => _CreateWithAiScreenState();
}

enum _Stage { asking, writing, checking, makingAudio, done }

class _CreateWithAiScreenState extends State<CreateWithAiScreen> {
  final _language = TextEditingController();
  final _request = TextEditingController();
  final _deckName = TextEditingController();

  _Stage _stage = _Stage.asking;
  List<VocabPair> _pairs = [];
  String? _error;

  /// Audio progress: clips made so far, out of [_clips].
  int _made = 0;
  int _clips = 0;
  bool _cancelled = false;
  ImportResult? _result;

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
        yourLanguage: _describe(widget.aiSettings.yourLanguage),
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

  Future<void> _import() async {
    final azure = widget.azure;
    if (azure == null) {
      setState(
        () => _error =
            'Add your Azure key to ai_keys.json to make '
            'the audio (see NOTES.md, "AI: accounts and keys").',
      );
      return;
    }
    final code = _code!;
    final pairs = List.of(_pairs);
    setState(() {
      _stage = _Stage.makingAudio;
      _error = null;
      _made = 0;
      _clips = pairs.length * 2;
      _cancelled = false;
    });
    try {
      final voices = await azure.voices();
      final answerVoice =
          AzureSpeech.pickVoice(voices, code) ??
          (throw AiException(
            'Azure has no voice for ${_describe(code)}, so '
            'it can\'t read the answers aloud.',
          ));
      final yourLanguage = widget.aiSettings.yourLanguage;
      final promptVoice =
          AzureSpeech.pickVoice(voices, yourLanguage) ??
          (throw AiException(
            'Azure has no voice for ${_describe(yourLanguage)}'
            ' (Settings → AI features → Your language).',
          ));

      final cards = <NewCard>[];
      for (final (i, pair) in pairs.indexed) {
        final n = '${i + 1}'.padLeft(3, '0');
        final prompt = await azure.speak(pair.prompt, promptVoice);
        if (_cancelled || !mounted) return;
        setState(() => _made++);
        final answer = await azure.speak(pair.answer, answerVoice);
        if (_cancelled || !mounted) return;
        setState(() => _made++);
        cards.add(
          NewCard(
            promptAudio: BytesSourceFile('card_${n}_prompt.mp3', prompt),
            answerAudio: BytesSourceFile('card_${n}_answer.mp3', answer),
            promptText: pair.prompt,
            answerText: pair.answer,
          ),
        );
      }

      // Saved like an import, including the check that the audio plays.
      final prepared = await widget.library.prepareImport(
        name: _deckName.text.trim(),
        languageCode: code,
        source: AiCardSource(cards),
      );
      final result = await prepared.commit();
      if (!mounted) return;
      setState(() {
        _result = result;
        _stage = _Stage.done;
      });
    } on Exception catch (e) {
      if (!mounted || _cancelled) return;
      setState(() {
        _error = e is AiException ? e.message : 'Couldn\'t save the deck: $e';
        _stage = _Stage.checking;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create with AI')),
      body: switch (_stage) {
        _Stage.asking => _buildAsking(context),
        _Stage.writing => _busy('Claude is writing your list…'),
        _Stage.checking => _buildChecking(context),
        _Stage.makingAudio => _buildMakingAudio(context),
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
          'Prompts will be in ${_describe(widget.aiSettings.yourLanguage)} '
          '(Settings → AI features).',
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

  Widget _buildMakingAudio(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Making the audio: $_made of $_clips',
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          LinearProgressIndicator(value: _clips == 0 ? null : _made / _clips),
          const SizedBox(height: 16),
          const Text(
            'Azure\'s free tier makes about 20 clips a minute, so this can '
            'take a while. Keep this screen open.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          OutlinedButton(
            onPressed: () => setState(() {
              _cancelled = true;
              _stage = _Stage.checking;
            }),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Widget _buildDone(BuildContext context) {
    final result = _result!;
    final made = result.importedCount;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          made == 0
              ? 'Nothing could be saved.'
              : 'Created "${_deckName.text.trim()}" with $made '
                    'card${made == 1 ? '' : 's'}.',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (result.problems.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Skipped:', style: Theme.of(context).textTheme.titleSmall),
          for (final problem in result.problems) Text('• $problem'),
        ],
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
