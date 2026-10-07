// FolderAccess for an ordinary folder on disk. The tests use it to run the
// import on the laptop, where Android's folder picker doesn't exist.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'card_source.dart';
import 'folder_card_source.dart';

class LocalFolder implements FolderAccess {
  LocalFolder(this.directory);

  final Directory directory;

  @override
  String get name => p.basename(directory.path);

  @override
  Future<List<SourceFile>> listFiles() async => [
        await for (final entity in directory.list())
          if (entity is File) _LocalFile(entity),
      ];

  @override
  Future<List<FolderAccess>> listFolders() async => [
        await for (final entity in directory.list())
          if (entity is Directory) LocalFolder(entity),
      ];
}

class _LocalFile implements SourceFile {
  _LocalFile(this._file);

  final File _file;

  @override
  String get name => p.basename(_file.path);

  @override
  Future<Uint8List> readBytes() => _file.readAsBytes();

  @override
  Future<void> copyTo(String destPath) => _file.copy(destPath);
}
