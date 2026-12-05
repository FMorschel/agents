import 'dart:io' show Platform;

import 'package:file/file.dart';

import 'ai_client.dart';
import 'catalog_verifier.dart';
import 'cli_uninstaller.dart';
import 'confirmer.dart';
import 'copilot_installer.dart';
import 'copilot_registry.dart';
import 'marketplace_client.dart';

/// VS Code/Copilot.
///
/// With Copilot on the machine, the marketplace goes to its `settings.json`
/// ([CopilotRegistry]) and the URL leaves `chat.plugins.marketplaces`, where VS
/// Code would start asking for a migration. Without it, the URL is added under
/// that key, in the user's `settings.json`.
///
/// The file is JSONC and is edited as text, without rewriting it: comments and
/// formatting stay as they are. A file that already has the URL is not touched;
/// one that will be changed first gets a `.bak` copy and requires confirmation.
///
/// The files go through a [FileSystem], so the tests use an in-memory one.
/// Without [apply], nothing is written and nothing is asked.
final class VsCodeClient implements MarketplaceClient {
  new(
    this._fileSystem,
    this._settingsPath,
    this._confirmer, {
    required this.apply,
    this.ref = 'vscode',
    this.copilot,
    this.verifier,
    this.installer,
    this.uninstaller,
  });

  /// Who uninstalls through the Copilot CLI; without it, only the
  /// `settings.json` files are cleaned.
  final CliUninstaller? uninstaller;

  /// Who installs the plugin after the registration in Copilot; without it,
  /// only the registration is done.
  final CopilotInstaller? installer;

  /// Who checks the reference and the catalog before changing anything; without
  /// it, nothing is checked.
  final CatalogVerifier? verifier;

  /// Who registers in Copilot; without it, only the VS Code `settings.json` is
  /// used.
  final CopilotRegistry? copilot;

  final FileSystem _fileSystem;
  final String _settingsPath;
  final Confirmer _confirmer;

  /// If `false`, it only describes what it would do.
  final bool apply;

  /// Branch, tag or SHA that goes after the `#` in the URL.
  final String ref;

  static const String _key = 'chat.plugins.marketplaces';

  /// A string or a comment of JSONC.
  static const String _stringOrComment =
      r'"(?:[^"\\]|\\.)*"|//[^\n]*|/\*[\s\S]*?\*/';

  /// The path of the user's `settings.json` on the current system.
  static String defaultPath(Map<String, String> environment) {
    var home = environment['HOME'] ?? environment['USERPROFILE'] ?? '';
    var folder = Platform.isWindows
        ? '${environment['APPDATA'] ?? '$home\\AppData\\Roaming'}\\Code\\User'
        : Platform.isMacOS
        ? '$home/Library/Application Support/Code/User'
        : '${environment['XDG_CONFIG_HOME'] ?? '$home/.config'}/Code/User';
    return '$folder${Platform.pathSeparator}settings.json';
  }

  @override
  String get name => AiClient.vscode.name;

  @override
  Future<ClientResult> sync(MarketplaceConfig config) async {
    var file = _fileSystem.file(_settingsPath);
    var folder = file.parent;
    var registry = switch (copilot) {
      var copilot? when copilot.available => copilot,
      _ => null,
    };
    if (registry == null && !folder.existsSync()) {
      return Skipped('VS Code not found (no ${folder.path})');
    }
    var problem = await verifier?.problem(config.url, ref);
    if (problem != null) return Failed(problem);
    var entry = '${config.url}#$ref';
    if (registry != null) {
      var result = registry.register(config, ref: ref);
      if (result is! Synced) return result;
      var withdrawal = _withdraw(
        file,
        RegExp.escape(entry),
        entry,
        named: 'old entry',
      );
      var done = result.andThen(withdrawal);
      return done.andThen(await installer?.install(config));
    }
    var newLine = '"$_key": ["$entry"]';

    if (!file.existsSync() || file.readAsStringSync().trim().isEmpty) {
      if (apply) file.writeAsStringSync('{\n  $newLine\n}\n');
      return Synced('${apply ? 'written' : 'would write'} ${file.path}');
    }
    var content = file.readAsStringSync();
    if (_remove(content, RegExp.escape(entry)) != content) {
      return const Synced('already configured');
    }
    var updated = _insert(content, entry);
    if (updated == null) {
      return Failed(
        'unexpected format in ${file.path}: '
        'no "{" to insert $_key',
      );
    }
    if (!apply) {
      return Synced('would add $entry to ${file.path}');
    }
    var copy = '${file.path}.bak';
    if (!_confirmer.confirm(
      'Change ${file.path} (the copy $copy will be written or replaced)?',
    )) {
      return const Skipped(
        'settings.json change not confirmed; nothing was changed',
      );
    }
    _fileSystem.file(copy).writeAsStringSync(content);
    file.writeAsStringSync(updated);
    return Synced('URL added to ${file.path}');
  }

