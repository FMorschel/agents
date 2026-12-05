import 'dart:convert';

import 'package:file/memory.dart';
import 'package:plugin_builder/src/marketplace/claude_auto_update.dart';
import 'package:plugin_builder/src/marketplace/claude_code_client.dart';
import 'package:plugin_builder/src/marketplace/claude_desktop_client.dart';
import 'package:plugin_builder/src/marketplace/cli_uninstaller.dart';
import 'package:plugin_builder/src/marketplace/codex_agents.dart';
import 'package:plugin_builder/src/marketplace/codex_client.dart';
import 'package:plugin_builder/src/marketplace/command_runner.dart';
import 'package:plugin_builder/src/marketplace/confirmer.dart';
import 'package:plugin_builder/src/marketplace/copilot_registry.dart';
import 'package:plugin_builder/src/marketplace/marketplace_client.dart';
import 'package:plugin_builder/src/marketplace/vscode_client.dart';
import 'package:test/test.dart';

import 'support/fake_runner.dart';
import 'support/test_file_system.dart';

const _url = 'https://gitlab.example.com/ai/marketplace.git';

class _Confirmer implements Confirmer {
  new([this.answer = true]);

  final bool answer;
  final List<String> questions = [];

  @override
  bool confirm(String question) {
    questions.add(question);
    return answer;
  }
}

/// Refuses only the withdrawal of the URL from the VS Code `settings.json`.
class _RefusesWithdrawal implements Confirmer {
  @override
  bool confirm(String question) => !question.startsWith('Remove');
}

/// Like the real CLI, which deletes the registration when the marketplace is
/// removed.
class _CopilotThatDeletesTheRegistry extends FakeRunner {
  new(Map<String, String> responses, this.onRemove)
    : super(installed: {'copilot'}, responses: responses);

  final void Function() onRemove;

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    bool readOnly = false,
  }) async {
    if (arguments.contains('remove')) onRemove();
    return await super.run(executable, arguments, readOnly: readOnly);
  }
}

const _claudePluginList = 'claude plugin list --json';
const _claudeMarketplaceList = 'claude plugin marketplace list --json';

Map<String, String> _claudeWith({
  List<(String, String)> plugins = const [],
  List<String> marketplaces = const ['acme'],
}) => {
  _claudePluginList: jsonEncode([
    for (var (id, scope) in plugins) {'id': id, 'scope': scope},
  ]),
  _claudeMarketplaceList: jsonEncode([
    for (var name in marketplaces) {'name': name},
  ]),
};

