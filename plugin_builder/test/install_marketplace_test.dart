import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:plugin_builder/src/marketplace/claude_desktop_client.dart';
import 'package:plugin_builder/src/marketplace/command_runner.dart';
import 'package:plugin_builder/src/marketplace/confirmer.dart';
import 'package:plugin_builder/src/marketplace/vscode_client.dart';
import 'package:test/test.dart';

const _gitUrl = 'https://gitlab.example.com/ai/marketplace.git';

const List<String> _requiredArguments = [
  '--url',
  _gitUrl,
  '--name',
  'company',
  '--plugin',
  'tools',
];

const List<String> _commit = [
  '-c', 'user.name=t', '-c', 'user.email=t@t', //
  'commit', '--quiet', '--no-gpg-sign', '-m', 't',
];

/// Runs `bin/install_marketplace.dart` for real, as a process, with an
/// isolated environment: HOME, APPDATA etc. point to a temporary folder and
/// the PATH only has the system folders and the one of git, so no real client
/// is touched. Git replaces [_gitUrl] with a local repository.
void main() {
  late Directory root;
  late Directory repository;
  late Directory home;
  late String program;
  late Map<String, String> environment;

  Future<void> git(Directory folder, List<String> arguments) async {
    var result = await Process.run(
      'git',
      arguments,
      workingDirectory: folder.path,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  setUpAll(() async {
    root = Directory.systemTemp.createTempSync('install_marketplace_');
    program = p.join(root.path, 'install_marketplace.dill');
    var compilation = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      p.join(Directory.current.path, 'bin', 'install_marketplace.dart'),
      '-o',
      program,
    ]);
    expect(compilation.exitCode, 0, reason: '${compilation.stderr}');

    repository = Directory(p.join(root.path, 'repository'))..createSync();
    File(p.join(repository.path, 'marketplace.json')).writeAsStringSync('{}');
    for (var arguments in [
      ['init', '--quiet', '--initial-branch=vscode'],
      ['add', '.'],
      _commit,
      ['branch', 'v2'],
    ]) {
      await git(repository, arguments);
    }

    await git(repository, ['checkout', '--quiet', '-b', 'nested']);
    Directory(p.join(repository.path, '.github', 'plugin'))
        .createSync(recursive: true);
    await git(repository, [
      'mv',
      'marketplace.json',
      '.github/plugin/marketplace.json',
    ]);
    await git(repository, _commit);
    await git(repository, ['checkout', '--quiet', '-b', 'no-catalog']);
    await git(repository, ['mv', '.github/plugin/marketplace.json', 'x.json']);
    await git(repository, _commit);
  });

  tearDownAll(() => root.deleteSync(recursive: true));

  setUp(() {
    home = root.createTempSync('home_');
    File(
      p.join(home.path, '.gitconfig'),
    ).writeAsStringSync('[url "${repository.uri}"]\n\tinsteadOf = $_gitUrl\n');
    var gitFolder = p.dirname(
      (Process.runSync(Platform.isWindows ? 'where' : 'which', ['git']).stdout
              as String)
          .split('\n')
          .first
          .trim(),
    );
    environment = {
      'HOME': home.path,
      'USERPROFILE': home.path,
      'APPDATA': p.join(home.path, 'AppData', 'Roaming'),
      'LOCALAPPDATA': p.join(home.path, 'AppData', 'Local'),
      'PATH': Platform.isWindows
          ? '${Platform.environment['SystemRoot']}\\System32;$gitFolder'
          : '/usr/bin:/bin:$gitFolder',
      if (Platform.isWindows) ...{
        'SystemRoot': Platform.environment['SystemRoot']!,
        // Without it, `where` does not find `git.exe`.
        'PATHEXT': Platform.environment['PATHEXT']!,
      },
    };
  });

  Future<ProcessResult> run(List<String> arguments) => Process.run(
    Platform.resolvedExecutable,
    [program, ...arguments],
    environment: environment,
    includeParentEnvironment: false,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );

  /// The `settings.json` of VS Code in the isolated environment; creates its
  /// folder (which makes VS Code count as installed).
  File vsCodeSettings() {
    var file = File(VsCodeClient.defaultPath(environment));
    file.parent.createSync(recursive: true);
    return file;
  }

  group('arguments', () {
    test('--help shows the usage and exits with 0', () async {
      var result = await run(['--help']);

      expect(result.exitCode, 0);
      expect(result.stdout, contains('--url'));
      expect(result.stdout, contains('--apply'));
      expect(result.stdout, contains('--yes'));
    });

    test('--help skips the required options', () async {
      var result = await run(['-h']);

      expect(result.exitCode, 0);
    });

    test(
      'without the required options exits with 64 and shows the usage',
      () async {
        var result = await run([]);

        expect(result.exitCode, 64);
        expect(result.stderr, contains('--url'));
      },
    );

    test('an unknown client exits with 64', () async {
      var result = await run([..._requiredArguments, '--client', 'emacs']);

      expect(result.exitCode, 64);
      expect(result.stderr, contains('emacs'));
    });

    test('an unknown option exits with 64', () async {
      var result = await run([..._requiredArguments, '--x']);

      expect(result.exitCode, 64);
    });
  });

  group('simulation (without --apply)', () {
    test(
      'warns that nothing will be changed and does not write settings.json',
      () async {
        var settings = vsCodeSettings();

        var result = await run([..._requiredArguments, '--client', 'vscode']);

        expect(result.exitCode, 0);
        expect(result.stdout, contains('Simulation: nothing will be changed'));
        expect(result.stdout, contains('[vscode] simulated: would write'));
        expect(settings.existsSync(), isFalse);
      },
    );

    test('does not change an existing settings.json', () async {
      var settings = vsCodeSettings()..writeAsStringSync('{\n}\n');

      var result = await run([..._requiredArguments, '--client', 'vscode']);

      expect(result.exitCode, 0);
      expect(result.stdout, contains('would add'));
      expect(settings.readAsStringSync(), '{\n}\n');
      expect(File('${settings.path}.bak').existsSync(), isFalse);
    });
  });

  group('--apply', () {
    test('with --yes writes settings.json and says ok', () async {
      var settings = vsCodeSettings();

      var result = await run([
        ..._requiredArguments,
        '--client',
        'vscode',
        '--apply',
        '--yes',
      ]);

      expect(result.exitCode, 0);
      expect(result.stdout, isNot(contains('Simulation')));
      expect(result.stdout, contains('[vscode] ok:'));
      expect(settings.readAsStringSync(), contains('"$_gitUrl#vscode"'));
    });

    test('-y is the same as --yes and changes with a .bak copy', () async {
      var settings = vsCodeSettings()
        ..writeAsStringSync('{\n  "editor.fontSize": 14\n}\n');

      var result = await run([
        ..._requiredArguments,
        '--client',
        'vscode',
        '--apply',
        '-y',
      ]);

      expect(result.exitCode, 0);
      expect(settings.readAsStringSync(), contains('"$_gitUrl#vscode"'));
      expect(
        File('${settings.path}.bak').readAsStringSync(),
        '{\n  "editor.fontSize": 14\n}\n',
      );
    });

    test(
      'without --yes and without a terminal does not replace settings.json',
      () async {
        var original = '{\n  "editor.fontSize": 14\n}\n';
        var settings = vsCodeSettings()..writeAsStringSync(original);

        var result = await run([
          ..._requiredArguments,
          '--client',
          'vscode',
          '--apply',
        ]);

        expect(result.exitCode, 0);
        expect(result.stdout, contains('[vscode] skipped:'));
        expect(settings.readAsStringSync(), original);
        expect(File('${settings.path}.bak').existsSync(), isFalse);
      },
    );

    test('--ref-vscode changes the reference written in the URL', () async {
      var settings = vsCodeSettings();

      await run([
        ..._requiredArguments,
        '--client',
        'vscode',
        '--ref-vscode',
        'v2',
        '--apply',
        '--yes',
      ]);

      expect(settings.readAsStringSync(), contains('"$_gitUrl#v2"'));
    });
  });

  group('catalog in the repository', () {
    Future<ProcessResult> applyOnBranch(String branch) => run([
      ..._requiredArguments,
      '--client',
      'vscode',
      '--ref-vscode',
      branch,
      '--apply',
      '--yes',
    ]);

    test('is found in .github/plugin', () async {
      var settings = vsCodeSettings();

      var result = await applyOnBranch('nested');

      expect(result.exitCode, 0, reason: result.stdout as String);
      expect(settings.readAsStringSync(), contains('"$_gitUrl#nested"'));
    });

    test(
      'missing from the branch gives FAILED without writing anything',
      () async {
        var settings = vsCodeSettings();

        var result = await applyOnBranch('no-catalog');

        expect(result.exitCode, 1);
        expect(result.stdout, contains('has no marketplace.json'));
        expect(settings.existsSync(), isFalse);
      },
    );
  });

  group('with Copilot', () {
    File copilotSettings() =>
        File(p.join(home.path, '.copilot', 'settings.json'))
          ..parent.createSync(recursive: true);

    Future<ProcessResult> sync(List<String> extras) =>
        run([..._requiredArguments, '--client', 'vscode', ...extras]);

    test('--apply --yes registers and asks for the missing CLI', () async {
      vsCodeSettings();
      var copilot = copilotSettings();

      var result = await sync(['--apply', '--yes']);

      expect(result.exitCode, 0, reason: result.stdout as String);
      expect(result.stdout, contains('[vscode] manual:'));
      expect(copilot.readAsStringSync(), contains('"ref": "vscode"'));
    });

    test(
      'in the simulation does not write the Copilot settings.json',
      () async {
        vsCodeSettings();
        var copilot = copilotSettings();

        var result = await sync([]);

        expect(result.stdout, contains('would register'));
        expect(copilot.existsSync(), isFalse);
      },
    );

    test(
      'without --yes and without a terminal does not replace the file',
      () async {
        vsCodeSettings();
        var copilot = copilotSettings()..writeAsStringSync('{}');

        var result = await sync(['--apply']);

        expect(result.stdout, contains('[vscode] skipped:'));
        expect(copilot.readAsStringSync(), '{}');
        expect(File('${copilot.path}.bak').existsSync(), isFalse);
      },
    );
  });

  group('Claude Code with a fake claude on the PATH', () {
    setUp(() {
      var folder = Directory(p.join(home.path, 'bin'))..createSync();
      if (Platform.isWindows) {
        File(p.join(folder.path, 'claude.cmd'))
            .writeAsStringSync('@echo []\r\n');
      } else {
        var script = File(p.join(folder.path, 'claude'))
          ..writeAsStringSync('#!/bin/sh\necho "[]"\n');
        Process.runSync('/bin/chmod', ['+x', script.path]);
      }
      var separator = Platform.isWindows ? ';' : ':';
      environment['PATH'] = '${folder.path}$separator${environment['PATH']}';
    });

    File claudeSettings() =>
        File(p.join(home.path, '.claude', 'settings.json'));

    Future<ProcessResult> sync(List<String> extras) => run([
      ..._requiredArguments,
      '--client',
      'claude-code',
      '--ref-claude',
      'v3',
      ...extras,
    ]);

    test('--apply turns on automatic update on the reference', () async {
      var result = await sync(['--apply', '--yes']);

      expect(result.exitCode, 0, reason: result.stdout as String);
      expect(jsonDecode(claudeSettings().readAsStringSync()), {
        'extraKnownMarketplaces': {
          'company': {
            'source': {'source': 'git', 'url': _gitUrl, 'ref': 'v3'},
            'autoUpdate': true,
          },
        },
        'env': {
          'FORCE_AUTOUPDATE_PLUGINS': '1',
          'PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE': '1',
        },
      });
    });

    test('in the simulation only says it would turn it on', () async {
      var result = await sync([]);

      expect(result.stdout, contains('would turn on automatic updates'));
      expect(claudeSettings().existsSync(), isFalse);
    });
  });

  group('--uninstall with fake CLIs on the PATH', () {
    late Directory folder;

    setUp(() {
      folder = Directory(p.join(home.path, 'bin'))..createSync();
      var separator = Platform.isWindows ? ';' : ':';
      environment['PATH'] = '${folder.path}$separator${environment['PATH']}';
    });

    /// Puts in the PATH a [name] that answers [plugins] to `plugin list` and
    /// [marketplaces] to `plugin marketplace list`.
    void installCli(String name, Object plugins, Object marketplaces) {
      File(p.join(folder.path, '$name.plugins'))
          .writeAsStringSync(jsonEncode(plugins));
      File(p.join(folder.path, '$name.marketplaces'))
          .writeAsStringSync(jsonEncode(marketplaces));
      if (Platform.isWindows) {
        File(p.join(folder.path, '$name.cmd')).writeAsStringSync(
          '@echo off\r\n'
          'if "%2"=="list" type "%~dp0$name.plugins"\r\n'
          'if "%3"=="list" type "%~dp0$name.marketplaces"\r\n'
          'exit /b 0\r\n',
        );
      } else {
        var script = File(p.join(folder.path, name))
          ..writeAsStringSync(
            '#!/bin/sh\n'
            '[ "\$2" = list ] && cat "${folder.path}/$name.plugins"\n'
            '[ "\$3" = list ] && cat "${folder.path}/$name.marketplaces"\n'
            'exit 0\n',
          );
        Process.runSync('/bin/chmod', ['+x', script.path]);
      }
    }

    Future<ProcessResult> uninstall(String client) => run([
      '--uninstall',
      '--name',
      'company',
      '--client',
      client,
      '--apply',
      '--yes',
    ]);

    test('claude-code cleans the leftovers of settings.json', () async {
      installCli('claude', <Object>[], <Object>[]);
      var settings = File(p.join(home.path, '.claude', 'settings.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('{"extraKnownMarketplaces":{"company":{}}}');

      var result = await uninstall('claude-code');

      expect(result.exitCode, 0, reason: result.stdout as String);
      expect(jsonDecode(settings.readAsStringSync()), {
        'extraKnownMarketplaces': <String, Object?>{},
      });
    });

    test("codex deletes the agent identical to the package's one", () async {
      var marketplaceRoot = p.join(home.path, 'marketplace');
      File agent(String base) => File(p.join(base, 'x.toml'))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      agent(p.join(marketplaceRoot, 'a', '.codex', 'agents'));
      var installed = agent(p.join(home.path, '.codex', 'agents'));
      installCli(
        'codex',
        {
          'installed': [
            {'pluginId': 'a@company'},
          ],
        },
        {
          'marketplaces': [
            {'name': 'company', 'root': marketplaceRoot},
          ],
        },
      );

      var result = await uninstall('codex');

      expect(result.exitCode, 0, reason: result.stdout as String);
      expect(result.stdout, contains('agents deleted'));
      expect(installed.existsSync(), isFalse);
    });
  });

  group('--uninstall', () {
    const arguments = ['--uninstall', '--name', 'company'];

    File copilotSettings() =>
        File(p.join(home.path, '.copilot', 'settings.json'))
          ..parent.createSync(recursive: true);

    const registration = '{"extraKnownMarketplaces":{"company":{}}}';

    Future<ProcessResult> uninstall(List<String> extras) =>
        run([...arguments, '--client', 'vscode', ...extras]);

    test('does not require --url and --plugin', () async {
      var result = await uninstall([]);

      expect(result.exitCode, 0, reason: result.stderr as String);
      expect(result.stdout, contains('[vscode] uninstalling...'));
    });

    test('requires --name', () async {
      var result = await run(['--uninstall']);

      expect(result.exitCode, 64);
      expect(result.stderr, contains('--name'));
    });

    test('in the simulation does not delete the registration', () async {
      var settings = copilotSettings()..writeAsStringSync(registration);

      var result = await uninstall([]);

      expect(result.stdout, contains('[vscode] simulated:'));
      expect(settings.readAsStringSync(), registration);
    });

    test(
      '--apply without --yes and without a terminal does not delete',
      () async {
        var settings = copilotSettings()..writeAsStringSync(registration);

        var result = await uninstall(['--apply']);

        expect(result.stdout, contains('[vscode] skipped:'));
        expect(settings.readAsStringSync(), registration);
      },
    );

    test('--apply --yes deletes the registration, with a .bak copy', () async {
      var settings = copilotSettings()..writeAsStringSync(registration);

      var result = await uninstall(['--apply', '--yes']);

      expect(result.stdout, contains('[vscode] ok:'));
      expect(jsonDecode(settings.readAsStringSync()), {
        'extraKnownMarketplaces': <String, Object?>{},
      });
      expect(File('${settings.path}.bak').readAsStringSync(), registration);
    });
  });

  group('failures', () {
    test(
      'a nonexistent branch gives FAILED without writing anything',
      () async {
        var settings = vsCodeSettings();

        var result = await run([
          ..._requiredArguments,
          '--client',
          'vscode',
          '--ref-vscode',
          'does-not-exist',
          '--apply',
          '--yes',
        ]);

        expect(result.exitCode, 1);
        expect(result.stdout, contains('[vscode] FAILED:'));
        expect(settings.existsSync(), isFalse);
      },
    );

    test('a client that fails gives FAILED and exit 1', () async {
      vsCodeSettings().writeAsStringSync('no keys');

      var result = await run([
        ..._requiredArguments,
        '--client',
        'vscode',
        '--apply',
        '--yes',
      ]);

      expect(result.exitCode, 1);
      expect(result.stdout, contains('[vscode] FAILED:'));
    });

    test('a file error becomes FAILED and exit 1, without crashing', () async {
      // A folder in place of the file makes the write throw a
      // FileSystemException.
      var settings = vsCodeSettings();
      Directory(settings.path).createSync();

      var result = await run([
        ..._requiredArguments,
        '--client',
        'vscode',
        '--apply',
        '--yes',
      ]);

      expect(result.exitCode, 1);
      expect(result.stdout, contains('[vscode] FAILED:'));
      expect(result.stderr, isEmpty);
    });

    test('a failure in one client does not stop the following ones', () async {
      vsCodeSettings().writeAsStringSync('no keys');

      var result = await run([
        ..._requiredArguments,
        '--client',
        'vscode',
        '--client',
        'claude-desktop',
        '--apply',
        '--yes',
      ]);

      expect(result.exitCode, 1);
      expect(result.stdout, contains('[vscode] FAILED:'));
      expect(result.stdout, contains('[claude-desktop] skipped:'));
    });
  });

  group('choice of clients', () {
    test('without --client it syncs them all', () async {
      var result = await run(_requiredArguments);

      expect(result.exitCode, 0);
      for (var name in ['claude-code', 'claude-desktop', 'codex', 'vscode']) {
        expect(result.stdout, contains('[$name] syncing...'));
      }
    });

    test('--client limits to the chosen ones', () async {
      var result = await run([..._requiredArguments, '--client', 'codex']);

      expect(result.stdout, contains('[codex] syncing...'));
      expect(result.stdout, isNot(contains('[vscode]')));
      expect(result.stdout, isNot(contains('[claude-code]')));
      expect(result.stdout, isNot(contains('[claude-desktop]')));
    });

    test('a repeated --client joins the chosen ones', () async {
      var result = await run([
        ..._requiredArguments,
        '--client',
        'codex',
        '--client',
        'claude-code',
      ]);

      expect(result.stdout, contains('[codex] syncing...'));
      expect(result.stdout, contains('[claude-code] syncing...'));
      expect(result.stdout, isNot(contains('[vscode]')));
    });

    test('without claude or codex on the PATH they are skipped', () async {
      var result = await run([
        ..._requiredArguments,
        '--client',
        'claude-code',
        '--client',
        'codex',
      ]);

      expect(result.exitCode, 0);
      expect(result.stdout, contains('[claude-code] skipped:'));
      expect(result.stdout, contains('[codex] skipped:'));
    });

    test('VS Code without the user folder is skipped', () async {
      var result = await run([..._requiredArguments, '--client', 'vscode']);

      expect(result.stdout, contains('[vscode] skipped:'));
    });

    test('an installed Claude Desktop asks for the manual step', () async {
      Directory(ClaudeDesktopClient.defaultPaths(environment).first)
          .createSync(recursive: true);

      var result = await run([
        ..._requiredArguments,
        '--client',
        'claude-desktop',
        '--ref-claude',
        'v3',
      ]);

      expect(result.exitCode, 0);
      expect(result.stdout, contains('[claude-desktop] manual:'));
      expect(result.stdout, contains(_gitUrl));
      expect(result.stdout, contains('branch v3'));
    }, skip: Platform.isMacOS ? 'the default path is in /Applications' : null);
  });

  group('default paths', () {
    test('the VS Code settings.json is in the user folder', () {
      var path = VsCodeClient.defaultPath({
        'HOME': '/home-dir',
        'USERPROFILE': r'C:\Users\ana',
        'APPDATA': r'C:\Users\ana\AppData\Roaming',
        'XDG_CONFIG_HOME': '/xdg',
      });

      if (Platform.isWindows) {
        expect(path, r'C:\Users\ana\AppData\Roaming\Code\User\settings.json');
      } else if (Platform.isMacOS) {
        expect(
          path,
          '/home-dir/Library/Application Support/Code/User/settings.json',
        );
      } else {
        expect(path, '/xdg/Code/User/settings.json');
      }
    });

    test('without XDG_CONFIG_HOME it uses ~/.config', () {
      if (Platform.isWindows || Platform.isMacOS) return;

      expect(
        VsCodeClient.defaultPath({'HOME': '/home-dir'}),
        '/home-dir/.config/Code/User/settings.json',
      );
    });

    test('Claude Desktop has at least one install path', () {
      var paths = ClaudeDesktopClient.defaultPaths({
        'HOME': '/home-dir',
        'USERPROFILE': r'C:\Users\ana',
        'LOCALAPPDATA': r'C:\Users\ana\AppData\Local',
        'APPDATA': r'C:\Users\ana\AppData\Roaming',
      });

      expect(paths, isNotEmpty);
    });

    test('on Windows, without LOCALAPPDATA or APPDATA there are no paths', () {
      if (!Platform.isWindows) return;

      expect(ClaudeDesktopClient.defaultPaths({}), isEmpty);
    });
  });

  group('TerminalConfirmer', () {
    test('with assumeYes it answers yes without asking', () {
      expect(TerminalConfirmer(assumeYes: true).confirm('Delete?'), isTrue);
    });

    test('without a terminal and without assumeYes it answers no', () {
      // Under `dart test` stdin is not a terminal.
      if (stdin.hasTerminal) return;

      expect(TerminalConfirmer(assumeYes: false).confirm('Delete?'), isFalse);
    });
  });

  group('ProcessRunner', () {
    test('exists is false for a program that does not exist', () {
      var runner = ProcessRunner(StringBuffer());

      expect(runner.exists('program-that-does-not-exist-xyz'), isFalse);
    });

    test(
      'run announces the command and returns output and exit code',
      () async {
        var announcements = StringBuffer();

        var result = await ProcessRunner(announcements)
            .run(Platform.resolvedExecutable, ['--version']);

        expect(result.succeeded, isTrue);
        expect(result.output + result.error, contains('Dart'));
        expect(
          announcements.toString(),
          contains('> ${Platform.resolvedExecutable}'),
        );
        expect(announcements.toString(), contains('--version'));
      },
    );

    test('run returns the exit code of a failure', () async {
      var result = await ProcessRunner(StringBuffer())
          .run(Platform.resolvedExecutable, ['invalid-argument-xyz']);

      expect(result.succeeded, isFalse);
      expect(result.exitCode, isNot(0));
    });
  });
}
