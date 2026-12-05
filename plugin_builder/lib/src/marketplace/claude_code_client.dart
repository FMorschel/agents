import 'dart:convert';

import 'ai_client.dart';
import 'claude_auto_update.dart';
import 'cli_uninstaller.dart';
import 'command_runner.dart';
import 'confirmer.dart';
import 'marketplace_client.dart';

/// Claude Code, through the `claude plugin ...` CLI.
///
/// The Code tab of Claude Desktop reads the same settings, so this client
/// covers both.
final class ClaudeCodeClient implements MarketplaceClient {
  new(
    this._runner, {
    this.ref = 'claude',
    this.autoUpdate,
    this._confirmer = const DenyingConfirmer(),
  });

  final CommandRunner _runner;

  /// Who to ask before uninstalling.
  final Confirmer _confirmer;

  /// Who turns automatic updates on after installing; without it, the
  /// `settings.json` is not touched.
  final ClaudeAutoUpdate? autoUpdate;

  /// Branch, tag or SHA of the repository that Claude Code clones.
  final String ref;

  @override
  String get name => AiClient.claudeCode.name;

  @override
  Future<ClientResult> sync(MarketplaceConfig config) async {
    if (!_runner.exists('claude')) {
      return const Skipped('claude not found on the PATH');
    }
    var list = await _runner.run('claude', [
      'plugin',
      'marketplace',
      'list',
      '--json',
    ], readOnly: true);
    if (!list.succeeded) {
      return Failed('list marketplaces: ${list.failureSummary}');
    }
    var registered = _declares(list.output, config.name);
    var failure = await _runner.runInSequence('claude', [
      if (registered)
        ['plugin', 'marketplace', 'update', config.name]
      else
        ['plugin', 'marketplace', 'add', '${config.url}#$ref'],
      // Exits with 0 when the plugin is already installed.
      ['plugin', 'install', config.pluginId],
      if (registered) ['plugin', 'update', config.pluginId],
    ]);
    if (failure != null) return Failed(failure.failureSummary);
    var installation = registered
        ? 'marketplace and plugin updated'
        : 'marketplace added';
    var automatic = autoUpdate?.enable(config, ref: ref);
    return Synced(installation).andThen(automatic);
  }

  @override
  Future<ClientResult> uninstall(String marketplace, {String? url}) async {
    var uninstaller = CliUninstaller.claudeCode(_runner);
    if (!await uninstaller.available()) {
      return const Skipped('claude not found on the PATH');
    }
    var viaCli = await uninstaller.uninstall(marketplace, _confirmer);
    if (viaCli is Failed || viaCli is Skipped) return viaCli!;
    var leftovers = autoUpdate?.disable(
      marketplace,
      removedByCli: viaCli != null,
    );
    return viaCli?.andThen(leftovers) ??
        leftovers ??
        Skipped('nothing from $marketplace found');
  }

  /// Whether the output of `marketplace list --json` has a marketplace named
  /// [marketplaceName]. An output that is not JSON is read as text.
  static bool _declares(String output, String marketplaceName) {
    try {
      var json = jsonDecode(output);
      if (json is List) {
        return json.any(
          (entry) => entry is Map && entry['name'] == marketplaceName,
        );
      }
    } on FormatException {
      // Falls through to the text search.
    }
    return output.contains(marketplaceName);
  }
}