void main() {
  group('Claude Code', () {
    test('uninstalls the user plugins and removes the marketplace', () async {
      var runner = FakeRunner(
        responses: _claudeWith(
          plugins: [
            ('a@acme', 'user'),
            ('b@acme', 'user'),
            ('c@acme', 'project'),
            ('d@other', 'user'),
            ('e@acme-old', 'user'),
          ],
        ),
      );
      var confirmer = _Confirmer();

      var result = await ClaudeCodeClient(
        runner,
        confirmer: confirmer,
      ).uninstall('acme');

      expect(result, isA<Synced>());
      expect(runner.calls, [
        _claudePluginList,
        _claudeMarketplaceList,
        'claude plugin uninstall a@acme',
        'claude plugin uninstall b@acme',
        'claude plugin marketplace remove acme',
      ]);
      expect(confirmer.questions.single, contains('a@acme, b@acme'));
    });

    test('without confirmation nothing is removed', () async {
      var runner = FakeRunner(
        responses: _claudeWith(plugins: [('a@acme', 'user')]),
      );

      var result = await ClaudeCodeClient(
        runner,
        confirmer: _Confirmer(false),
      ).uninstall('acme');

      expect(result, isA<Skipped>());
      expect(runner.calls, hasLength(2));
    });

    test('without a confirmer given nothing is removed', () async {
      var runner = FakeRunner(responses: _claudeWith());

      var result = await ClaudeCodeClient(runner).uninstall('acme');

      expect(result, isA<Skipped>());
      expect(runner.calls, hasLength(2));
    });

    test('a plugin that does not come out keeps the marketplace', () async {
      var runner = FakeRunner(
        responses: _claudeWith(
          plugins: [('a@acme', 'user'), ('b@acme', 'user')],
        ),
        failsOn: 'claude plugin uninstall a@acme',
      );

      var result = await ClaudeCodeClient(
        runner,
        confirmer: _Confirmer(),
      ).uninstall('acme');

      expect(result, isA<Failed>());
      expect(result.message, contains('marketplace kept'));
      expect(runner.calls, contains('claude plugin uninstall b@acme'));
      expect(
        runner.calls,
        isNot(contains('claude plugin marketplace remove acme')),
      );
    });

    test('a failure to remove the marketplace is FAILED', () async {
      var runner = FakeRunner(
        responses: _claudeWith(),
        failsOn: 'claude plugin marketplace remove acme',
      );

      var result = await ClaudeCodeClient(
        runner,
        confirmer: _Confirmer(),
      ).uninstall('acme');

      expect(result, isA<Failed>());
      expect(result.message, 'remove marketplace: went wrong');
    });

    test('a plugin list that is not JSON is FAILED', () async {
      var runner = FakeRunner(responses: {_claudePluginList: 'a@acme'});

      var result = await ClaudeCodeClient(
        runner,
        confirmer: _Confirmer(),
      ).uninstall('acme');

      expect(result, isA<Failed>());
      expect(result.message, 'unexpected format in the plugin list');
      expect(runner.calls, hasLength(1));
    });

    for (var (command, label) in [
      (_claudePluginList, 'list plugins'),
      (_claudeMarketplaceList, 'list marketplaces'),
    ]) {
      test('a failure in $label is FAILED, without asking', () async {
        var runner = FakeRunner(responses: _claudeWith(), failsOn: command);
        var confirmer = _Confirmer();

        var result = await ClaudeCodeClient(
          runner,
          confirmer: confirmer,
        ).uninstall('acme');

        expect(result, isA<Failed>());
        expect(result.message, '$label: went wrong');
        expect(confirmer.questions, isEmpty);
        expect(runner.calls.last, command);
      });
    }

    for (var (scenario, command, output, list) in [
      ('of plugins', _claudePluginList, '{}', 'plugin list'),
      ('of marketplaces', _claudeMarketplaceList, '{}', 'marketplace list'),
    ]) {
      test('a list $scenario that is not an array is FAILED', () async {
        var result = await ClaudeCodeClient(
          FakeRunner(responses: {..._claudeWith(), command: output}),
          confirmer: _Confirmer(),
        ).uninstall('acme');

        expect(result, isA<Failed>());
        expect(result.message, 'unexpected format in the $list');
      });
    }

    test(
      'plugins without the marketplace in the list are only uninstalled',
      () async {
        var runner = FakeRunner(
          responses: _claudeWith(
            plugins: [('a@acme', 'user')],
            marketplaces: [],
          ),
        );
        var confirmer = _Confirmer();

        var result = await ClaudeCodeClient(
          runner,
          confirmer: confirmer,
        ).uninstall('acme');

        expect(result.message, 'plugins uninstalled: a@acme');
        expect(confirmer.questions, ['claude: uninstall a@acme?']);
        expect(runner.calls.last, 'claude plugin uninstall a@acme');
      },
    );

    test(
      'with nothing of the marketplace it is skipped, without asking',
      () async {
        var confirmer = _Confirmer();

        var result = await ClaudeCodeClient(
          FakeRunner(responses: _claudeWith(marketplaces: ['other'])),
          confirmer: confirmer,
        ).uninstall('acme');

        expect(result, isA<Skipped>());
        expect(confirmer.questions, isEmpty);
      },
    );

    test('without claude on the PATH it is skipped', () async {
      var runner = FakeRunner(installed: {});

      var result = await ClaudeCodeClient(runner).uninstall('acme');

      expect(result, isA<Skipped>());
      expect(runner.calls, isEmpty);
    });

    group('settings.json', () {
      const settingsPath = '/c/settings.json';
      const withEntry = '{"extraKnownMarketplaces":{"acme":{}}}';

      Future<ClientResult> uninstallClaudeWith(
        MemoryFileSystem fileSystem, {
        FakeRunner? runner,
        bool confirmsCli = true,
        bool confirmsFile = true,
        bool apply = true,
      }) => ClaudeCodeClient(
        runner ?? FakeRunner(responses: _claudeWith()),
        confirmer: _Confirmer(confirmsCli),
        autoUpdate: ClaudeAutoUpdate(
          fileSystem,
          settingsPath,
          _Confirmer(confirmsFile),
          apply: apply,
        ),
      ).uninstall('acme');

      MemoryFileSystem withFile(String content) =>
          MemoryFileSystem()..write(settingsPath, content);

      void expectUntouched(MemoryFileSystem fileSystem, String original) {
        expect(fileSystem.file(settingsPath).readAsStringSync(), original);
        expect(fileSystem.file('$settingsPath.bak').existsSync(), isFalse);
      }

      test('only leftovers in the file, cleans and counts', () async {
        var fileSystem = withFile(withEntry);

        var result = await uninstallClaudeWith(
          fileSystem,
          runner: FakeRunner(responses: _claudeWith(marketplaces: [])),
        );

        expect(result, isA<Synced>());
        expect(
          result.message,
          'marketplace leftovers deleted in $settingsPath',
        );
      });

      test('with the CLI failure, does not touch the file', () async {
        var fileSystem = withFile(withEntry);

        await uninstallClaudeWith(
          fileSystem,
          runner: FakeRunner(
            responses: _claudeWith(),
            failsOn: 'claude plugin marketplace remove acme',
          ),
        );

        expectUntouched(fileSystem, withEntry);
      });

      test('without confirming the CLI, does not touch the file', () async {
        var fileSystem = withFile(withEntry);

        await uninstallClaudeWith(fileSystem, confirmsCli: false);

        expectUntouched(fileSystem, withEntry);
      });

      test('without confirming the cleanup, the result is partial', () async {
        var fileSystem = withFile(withEntry);

        var result = await uninstallClaudeWith(fileSystem, confirmsFile: false);

        expect(result, isA<Partial>());
        expect(result.message, contains('marketplace removed'));
        expect(result.message, contains('settings.json not cleaned'));
        expectUntouched(fileSystem, withEntry);
      });

      test('in the simulation only says it would clean', () async {
        var fileSystem = withFile(withEntry);

        var result = await uninstallClaudeWith(fileSystem, apply: false);

        expect(
          result.message,
          contains('would clean up the marketplace leftovers'),
        );
        expectUntouched(fileSystem, withEntry);
      });

      test('with invalid JSON it is FAILED and does not touch it', () async {
        var fileSystem = withFile('{');

        var result = await uninstallClaudeWith(fileSystem);

        expect(result, isA<Failed>());
        expect(result.message, contains('invalid JSON in $settingsPath'));
        expectUntouched(fileSystem, '{');
      });

      for (var wrongType in [
        '{"extraKnownMarketplaces":[]}',
        '{"enabledPlugins":"a@acme"}',
        '{"env":"x"}',
      ]) {
        test(
          'with nothing to delete in $wrongType, does not touch it',
          () async {
            var fileSystem = withFile(wrongType);

            await uninstallClaudeWith(
              fileSystem,
              runner: FakeRunner(responses: _claudeWith(marketplaces: [])),
            );

            expectUntouched(fileSystem, wrongType);
          },
        );
      }

      for (var (scenario, before, after) in [
        (
          'only the leftover in enabledPlugins goes away',
          {
            'enabledPlugins': {'a@acme': true},
          },
          {'enabledPlugins': <String, Object?>{}},
        ),
        (
          'the variable stays even without another marketplace',
          {
            'extraKnownMarketplaces': {'acme': <String, Object?>{}},
            'env': {'FORCE_AUTOUPDATE_PLUGINS': '1'},
          },
          {
            'extraKnownMarketplaces': <String, Object?>{},
            'env': {'FORCE_AUTOUPDATE_PLUGINS': '1'},
          },
        ),
        (
          'the variable created by the installer goes away',
          {
            'extraKnownMarketplaces': {'acme': <String, Object?>{}},
            'env': {
              'FORCE_AUTOUPDATE_PLUGINS': '1',
              'PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE': '1',
            },
          },
          {
            'extraKnownMarketplaces': <String, Object?>{},
            'env': <String, Object?>{},
          },
        ),
        (
          'the variable created stays if another marketplace uses it',
          {
            'extraKnownMarketplaces': {
              'acme': <String, Object?>{},
              'other': {'autoUpdate': true},
            },
            'env': {
              'FORCE_AUTOUPDATE_PLUGINS': '1',
              'PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE': '1',
            },
          },
          {
            'extraKnownMarketplaces': <String, Object?>{
              'other': {'autoUpdate': true},
            },
            'env': {
              'FORCE_AUTOUPDATE_PLUGINS': '1',
              'PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE': '1',
            },
          },
        ),
        (
          'the variable created and later changed stays, '
              'without the annotation',
          {
            'extraKnownMarketplaces': {'acme': <String, Object?>{}},
            'env': {
              'FORCE_AUTOUPDATE_PLUGINS': '0',
              'PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE': '1',
            },
          },
          {
            'extraKnownMarketplaces': <String, Object?>{},
            'env': {'FORCE_AUTOUPDATE_PLUGINS': '0'},
          },
        ),
      ]) {
        test(scenario, () async {
          var fileSystem = withFile(jsonEncode(before));

          await uninstallClaudeWith(fileSystem);

          expect(
            jsonDecode(fileSystem.file(settingsPath).readAsStringSync()),
            after,
          );
        });
      }

      for (var (scenario, before, after) in [
        (
          'without the variable before, nothing is left',
          '{}',
          <String, Object?>{},
        ),
        (
          'the variable that already existed stays',
          '{"env":{"FORCE_AUTOUPDATE_PLUGINS":"1"}}',
          {'FORCE_AUTOUPDATE_PLUGINS': '1'},
        ),
      ]) {
        test('install and uninstall: $scenario', () async {
          var fileSystem = withFile(before);
          ClaudeAutoUpdate(
            fileSystem,
            settingsPath,
            _Confirmer(),
            apply: true,
          ).enable(
            const MarketplaceConfig(url: _url, name: 'acme', plugin: 'a'),
            ref: 'claude',
          );

          await uninstallClaudeWith(fileSystem);

          expect(jsonDecode(fileSystem.file(settingsPath).readAsStringSync()), {
            'extraKnownMarketplaces': <String, Object?>{},
            'env': after,
          });
        });
      }

      test(
        'a marketplace that was never there does not take the variable',
        () async {
          const original =
              '{"env":{"FORCE_AUTOUPDATE_PLUGINS":"1",'
              '"PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE":"1"}}';
          var fileSystem = withFile(original);

          await uninstallClaudeWith(
            fileSystem,
            runner: FakeRunner(responses: _claudeWith(marketplaces: [])),
          );

          expectUntouched(fileSystem, original);
        },
      );

      test(
        'the variable created goes away when the CLI already deleted the entry',
        () async {
          var fileSystem = withFile(
            '{"env":{"FORCE_AUTOUPDATE_PLUGINS":"1",'
            '"PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE":"1"}}',
          );

          await uninstallClaudeWith(fileSystem);

          expect(jsonDecode(fileSystem.file(settingsPath).readAsStringSync()), {
            'env': <String, Object?>{},
          });
        },
      );

      Future<Object?> clean(
        Map<String, Object?> settings, {
        List<String> marketplaces = const ['acme'],
      }) async {
        var fileSystem = MemoryFileSystem()
          ..write(settingsPath, jsonEncode(settings));
        await ClaudeCodeClient(
          FakeRunner(responses: _claudeWith(marketplaces: marketplaces)),
          confirmer: _Confirmer(),
          autoUpdate: ClaudeAutoUpdate(
            fileSystem,
            settingsPath,
            _Confirmer(),
            apply: true,
          ),
        ).uninstall('acme');
        return jsonDecode(fileSystem.file(settingsPath).readAsStringSync());
      }

      test('loses the marketplace leftovers and keeps the variable', () async {
        var after = await clean({
          'extraKnownMarketplaces': {
            'acme': {'autoUpdate': true},
          },
          'enabledPlugins': {'a@acme': true, 'b@other': true},
          'env': {'FORCE_AUTOUPDATE_PLUGINS': '1', 'X': 'y'},
        });

        expect(after, {
          'extraKnownMarketplaces': <String, Object?>{},
          'enabledPlugins': {'b@other': true},
          'env': {'FORCE_AUTOUPDATE_PLUGINS': '1', 'X': 'y'},
        });
      });

      test('without anything of the marketplace it is not touched', () async {
        const original = '{"env":{"FORCE_AUTOUPDATE_PLUGINS":"1"}}';
        var fileSystem = withFile(original);

        var result = await uninstallClaudeWith(
          fileSystem,
          runner: FakeRunner(responses: _claudeWith(marketplaces: [])),
        );

        expect(result, isA<Skipped>());
        expect(result.message, 'nothing from acme found');
        expectUntouched(fileSystem, original);
      });
    });
  });

  group('Codex', () {
    Map<String, String> codexResponses() => {
      'codex plugin list --json': jsonEncode({
        'installed': [
          {'pluginId': 'a@acme'},
          {'pluginId': 'b@other'},
        ],
        'available': [
          {'pluginId': 'c@acme'},
        ],
      }),
      'codex plugin marketplace list --json': jsonEncode({
        'marketplaces': [
          {'name': 'acme', 'root': '/m'},
        ],
      }),
    };

    MemoryFileSystem codexFiles() => MemoryFileSystem()
      ..write('/m/a/.codex/agents/same.toml', 'x\r\n')
      ..write('/m/a/.codex/agents/changed.toml', 'new')
      ..write('/agents/same.toml', 'x\n')
      ..write('/agents/changed.toml', 'mine')
      ..write('/agents/other.toml', 'z');

    CodexClient client(
      FakeRunner runner,
      MemoryFileSystem fileSystem, {
      bool apply = true,
    }) => CodexClient(
      runner,
      confirmer: _Confirmer(),
      agents: CodexAgents(fileSystem, '/agents', _Confirmer(), apply: apply),
    );

    test(
      'uninstalls only the installed ones and removes the marketplace',
      () async {
        var runner = FakeRunner(responses: codexResponses());

        await client(runner, codexFiles()).uninstall('acme');

        expect(runner.calls.skip(2), [
          'codex plugin remove a@acme',
          'codex plugin marketplace remove acme',
        ]);
      },
    );

    test(
      'deletes the identical agent and warns about the different one',
      () async {
        var fileSystem = codexFiles();

        var result = await client(
          FakeRunner(responses: codexResponses()),
          fileSystem,
        ).uninstall('acme');

        expect(result, isA<ManualRequired>());
        expect(result.message, contains('changed.toml'));
        expect(fileSystem.file('/agents/same.toml').existsSync(), isFalse);
        expect(fileSystem.file('/agents/changed.toml').existsSync(), isTrue);
        expect(fileSystem.file('/agents/other.toml').existsSync(), isTrue);
      },
    );

    test('without applying, does not delete agents', () async {
      var fileSystem = codexFiles();

      await client(
        FakeRunner(responses: codexResponses()),
        fileSystem,
        apply: false,
      ).uninstall('acme');

      expect(fileSystem.file('/agents/same.toml').existsSync(), isTrue);
    });

    test('keeps the agents when the plugin does not come out', () async {
      var fileSystem = codexFiles();

      await client(
        FakeRunner(
          responses: codexResponses(),
          failsOn: 'codex plugin remove a@acme',
        ),
        fileSystem,
      ).uninstall('acme');

      expect(fileSystem.file('/agents/same.toml').existsSync(), isTrue);
    });

    test('an unexpected marketplace list is FAILED', () async {
      var runner = FakeRunner(
        responses: {
          ...codexResponses(),
          'codex plugin marketplace list --json': '',
        },
      );

      var result = await client(runner, codexFiles()).uninstall('acme');

      expect(result, isA<Failed>());
      expect(result.message, 'unexpected format in the marketplace list');
      expect(runner.calls, hasLength(2));
    });

    for (var output in ['{}', '[]']) {
      test('the plugin list $output is FAILED', () async {
        var runner = FakeRunner(
          responses: {...codexResponses(), 'codex plugin list --json': output},
        );

        var result = await client(runner, codexFiles()).uninstall('acme');

        expect(result.message, 'unexpected format in the plugin list');
        expect(runner.calls, hasLength(1));
      });
    }

    test('without codex on the PATH it is skipped', () async {
      var runner = FakeRunner(installed: {});

      var result = await client(runner, codexFiles()).uninstall('acme');

      expect(result, isA<Skipped>());
      expect(result.message, 'codex not found on the PATH');
      expect(runner.calls, isEmpty);
    });

    test('without anything of the marketplace it is skipped', () async {
      var result = await client(
        FakeRunner(responses: codexResponses()),
        codexFiles(),
      ).uninstall('missing');

      expect(result, isA<Skipped>());
      expect(result.message, 'nothing from missing found');
    });
  });

  group('CliUninstaller.copilot', () {
    Future<ClientResult?> uninstallCopilot(
      String plugins,
      String marketplaces,
    ) => CliUninstaller.copilot(
      FakeRunner(
        responses: {
          'copilot plugin list --json': plugins,
          'copilot plugin marketplace list': marketplaces,
        },
      ),
    ).uninstall('acme', _Confirmer());

    test('a marketplace with a similar name does not count', () async {
      expect(await uninstallCopilot('[]', '  • acme-old (URL: u)\n'), isNull);
    });

    test('the name at the end of the output counts', () async {
      var result = await uninstallCopilot('[]', '  • acme');

      expect(result?.message, 'marketplace removed');
    });

    test('a plugin list that is not an array is FAILED', () async {
      var result = await uninstallCopilot('{}', '');

      expect(result?.message, 'unexpected format in the plugin list');
    });
  });

  group('VS Code', () {
    const copilotJson = '/h/.copilot/settings.json';
    const vscodeJson = '/h/Code/User/settings.json';

    MemoryFileSystem withMarketplace() => MemoryFileSystem()
      ..write(
        copilotJson,
        jsonEncode({
          'extraKnownMarketplaces': {
            'acme': {
              'source': {'source': 'git', 'url': _url, 'ref': 'vscode'},
            },
          },
          'enabledPlugins': {'a@acme': true},
        }),
      )
      ..write(
        vscodeJson,
        '{\n  "chat.plugins.marketplaces": '
        '["$_url#v2", "$_url", "${_url}x"],\n}\n',
      );

    FakeRunner copilot({String? failsOn}) => FakeRunner(
      installed: {'copilot'},
      responses: {
        'copilot plugin list --json': jsonEncode([
          {'name': 'a', 'marketplace': 'acme'},
          {'name': 'built-in', 'marketplace': ''},
        ]),
        'copilot plugin marketplace list':
            'Registered marketplaces:\n  • acme (URL: $_url)\n',
      },
      failsOn: failsOn,
    );

    VsCodeClient client(
      MemoryFileSystem fileSystem,
      FakeRunner runner, {
      Confirmer? confirmer,
      bool withCopilot = true,
    }) {
      var who = confirmer ?? _Confirmer();
      return VsCodeClient(
        fileSystem,
        vscodeJson,
        who,
        apply: true,
        copilot: withCopilot
            ? CopilotRegistry(fileSystem, copilotJson, who, apply: true)
            : null,
        uninstaller: CliUninstaller.copilot(runner),
      );
    }

    test('uninstalls through Copilot and cleans both settings.json', () async {
      var fileSystem = withMarketplace();
      var runner = copilot();

      var result = await client(fileSystem, runner).uninstall('acme');

      expect(result, isA<Synced>());
      expect(runner.calls, [
        'copilot --version',
        'copilot plugin list --json',
        'copilot plugin marketplace list',
        'copilot plugin uninstall a@acme',
        'copilot plugin marketplace remove --force acme',
      ]);
      expect(jsonDecode(fileSystem.file(copilotJson).readAsStringSync()), {
        'extraKnownMarketplaces': <String, Object?>{},
        'enabledPlugins': <String, Object?>{},
      });
      var vscode = fileSystem.file(vscodeJson).readAsStringSync();
      expect(vscode, isNot(contains('"$_url"')));
      expect(vscode, isNot(contains('#v2')));
      expect(vscode, contains('"${_url}x"'));
    });

    test('without confirmation touches nothing', () async {
      var fileSystem = withMarketplace();
      var before = fileSystem.file(copilotJson).readAsStringSync();

      var result = await client(
        fileSystem,
        copilot(),
        confirmer: _Confirmer(false),
      ).uninstall('acme');

      expect(result, isA<Skipped>());
      expect(fileSystem.file(copilotJson).readAsStringSync(), before);
    });

    test('the CLI failure keeps the settings.json', () async {
      var fileSystem = withMarketplace();
      var before = fileSystem.file(copilotJson).readAsStringSync();

      var result = await client(
        fileSystem,
        copilot(failsOn: 'copilot plugin uninstall a@acme'),
      ).uninstall('acme');

      expect(result, isA<Failed>());
      expect(fileSystem.file(copilotJson).readAsStringSync(), before);
    });

    test('without the CLI, installed plugins ask for a manual step', () async {
      var fileSystem = withMarketplace()
        ..createFolder('/h/.copilot/installed-plugins/acme');

      var result = await client(
        fileSystem,
        FakeRunner(installed: {}),
      ).uninstall('acme');

      expect(result, isA<ManualRequired>());
      expect(result.message, contains('Copilot CLI'));
    });

    test('without Copilot and without --url asks for the URL', () async {
      var result = await client(
        withMarketplace(),
        FakeRunner(installed: {}),
        withCopilot: false,
      ).uninstall('acme');

      expect(result, isA<ManualRequired>());
      expect(result.message, contains('--url'));
    });

    test('without Copilot and with --url removes the entry', () async {
      var fileSystem = withMarketplace();

      var result = await client(
        fileSystem,
        FakeRunner(installed: {}),
        withCopilot: false,
      ).uninstall('acme', url: _url);

      expect(result, isA<ManualRequired>());
      expect(result.message, contains('(Uninstall)'));
      expect(
        fileSystem.file(vscodeJson).readAsStringSync(),
        isNot(contains('#v2')),
      );
    });

    test(
      'the --url is worth more than the one registered in Copilot',
      () async {
        var fileSystem = withMarketplace()
          ..write(
            vscodeJson,
            '{"chat.plugins.marketplaces": ["$_url", "https://dada.git"]}',
          );

        await client(
          fileSystem,
          copilot(),
        ).uninstall('acme', url: 'https://dada.git');

        expect(
          fileSystem.file(vscodeJson).readAsStringSync(),
          '{"chat.plugins.marketplaces": ["$_url", ]}',
        );
      },
    );

    test('reads the URL before the CLI deletes the registration', () async {
      var fileSystem = withMarketplace();
      var runner = _CopilotThatDeletesTheRegistry(
        copilot().responses,
        () => fileSystem.file(copilotJson).writeAsStringSync('{}'),
      );

      await client(fileSystem, runner).uninstall('acme');

      expect(
        fileSystem.file(vscodeJson).readAsStringSync(),
        isNot(contains('"$_url"')),
      );
    });

    test(
      'refusing to withdraw the URL is partial and keeps the file',
      () async {
        var fileSystem = withMarketplace();
        var before = fileSystem.file(vscodeJson).readAsStringSync();

        var result = await client(
          fileSystem,
          copilot(),
          confirmer: _RefusesWithdrawal(),
        ).uninstall('acme');

        expect(result, isA<Partial>());
        expect(result.message, contains('entry kept'));
        expect(fileSystem.file(vscodeJson).readAsStringSync(), before);
        expect(fileSystem.file('$vscodeJson.bak').existsSync(), isFalse);
      },
    );

    test('without --url asks for the URL even with an empty list', () async {
      const original = '{"chat.plugins.marketplaces": []}';
      var fileSystem = MemoryFileSystem()..write(vscodeJson, original);

      var result = await client(
        fileSystem,
        FakeRunner(installed: {}),
        withCopilot: false,
      ).uninstall('acme');

      expect(result, isA<ManualRequired>());
      expect(result.message, contains('--url'));
      expect(fileSystem.file(vscodeJson).readAsStringSync(), original);
    });

    test('in the simulation does not change anything nor ask', () async {
      var fileSystem = withMarketplace();
      var copilotBefore = fileSystem.file(copilotJson).readAsStringSync();
      var vscodeBefore = fileSystem.file(vscodeJson).readAsStringSync();
      var real = copilot();
      var confirmer = _Confirmer();

      var result = await VsCodeClient(
        fileSystem,
        vscodeJson,
        confirmer,
        apply: false,
        copilot: CopilotRegistry(
          fileSystem,
          copilotJson,
          confirmer,
          apply: false,
        ),
        uninstaller: CliUninstaller.copilot(DryRunRunner(real, StringBuffer())),
      ).uninstall('acme');

      expect(
        result.message,
        contains('would delete the marketplace registration'),
      );
      expect(result.message, contains('would remove'));
      expect(fileSystem.file(copilotJson).readAsStringSync(), copilotBefore);
      expect(fileSystem.file(vscodeJson).readAsStringSync(), vscodeBefore);
      expect(real.calls, isNot(contains(contains('uninstall'))));
    });

    test('with the Copilot settings.json invalid it is FAILED', () async {
      var fileSystem = withMarketplace()..write(copilotJson, '{');

      var result = await client(
        fileSystem,
        FakeRunner(installed: {}),
      ).uninstall('acme');

      expect(result, isA<Failed>());
      expect(result.message, contains('invalid JSON in $copilotJson'));
      expect(fileSystem.file(copilotJson).readAsStringSync(), '{');
    });

    test('the second time there is nothing to delete', () async {
      var fileSystem = withMarketplace();
      var withoutCli = FakeRunner(installed: {});
      await client(fileSystem, withoutCli).uninstall('acme');

      var result = await client(
        fileSystem,
        withoutCli,
      ).uninstall('acme', url: _url);

      expect(result, isA<Skipped>());
      expect(result.message, 'nothing from acme found');
    });

    for (var (scenario, before, after) in [
      (
        'the real key after a commented one',
        '{\n// "chat.plugins.marketplaces": ["$_url"]\n'
            '"chat.plugins.marketplaces": ["$_url"]}',
        '{\n// "chat.plugins.marketplaces": ["$_url"]\n'
            '"chat.plugins.marketplaces": []}',
      ),
      (
        'the entry after a text with escaped quotes',
        r'{"chat.plugins.marketplaces": ["a\"]b", '
            '"$_url"]}',
        r'{"chat.plugins.marketplaces": ["a\"]b", ]}',
      ),
      (
        'the entry after a multi-line comment',
        '{"chat.plugins.marketplaces": [/* ]\n"$_url" */ "$_url"]}',
        '{"chat.plugins.marketplaces": [/* ]\n"$_url" */ ]}',
      ),
    ]) {
      test('removes $scenario', () async {
        var fileSystem = MemoryFileSystem()..write(vscodeJson, before);

        await client(
          fileSystem,
          FakeRunner(installed: {}),
          withCopilot: false,
        ).uninstall('acme', url: _url);

        expect(fileSystem.file(vscodeJson).readAsStringSync(), after);
      });
    }

    test('inserts into the real key after a commented one', () async {
      var fileSystem = MemoryFileSystem()
        ..write(
          vscodeJson,
          '{\n// "chat.plugins.marketplaces": []\n'
          '"chat.plugins.marketplaces": []}',
        );

      await client(
        fileSystem,
        FakeRunner(installed: {}),
        withCopilot: false,
      ).sync(const MarketplaceConfig(url: _url, name: 'acme', plugin: 'a'));

      expect(
        fileSystem.file(vscodeJson).readAsStringSync(),
        '{\n// "chat.plugins.marketplaces": []\n'
        '"chat.plugins.marketplaces": [\n    "$_url#vscode",]}',
      );
    });

    test('without VS Code or Copilot it is skipped', () async {
      var result = await client(
        MemoryFileSystem(),
        FakeRunner(installed: {}),
      ).uninstall('acme');

      expect(result, isA<Skipped>());
    });
  });

  group('Claude Desktop', () {
    test('installed, asks for removal through the interface', () async {
      var fileSystem = MemoryFileSystem()..createFolder('/app');

      var result = await ClaudeDesktopClient(fileSystem, [
        '/app',
      ]).uninstall('acme');

      expect(result, isA<ManualRequired>());
      expect(result.message, contains('acme'));
    });

    test('absent, it is skipped', () async {
      var result = await ClaudeDesktopClient(MemoryFileSystem(), [
        '/app',
      ]).uninstall('acme');

      expect(result, isA<Skipped>());
    });
  });
}
