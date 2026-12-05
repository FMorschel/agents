import 'package:file/file.dart';

import 'command_runner.dart';

/// Checks, before configuring a client, that the repository's reference exists
/// and has a `marketplace.json`.
///
/// It only fetches the last commit of the reference into a temporary
/// repository, deleted at the end; nothing of the user's is changed.
final class CatalogVerifier {
  new(this._fileSystem, this._runner);

  final FileSystem _fileSystem;
  final CommandRunner _runner;

  /// The paths where VS Code and Copilot look for the catalog.
  static const List<String> _paths = [
    'marketplace.json',
    '.plugin/marketplace.json',
    '.github/plugin/marketplace.json',
    '.claude-plugin/marketplace.json',
  ];

  /// What prevents using [url] at [ref], or `null` if everything is fine.
  Future<String?> problem(String url, String ref) async {
    if (!_runner.exists('git')) {
      return 'git not found on the PATH to check the repository';
    }
    var folder = _fileSystem.systemTempDirectory.createTempSync('catalog_');
    try {
      var setup = await _git(['init', '--quiet', '--bare', folder.path]);
      if (!setup.succeeded) return 'git init: ${setup.failureSummary}';
      var fetch = await _git([
        '-C', folder.path, //
        'fetch', '--quiet', '--depth', '1', url, ref,
      ]);
      if (!fetch.succeeded) {
        return 'could not fetch "$ref" from $url: '
            '${fetch.failureSummary}';
      }
      var list = await _git([
        '-C', folder.path, //
        'ls-tree', '--name-only', 'FETCH_HEAD', '--', ..._paths,
      ]);
      if (!list.succeeded) return 'git ls-tree: ${list.failureSummary}';
      if (list.output.trim().isEmpty) {
        return '"$ref" from $url has no marketplace.json';
      }
      return null;
    } finally {
      folder.deleteSync(recursive: true);
    }
  }

  // Only the temporary repository is written, so this also runs in the dry run.
  Future<CommandResult> _git(List<String> arguments) async =>
      await _runner.run('git', arguments, readOnly: true);
}
