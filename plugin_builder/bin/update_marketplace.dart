import 'dart:io';

import 'package:args/args.dart';
import 'package:plugin_builder/src/marketplace/ai_client.dart';
import 'package:plugin_builder/src/marketplace/command_runner.dart';
import 'package:plugin_builder/src/marketplace/marketplace_client.dart';
import 'package:plugin_builder/src/marketplace/plugin_updater.dart';

/// Updates, in each installed AI client (Claude Code, Codex and VS Code through
/// the Copilot CLI), the installed plugins of the given marketplaces.
Future<void> main(List<String> arguments) async {
  var parser = ArgParser()
    ..addMultiOption(
      'name',
      help: 'Name of the marketplace to update; repeat for several.',
    )
    ..addMultiOption(
      'client',
      help: 'Clients to update (default: all).',
      allowed: [
        for (var client in AiClient.values)
          if (PluginUpdater.creatorFor(client) != null) client.name,
      ],
    )
    ..addFlag(
      'apply',
      negatable: false,
      help: 'Runs for real. Without it, only simulates: nothing is changed.',
    )
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Shows this help.');

  ArgResults results;
  try {
    results = parser.parse(arguments);
    if (results.flag('help')) {
      stdout.writeln(parser.usage);
      return;
    }
    if (results.multiOption('name').isEmpty) {
      throw const FormatException('The option --name is required.');
    }
  } on FormatException catch (error) {
    stderr
      ..writeln(error.message)
      ..writeln(parser.usage);
    exit(64);
  }

  var apply = results.flag('apply');
  CommandRunner runner = ProcessRunner(stdout);
  if (!apply) {
    runner = DryRunRunner(runner, stdout);
    stdout.writeln(
      'Simulation: nothing will be changed. Use --apply to run for real.',
    );
  }
  var updaters = [
    for (var client in AiClient.values)
      ?PluginUpdater.creatorFor(client)?.call(runner, apply: apply),
  ];
  var chosen = results.multiOption('client');

  var anyFailed = false;
  for (var updater in updaters) {
    if (chosen.isNotEmpty && !chosen.contains(updater.name)) {
      continue;
    }
    for (var marketplace in results.multiOption('name')) {
      stdout.writeln('[${updater.name}] updating $marketplace...');
      ClientResult result;
      try {
        result = await updater.update(marketplace);
      } on ProcessException catch (error) {
        result = Failed(error.message);
      }
      stdout.writeln(
        '[${updater.name}] ${result.label(apply: apply)}: '
        '${result.message}',
      );
      if (result is Failed) anyFailed = true;
    }
  }
  if (anyFailed) exit(1);
}
