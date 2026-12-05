import 'package:plugin_builder/src/harnesses/built_in.dart';
import 'package:plugin_builder/src/marketplace/ai_client.dart';
import 'package:plugin_builder/src/marketplace/command_runner.dart';
import 'package:plugin_builder/src/marketplace/plugin_updater.dart';
import 'package:test/test.dart';

import 'support/fake_runner.dart';
import 'support/harness_subtypes.dart';

/// Harnesses that no client installs: the portable format is not from a
/// specific client.
const _harnessesWithoutClient = {'portable-v1.0'};

void main() {
  var covered = {for (final client in AiClient.values) client.harness};

  group('AiClient', () {
    test('client names are not repeated', () {
      var names = [for (final client in AiClient.values) client.name];

      expect(names.toSet(), hasLength(names.length));
    });
  });

  group('alignment with the Harness subtypes in the code', () {
    late Map<String, String> subtypes;

    setUpAll(() async => subtypes = await HarnessSubtypes.ids());

    test('every subtype has a client or is a declared exception', () {
      expect(
        subtypes.values.toSet().difference(covered),
        _harnessesWithoutClient,
      );
    });

    test('every client reads the id of an existing subtype', () {
      expect(covered.difference(subtypes.values.toSet()), isEmpty);
    });

    test('every subtype is in builtInHarnesses', () {
      expect([
        for (final harness in builtInHarnesses) '${harness.runtimeType}',
      ], unorderedEquals(subtypes.keys));
    });

    test('harness ids are not repeated', () {
      expect(subtypes.values.toSet(), hasLength(subtypes.length));
    });
  });

  group('PluginUpdater.creatorFor', () {
    test('only Claude Desktop is left without updating by script', () {
      expect(
        AiClient.values.where(
          (client) => PluginUpdater.creatorFor(client) == null,
        ),
        [AiClient.claudeDesktop],
      );
    });

    for (var (client, executable) in [
      (AiClient.claudeCode, 'claude'),
      (AiClient.codex, 'codex'),
      (AiClient.vscode, 'copilot'),
    ]) {
      test('the one for ${client.name} uses the CLI $executable', () async {
        var fake = FakeRunner(installed: {});
        CommandRunner runner = fake;

        var updater = PluginUpdater.creatorFor(client)!(runner, apply: true);
        var result = await updater.update('acme');

        expect(updater.name, client.name);
        expect(result.message, 'CLI $executable not available');
      });
    }
  });
}
