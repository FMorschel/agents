import 'dart:convert';
import 'dart:io' show Platform;

import 'package:file/memory.dart';
import 'package:plugin_builder/src/marketplace/catalog_verifier.dart';
import 'package:plugin_builder/src/marketplace/claude_auto_update.dart';
import 'package:plugin_builder/src/marketplace/claude_code_client.dart';
import 'package:plugin_builder/src/marketplace/claude_desktop_client.dart';
import 'package:plugin_builder/src/marketplace/codex_client.dart';
import 'package:plugin_builder/src/marketplace/command_runner.dart';
import 'package:plugin_builder/src/marketplace/confirmer.dart';
import 'package:plugin_builder/src/marketplace/copilot_installer.dart';
import 'package:plugin_builder/src/marketplace/copilot_registry.dart';
import 'package:plugin_builder/src/marketplace/marketplace_client.dart';
import 'package:plugin_builder/src/marketplace/vscode_client.dart';
import 'package:test/test.dart';

import 'support/fake_runner.dart';
import 'support/test_file_system.dart';

const _gitUrl = 'https://gitlab.example.com/ai/marketplace.git';

const _config = MarketplaceConfig(
  url: _gitUrl,
  name: 'company',
  plugin: 'tools',
);

/// A `git` that exists on the PATH and records the calls; `ls-tree` returns
/// [catalog].
class _FakeGit implements CommandRunner {
  new({
    this.installed = true,
    this.catalog = '.github/plugin/marketplace.json\n',
    this.failsOn,
  });

  final bool installed;
  final String catalog;

  /// The subcommand that exits with code 1.
  final String? failsOn;

  final List<String> calls = [];

  @override
  bool exists(String executable) => installed;

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    bool readOnly = false,
  }) async {
    calls.add('$executable ${arguments.join(' ')}');
    var failed = arguments.contains(failsOn);
    return CommandResult(
      exitCode: failed ? 1 : 0,
      output: arguments.contains('ls-tree') ? catalog : '',
      error: failed ? 'went wrong' : '',
    );
  }
}

/// A `git` that exists on the PATH, but throws when it runs.
class _GitThatFailsToStart extends _FakeGit {
  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    bool readOnly = false,
  }) async => throw StateError('did not start');
}

/// A confirmer that records the questions and always gives the same answer.
class _FakeConfirmer implements Confirmer {
  new(this.answer);

  final bool answer;
  final List<String> questions = [];

  @override
  bool confirm(String question) {
    questions.add(question);
    return answer;
  }
}

