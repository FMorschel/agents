import 'package:file/file.dart';

/// Shortcuts to set up and inspect an in-memory [FileSystem] in tests.
extension TestFileSystem on FileSystem {
  /// Writes [content] to [path], creating the missing folders.
  void write(String path, String content) {
    file(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  /// Creates the folder [path], with the ones missing along it.
  void createFolder(String path) => directory(path).createSync(recursive: true);

  /// Deletes the folder [path] and everything inside it.
  void deleteFolder(String path) => directory(path).deleteSync(recursive: true);
}
