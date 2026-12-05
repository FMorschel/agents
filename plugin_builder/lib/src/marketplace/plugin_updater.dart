import 'dart:convert';

import 'ai_client.dart';
import 'command_runner.dart';
import 'copilot_cli.dart';
import 'marketplace_client.dart';

/// Updates, in an AI client, what is installed from a marketplace.
///
/// Nothing new is installed. The marketplace is recognized by the installed
/// `plugin@marketplace` plugins, and not by the marketplace list, which carries
/// URLs in which the name can appear by chance.
final class PluginUpdater {
  new _(
    this._runner, {
    required this.name,
    required this._executable,
    required this._available,
    required this._listing,
    required this._installed,
    required this._marketplaceUpdate,
    required this._pluginUpdate,
    required this.apply,
  });

  /// Claude Code, through the `claude plugin ...` CLI. Only the plugins of the
  /// user scope are updated.
  factory claudeCode(CommandRunner runner, {required bool apply}) =>
      PluginUpdater._(
        runner,
        name: AiClient.claudeCode.name,
        executable: 'claude',
        available: () async => runner.exists('claude'),
        listing: const ['plugin', 'list', '--json'],
        installed: _claudeJsonPlugins,
        marketplaceUpdate: const ['plugin', 'marketplace', 'update'],
        pluginUpdate: const ['plugin', 'update'],
        apply: apply,
      );

  /// Copilot (used by VS Code), through the `copilot plugin ...` CLI.
  factory copilot(CommandRunner runner, {required bool apply}) =>
      PluginUpdater._(
        runner,
        name: AiClient.vscode.name,
        executable: 'copilot',
        available: runner.copilotAvailable,
        listing: const ['plugin', 'list'],
        installed: _textPlugins,
        marketplaceUpdate: const ['plugin', 'marketplace', 'update'],
        pluginUpdate: const ['plugin', 'update'],
        apply: apply,
      );

  /// Codex, through the `codex plugin ...` CLI, which only documents updating
  /// the whole marketplace.
  factory codex(CommandRunner runner, {required bool apply}) => PluginUpdater._(
    runner,
    name: AiClient.codex.name,
    executable: 'codex',
    available: () async => runner.exists('codex'),
    listing: const ['plugin', 'list'],
    installed: _textPlugins,
    marketplaceUpdate: const ['plugin', 'marketplace', 'upgrade'],
    pluginUpdate: null,
    apply: apply,
  );

  /// How to create the updater for [client], or `null` if it cannot be updated
  /// by script.
  static PluginUpdater Function(CommandRunner runner, {required bool apply})?
  creatorFor(AiClient client) => switch (client) {
    AiClient.claudeCode => PluginUpdater.claudeCode,
    AiClient.codex => PluginUpdater.codex,
    AiClient.vscode => PluginUpdater.copilot,
    // Cowork only updates through the application, and the Code tab of Desktop
    // is covered by Claude Code.
    AiClient.claudeDesktop => null,
  };

  /// The name used in `--client` and in the messages.
  final String name;

  /// If `false`, the message says what it would do.
  final bool apply;

  final CommandRunner _runner;
  final String _executable;
  final Future<bool> Function() _available;
  final List<String> _listing;
  final Set<String>? Function(String output, String marketplace) _installed;
  final List<String> _marketplaceUpdate;

  /// `null` when updating the marketplace is all there is to do.
  final List<String>? _pluginUpdate;

  /// Updates the [marketplace] and each of its installed plugins. The failure
  /// of one plugin does not stop the following ones.
  Future<ClientResult> update(String marketplace) async {
    if (!await _available()) {
      return Skipped('CLI $_executable not available');
    }
    var list = await _runner.run(_executable, _listing, readOnly: true);
    if (!list.succeeded) return Failed('list plugins: ${list.failureSummary}');
    var plugins = _installed(list.output, marketplace);
    if (plugins == null) {
      return const Failed('unexpected format in the plugin list');
    }
    if (plugins.isEmpty) {
      return Skipped('no plugin of $marketplace installed');
    }
    var marketplaceUpdate = await _runner.run(_executable, [
      ..._marketplaceUpdate,
      marketplace,
    ]);
    if (!marketplaceUpdate.succeeded) {
      return Failed(marketplaceUpdate.failureSummary);
    }
    var command = _pluginUpdate;
    if (command == null) {
      return Synced(
        apply ? 'marketplace updated' : 'would update the marketplace',
      );
    }
    var ok = <String>[];
    var failures = <String>[];
    for (var plugin in plugins) {
      var result = await _runner.run(_executable, [...command, plugin]);
      if (result.succeeded) {
        ok.add(plugin);
      } else {
        failures.add('$plugin (${result.failureSummary})');
      }
    }
    var summary = [
      if (ok.isNotEmpty)
        '${apply ? 'updated' : 'would update'}: ${ok.join(', ')}',
      if (failures.isNotEmpty) 'failed: ${failures.join(', ')}',
    ].join('; ');
    return failures.isEmpty ? Synced(summary) : Failed(summary);
  }

  /// The plugins of [marketplace] in the output of `claude plugin list --json`,
  /// or `null` if it is not a JSON list.
  static Set<String>? _claudeJsonPlugins(String output, String marketplace) {
    Object? json;
    try {
      json = jsonDecode(output);
    } on FormatException {
      return null;
    }
    if (json is! List<Object?>) return null;
    return {
      for (var entry in json)
        if (entry case {'id': String id, 'scope': 'user'}
            when id.endsWith('@$marketplace'))
          id,
    };
  }

  /// The `plugin@marketplace` ids of [marketplace] in a text output.
  static Set<String> _textPlugins(String output, String marketplace) => {
    for (var found in RegExp(
      '[A-Za-z0-9_-]+@${RegExp.escape(marketplace)}(?![A-Za-z0-9_-])',
    ).allMatches(output))
      found[0]!,
  };
}
