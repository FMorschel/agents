import 'dart:io';

import 'package:args/args.dart';
import 'package:file/local.dart';
import 'package:plugin_builder/src/marketplace/ai_client.dart';
import 'package:plugin_builder/src/marketplace/catalog_verifier.dart';
import 'package:plugin_builder/src/marketplace/claude_auto_update.dart';
import 'package:plugin_builder/src/marketplace/claude_code_client.dart';
import 'package:plugin_builder/src/marketplace/claude_desktop_client.dart';
import 'package:plugin_builder/src/marketplace/cli_uninstaller.dart';
import 'package:plugin_builder/src/marketplace/codex_agents.dart';
import 'package:plugin_builder/src/marketplace/codex_client.dart';
import 'package:plugin_builder/src/marketplace/command_runner.dart';
import 'package:plugin_builder/src/marketplace/confirmer.dart';
import 'package:plugin_builder/src/marketplace/copilot_installer.dart';
import 'package:plugin_builder/src/marketplace/copilot_registry.dart';
import 'package:plugin_builder/src/marketplace/marketplace_client.dart';
import 'package:plugin_builder/src/marketplace/vscode_client.dart';

/// Adds or updates the marketplace and the plugin in each installed AI client
/// (Claude Code, Claude Desktop, Codex and VS Code); with `--uninstall`,
/// removes the marketplace and its plugins from each one.
Future<void> main(List<String> arguments) async {
  var parser = ArgParser()
    ..addOption(
      'url',
      help: 'URL of the marketplace repository (optional with --uninstall).',
    )
    ..addOption('name', help: 'Name of the marketplace.', mandatory: true)
    ..addOption('plugin', help: 'Plugin to install.')
    ..addFlag(
      'uninstall',
      negatable: false,
      help: 'Uninstalls all plugins of the marketplace --name and removes it.',
    )
    ..addMultiOption(
      'client',
      help: 'Clients to sync (default: all).',
      allowed: [for (var client in AiClient.values) client.name],
    )
    ..addOption(
      'ref-claude',
      help: 'Branch, tag or SHA for Claude.',
      defaultsTo: AiClient.claudeCode.harness,
    )
    ..addOption(
      'ref-codex',
      help: 'Branch, tag or SHA for Codex.',
      defaultsTo: AiClient.codex.harness,
    )
    ..addOption(
      'ref-vscode',
      help: 'Branch, tag or SHA for VS Code.',
      defaultsTo: AiClient.vscode.harness,
    )
    ..addFlag(
      'apply',
      negatable: false,
      help: 'Runs for real. Without it, only simulates: nothing is changed.',
    )
    ..addFlag(
      'yes',
      abbr: 'y',
      negatable: false,
      help: 'Skips the confirmations.',
    )
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Shows this help.');

  ArgResults results;
  try {
    results = parser.parse(arguments);
    if (results.flag('help')) {
      stdout.writeln(parser.usage);
      return;
    }
    // `parse` does not require the `mandatory` options: it is `option` that
    // throws, later.
    for (var option in [
      'name',
      if (!results.flag('uninstall')) ...['url', 'plugin'],
    ]) {
      if (!results.wasParsed(option)) {
        throw FormatException('The option --$option is required.');
      }
    }
  } on FormatException catch (error) {
    stderr
      ..writeln(error.message)
      ..writeln(parser.usage);
    exit(64);
  }

  var environment = Platform.environment;
  var apply = results.flag('apply');
  var fileSystem = const LocalFileSystem();
  CommandRunner runner = ProcessRunner(stdout);
  if (!apply) {
    runner = DryRunRunner(runner, stdout);
    stdout.writeln(
      'Simulation: nothing will be changed. Use --apply to run for real.',
    );
  }
  var uninstall = results.flag('uninstall');
  // In the dry run nothing is removed, so there is nothing to ask.
  var confirmer = TerminalConfirmer(assumeYes: results.flag('yes') || !apply);
  var clients = <MarketplaceClient>[
    for (var client in AiClient.values)
      switch (client) {
        AiClient.claudeCode => ClaudeCodeClient(
          runner,
          ref: results.option('ref-claude')!,
          confirmer: confirmer,
          autoUpdate: ClaudeAutoUpdate(
            fileSystem,
            ClaudeAutoUpdate.defaultPath(environment),
            confirmer,
            apply: apply,
          ),
        ),
        AiClient.claudeDesktop => ClaudeDesktopClient(
          fileSystem,
          ClaudeDesktopClient.defaultPaths(environment),
          ref: results.option('ref-claude')!,
        ),
        AiClient.codex => CodexClient(
          runner,
          ref: results.option('ref-codex')!,
          confirmer: confirmer,
          agents: CodexAgents(
            fileSystem,
            CodexAgents.defaultPath(environment),
            confirmer,
            apply: apply,
          ),
        ),
        AiClient.vscode => VsCodeClient(
          fileSystem,
          VsCodeClient.defaultPath(environment),
          confirmer,
          apply: apply,
          ref: results.option('ref-vscode')!,
          verifier: CatalogVerifier(fileSystem, runner),
          installer: CopilotInstaller(runner, apply: apply),
          uninstaller: CliUninstaller.copilot(runner),
          copilot: CopilotRegistry(
            fileSystem,
            CopilotRegistry.defaultPath(environment),
            confirmer,
            apply: apply,
          ),
        ),
      },
  ];
  var chosen = results.multiOption('client');
  var name = results.option('name')!;
  var url = results.option('url');
  Future<ClientResult> operate(MarketplaceClient client) => uninstall
      ? client.uninstall(name, url: url)
      : client.sync(
          MarketplaceConfig(
            url: url!,
            name: name,
            plugin: results.option('plugin')!,
          ),
        );

  var anyFailed = false;
  for (var client in clients) {
    if (chosen.isNotEmpty && !chosen.contains(client.name)) continue;
    stdout.writeln(
      '[${client.name}] '
      '${uninstall ? 'uninstalling' : 'syncing'}...',
    );
    ClientResult result;
    try {
      result = await operate(client);
    } on FileSystemException catch (error) {
      result = Failed('${error.message}: ${error.path}');
    } on ProcessException catch (error) {
      result = Failed(error.message);
    }
    stdout.writeln(
      '[${client.name}] ${result.label(apply: apply)}: '
      '${result.message}',
    );
    if (result is Failed) anyFailed = true;
  }
  if (anyFailed) exit(1);
}
