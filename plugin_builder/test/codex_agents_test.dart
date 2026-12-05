import 'dart:io' show Platform;

import 'package:file/memory.dart';
import 'package:plugin_builder/src/marketplace/codex_agents.dart';
import 'package:plugin_builder/src/marketplace/confirmer.dart';
import 'package:plugin_builder/src/marketplace/marketplace_client.dart';
import 'package:test/test.dart';

import 'support/test_file_system.dart';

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

const _inPackage = '/m/a/.codex/agents/x.toml';
const _installed = '/agents/x.toml';

void main() {
  late MemoryFileSystem fileSystem;

  setUp(() {
    fileSystem = MemoryFileSystem()
      ..write(_inPackage, 'x')
      ..write(_installed, 'x');
  });

  ClientResult? remove({
    Confirmer? confirmer,
    bool apply = true,
    String? root = '/m',
    Set<String> plugins = const {'a@acme'},
  }) => CodexAgents(
    fileSystem,
    '/agents',
    confirmer ?? _Confirmer(),
    apply: apply,
  ).prepare(plugins, root)();

  bool exists(String path) => fileSystem.file(path).existsSync();

  group('CodexAgents.prepare', () {
    test('deletes the identical agent after asking about it', () {
      var confirmer = _Confirmer();

      var result = remove(confirmer: confirmer);

      expect(result, isA<Synced>());
      expect(result?.message, 'agents deleted: $_installed');
      expect(confirmer.questions, ['Delete the agents $_installed?']);
      expect(exists(_installed), isFalse);
      expect(exists(_inPackage), isTrue);
    });

    test('without confirmation keeps the agent', () {
      var result = remove(confirmer: _Confirmer(false));

      expect(result, isA<Skipped>());
      expect(result?.message, contains('agents kept'));
      expect(exists(_installed), isTrue);
    });

    test('in the simulation says what it would delete, without asking', () {
      var confirmer = _Confirmer();

      var result = remove(confirmer: confirmer, apply: false);

      expect(result?.message, 'would delete the agents: $_installed');
      expect(confirmer.questions, isEmpty);
      expect(exists(_installed), isTrue);
    });

    test('only a different agent is warned about, without asking', () {
      fileSystem.write(_installed, 'mine');
      var confirmer = _Confirmer();

      var result = remove(confirmer: confirmer);

      expect(result, isA<ManualRequired>());
      expect(result?.message, contains(_installed));
      expect(confirmer.questions, isEmpty);
      expect(exists(_installed), isTrue);
    });

    test('compares with the package as it was before the removal', () {
      var later = CodexAgents(
        fileSystem,
        '/agents',
        _Confirmer(),
        apply: true,
      ).prepare({'a@acme'}, '/m');
      fileSystem.deleteFolder('/m');

      later();

      expect(exists(_installed), isFalse);
    });

    test('without the marketplace root does nothing', () {
      expect(remove(root: null), isNull);
      expect(exists(_installed), isTrue);
    });

    test('ignores a plugin without the agents folder', () {
      expect(remove(plugins: {'b@acme'}), isNull);
      expect(exists(_installed), isTrue);
    });

    test('ignores what is not .toml', () {
      fileSystem
        ..write('/m/b/.codex/agents/read.md', 'y')
        ..write('/agents/read.md', 'y');

      expect(remove(plugins: {'b@acme'}), isNull);
      expect(exists('/agents/read.md'), isTrue);
    });

    test('an agent that is not installed is not mentioned', () {
      fileSystem.file(_installed).deleteSync();

      expect(remove(), isNull);
    });
  });

  group('CodexAgents.defaultPath', () {
    var s = Platform.pathSeparator;

    for (var (scenario, environment, expected) in [
      ('honors CODEX_HOME', {'CODEX_HOME': 'c', 'HOME': 'h'}, 'c${s}agents'),
      (
        'uses HOME before USERPROFILE',
        {'HOME': 'h', 'USERPROFILE': 'u'},
        'h$s.codex${s}agents',
      ),
      (
        'uses USERPROFILE without HOME',
        {'USERPROFILE': 'u'},
        'u$s.codex${s}agents',
      ),
    ]) {
      test(scenario, () {
        expect(CodexAgents.defaultPath(environment), expected);
      });
    }
  });
}
