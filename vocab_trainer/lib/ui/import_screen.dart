// Import a deck: choose a folder, name the deck, give its language, import,
// then see a summary of what was imported and what was skipped.

import 'package:flutter/material.dart';

import '../data/deck_library.dart';
import '../import/card_source.dart';
import '../import/folder_card_source.dart';
import '../import/saf_folder.dart';

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key, required this.library});

  final DeckLibrary library;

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

  /// Loose check for a BCP-47 code such as fr, fr-FR or zh-Hant-TW.
  static final _languagePattern =
      RegExp(r'^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$');

  bool get _canImport =>
      !_busy &&
      _folder != null &&
      _name.text.trim().isNotEmpty &&
      _languagePattern.hasMatch(_language.text.trim());

  @override
  void dispose() {
    _name.dispose();
    _language.dispose();
    super.dispose();
  }

  Future<void> _chooseFolder() async {
    final folder = await SafFolder.pick();
    if (folder == null) return; // The user backed out of the picker.
    setState(() {
      _folder = folder;
      _error = null;
      if (_name.text.trim().isEmpty) _name.text = folder.name;
    });
  }

  Future<void> _import() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.library.importDeck(
        name: _name.text.trim(),
        languageCode: _language.text.trim(),
        source: FolderCardSource(_folder!),
      );
      setState(() => _result = result);
    } on ImportException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Import failed: $e');
    } finally {
      // `mounted` is false if the user left the screen while importing.
      if (mounted) setState(() => _busy = false);
    }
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
        const Text(
          'Choose a folder holding the audio files and one .csv manifest '
          'with the columns prompt_file, answer_file, prompt_text, '
          'answer_text. The text columns can be blank.',
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _busy ? null : _chooseFolder,
          icon: const Icon(Icons.folder_open),
          label: Text(_folder == null ? 'Choose folder' : _folder!.name),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Deck name'),
          // Redraw so the Import button enables/disables as you type.
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          controller: _language,
          decoration: const InputDecoration(
            labelText: 'Language code',
            hintText: 'e.g. fr-FR',
          ),
          onChanged: (_) => setState(() {}),
        ),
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
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
