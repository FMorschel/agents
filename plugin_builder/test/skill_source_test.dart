import 'package:plugin_builder/src/environment.dart';
import 'package:plugin_builder/src/options.dart';
import 'package:plugin_builder/src/skill_source.dart';
import 'package:test/test.dart';

import 'support/memory_workspace.dart';
import 'support/test_file_system.dart';

void main() {
  late MemoryWorkspace workspace;

  setUp(() {
    workspace = MemoryWorkspace()
      ..write('/src/skills/beta/SKILL.md', 'beta')
      ..write('/src/skills/solto.md', 'solto');
  });

  SkillSource source({
    GitFilesLookup? git,
    FileSelection selection = FileSelection.tracked,
    List<String> exclude = const [],
  }) => SkillSource(
    collectionRoot: workspace.fileSystem.directory('/src'),
    directory: workspace.fileSystem.directory('/src/skills'),
    gitFiles: git ?? workspace.environment.gitFiles,
    selection: selection,
    exclude: exclude,
  );

  group('names', () {
    test('lists the skill folders in alphabetical order', () {
      expect(source().names, ['alpha', 'beta', 'private']);
    });

    test('a file directly in skills/ is not a skill', () {
      expect(source().names, isNot(contains('solto.md')));
    });

    test('the excluded ones are left out', () {
      expect(source(exclude: ['private', 'beta']).names, ['alpha']);
    });

    test('an excluded name that does not exist is ignored', () {
      expect(source(exclude: ['not-here']).names, hasLength(3));
    });

    test('each skill appears only once, even with several files', () {
      expect(source().names.where((n) => n == 'alpha'), hasLength(1));
    });
  });

  group('copyTo', () {
    test('copies the files, including the loose ones in skills/', () {
      var target = workspace.fileSystem.directory('/target');

      source(exclude: ['private']).copyTo(target);

      expect(workspace.filesUnder('/target'), [
        'alpha/SKILL.md',
        'alpha/notes/extra.md',
        'beta/SKILL.md',
        'solto.md',
      ]);
    });

    test('creates the target even with nothing to copy', () {
      var target = workspace.fileSystem.directory('/empty');

      source(git: (_, _, {required includeUntracked}) => []).copyTo(target);

      expect(target.existsSync(), isTrue);
      expect(workspace.filesUnder('/empty'), isEmpty);
    });

    test('reports each copied file and each skipped skill', () {
      var target = workspace.fileSystem.directory('/target');
      var reports = <String>[];

      source(exclude: ['private']).copyTo(target, onCopied: reports.add);

      expect(reports, contains('skipped private (excluded)'));
      expect(reports, containsAll(['alpha/SKILL.md', 'beta/SKILL.md']));
      expect(reports.where((a) => a.startsWith('private/')), isEmpty);
    });

    test('an excluded skill is reported once, not per file', () {
      workspace
        ..write('/src/skills/private/a.md', 'a')
        ..write('/src/skills/private/b.md', 'b');
      var reports = <String>[];

      source(exclude: ['private']).copyTo(
        workspace.fileSystem.directory('/target'),
        onCopied: reports.add,
      );

      expect(reports.where((a) => a.startsWith('skipped ')), hasLength(1));
    });

    test('keeps the bytes unchanged', () {
      var bytes = [0, 255, 13, 10, 200];
      workspace.fileSystem.write('/src/skills/beta/bin.dat', '');
      workspace.fileSystem
          .file('/src/skills/beta/bin.dat')
          .writeAsBytesSync(bytes);

      source().copyTo(workspace.fileSystem.directory('/target'));

      expect(
        workspace.fileSystem.file('/target/beta/bin.dat').readAsBytesSync(),
        bytes,
      );
    });
  });

  group('candidates', () {
    test('with the all selection git is not even queried', () {
      var queries = 0;
      var skills = source(
        selection: FileSelection.all,
        git: (_, _, {required includeUntracked}) {
          queries++;
          return ['x/SKILL.md'];
        },
      );

      expect(queries, 0);
      expect(skills.names, ['alpha', 'beta', 'private']);
    });

    test('tracked queries git without the untracked ones', () {
      bool? included;
      source(
        git: (_, _, {required includeUntracked}) {
          included = includeUntracked;
          return [];
        },
      );

      expect(included, isFalse);
    });

    test('unignored queries git including the untracked ones', () {
      bool? included;
      source(
        selection: FileSelection.unignored,
        git: (_, _, {required includeUntracked}) {
          included = includeUntracked;
          return [];
        },
      );

      expect(included, isTrue);
    });

    test('git receives the collection root and the skills folder', () {
      String? root;
      String? folder;
      source(
        git: (r, d, {required includeUntracked}) {
          root = r;
          folder = d;
          return [];
        },
      );

      expect(root, '/src');
      expect(folder, '/src/skills');
    });

    test(
      'an empty list from git is respected and does not fall back to disk',
      () {
        expect(
          source(git: (_, _, {required includeUntracked}) => []).names,
          isEmpty,
        );
      },
    );
  });
}
