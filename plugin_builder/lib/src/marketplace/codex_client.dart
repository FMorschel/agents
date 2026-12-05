import 'ai_client.dart';
import 'cli_uninstaller.dart';
import 'codex_agents.dart';
import 'command_runner.dart';
import 'confirmer.dart';
import 'marketplace_client.dart';
import 'word_search.dart';

/// Codex, through the `codex plugin ...` CLI.
///
/// `codex plugin marketplace add/list/upgrade` is in the official
/// documentation; `codex plugin list` and `codex plugin add` only in a
/// third-party blog and were not confirmed. The output of `list` has no
/// documented format, so it is read as text.
///
/// When installing, the plugin's `.toml` agents are not copied to
/// `~/.codex/agents`: the cloned marketplace path is not documented.
final class CodexClient implements MarketplaceClient {
  new(
    this._runner, {
    this.ref = 'codex',
    this.agents,
    this._confirmer = const DenyingConfirmer(),
  });

  final CommandRunner _runner;

  /// Who to ask before uninstalling.
  final Confirmer _confirmer;

  /// Who deletes, when uninstalling, the agents copied by the generated
  /// installer; without it, they stay where they are.
  final CodexAgents? agents;

  /// Branch, tag or SHA of the repository that Codex clones.
  final String ref;

  @override
  String get name => AiClient.codex.name;

  @override
  Future<ClientResult> sync(MarketplaceConfig config) async {
    if (!_runner.exists('codex')) {
      return const Skipped('codex not found on the PATH');
    }
    var marketplaces = await _runner.run('codex', [
      'plugin',
      'marketplace',
      'list',
    ], readOnly: true);
    if (!marketplaces.succeeded) {
      return Failed('list marketplaces: ${marketplaces.failureSummary}');
    }
    var registered = marketplaces.output.containsWord(config.name);
    var failure = await _runner.runInSequence('codex', [
      if (registered)
        ['plugin', 'marketplace', 'upgrade', config.name]
      else
        ['plugin', 'marketplace', 'add', config.url, '--ref', ref],
    ]);
    if (failure != null) return Failed(failure.failureSummary);

    var plugins = await _runner.run('codex', [
      'plugin',
      'list',
    ], readOnly: true);
    if (!plugins.succeeded) {
      return Failed('list plugins: ${plugins.failureSummary}');
    }
    if (!plugins.output.containsWord(config.plugin)) {
      var installation = await _runner.run('codex', [
        'plugin',
        'add',
        config.pluginId,
      ]);
      if (!installation.succeeded) return Failed(installation.failureSummary);
    }
    return Synced(registered ? 'marketplace updated' : 'marketplace added');
  }

  @override
  Future<ClientResult> uninstall(String marketplace, {String? url}) async {
    var uninstaller = CliUninstaller.codex(_runner);
    if (!await uninstaller.available()) {
      return const Skipped('codex not found on the PATH');
    }
    var agents = this.agents;
    var result = await uninstaller.uninstall(
      marketplace,
      _confirmer,
      prepare: agents == null
          ? null
          : (plugins, entry) => agents.prepare(plugins, switch (entry) {
              {'root': String root} => root,
              _ => null,
            }),
    );
    return result ?? Skipped('nothing from $marketplace found');
  }
}
