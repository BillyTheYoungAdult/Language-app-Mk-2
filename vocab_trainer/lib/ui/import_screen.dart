// Import a deck: choose a folder, name the deck, give its language, import,
// then see a summary of what was imported and what was skipped.

import 'package:flutter/material.dart';

import '../data/deck_library.dart';
import '../data/languages.dart';
import '../data/settings.dart';
import '../import/card_source.dart';
import '../import/folder_card_source.dart';
import '../import/saf_folder.dart';
import '../support/developer_report.dart';

class ImportScreen extends StatefulWidget {
  const ImportScreen({
    super.key,
    required this.library,
    required this.settings,
  });

  final DeckLibrary library;

  /// Where languages added with "Custom…" are remembered.
  final Settings settings;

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

  /// The last thing typed into the language box that isn't from the list
  /// ("Klingon"), to start the Custom box with.
  String _typed = '';

  /// The "Custom…" entry at the bottom of the list. Its value is a stand-in
  /// object; choosing it opens the Custom box instead of picking a language.
  static const _custom = LanguageOption('', 'Custom…');

  /// Languages added with "Custom…" before.
  List<LanguageOption> get _customOptions => [
    for (final MapEntry(key: code, value: name)
        in widget.settings.customLanguages.entries)
      LanguageOption(code, name),
  ];

  /// The list: the common languages and your custom ones, by name.
  List<LanguageOption> get _options =>
      [...commonLanguages, ..._customOptions]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// The language code from the picker's text: an entry from the list
  /// ("French (fr-FR)" → fr-FR), or a code typed in by hand. Null if it's
  /// neither.
  String? get _languageCode {
    final text = _language.text.trim();
    for (final option in _options) {
      if (option.label == text) return option.code;
    }
    return isLanguageCode(text) ? text : null;
  }

  bool get _canImport =>
      !_busy &&
      _folder != null &&
      _name.text.trim().isNotEmpty &&
      _languageCode != null;

  @override
  void initState() {
    super.initState();
    _language.addListener(_languageChanged);
  }

  /// Runs whenever the language text changes (typed or picked).
  void _languageChanged() {
    final text = _language.text.trim();
    if (text != _custom.name && !_options.any((o) => o.label == text)) {
      _typed = text;
    }
    // Redraw, so the Import button enables and disables as it should.
    setState(() {});
  }

  @override
  void dispose() {
    _name.dispose();
    _language
      ..removeListener(_languageChanged)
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
      if (_language.text.trim().isEmpty) {
        final guess = suggestLanguage(folder.name, _customOptions);
        if (guess != null) _language.text = guess.label;
      }
    });
  }

  /// Something was picked from the language list. Only "Custom…" needs
  /// anything doing: ask for the language, remember it, and fill it in.
  Future<void> _picked(LanguageOption? option) async {
    if (!identical(option, _custom)) return;
    final added = await showDialog<LanguageOption>(
      context: context,
      builder: (_) => _CustomLanguageDialog(
        initialName: _typed,
        custom: widget.settings.customLanguages,
      ),
    );
    if (!mounted) return;
    if (added == null) {
      _language.clear(); // Cancelled: don't leave "Custom…" in the box.
      return;
    }
    // A name like "German" turns into the listed German, which needs no
    // remembering.
    if (!commonLanguages.contains(added)) {
      await widget.settings.addCustomLanguage(added.code, added.name);
    }
    _language.text = added.label;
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
        const SizedBox(height: 12),
        // A text box with a filtered list underneath: type "fre" and French
        // appears. "Custom…" at the bottom is for anything not listed.
        DropdownMenu<LanguageOption>(
          controller: _language,
          label: const Text('Language'),
          helperText: 'Not listed? Choose Custom… at the bottom',
          expandedInsets: EdgeInsets.zero, // Full width.
          enableFilter: true,
          // Filter as usual, but always keep "Custom…": typing "Klingon"
          // leaves just that entry.
          filterCallback: (entries, filter) => [
            for (final entry in entries)
              if (identical(entry.value, _custom) ||
                  entry.label.toLowerCase().contains(filter.toLowerCase()))
                entry,
          ],
          requestFocusOnTap: true,
          menuHeight: 300,
          onSelected: _picked,
          dropdownMenuEntries: [
            for (final option in _options)
              DropdownMenuEntry(value: option, label: option.label),
            DropdownMenuEntry(value: _custom, label: _custom.name),
          ],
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

/// The box "Custom…" opens: the language's name, and its code if known.
/// Closes with the language (see `customLanguage` in languages.dart), or
/// with nothing if cancelled.
class _CustomLanguageDialog extends StatefulWidget {
  const _CustomLanguageDialog({
    required this.initialName,
    required this.custom,
  });

  /// What was typed in the language box, if anything.
  final String initialName;

  /// Custom languages added before, {code: name}.
  final Map<String, String> custom;

  @override
  State<_CustomLanguageDialog> createState() => _CustomLanguageDialogState();
}

class _CustomLanguageDialogState extends State<_CustomLanguageDialog> {
  // `late`: made the first time it's used (in build), by which point
  // `widget` is available. Like functools.cached_property in Python.
  late final _name = TextEditingController(text: widget.initialName);
  final _code = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  bool get _codeOk =>
      _code.text.trim().isEmpty || isLanguageCode(_code.text.trim());

  bool get _canAdd => _name.text.trim().isNotEmpty && _codeOk;

  void _add() => Navigator.of(context).pop(
    customLanguage(name: _name.text, code: _code.text, custom: widget.custom),
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Custom language'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: 'e.g. Scottish Gaelic',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            decoration: InputDecoration(
              labelText: 'Code (optional)',
              hintText: 'e.g. gd',
              helperText:
                  'Leave blank if you\'re not sure. A code will '
                  'help future speech features.',
              helperMaxLines: 3,
              errorText: _codeOk ? null : 'Codes look like gd or gd-GB',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (_canAdd) _add();
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _canAdd ? _add : null, child: const Text('Add')),
      ],
    );
  }
}