void main() {
  group('ClaudeCodeClient', () {
    test('skips when claude is not on the PATH', () async {
      var runner = FakeRunner(installed: {});
      var result = await ClaudeCodeClient(runner).sync(_config);
      expect(result, isA<Skipped>());
      expect(runner.calls, isEmpty);
    });

    test('adds the marketplace and installs the plugin', () async {
      var runner = FakeRunner(
        responses: {'claude plugin marketplace list --json': '[]'},
      );
      var result = await ClaudeCodeClient(runner).sync(_config);
      expect(result, isA<Synced>());
      expect(runner.calls, [
        'claude plugin marketplace list --json',
        'claude plugin marketplace add $_gitUrl#claude',
        'claude plugin install tools@company',
      ]);
    });

    test('updates the marketplace and the plugin when it exists', () async {
      var runner = FakeRunner(
        responses: {
          'claude plugin marketplace list --json': '[{"name":"company"}]',
        },
      );
      await ClaudeCodeClient(runner).sync(_config);
      expect(runner.calls, [
        'claude plugin marketplace list --json',
        'claude plugin marketplace update company',
        'claude plugin install tools@company',
        'claude plugin update tools@company',
      ]);
    });

    test(
      'a marketplace with another name does not count as existing',
      () async {
        var runner = FakeRunner(
          responses: {
            'claude plugin marketplace list --json': '[{"name":"company-old"}]',
          },
        );
        await ClaudeCodeClient(runner).sync(_config);
        expect(runner.calls[1], contains('marketplace add'));
      },
    );

    test(
      'stops at the first command that fails and summarizes the error',
      () async {
        var runner = FakeRunner(
          responses: {'claude plugin marketplace list --json': '[]'},
          failsOn: 'claude plugin install tools@company',
        );
        var result = await ClaudeCodeClient(runner).sync(_config);
        expect(result, isA<Failed>());
        expect(result.message, 'went wrong');
      },
    );

    test('fails when listing the marketplaces fails', () async {
      var runner = FakeRunner(failsOn: 'claude plugin marketplace list --json');
      var result = await ClaudeCodeClient(runner).sync(_config);
      expect(result, isA<Failed>());
      expect(runner.calls, hasLength(1));
    });

    test('uses the ref given', () async {
      var runner = FakeRunner(
        responses: {'claude plugin marketplace list --json': '[]'},
      );
      await ClaudeCodeClient(runner, ref: 'claude-v1.0.0').sync(_config);
      expect(runner.calls[1], endsWith('#claude-v1.0.0'));
    });
  });

  group('ClaudeCodeClient: automatic update', () {
    const path = '/home/u/.claude/settings.json';
    late MemoryFileSystem fileSystem;

    setUp(() => fileSystem = MemoryFileSystem());

    Future<ClientResult> sync({
      bool confirmed = true,
      bool apply = true,
      String? failsOn,
      String ref = 'claude',
      _FakeConfirmer? confirmer,
    }) async => await ClaudeCodeClient(
      FakeRunner(
        responses: {'claude plugin marketplace list --json': '[]'},
        failsOn: failsOn,
      ),
      ref: ref,
      autoUpdate: ClaudeAutoUpdate(
        fileSystem,
        path,
        confirmer ?? _FakeConfirmer(confirmed),
        apply: apply,
      ),
    ).sync(_config);

    String read([String file = path]) =>
        fileSystem.file(file).readAsStringSync();

    bool exists(String file) => fileSystem.file(file).existsSync();

    test(
      'turns it on in the existing entry, keeps the rest and writes a .bak',
      () async {
        var original =
            '{"model":"x","env":{"A":"1"},"extraKnownMarketplaces":'
            '{"company":{"source":{"source":"git","url":"u"}}}}';
        fileSystem.write(path, original);

        var result = await sync();

        expect(result, isA<Synced>());
        expect(jsonDecode(read()), {
          'model': 'x',
          'env': {
            'A': '1',
            'FORCE_AUTOUPDATE_PLUGINS': '1',
            'PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE': '1',
          },
          'extraKnownMarketplaces': {
            'company': {
              'source': {'source': 'git', 'url': 'u'},
              'autoUpdate': true,
            },
          },
        });
        expect(read('$path.bak'), original);
      },
    );

    test(
      'creates the file and the entry without asking when there is none',
      () async {
        var confirmer = _FakeConfirmer(false);

        await sync(confirmer: confirmer);

        expect(jsonDecode(read()), {
          'extraKnownMarketplaces': {
            'company': {
              'source': {'source': 'git', 'url': _gitUrl, 'ref': 'claude'},
              'autoUpdate': true,
            },
          },
          'env': {
            'FORCE_AUTOUPDATE_PLUGINS': '1',
            'PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE': '1',
          },
        });
        expect(confirmer.questions, isEmpty);
      },
    );

    test('does not touch a file that is already on', () async {
      var original =
          '{"env":{"FORCE_AUTOUPDATE_PLUGINS":"1"},'
          '"extraKnownMarketplaces":{"company":{"autoUpdate":true}}}';
      fileSystem.write(path, original);

      var result = await sync();

      expect(result.message, contains('automatic update already on'));
      expect(read(), original);
      expect(exists('$path.bak'), isFalse);
    });

    test('turns it on when only the environment variable is missing', () async {
      fileSystem.write(
        path,
        '{"extraKnownMarketplaces":{"company":{"autoUpdate":true}}}',
      );

      await sync();

      expect(read(), contains('"FORCE_AUTOUPDATE_PLUGINS": "1"'));
    });

    test(
      'without confirmation, installs but does not change the file',
      () async {
        fileSystem.write(path, '{}');

        var result = await sync(confirmed: false);

        expect(result, isA<Partial>());
        expect(result.message, contains('not turned on'));
        expect(read(), '{}');
        expect(exists('$path.bak'), isFalse);
      },
    );

    test('in the dry run, neither writes nor asks', () async {
      fileSystem.write(path, '{}');
      var confirmer = _FakeConfirmer(true);

      var result = await sync(apply: false, confirmer: confirmer);

      expect(result.message, contains('would turn on'));
      expect(read(), '{}');
      expect(confirmer.questions, isEmpty);
    });

    for (var (invalid, message) in [
      ('not json', 'invalid JSON'),
      ('[]', 'unexpected format'),
      ('{"env":[]}', 'unexpected format'),
      ('{"extraKnownMarketplaces":[]}', 'unexpected format'),
      ('{"extraKnownMarketplaces":{"company":1}}', 'unexpected format'),
    ]) {
      test('fails without changing the file: $invalid', () async {
        fileSystem.write(path, invalid);

        var result = await sync();

        expect(result, isA<Failed>());
        expect(result.message, 'marketplace added; $message in $path');
        expect(read(), invalid);
        expect(exists('$path.bak'), isFalse);
      });
    }

    for (var (scenario, original) in [
      (
        'only the variable is on',
        '{"env":{"FORCE_AUTOUPDATE_PLUGINS":"1"},'
            '"extraKnownMarketplaces":{"company":{}}}',
      ),
      (
        'autoUpdate is off',
        '{"env":{"FORCE_AUTOUPDATE_PLUGINS":"1"},'
            '"extraKnownMarketplaces":{"company":{"autoUpdate":false}}}',
      ),
      (
        'the variable has another value',
        '{"env":{"FORCE_AUTOUPDATE_PLUGINS":"0"},'
            '"extraKnownMarketplaces":{"company":{"autoUpdate":true}}}',
      ),
    ]) {
      test('turns it on when $scenario', () async {
        fileSystem.write(path, original);

        await sync();

        expect(jsonDecode(read()), {
          'env': {'FORCE_AUTOUPDATE_PLUGINS': '1'},
          'extraKnownMarketplaces': {
            'company': {'autoUpdate': true},
          },
        });
      });
    }

    for (var blank in ['', '  \n ']) {
      test(
        'writes without asking or copying the blank file "$blank"',
        () async {
          fileSystem.write(path, blank);
          var confirmer = _FakeConfirmer(false);

          await sync(confirmer: confirmer);

          expect(read(), contains('"autoUpdate": true'));
          expect(confirmer.questions, isEmpty);
          expect(exists('$path.bak'), isFalse);
        },
      );
    }

    test('writes the ref given in the new entry', () async {
      await sync(ref: 'v2');

      expect(read(), contains('"ref": "v2"'));
    });

    test('the question names the file and the copy', () async {
      fileSystem.write(path, '{}');
      var confirmer = _FakeConfirmer(true);

      await sync(confirmer: confirmer);

      expect(
        confirmer.questions.single,
        allOf(contains('Change $path '), contains('$path.bak')),
      );
    });

    test('the second time, neither asks nor writes', () async {
      await sync();
      var saved = read();
      var confirmer = _FakeConfirmer(true);

      var result = await sync(confirmer: confirmer);

      expect(result.message, contains('automatic update already on'));
      expect(read(), saved);
      expect(confirmer.questions, isEmpty);
      expect(exists('$path.bak'), isFalse);
    });

    test('does not change the file when the install fails', () async {
      var result = await sync(failsOn: 'claude plugin install tools@company');

      expect(result, isA<Failed>());
      expect(exists(path), isFalse);
    });

    for (var (scenario, environment, folder) in [
      (
        'respects CLAUDE_CONFIG_DIR',
        {'CLAUDE_CONFIG_DIR': 'cfg', 'HOME': 'home'},
        ['cfg'],
      ),
      (
        'uses HOME before USERPROFILE',
        {'HOME': 'home', 'USERPROFILE': 'profile'},
        ['home', '.claude'],
      ),
      (
        'uses USERPROFILE without HOME',
        {'USERPROFILE': 'profile'},
        ['profile', '.claude'],
      ),
    ]) {
      test('the default path $scenario', () {
        expect(
          ClaudeAutoUpdate.defaultPath(environment),
          [...folder, 'settings.json'].join(Platform.pathSeparator),
        );
      });
    }
  });

  group('VsCodeClient with Copilot (~/.copilot)', () {
    const settings = '/home/u/.config/Code/User/settings.json';
    const copilot = '/home/u/.copilot/settings.json';
    const entry = '"$_gitUrl#vscode"';
    const legacy = '{\n  // theme\n  "chat.plugins.marketplaces": [$entry]\n}';
    const registered = {
      'extraKnownMarketplaces': {
        'company': {
          'source': {'source': 'git', 'url': _gitUrl, 'ref': 'vscode'},
          'autoUpdate': true,
        },
      },
      'enabledPlugins': {'tools@company': true},
    };
    late MemoryFileSystem fileSystem;

    setUp(() {
      fileSystem = MemoryFileSystem()
        ..createFolder('/home/u/.config/Code/User')
        ..createFolder('/home/u/.copilot');
    });

    Future<ClientResult> sync({
      bool apply = true,
      String ref = 'vscode',
      _FakeConfirmer? confirmer,
      CatalogVerifier? verifier,
    }) async {
      var answers = confirmer ?? _FakeConfirmer(true);
      return await VsCodeClient(
        fileSystem,
        settings,
        answers,
        apply: apply,
        ref: ref,
        verifier: verifier,
        copilot: CopilotRegistry(fileSystem, copilot, answers, apply: apply),
      ).sync(_config);
    }

    String read(String file) => fileSystem.file(file).readAsStringSync();

    bool exists(String file) => fileSystem.file(file).existsSync();

    test('registers and enables without writing the old key', () async {
      var result = await sync();

      expect(result, isA<Synced>());
      expect(jsonDecode(read(copilot)), registered);
      expect(exists(settings), isFalse);
    });

    test('replaces a local folder entry with the repository one', () async {
      var original =
          '{"extraKnownMarketplaces":{"company":{"source":'
          '{"source":"directory","path":"C:/x"}},"other":{}},'
          '"enabledPlugins":{"computer-use":true}}';
      fileSystem.write(copilot, original);

      await sync();

      var json = jsonDecode(read(copilot)) as Map<String, Object?>;
      expect(json['extraKnownMarketplaces'], {
        ...registered['extraKnownMarketplaces']!,
        'other': <String, Object?>{},
      });
      expect(json['enabledPlugins'], {
        'computer-use': true,
        'tools@company': true,
      });
      expect(read('$copilot.bak'), original);
    });

    test('removes the old entry from the VS Code settings.json', () async {
      fileSystem.write(settings, legacy);

      await sync();

      expect(read(settings), isNot(contains(entry)));
      expect(read(settings), contains('// theme'));
      expect(read('$settings.bak'), legacy);
    });

    test('removes only the URL itself from the list', () async {
      fileSystem.write(
        settings,
        '{"chat.plugins.marketplaces": [$entry, "owner/repo"]}',
      );

      await sync();

      expect(read(settings), '{"chat.plugins.marketplaces": [ "owner/repo"]}');
    });

    test('already registered, neither writes nor asks', () async {
      var original = jsonEncode(registered);
      fileSystem.write(copilot, original);
      var confirmer = _FakeConfirmer(false);

      var result = await sync(confirmer: confirmer);

      expect(result.message, contains('already registered'));
      expect(read(copilot), original);
      expect(confirmer.questions, isEmpty);
    });

    test('without confirmation, keeps both files', () async {
      fileSystem
        ..write(copilot, '{}')
        ..write(settings, legacy);

      var result = await sync(confirmer: _FakeConfirmer(false));

      expect(result, isA<Skipped>());
      expect(read(copilot), '{}');
      expect(read(settings), legacy);
    });

    test('in the dry run, writes nothing', () async {
      fileSystem.write(settings, legacy);

      var result = await sync(apply: false);

      expect(result.message, contains('would register'));
      expect(result.message, contains('would remove'));
      expect(exists(copilot), isFalse);
      expect(read(settings), legacy);
    });

    test('with invalid JSON, fails without touching anything', () async {
      fileSystem
        ..write(copilot, r'{"a":"C:\Users"}')
        ..write(settings, legacy);

      var result = await sync();

      expect(result, isA<Failed>());
      expect(result.message, 'invalid JSON in $copilot');
      expect(read(copilot), r'{"a":"C:\Users"}');
      expect(read(settings), legacy);
    });

    for (var invalid in [
      '[]',
      '{"extraKnownMarketplaces":[]}',
      '{"extraKnownMarketplaces":{"company":1}}',
      '{"enabledPlugins":[]}',
    ]) {
      test(
        'with an unexpected format, fails without touching: $invalid',
        () async {
          fileSystem
            ..write(copilot, invalid)
            ..write(settings, legacy);

          var result = await sync();

          expect(result, isA<Failed>());
          expect(result.message, 'unexpected format in $copilot');
          expect(read(copilot), invalid);
          expect(read(settings), legacy);
          expect(exists('$copilot.bak'), isFalse);
        },
      );
    }

    const origin = {'source': 'git', 'url': _gitUrl, 'ref': 'vscode'};

    for (var (scenario, source, autoUpdate, enabled)
        in <(String, Object, bool, bool)>[
          ('the ref is another', {...origin, 'ref': 'old'}, true, true),
          ('the url is another', {...origin, 'url': 'other'}, true, true),
          (
            'the source has one more field',
            {...origin, 'path': 'x'},
            true,
            true,
          ),
          ('the source is not an object', 'text', true, true),
          ('autoUpdate is off', origin, false, true),
          ('the plugin is disabled', origin, true, false),
        ]) {
      test('rewrites the registration when $scenario', () async {
        fileSystem.write(
          copilot,
          jsonEncode({
            'extraKnownMarketplaces': {
              'company': {'source': source, 'autoUpdate': autoUpdate},
            },
            'enabledPlugins': {'tools@company': enabled},
          }),
        );

        var result = await sync();

        expect(result.message, contains('marketplace registered'));
        expect(jsonDecode(read(copilot)), registered);
      });
    }

    test('refusing the removal keeps the VS Code settings.json', () async {
      fileSystem.write(settings, legacy);
      var confirmer = _FakeConfirmer(false);

      var result = await sync(confirmer: confirmer);

      expect(result, isA<Partial>());
      expect(result.message, contains('old entry kept'));
      expect(confirmer.questions, hasLength(1));
      expect(jsonDecode(read(copilot)), registered);
      expect(read(settings), legacy);
      expect(exists('$settings.bak'), isFalse);
    });

    test('without the URL in VS Code, neither asks nor copies', () async {
      const original = '{"chat.plugins.marketplaces": ["owner/repo"]}';
      fileSystem.write(settings, original);
      var confirmer = _FakeConfirmer(true);

      await sync(confirmer: confirmer);

      expect(read(settings), original);
      expect(confirmer.questions, isEmpty);
      expect(exists('$settings.bak'), isFalse);
    });

    test('already registered, still removes the old entry', () async {
      fileSystem
        ..write(copilot, jsonEncode(registered))
        ..write(settings, legacy);

      var result = await sync();

      expect(
        result.message,
        'Copilot: already registered; old entry removed from $settings',
      );
      expect(read(settings), isNot(contains(entry)));
    });

    test('the questions name each file, the entry and the copies', () async {
      fileSystem
        ..write(copilot, '{}')
        ..write(settings, legacy);
      var confirmer = _FakeConfirmer(true);

      await sync(confirmer: confirmer);

      expect(confirmer.questions, [
        allOf(contains('Change $copilot '), contains('$copilot.bak')),
        allOf(contains('Remove $_gitUrl#vscode'), contains('$settings.bak')),
      ]);
    });

    test('the second time, neither asks nor writes', () async {
      fileSystem.write(settings, legacy);
      await sync();
      var saved = [read(copilot), read(settings)];
      var confirmer = _FakeConfirmer(true);

      var result = await sync(confirmer: confirmer);

      expect(result.message, 'Copilot: already registered');
      expect([read(copilot), read(settings)], saved);
      expect(confirmer.questions, isEmpty);
    });

    test('uses the ref given in the registration and in the removal', () async {
      fileSystem.write(
        settings,
        '{"chat.plugins.marketplaces": ["$_gitUrl#v2", $entry]}',
      );

      await sync(ref: 'v2');

      expect(read(copilot), contains('"ref": "v2"'));
      expect(read(settings), '{"chat.plugins.marketplaces": [ $entry]}');
    });

    test('a similar reference URL stays', () async {
      const original = '{"chat.plugins.marketplaces": ["$_gitUrl#vscode2"]}';
      fileSystem.write(settings, original);

      await sync();

      expect(read(settings), original);
    });

    test('removes the URL at the end of the list, keeping the comma', () async {
      fileSystem.write(
        settings,
        '{"chat.plugins.marketplaces": ["owner/repo", $entry]}',
      );

      await sync();

      expect(read(settings), '{"chat.plugins.marketplaces": ["owner/repo", ]}');
    });

    test('removes only from chat.plugins.marketplaces', () async {
      fileSystem.write(
        settings,
        '{"chat.plugins.marketplaces": [$entry, $entry], '
        '"other": [$entry]}',
      );

      await sync();

      expect(
        read(settings),
        '{"chat.plugins.marketplaces": [ ], "other": [$entry]}',
      );
    });

    test(
      'with the URL only under another key, neither asks nor changes',
      () async {
        const original = '{"chat.plugins.marketplaces": [], "other": [$entry]}';
        fileSystem.write(settings, original);
        var confirmer = _FakeConfirmer(true);

        var result = await sync(confirmer: confirmer);

        expect(result.message, isNot(contains('old entry')));
        expect(read(settings), original);
        expect(confirmer.questions, isEmpty);
        expect(exists('$settings.bak'), isFalse);
      },
    );

    test('a ] in a comment or in text does not close the list', () async {
      fileSystem.write(
        settings,
        '{"chat.plugins.marketplaces": [\n'
        '  // old ]\n'
        '  /* ] */ "a]b",\n'
        '  $entry\n'
        ']}',
      );

      await sync();

      expect(
        read(settings),
        '{"chat.plugins.marketplaces": [\n'
        '  // old ]\n'
        '  /* ] */ "a]b",\n'
        '  ]}',
      );
    });

    test('without the VS Code folder, still registers in Copilot', () async {
      fileSystem.deleteFolder('/home/u/.config/Code/User');

      var result = await sync();

      expect(result, isA<Synced>());
      expect(jsonDecode(read(copilot)), registered);
      expect(exists(settings), isFalse);
    });

    test('without VS Code nor Copilot, skips without checking', () async {
      fileSystem
        ..deleteFolder('/home/u/.config/Code/User')
        ..deleteFolder('/home/u/.copilot');
      var git = _FakeGit();

      var result = await sync(verifier: CatalogVerifier(fileSystem, git));

      expect(result, isA<Skipped>());
      expect(git.calls, isEmpty);
      expect(exists(copilot), isFalse);
    });

    for (var (scenario, environment, home) in [
      (
        'uses HOME before USERPROFILE',
        {'HOME': 'home', 'USERPROFILE': 'profile'},
        'home',
      ),
      ('uses USERPROFILE without HOME', {'USERPROFILE': 'profile'}, 'profile'),
    ]) {
      test('the default path $scenario', () {
        expect(
          CopilotRegistry.defaultPath(environment),
          [home, '.copilot', 'settings.json'].join(Platform.pathSeparator),
        );
      });
    }

    test('without the Copilot folder, uses the VS Code key', () async {
      fileSystem.deleteFolder('/home/u/.copilot');

      await sync();

      expect(read(settings), contains(entry));
      expect(exists(copilot), isFalse);
    });
  });

  group('VsCodeClient: catalog check', () {
    const settings = '/home/u/.config/Code/User/settings.json';
    late MemoryFileSystem fileSystem;

    setUp(() {
      fileSystem = MemoryFileSystem()
        ..createFolder('/home/u/.config/Code/User');
    });

    Future<ClientResult> sync(_FakeGit git, {String ref = 'vscode'}) async =>
        await VsCodeClient(
          fileSystem,
          settings,
          _FakeConfirmer(true),
          apply: true,
          ref: ref,
          verifier: CatalogVerifier(fileSystem, git),
        ).sync(_config);

    bool wroteFile() => fileSystem.file(settings).existsSync();

    test('with the branch and the catalog, proceeds and cleans up', () async {
      var git = _FakeGit();

      var result = await sync(git);

      expect(result, isA<Synced>());
      expect(wroteFile(), isTrue);
      expect(git.calls[1], contains('fetch'));
      expect(git.calls[1], endsWith('$_gitUrl vscode'));
      expect(
        git.calls[2],
        endsWith(
          'FETCH_HEAD -- marketplace.json .plugin/marketplace.json '
          '.github/plugin/marketplace.json .claude-plugin/marketplace.json',
        ),
      );
      expect(fileSystem.systemTempDirectory.listSync(), isEmpty);
    });

    test('checks the ref given', () async {
      var git = _FakeGit();

      await sync(git, ref: 'v2');

      expect(git.calls[1], endsWith('$_gitUrl v2'));
      expect(
        fileSystem.file(settings).readAsStringSync(),
        contains('"$_gitUrl#v2"'),
      );
    });

    test('a listing with only spaces counts as no catalog', () async {
      var result = await sync(_FakeGit(catalog: ' \n'));

      expect(result, isA<Failed>());
      expect(result.message, '"vscode" from $_gitUrl has no marketplace.json');
    });

    test('without the branch, fails without changing anything', () async {
      var result = await sync(_FakeGit(failsOn: 'fetch'));

      expect(result, isA<Failed>());
      expect(result.message, contains('vscode'));
      expect(result.message, contains('went wrong'));
      expect(wroteFile(), isFalse);
      expect(fileSystem.systemTempDirectory.listSync(), isEmpty);
    });

    test(
      'without marketplace.json in the branch, fails without changing anything',
      () async {
        var result = await sync(_FakeGit(catalog: ''));

        expect(result, isA<Failed>());
        expect(result.message, contains('marketplace.json'));
        expect(wroteFile(), isFalse);
      },
    );

    for (var step in ['init', 'ls-tree']) {
      test('fails when git $step fails', () async {
        var result = await sync(_FakeGit(failsOn: step));

        expect(result, isA<Failed>());
        expect(result.message, 'git $step: went wrong');
        expect(wroteFile(), isFalse);
        expect(fileSystem.systemTempDirectory.listSync(), isEmpty);
      });
    }

    test('without git on the PATH, fails without changing anything', () async {
      var git = _FakeGit(installed: false);

      var result = await sync(git);

      expect(result, isA<Failed>());
      expect(
        result.message,
        'git not found on the PATH to check the repository',
      );
      expect(git.calls, isEmpty);
      expect(wroteFile(), isFalse);
    });

    test('only queries, so it also runs in the dry run', () async {
      var git = _FakeGit();

      await CatalogVerifier(
        fileSystem,
        DryRunRunner(git, StringBuffer()),
      ).problem(_gitUrl, 'vscode');

      expect(git.calls, hasLength(3));
    });

    test('deletes the temporary folder even when git throws', () async {
      var temporaries = fileSystem.systemTempDirectory;

      await expectLater(
        CatalogVerifier(
          fileSystem,
          _GitThatFailsToStart(),
        ).problem(_gitUrl, 'vscode'),
        throwsStateError,
      );

      expect(temporaries.listSync(), isEmpty);
    });
  });

  group('VsCodeClient: install through the Copilot CLI', () {
    const copilot = '/home/u/.copilot/settings.json';
    const id = 'tools@company';
    late MemoryFileSystem fileSystem;

    setUp(() {
      fileSystem = MemoryFileSystem()
        ..createFolder('/home/u/.config/Code/User')
        ..createFolder('/home/u/.copilot');
    });

    Future<ClientResult> sync(
      CommandRunner runner, {
      bool confirmed = true,
    }) async {
      var confirmer = _FakeConfirmer(confirmed);
      return await VsCodeClient(
        fileSystem,
        '/home/u/.config/Code/User/settings.json',
        confirmer,
        apply: true,
        copilot: CopilotRegistry(fileSystem, copilot, confirmer, apply: true),
        installer: CopilotInstaller(runner, apply: true),
      ).sync(_config);
    }

    test('updates the marketplace and installs the missing plugin', () async {
      var runner = FakeRunner(installed: {'copilot'});

      var result = await sync(runner);

      expect(result, isA<Synced>());
      expect(result.message, contains('plugin installed'));
      expect(runner.calls, [
        'copilot --version',
        'copilot plugin marketplace update company',
        'copilot plugin list',
        'copilot plugin install $id',
      ]);
    });

    test('updates the plugin that is already installed', () async {
      var runner = FakeRunner(
        installed: {'copilot'},
        responses: {'copilot plugin list': '  $id (v1.0.0)'},
      );

      var result = await sync(runner);

      expect(result.message, contains('plugin updated'));
      expect(runner.calls.last, 'copilot plugin update $id');
    });

    for (var similar in ['$id-old', 'mine-$id']) {
      test('"$similar" does not count as the installed plugin', () async {
        var runner = FakeRunner(
          installed: {'copilot'},
          responses: {'copilot plugin list': '  $similar (v1.0.0)'},
        );

        await sync(runner);

        expect(runner.calls.last, 'copilot plugin install $id');
      });
    }

    for (var (scenario, runnerOf) in [
      ('out of the PATH', () => FakeRunner(installed: {})),
      (
        'only with the VS Code shortcut',
        () => FakeRunner(installed: {'copilot'}, failsOn: 'copilot --version'),
      ),
    ]) {
      test(
        'with the CLI $scenario, registers and asks to install it',
        () async {
          var runner = runnerOf();

          var result = await sync(runner);

          expect(result, isA<ManualRequired>());
          expect(result.message, contains('install-copilot-cli'));
          expect(result.message, contains('registered'));
          expect(fileSystem.file(copilot).existsSync(), isTrue);
          expect(runner.calls, isNot(contains(contains('plugin'))));
        },
      );
    }

    for (var step in [
      'copilot plugin marketplace update company',
      'copilot plugin list',
      'copilot plugin install $id',
    ]) {
      test('fails when "$step" fails', () async {
        var runner = FakeRunner(installed: {'copilot'}, failsOn: step);

        var result = await sync(runner);

        expect(result, isA<Failed>());
        expect(
          result.message,
          allOf(
            startsWith('Copilot: marketplace registered'),
            endsWith(
              step == 'copilot plugin list'
                  ? '; list plugins: went wrong'
                  : '; went wrong',
            ),
          ),
        );
        expect(runner.calls.last, step);
      });
    }

    test(
      'without confirming the registration, does not call the CLI',
      () async {
        fileSystem.write(copilot, '{}');
        var runner = FakeRunner(installed: {'copilot'});

        var result = await sync(runner, confirmed: false);

        expect(result, isA<Skipped>());
        expect(runner.calls, isEmpty);
      },
    );

    test('in the dry run, only queries and announces the rest', () async {
      var real = FakeRunner(installed: {'copilot'});
      var announcements = StringBuffer();

      var result = await CopilotInstaller(
        DryRunRunner(real, announcements),
        apply: false,
      ).install(_config);

      expect(result, isA<Synced>());
      expect(result.message, 'would install the plugin');
      expect(real.calls, ['copilot --version', 'copilot plugin list']);
      expect(
        announcements.toString(),
        allOf(
          contains('copilot plugin marketplace update company'),
          contains('copilot plugin install $id'),
        ),
      );
    });

    test('in the dry run, says it would update the installed plugin', () async {
      var real = FakeRunner(
        installed: {'copilot'},
        responses: {'copilot plugin list': '  $id (v1.0.0)'},
      );

      var result = await CopilotInstaller(
        DryRunRunner(real, StringBuffer()),
        apply: false,
      ).install(_config);

      expect(result.message, 'would update the plugin');
    });

    test('without the Copilot folder, does not call the CLI', () async {
      fileSystem.deleteFolder('/home/u/.copilot');
      var runner = FakeRunner(installed: {'copilot'});

      var result = await sync(runner);

      expect(result, isA<Synced>());
      expect(runner.calls, isEmpty);
    });
  });

  group('CodexClient', () {
    test('skips when codex is not on the PATH', () async {
      var result = await CodexClient(FakeRunner(installed: {})).sync(_config);
      expect(result, isA<Skipped>());
    });

    test('fails when updating the marketplace fails', () async {
      var runner = FakeRunner(
        responses: {
          'codex plugin marketplace list': 'company  /home/x/.codex/m',
        },
        failsOn: 'codex plugin marketplace upgrade company',
      );
      var result = await CodexClient(runner).sync(_config);

      expect(result, isA<Failed>());
      expect(result.message, 'went wrong');
      expect(runner.calls, [
        'codex plugin marketplace list',
        'codex plugin marketplace upgrade company',
      ]);
    });

    test(
      'fails when listing the plugins fails after adding the marketplace',
      () async {
        var runner = FakeRunner(failsOn: 'codex plugin list');
        var result = await CodexClient(runner).sync(_config);

        expect(result, isA<Failed>());
        expect(result.message, 'list plugins: went wrong');
        expect(runner.calls, [
          'codex plugin marketplace list',
          'codex plugin marketplace add $_gitUrl --ref codex',
          'codex plugin list',
        ]);
      },
    );

    test('adds the marketplace with --ref and installs the plugin', () async {
      var runner = FakeRunner();
      var result = await CodexClient(runner).sync(_config);
      expect(result, isA<Synced>());
      expect(runner.calls, [
        'codex plugin marketplace list',
        'codex plugin marketplace add $_gitUrl --ref codex',
        'codex plugin list',
        'codex plugin add tools@company',
      ]);
    });

    test(
      'upgrades and does not reinstall a plugin already installed',
      () async {
        var runner = FakeRunner(
          responses: {
            'codex plugin marketplace list': 'company  /home/x/.codex/m',
            'codex plugin list': 'tools@company 1.0.0',
          },
        );
        await CodexClient(runner).sync(_config);
        expect(runner.calls, [
          'codex plugin marketplace list',
          'codex plugin marketplace upgrade company',
          'codex plugin list',
        ]);
      },
    );

    test('a name inside a URL does not count as the marketplace', () async {
      var runner = FakeRunner(
        responses: {
          'codex plugin marketplace list':
              'other  https://gitlab.example.com/x/company/y.git',
        },
      );

      await CodexClient(runner).sync(_config);

      expect(runner.calls[1], contains('marketplace add'));
    });

    test('a name that only contains the marketplace does not count', () async {
      var runner = FakeRunner(
        responses: {'codex plugin marketplace list': 'company-old  /x'},
      );
      await CodexClient(runner).sync(_config);
      expect(runner.calls[1], contains('marketplace add'));
    });

    test('fails when the add fails', () async {
      var runner = FakeRunner(
        failsOn: 'codex plugin marketplace add $_gitUrl --ref codex',
      );
      var result = await CodexClient(runner).sync(_config);
      expect(result, isA<Failed>());
    });
  });

  group('VsCodeClient', () {
    late MemoryFileSystem fileSystem;
    const path = '/home/u/.config/Code/User/settings.json';
    const entry = '"$_gitUrl#vscode"';

    VsCodeClient client({bool confirmed = true, bool apply = true}) =>
        VsCodeClient(fileSystem, path, _FakeConfirmer(confirmed), apply: apply);

    String? read(String file) {
      var f = fileSystem.file(file);
      return f.existsSync() ? f.readAsStringSync() : null;
    }

    setUp(() {
      fileSystem = MemoryFileSystem()
        ..createFolder('/home/u/.config/Code/User');
    });

    test('skips when the VS Code folder does not exist', () async {
      var result = await VsCodeClient(
        MemoryFileSystem(),
        path,
        _FakeConfirmer(true),
        apply: true,
      ).sync(_config);
      expect(result, isA<Skipped>());
    });

    test(
      'creates the settings.json without asking when it does not exist',
      () async {
        var confirmer = _FakeConfirmer(false);
        var result = await VsCodeClient(
          fileSystem,
          path,
          confirmer,
          apply: true,
        ).sync(_config);
        expect(result, isA<Synced>());
        expect(read(path), contains(entry));
        expect(confirmer.questions, isEmpty);
      },
    );

    test('does not touch a file that already has the URL', () async {
      var original = '{"chat.plugins.marketplaces": [$entry]}';
      fileSystem.write(path, original);
      var result = await client().sync(_config);
      expect(result, isA<Synced>());
      expect(read(path), original);
      expect(read('$path.bak'), isNull);
    });

    for (var (scenario, original, expected) in [
      (
        'in a line comment',
        '{"chat.plugins.marketplaces": [// $entry\n]}',
        '{"chat.plugins.marketplaces": [\n    $entry,// $entry\n]}',
      ),
      (
        'in a block comment',
        '{"chat.plugins.marketplaces": [/* $entry */]}',
        '{"chat.plugins.marketplaces": [\n    $entry,/* $entry */]}',
      ),
      (
        'with the key commented out',
        '{\n// "chat.plugins.marketplaces": [$entry]\n}',
        '{\n  "chat.plugins.marketplaces": [$entry],\n'
            '// "chat.plugins.marketplaces": [$entry]\n}',
      ),
    ]) {
      test('the URL $scenario does not count as configured', () async {
        fileSystem.write(path, original);

        await client().sync(_config);

        expect(read(path), expected);
      });

      test('uninstalling does not touch the URL $scenario', () async {
        fileSystem.write(path, original);

        await client().uninstall('acme', url: _gitUrl);

        expect(read(path), original);
        expect(read('$path.bak'), isNull);
      });
    }

    test(
      'removes the URL after another one with // and keeps the commented one',
      () async {
        fileSystem.write(
          path,
          '{"chat.plugins.marketplaces": ["https://other", $entry, '
          '/* $entry */]}',
        );

        await client().uninstall('acme', url: _gitUrl);

        expect(
          read(path),
          '{"chat.plugins.marketplaces": ["https://other",  /* $entry */]}',
        );
      },
    );

    test(
      'a URL that is only under another key does not count as configured',
      () async {
        const url = '"$_gitUrl#vscode"';
        fileSystem.write(
          '/home/u/.config/Code/User/settings.json',
          '{"chat.plugins.marketplaces": [], "other": [$url]}',
        );

        var result = await VsCodeClient(
          fileSystem,
          '/home/u/.config/Code/User/settings.json',
          _FakeConfirmer(true),
          apply: true,
        ).sync(_config);

        expect(result.message, startsWith('URL added'));
        expect(
          fileSystem
              .file('/home/u/.config/Code/User/settings.json')
              .readAsStringSync(),
          '{"chat.plugins.marketplaces": [\n    $url,], "other": [$url]}',
        );
      },
    );

    test('adds the key, keeps the comments and writes a .bak', () async {
      var original = '{\n  // theme\n  "workbench.colorTheme": "Dark"\n}\n';
      fileSystem.write(path, original);
      var result = await client().sync(_config);
      expect(result, isA<Synced>());
      var updated = read(path)!;
      expect(updated, contains('// theme'));
      expect(updated, contains('"chat.plugins.marketplaces": [$entry]'));
      expect(updated, contains('"workbench.colorTheme": "Dark"'));
      expect(read('$path.bak'), original);
    });

    test('adds the URL to a list that already exists', () async {
      fileSystem.write(path, '{"chat.plugins.marketplaces": ["owner/repo"]}');
      await client().sync(_config);
      var updated = read(path)!;
      expect(updated, contains(entry));
      expect(updated, contains('"owner/repo"'));
    });

    test('without confirmation, does not change anything', () async {
      fileSystem.write(path, '{"a": 1}');
      var result = await client(confirmed: false).sync(_config);
      expect(result, isA<Skipped>());
      expect(read(path), '{"a": 1}');
      expect(read('$path.bak'), isNull);
    });

    test('fails on a file without braces', () async {
      fileSystem.write(path, '[]');
      var result = await client().sync(_config);
      expect(result, isA<Failed>());
      expect(read(path), '[]');
    });

    test('writes to an empty file', () async {
      fileSystem.write(path, '  \n');
      var result = await client().sync(_config);
      expect(result, isA<Synced>());
      expect(read(path), contains(entry));
    });

    group('dry run (without apply)', () {
      test('does not create the missing file', () async {
        var result = await client(apply: false).sync(_config);
        expect(result, isA<Synced>());
        expect(result.message, contains('would write'));
        expect(read(path), isNull);
      });

      test('does not change, does not ask and does not write .bak', () async {
        var original = '{"a": 1}';
        fileSystem.write(path, original);
        var confirmer = _FakeConfirmer(true);
        var result = await VsCodeClient(
          fileSystem,
          path,
          confirmer,
          apply: false,
        ).sync(_config);
        expect(result.message, contains('would add'));
        expect(read(path), original);
        expect(read('$path.bak'), isNull);
        expect(confirmer.questions, isEmpty);
      });
    });
  });

  group('ClaudeDesktopClient', () {
    late MemoryFileSystem fileSystem;

    setUp(() => fileSystem = MemoryFileSystem());

    test('skips when the application is not installed', () async {
      var result = await ClaudeDesktopClient(fileSystem, [
        '/does/not/exist',
      ]).sync(_config);
      expect(result, isA<Skipped>());
    });

    test(
      r'detects the Claude-Data\claude_<suffix> folder by the wildcard',
      () async {
        fileSystem.createFolder('/local/Claude-Data/claude_abc123');
        var result = await ClaudeDesktopClient(fileSystem, [
          '/local/Claude-Data/claude_*',
        ]).sync(_config);
        expect(result, isA<ManualRequired>());
      },
    );

    test('the wildcard does not match another prefix', () async {
      fileSystem.createFolder('/local/Claude-Data/other_abc');
      var result = await ClaudeDesktopClient(fileSystem, [
        '/local/Claude-Data/claude_*',
      ]).sync(_config);
      expect(result, isA<Skipped>());
    });

    test('the wildcard without the parent folder does not fail', () async {
      var result = await ClaudeDesktopClient(fileSystem, [
        '/local/Claude-Data/claude_*',
      ]).sync(_config);
      expect(result, isA<Skipped>());
    });

    test('when installed, asks for the manual Cowork step', () async {
      fileSystem.createFolder('/apps/Claude');
      var result = await ClaudeDesktopClient(fileSystem, [
        '/apps/Claude',
      ]).sync(_config);
      expect(result, isA<ManualRequired>());
      expect(result.message, contains(_config.url));
    });
  });

  group('DryRunRunner', () {
    test('runs the read-only commands on the real runner', () async {
      var real = FakeRunner(responses: {'claude x list': 'data'});
      var output = StringBuffer();
      var result = await DryRunRunner(
        real,
        output,
      ).run('claude', ['x', 'list'], readOnly: true);
      expect(result.output, 'data');
      expect(real.calls, ['claude x list']);
      expect(output.toString(), isEmpty);
    });

    test(
      'does not run the ones that change and announces them as a simulation',
      () async {
        var real = FakeRunner();
        var output = StringBuffer();
        var result = await DryRunRunner(
          real,
          output,
        ).run('claude', ['plugin', 'install', 'a@b']);
        expect(result.succeeded, isTrue);
        expect(real.calls, isEmpty);
        expect(
          output.toString(),
          contains('[simulation] > claude plugin install'),
        );
      },
    );

    test('simulated Claude Code only queries', () async {
      var real = FakeRunner(
        responses: {'claude plugin marketplace list --json': '[]'},
      );
      var result = await ClaudeCodeClient(DryRunRunner(real, StringBuffer()))
          .sync(_config);
      expect(result, isA<Synced>());
      expect(real.calls, ['claude plugin marketplace list --json']);
    });

    test('simulated Codex only queries', () async {
      var real = FakeRunner();
      await CodexClient(DryRunRunner(real, StringBuffer())).sync(_config);
      expect(real.calls, [
        'codex plugin marketplace list',
        'codex plugin list',
      ]);
    });
  });

  group('ClaudeCodeClient: listing failures and text output', () {
    test('fails when listing the marketplaces fails', () async {
      var runner = FakeRunner(failsOn: 'claude plugin marketplace list --json');
      var result = await ClaudeCodeClient(runner).sync(_config);
      expect(result, isA<Failed>());
      expect(result.message, 'list marketplaces: went wrong');
      expect(runner.calls, ['claude plugin marketplace list --json']);
    });

    test('reads an output that is not JSON as text and updates', () async {
      var runner = FakeRunner(
        responses: {'claude plugin marketplace list --json': 'company  ok'},
      );
      await ClaudeCodeClient(runner).sync(_config);
      expect(runner.calls[1], 'claude plugin marketplace update company');
    });

    test('a text output without the name adds the marketplace', () async {
      var runner = FakeRunner(
        responses: {'claude plugin marketplace list --json': 'none'},
      );
      await ClaudeCodeClient(runner).sync(_config);
      expect(runner.calls[1], contains('marketplace add'));
    });

    test('a JSON that is not a list falls back to the text search', () async {
      var runner = FakeRunner(
        responses: {
          'claude plugin marketplace list --json': '{"name":"company"}',
        },
      );
      await ClaudeCodeClient(runner).sync(_config);
      expect(runner.calls[1], 'claude plugin marketplace update company');
    });
  });

  group('CodexClient: listing and installation failures', () {
    test('fails when listing the marketplaces fails', () async {
      var runner = FakeRunner(failsOn: 'codex plugin marketplace list');
      var result = await CodexClient(runner).sync(_config);
      expect(result, isA<Failed>());
      expect(result.message, 'list marketplaces: went wrong');
      expect(runner.calls, ['codex plugin marketplace list']);
    });

    test('fails when listing the plugins fails', () async {
      var runner = FakeRunner(failsOn: 'codex plugin list');
      var result = await CodexClient(runner).sync(_config);
      expect(result, isA<Failed>());
      expect(result.message, 'list plugins: went wrong');
    });

    test('fails when installing the plugin fails', () async {
      var runner = FakeRunner(failsOn: 'codex plugin add tools@company');
      var result = await CodexClient(runner).sync(_config);
      expect(result, isA<Failed>());
      expect(result.message, 'went wrong');
    });

    test('fails when the upgrade fails', () async {
      var runner = FakeRunner(
        responses: {'codex plugin marketplace list': 'company /x'},
        failsOn: 'codex plugin marketplace upgrade company',
      );
      var result = await CodexClient(runner).sync(_config);
      expect(result, isA<Failed>());
      expect(runner.calls, [
        'codex plugin marketplace list',
        'codex plugin marketplace upgrade company',
      ]);
    });
  });
}
