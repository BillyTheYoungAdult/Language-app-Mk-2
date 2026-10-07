// Import a deck: choose a folder, name the deck, give its language, import,
// then see a summary of what was imported and what was skipped. "Done" closes
// the screen with the new deck's id (Make a course adds it to the course).

import 'package:flutter/material.dart';

import '../data/deck_library.dart';
import '../data/languages.dart';
import '../data/settings.dart';
import '../import/card_source.dart';
import '../import/folder_card_source.dart';
import '../import/saf_folder.dart';
import '../support/developer_report.dart';
import 'language_picker.dart';

class ImportScreen extends StatefulWidget {
  const ImportScreen({
    super.key,
    required this.library,
    required this.settings,
    this.languageCode,
  });

  final DeckLibrary library;

  /// Where languages added with "Custom…" are remembered.
  final Settings settings;

  /// The language, if it's already decided (importing into a course).
  final String? languageCode;

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  // A TextEditingController holds a text field's current text, so the code
  // can read it (and set it, as when the folder name fills in the deck name).
  final _name = TextEditingController();
  final _language = TextEditingController();

  SafFolder? _folder;
  bool _busy = false;
  String? _error;
  ImportResult? _result;

  String? get _languageCode =>
      widget.languageCode ??
      languageCodeFromText(_language.text, widget.settings);

  bool get _canImport =>
      !_busy &&
      _folder != null &&
      _name.text.trim().isNotEmpty &&
      _languageCode != null;

  @override
  void initState() {
    super.initState();
    // Redraw whenever the language changes (typed or picked), so the Import
    // button enables and disables as it should.
    _language.addListener(_redraw);
  }

  void _redraw() => setState(() {});

  @override
  void dispose() {
    _name.dispose();
    _language
      ..removeListener(_redraw)
      ..dispose();
    super.dispose();
  }

  Future<void> _chooseFolder() async {
    final folder = await SafFolder.pick();
    if (folder == null) return; // The user backed out of the picker.
    setState(() {
      _folder = folder;
      _error = null;
      if (_name.text.trim().isEmpty) _name.text = folder.name;
      // Guess the language from the folder's name ("French basics" →
      // French), unless one's already been chosen.
      if (_language.text.trim().isEmpty && widget.languageCode == null) {
        final guess = suggestLanguage(
          folder.name,
          customLanguageOptions(widget.settings),
        );
        if (guess != null) _language.text = guess.label;
      }
    });
  }

  Future<void> _import() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Step 1: copy the audio in and check it all plays. Nothing is saved
      // as a deck yet.
      final prepared = await widget.library.prepareImport(
        name: _name.text.trim(),
        languageCode: _languageCode!,
        source: FolderCardSource(_folder!),
      );
      if (!mounted) return;
      if (prepared.unplayableFiles.isNotEmpty &&
          !await _askAboutUnplayable(prepared.unplayableFiles)) {
        await prepared.discard();
        if (mounted) {
          setState(() => _error = 'Import cancelled. Nothing was imported.');
        }
        return;
      }
      // Step 2: save the deck (skipping cards with unplayable audio).
      final result = await prepared.commit();
      if (mounted) setState(() => _result = result);
    } on ImportException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Import failed: $e');
    } finally {
      // `mounted` is false if the user left the screen while importing.
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Some audio can't be played: offer to tell the developer (then import
  /// the rest) or cancel. Returns true to go ahead with the import.
  Future<bool> _askAboutUnplayable(List<String> files) async {
    // On a small screen, list a few and summarise the rest.
    const shown = 6;
    final list = [
      for (final f in files.take(shown)) '• $f',
      if (files.length > shown) '…and ${files.length - shown} more',
    ].join('\n');
    final tellDeveloper = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Some audio can\'t be played'),
        content: SingleChildScrollView(
          child: Text(
            'The app can\'t play ${files.length == 1 ? 'this file' : 'these files'}. '
            'The format may not be supported yet, or the file may be '
            'damaged:\n\n$list\n\n'
            'Would you like to tell the developer, so the format can be '
            'added? The other cards will still be imported.',
          ),
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Tell the developer'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('No, I made a mistake'),
          ),
        ],
      ),
    );
    if (tellDeveloper != true) return false;
    final opened = await emailUnsupportedAudioReport(files);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No email app found, so the message wasn\'t sent.'),
        ),
      );
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Import deck')),
      body: _result == null ? _buildForm() : _buildSummary(_result!),
    );
  }

  Widget _buildForm() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : _chooseFolder,
          icon: const Icon(Icons.folder_open),
          label: Text(_folder == null ? 'Choose folder' : _folder!.name),
        ),
        if (_folder == null) ...[
          const SizedBox(height: 8),
          Text(
            'A folder holding the audio files and one .csv list with the '
            'columns prompt_file, answer_file, prompt_text, answer_text. The '
            'text columns can be blank.\n\n'
            'No audio? A .csv with just prompt_text and answer_text works '
            'too: the app makes the audio (Generate on the deck).',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Deck name'),
          // Redraw so the Import button enables/disables as you type.
          onChanged: (_) => setState(() {}),
        ),
        if (widget.languageCode == null) ...[
          const SizedBox(height: 12),
          LanguagePicker(controller: _language, settings: widget.settings),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _canImport ? _import : null,
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Import'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }

  Widget _buildSummary(ImportResult result) {
    final imported = result.importedCount;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          imported == 0
              ? 'Nothing was imported.'
              : 'Imported $imported card${imported == 1 ? '' : 's'} into '
                    '"${_name.text.trim()}".',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (result.problems.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Skipped:', style: Theme.of(context).textTheme.titleSmall),
          for (final problem in result.problems) Text('• $problem'),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(result.deckId),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
