import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Runs `bin/update_marketplace.dart` for real, as a process, with a PATH that
/// only has the system folders and the one of a fake `claude`, so no real
/// client is touched.
void main() {
  late Directory root;
  late String program;
  late Map<String, String> environment;

  setUpAll(() async {
    root = Directory.systemTemp.createTempSync('update_marketplace_');
    program = p.join(root.path, 'update_marketplace.dill');
    var compilation = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      p.join(Directory.current.path, 'bin', 'update_marketplace.dart'),
      '-o',
      program,
    ]);
    expect(compilation.exitCode, 0, reason: '${compilation.stderr}');
  });

  tearDownAll(() => root.deleteSync(recursive: true));

  setUp(() {
    environment = {
      'PATH': Platform.isWindows
          ? '${Platform.environment['SystemRoot']}\\System32'
          : '/usr/bin:/bin',
      if (Platform.isWindows) ...{
        'SystemRoot': Platform.environment['SystemRoot']!,
        'PATHEXT': Platform.environment['PATHEXT']!,
      },
    };
  });

  /// Puts in the PATH a `claude` that lists `a@acme` and fails when updating a
  /// plugin if [failOnUpdate].
  void installFakeClaude({bool failOnUpdate = false}) {
    var folder = root.createTempSync('bin_');
    const list = '[{"id":"a@acme","scope":"user"}]';
    var code = failOnUpdate ? 1 : 0;
    if (Platform.isWindows) {
      File(p.join(folder.path, 'claude.cmd')).writeAsStringSync(
        '@echo off\r\n'
        'if "%2"=="list" echo $list\r\n'
        'if "%2"=="update" exit /b $code\r\n',
      );
    } else {
      var script = File(p.join(folder.path, 'claude'))
        ..writeAsStringSync(
          '#!/bin/sh\n'
          '[ "\$2" = list ] && echo \'$list\'\n'
          '[ "\$2" = update ] && exit $code\n'
          'exit 0\n',
        );
      Process.runSync('/bin/chmod', ['+x', script.path]);
    }
    var separator = Platform.isWindows ? ';' : ':';
    environment['PATH'] = '${folder.path}$separator${environment['PATH']}';
  }

  Future<ProcessResult> run(List<String> arguments) => Process.run(
    Platform.resolvedExecutable,
    [program, ...arguments],
    environment: environment,
    includeParentEnvironment: false,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );

  test('--help shows the usage and exits with 0', () async {
    var result = await run(['--help']);

    expect(result.exitCode, 0);
    expect(result.stdout, allOf(contains('--name'), contains('--apply')));
  });

  test('without --name exits with 64', () async {
    var result = await run([]);

    expect(result.exitCode, 64);
    expect(result.stderr, contains('--name'));
  });

  for (var client in ['emacs', 'claude-desktop']) {
    test('--client $client exits with 64', () async {
      var result = await run(['--name', 'acme', '--client', client]);

      expect(result.exitCode, 64);
      expect(result.stderr, contains(client));
    });
  }

  test('without any CLI, skips them all and exits with 0', () async {
    var result = await run(['--name', 'acme']);

    expect(result.exitCode, 0);
    for (var client in ['claude-code', 'codex', 'vscode']) {
      expect(result.stdout, contains('[$client] skipped:'));
    }
  });

  test('without --apply it only simulates', () async {
    installFakeClaude();

    var result = await run(['--name', 'acme', '--client', 'claude-code']);

    expect(result.exitCode, 0);
    expect(result.stdout, contains('[simulation] > claude plugin update'));
    expect(result.stdout, contains('simulated: would update: a@acme'));
    expect(result.stdout, isNot(contains('[codex]')));
  });

  test('--apply updates and handles each --name', () async {
    installFakeClaude();

    var result = await run([
      '--name',
      'acme',
      '--name',
      'other',
      '--client',
      'claude-code',
      '--apply',
    ]);

    expect(result.exitCode, 0, reason: '${result.stdout}');
    expect(result.stdout, contains('[claude-code] ok: updated: a@acme'));
    expect(result.stdout, contains('no plugin of other installed'));
  });

  test('a failure exits with 1', () async {
    installFakeClaude(failOnUpdate: true);

    var result = await run([
      '--name',
      'acme',
      '--client',
      'claude-code',
      '--apply',
    ]);

    expect(result.exitCode, 1);
    expect(result.stdout, contains('[claude-code] FAILED:'));
  });
}
