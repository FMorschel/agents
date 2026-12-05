import 'package:plugin_builder/src/marketplace/command_runner.dart';
import 'package:plugin_builder/src/marketplace/marketplace_client.dart';
import 'package:plugin_builder/src/marketplace/plugin_updater.dart';
import 'package:test/test.dart';

import 'support/fake_runner.dart';

const _claudeList =
    '[{"id":"a@acme","scope":"user"},{"id":"b@acme","scope":"user"},'
    '{"id":"c@other","scope":"user"},{"id":"d@acme-old","scope":"user"},'
    '{"id":"e@acme","scope":"project"},{"id":"a@acme","scope":"user"}]';

const _copilotList =
    'Installed plugins:\n'
    '  • a@acme (v1.0.0)\n'
    '  • b@acme (v2.0.0)\n'
    '  • c@other (v1.0.0)\n'
    '  • d@acme-old (v1.0.0)\n';

void main() {
  group('PluginUpdater.claudeCode', () {
    FakeRunner runner({String list = _claudeList, String? failsOn}) =>
        FakeRunner(
          responses: {'claude plugin list --json': list},
          failsOn: failsOn,
        );

    Future<ClientResult> update(CommandRunner runner) async =>
        await PluginUpdater.claudeCode(runner, apply: true).update('acme');

    test('updates the marketplace and each of its plugins, once', () async {
      var fake = runner();

      var result = await update(fake);

      expect(result, isA<Synced>());
      expect(result.message, 'updated: a@acme, b@acme');
      expect(fake.calls, [
        'claude plugin list --json',
        'claude plugin marketplace update acme',
        'claude plugin update a@acme',
        'claude plugin update b@acme',
      ]);
    });

    test(
      'without claude on the PATH, skips without calling anything',
      () async {
        var fake = FakeRunner(installed: {});

        var result = await update(fake);

        expect(result, isA<Skipped>());
        expect(fake.calls, isEmpty);
      },
    );

    test(
      'without a plugin of the marketplace, skips without updating',
      () async {
        var fake = runner(list: '[{"id":"c@other","scope":"user"}]');

        var result = await update(fake);

        expect(result, isA<Skipped>());
        expect(result.message, 'no plugin of acme installed');
        expect(fake.calls, hasLength(1));
      },
    );

    for (var list in ['is not json', '{}']) {
      test('fails with a list in an unexpected format: $list', () async {
        var fake = runner(list: list);

        var result = await update(fake);

        expect(result, isA<Failed>());
        expect(result.message, 'unexpected format in the plugin list');
        expect(fake.calls, hasLength(1));
      });
    }

    test('fails when listing fails', () async {
      var result = await update(runner(failsOn: 'claude plugin list --json'));

      expect(result, isA<Failed>());
      expect(result.message, 'list plugins: went wrong');
    });

    test(
      'if the marketplace does not update, does not touch the plugins',
      () async {
        var fake = runner(failsOn: 'claude plugin marketplace update acme');

        var result = await update(fake);

        expect(result, isA<Failed>());
        expect(result.message, 'went wrong');
        expect(fake.calls, hasLength(2));
      },
    );

    test(
      'the failure of one plugin does not stop the following ones',
      () async {
        var fake = runner(failsOn: 'claude plugin update a@acme');

        var result = await update(fake);

        expect(result, isA<Failed>());
        expect(result.message, 'updated: b@acme; failed: a@acme (went wrong)');
        expect(fake.calls.last, 'claude plugin update b@acme');
      },
    );

    test('in the simulation, only lists and says what it would do', () async {
      var real = runner();
      var announcements = StringBuffer();

      var result = await PluginUpdater.claudeCode(
        DryRunRunner(real, announcements),
        apply: false,
      ).update('acme');

      expect(result.message, 'would update: a@acme, b@acme');
      expect(real.calls, ['claude plugin list --json']);
      expect(announcements.toString(), contains('claude plugin update b@acme'));
    });
  });

  group('PluginUpdater.copilot', () {
    test('updates each plugin of the marketplace listed in text', () async {
      var fake = FakeRunner(
        installed: {'copilot'},
        responses: {'copilot plugin list': _copilotList},
      );

      var result = await PluginUpdater.copilot(
        fake,
        apply: true,
      ).update('acme');

      expect(result, isA<Synced>());
      expect(fake.calls, [
        'copilot --version',
        'copilot plugin list',
        'copilot plugin marketplace update acme',
        'copilot plugin update a@acme',
        'copilot plugin update b@acme',
      ]);
    });

    test('with only the VS Code shortcut, skips', () async {
      var fake = FakeRunner(
        installed: {'copilot'},
        failsOn: 'copilot --version',
      );

      var result = await PluginUpdater.copilot(
        fake,
        apply: true,
      ).update('acme');

      expect(result, isA<Skipped>());
      expect(fake.calls, ['copilot --version']);
    });
  });

  group('PluginUpdater.codex', () {
    for (var (apply, message) in [
      (true, 'marketplace updated'),
      (false, 'would update the marketplace'),
    ]) {
      test('only upgrades the marketplace (apply: $apply)', () async {
        var fake = FakeRunner(
          responses: {'codex plugin list': 'a@acme installed'},
        );

        var result = await PluginUpdater.codex(
          fake,
          apply: apply,
        ).update('acme');

        expect(result.message, message);
        expect(fake.calls, [
          'codex plugin list',
          'codex plugin marketplace upgrade acme',
        ]);
      });
    }

    test('a URL with the name does not count as an installed plugin', () async {
      var fake = FakeRunner(
        responses: {'codex plugin list': 'https://gitlab.example.com/acme.git'},
      );

      var result = await PluginUpdater.codex(fake, apply: true).update('acme');

      expect(result, isA<Skipped>());
    });
  });
}
