import 'dart:convert';

import 'command_runner.dart';
import 'confirmer.dart';
import 'copilot_cli.dart';
import 'marketplace_client.dart';

/// What to do after a successful removal; returns what to report about it, if
/// there is anything.
typedef AfterRemoval = ClientResult? Function();

/// Uninstalls, through an AI client's CLI, the plugins of a marketplace and
/// then removes the marketplace itself.
final class CliUninstaller {
  new _(
    this._runner, {
    required this._executable,
    required this.available,
    required this._plugins,
    required this._marketplaceListing,
    required this._marketplace,
    required this._uninstallArguments,
    required this._removeArguments,
  });

  /// Claude Code. Only the plugins of the user scope are uninstalled one by
  /// one; those of the other scopes go away together with the marketplace
  /// removal.
  factory claudeCode(CommandRunner runner) => CliUninstaller._(
    runner,
    executable: 'claude',
    available: () async => runner.exists('claude'),
    plugins: (json, marketplace) => switch (json) {
      List<Object?>() => {
        for (var entry in json)
          if (entry case {'id': String id, 'scope': 'user'}
              when id.endsWith('@$marketplace'))
            id,
      },
      _ => null,
    },
    marketplaceListing: const ['plugin', 'marketplace', 'list', '--json'],
    marketplace: (output, name) => switch (_json(output)) {
      List<Object?> list => _entry(list, name),
      _ => throw const FormatException('the list is not an array'),
    },
    uninstallArguments: const ['plugin', 'uninstall'],
    removeArguments: const ['plugin', 'marketplace', 'remove'],
  );

  /// Codex.
  factory codex(CommandRunner runner) => CliUninstaller._(
    runner,
    executable: 'codex',
    available: () async => runner.exists('codex'),
    plugins: (json, marketplace) => switch (json) {
      {'installed': List<Object?> installed} => {
        for (var entry in installed)
          if (entry case {'pluginId': String id}
              when id.endsWith('@$marketplace'))
            id,
      },
      _ => null,
    },
    marketplaceListing: const ['plugin', 'marketplace', 'list', '--json'],
    marketplace: (output, name) => switch (_json(output)) {
      {'marketplaces': List<Object?> list} => _entry(list, name),
      _ => throw const FormatException('missing "marketplaces"'),
    },
    uninstallArguments: const ['plugin', 'remove'],
    removeArguments: const ['plugin', 'marketplace', 'remove'],
  );

  /// Copilot (used by VS Code). The removal uses `--force`, which also takes
  /// away any plugin of the marketplace that the list did not show.
  factory copilot(CommandRunner runner) => CliUninstaller._(
    runner,
    executable: 'copilot',
    available: runner.copilotAvailable,
    plugins: (json, marketplace) => switch (json) {
      List<Object?>() => {
        for (var entry in json)
          if (entry case {'name': String name, 'marketplace': String origin}
              when origin == marketplace)
            '$name@$marketplace',
      },
      _ => null,
    },
    // The Copilot marketplace list only comes as text, one per line, with a
    // marker before the name.
    marketplaceListing: const ['plugin', 'marketplace', 'list'],
    marketplace: (output, name) =>
        RegExp(
          '^\\s*\\S\\s+${RegExp.escape(name)}(\\s|\$)',
          multiLine: true,
        ).hasMatch(output)
        ? const {}
        : null,
    uninstallArguments: const ['plugin', 'uninstall'],
    removeArguments: const ['plugin', 'marketplace', 'remove', '--force'],
  );

  final CommandRunner _runner;
  final String _executable;

  /// Whether the CLI is installed.
  final Future<bool> Function() available;

  /// The `plugin@marketplace` ones installed, or `null` if the list does not
  /// have the expected format.
  final Set<String>? Function(Object? json, String marketplace) _plugins;

  final List<String> _marketplaceListing;

  /// The marketplace's entry in the list, or `null` if it is not in it; throws
  /// [FormatException] if the list does not have the expected format.
  final Map<Object?, Object?>? Function(String output, String name)
  _marketplace;

  final List<String> _uninstallArguments;
  final List<String> _removeArguments;

  /// Uninstalls the plugins of [marketplace] and removes the marketplace, after
  /// a confirmation. Returns `null` when there is nothing of it in the CLI.
  ///
  /// If a plugin does not come out, the marketplace is kept, so that it can be
  /// tried again. [prepare] runs after the confirmation and before the removal,
  /// while the marketplace files still exist, with its entry in the list (empty
  /// if the list comes as text).
  Future<ClientResult?> uninstall(
    String marketplace,
    Confirmer confirmer, {
    AfterRemoval Function(Set<String> plugins, Map<Object?, Object?> entry)?
    prepare,
  }) async {
    var pluginList = await _query(const ['plugin', 'list', '--json']);
    if (!pluginList.succeeded) {
      return Failed('list plugins: ${pluginList.failureSummary}');
    }
    var plugins = _plugins(_json(pluginList.output), marketplace);
    if (plugins == null) {
      return const Failed('unexpected format in the plugin list');
    }
    var marketplaceList = await _query(_marketplaceListing);
    if (!marketplaceList.succeeded) {
      return Failed('list marketplaces: ${marketplaceList.failureSummary}');
    }
    Map<Object?, Object?>? entry;
    try {
      entry = _marketplace(marketplaceList.output, marketplace);
    } on FormatException {
      return const Failed('unexpected format in the marketplace list');
    }
    if (plugins.isEmpty && entry == null) return null;
    var targets = [
      if (plugins.isNotEmpty) 'uninstall ${plugins.join(', ')}',
      if (entry != null) 'remove the marketplace $marketplace',
    ].join(' and ');
    if (!confirmer.confirm('$_executable: $targets?')) {
      return const Skipped('removal not confirmed; nothing was changed');
    }
    var afterwards = prepare?.call(plugins, entry ?? const {});
    var failures = <String>[];
    for (var plugin in plugins) {
      var result = await _runner.run(_executable, [
        ..._uninstallArguments,
        plugin,
      ]);
      if (!result.succeeded) {
        failures.add('$plugin (${result.failureSummary})');
      }
    }
    if (failures.isNotEmpty) {
      return Failed(
        'not uninstalled: ${failures.join(', ')}; marketplace kept',
      );
    }
    if (entry != null) {
      var result = await _runner.run(_executable, [
        ..._removeArguments,
        marketplace,
      ]);
      if (!result.succeeded) {
        return Failed('remove marketplace: ${result.failureSummary}');
      }
    }
    var done = Synced(
      [
        if (plugins.isNotEmpty) 'plugins uninstalled: ${plugins.join(', ')}',
        if (entry != null) 'marketplace removed',
      ].join('; '),
    );
    return done.andThen(afterwards?.call());
  }

  Future<CommandResult> _query(List<String> arguments) async =>
      await _runner.run(_executable, arguments, readOnly: true);

  static Object? _json(String output) {
    try {
      return jsonDecode(output);
    } on FormatException {
      return null;
    }
  }

  static Map<Object?, Object?>? _entry(List<Object?> list, String name) => list
      .whereType<Map<Object?, Object?>>()
      .where((item) => item['name'] == name)
      .firstOrNull;
}
