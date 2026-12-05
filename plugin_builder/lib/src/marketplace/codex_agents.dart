import 'dart:io' show Platform;

import 'package:file/file.dart';

import 'cli_uninstaller.dart';
import 'confirmer.dart';
import 'marketplace_client.dart';

/// The `.toml` agents that the generated installer copies to `~/.codex/agents`,
/// and that the Codex CLI does not delete when the plugin is uninstalled.
///
/// Only the file identical to the one in the marketplace package is deleted;
/// one with the same name but other content stays, to be checked by hand.
final class CodexAgents {
  new(this._fileSystem, this._folder, this._confirmer, {required this.apply});

  final FileSystem _fileSystem;
  final String _folder;
  final Confirmer _confirmer;

  /// If `false`, nothing is deleted or asked.
  final bool apply;

  /// The user's agents folder, honoring `CODEX_HOME`.
  static String defaultPath(Map<String, String> environment) {
    var home = environment['HOME'] ?? environment['USERPROFILE'] ?? '';
    var separator = Platform.pathSeparator;
    var base = environment['CODEX_HOME'] ?? '$home$separator.codex';
    return '$base${separator}agents';
  }

  /// While the marketplace at [root] still exists, compares the agents of the
  /// [plugins] with the installed ones, and returns what to do after the
  /// removal.
  AfterRemoval prepare(Set<String> plugins, String? root) {
    var identical = <File>[];
    var different = <String>[];
    if (root != null) {
      for (var plugin in plugins) {
        var source = _fileSystem
            .directory(root)
            .childDirectory(plugin.split('@').first)
            .childDirectory('.codex')
            .childDirectory('agents');
        if (!source.existsSync()) continue;
        for (var file in source.listSync().whereType<File>()) {
          if (!file.basename.endsWith('.toml')) continue;
          var installed = _fileSystem
              .directory(_folder)
              .childFile(file.basename);
          if (!installed.existsSync()) continue;
          if (_text(installed) == _text(file)) {
            identical.add(installed);
          } else {
            different.add(installed.path);
          }
        }
      }
    }
    return () {
      var deleted = _delete(identical);
      if (different.isEmpty) return deleted;
      var warning = ManualRequired(
        'agents different from the package, kept: ${different.join(', ')}',
      );
      return deleted?.andThen(warning) ?? warning;
    };
  }

  ClientResult? _delete(List<File> files) {
    if (files.isEmpty) return null;
    var names = files.map((file) => file.path).join(', ');
    if (!apply) return Synced('would delete the agents: $names');
    if (!_confirmer.confirm('Delete the agents $names?')) {
      return Skipped('agents kept: removal not confirmed: $names');
    }
    for (var file in files) {
      file.deleteSync();
    }
    return Synced('agents deleted: $names');
  }

  static String _text(File file) =>
      file.readAsStringSync().replaceAll('\r\n', '\n');
}