  /// With Copilot, uninstalls through the `copilot` CLI, deletes its
  /// registration in its `settings.json` and removes the URL from
  /// `chat.plugins.marketplaces`, with any reference. Without [url], the one
  /// from the Copilot registration is used.
  @override
  Future<ClientResult> uninstall(String marketplace, {String? url}) async {
    var file = _fileSystem.file(_settingsPath);
    var registry = switch (copilot) {
      var copilot? when copilot.available => copilot,
      _ => null,
    };
    if (registry == null && !file.parent.existsSync()) {
      return Skipped('VS Code not found (no ${file.parent.path})');
    }
    // Read before the CLI deletes the registration.
    var address = url ?? registry?.registeredUrl(marketplace);

    ClientResult? viaCli;
    var cli = uninstaller;
    if (cli != null && await cli.available()) {
      viaCli = await cli.uninstall(marketplace, _confirmer);
      if (viaCli is Failed || viaCli is Skipped) return viaCli!;
    } else if (registry?.hasInstalledPlugins(marketplace) ?? false) {
      viaCli = const ManualRequired(
        'there are plugins installed by Copilot; install the Copilot CLI and '
        'run again to uninstall them',
      );
    }
    var steps = [
      ?viaCli,
      ?registry?.remove(marketplace),
      ?_withdrawAddress(file, address, withoutCopilot: registry == null),
    ];
    if (steps.isEmpty) return Skipped('nothing from $marketplace found');
    return steps.reduce((done, step) => done.andThen(step));
  }

  /// Removes [url] from `chat.plugins.marketplaces` and says what is still to
  /// be done by hand.
  ClientResult? _withdrawAddress(
    File file,
    String? url, {
    required bool withoutCopilot,
  }) {
    if (url == null) {
      if (!file.existsSync() || !file.readAsStringSync().contains('"$_key"')) {
        return null;
      }
      return ManualRequired(
        'pass --url to remove the marketplace from $_key '
        'in ${file.path}',
      );
    }
    var withdrawal = _withdraw(file, '${RegExp.escape(url)}(?:#[^"]*)?', url);
    if (withdrawal is! Synced || !withoutCopilot) return withdrawal;
    return withdrawal.andThen(
      const ManualRequired(
        'plugins installed by VS Code itself are removed from the plugins view '
        '(Uninstall)',
      ),
    );
  }

  /// Removes from `chat.plugins.marketplaces`, in the VS Code `settings.json`
  /// at [file], the entries that match [pattern], described by [entry].
  /// Returns `null` if there are none.
  ClientResult? _withdraw(
    File file,
    String pattern,
    String entry, {
    String named = 'entry',
  }) {
    if (!file.existsSync()) return null;
    var content = file.readAsStringSync();
    var updated = _remove(content, pattern);
    if (updated == content) return null;
    if (!apply) return Synced('would remove $entry from ${file.path}');
    var copy = '${file.path}.bak';
    if (!_confirmer.confirm(
      'Remove $entry from ${file.path} '
      '(the copy $copy will be written or replaced)?',
    )) {
      return Skipped('$named kept in ${file.path}: not confirmed');
    }
    _fileSystem.file(copy).writeAsStringSync(content);
    file.writeAsStringSync(updated);
    return Synced('$named removed from ${file.path}');
  }

  /// [content] without the texts that match [pattern] in the lists of
  /// `chat.plugins.marketplaces`. What is commented out does not count.
  static String _remove(String content, String pattern) {
    var item = RegExp('("$pattern"\\s*,?)|$_stringOrComment');
    return content.replaceAllMapped(
      _listOrSnippet,
      (found) => found[1] == null
          ? found[0]!
          : found[1]!.replaceAllMapped(
              item,
              (snippet) => snippet[1] == null ? snippet[0]! : '',
            ),
    );
  }

  /// Each list of `chat.plugins.marketplaces` (group 1) or a text or comment
  /// outside it, consumed whole so that a commented key does not count. Inside
  /// the list the same applies, so a `]` in them does not close it.
  static RegExp get _listOrSnippet => RegExp(
    '("${RegExp.escape(_key)}"\\s*:\\s*\\['
    '(?:$_stringOrComment|[^\\]"/]|/(?![/*]))*\\])'
    '|$_stringOrComment',
  );

  /// [content] with [entry] in `chat.plugins.marketplaces`, or `null` if there
  /// is nowhere to insert it. The trailing comma is valid in JSONC.
  static String? _insert(String content, String entry) {
    var list = _listOrSnippet
        .allMatches(content)
        .where((found) => found[1] != null)
        .firstOrNull;
    if (list != null) {
      var end = list.start + list[1]!.indexOf('[') + 1;
      return '${content.substring(0, end)}\n    "$entry",'
          '${content.substring(end)}';
    }
    var opening = content.indexOf('{');
    if (opening < 0) return null;
    return '${content.substring(0, opening + 1)}\n'
        '  "$_key": ["$entry"],${content.substring(opening + 1)}';
  }
}
