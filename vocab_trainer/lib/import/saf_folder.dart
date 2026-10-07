// FolderAccess for a folder on the phone, chosen through Android's folder
// picker (the Storage Access Framework, "SAF").
//
// Android 11+ doesn't let apps read other apps' folders by file path. Instead
// the user picks a folder in the system picker, which grants this app access
// to that one folder, and files are then addressed by content:// URIs rather
// than paths. saf_util lists the folder; saf_stream reads and copies files.

import 'dart:typed_data';

import 'package:saf_stream/saf_stream.dart';
import 'package:saf_util/saf_util.dart';
import 'package:saf_util/saf_util_platform_interface.dart';

import 'card_source.dart';
import 'folder_card_source.dart';

class SafFolder implements FolderAccess {
  SafFolder._(this._dir);

  final SafDocumentFile _dir;

  /// Opens Android's folder picker. Returns null if the user backs out.
  static Future<SafFolder?> pick() async {
    final dir = await SafUtil().pickDirectory();
    return dir == null ? null : SafFolder._(dir);
  }

  @override
  String get name => _dir.name;

  @override
  Future<List<SourceFile>> listFiles() async {
    final entries = await SafUtil().list(_dir.uri);
    return [
      for (final entry in entries)
        if (!entry.isDir) _SafFile(entry),
    ];
  }

  @override
  Future<List<FolderAccess>> listFolders() async {
    final entries = await SafUtil().list(_dir.uri);
    return [
      for (final entry in entries)
        if (entry.isDir) SafFolder._(entry),
    ];
  }
}

class _SafFile implements SourceFile {
  _SafFile(this._file);

  final SafDocumentFile _file;

  @override
  String get name => _file.name;

  @override
  Future<Uint8List> readBytes() => SafStream().readFileBytes(_file.uri);

  @override
  Future<void> copyTo(String destPath) =>
      SafStream().copyToLocalFile(_file.uri, destPath);
}
