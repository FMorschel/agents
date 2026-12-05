import 'package:plugin_builder/plugin_builder.dart';
import 'package:test/test.dart';

import 'support/memory_workspace.dart';
import 'support/test_file_system.dart';

void main() {
  late MemoryWorkspace workspace;

  setUp(() => workspace = MemoryWorkspace());

  void build([List<String> extra = const []]) =>
      workspace.builder(workspace.options(extra: extra)).build();

  BuildException buildFailure([List<String> extra = const []]) {
    try {
      build(extra);
    } on BuildException catch (error) {
      return error;
    }
    fail('expected a BuildException');
  }

  BuildOptions withoutPrompts() => BuildOptions(
    source: workspace.fileSystem.directory('/src'),
    agents: workspace.fileSystem.directory('/src/agents'),
    name: 'demo',
    out: workspace.fileSystem.directory('/out'),
    marketplace: 'demo',
    exclude: const ['private'],
  );

  group('Claude marketplace and manifest', () {
    test('plugin.json only carries name and version by default', () {
      build();

      expect(
        workspace.readJson('/out/claude/demo/.claude-plugin/plugin.json'),
        {'name': 'demo', 'version': '0.1.0'},
      );
    });

    test('plugin.json carries description and author when given', () {
      build(['--version', '1.2.3', '--description', 'D', '--author', 'Ana']);

      expect(
        workspace.readJson('/out/claude/demo/.claude-plugin/plugin.json'),
        {
          'name': 'demo',
          'version': '1.2.3',
          'description': 'D',
          'author': {'name': 'Ana'},
        },
      );
    });

    test(
      'the marketplace uses the plugin name and owner equal to the marketplace',
      () {
        build();

        expect(
          workspace.readJson('/out/claude/.claude-plugin/marketplace.json'),
          {
            'name': 'demo',
            'owner': {'name': 'demo'},
            'plugins': [
              {'name': 'demo', 'source': './demo'},
            ],
          },
        );
      },
    );

    test('the marketplace uses --marketplace, --author and --description', () {
      build([
        '--marketplace',
        'store',
        '--author',
        'Ana',
        '--description',
        'D',
      ]);

      expect(
        workspace.readJson('/out/claude/.claude-plugin/marketplace.json'),
        {
          'name': 'store',
          'description': 'D',
          'owner': {'name': 'Ana'},
          'plugins': [
            {'name': 'demo', 'source': './demo', 'description': 'D'},
          ],
        },
      );
    });

    test('the Claude agent file keeps tools, model and effort', () {
      workspace.write(
        '/src/agents/Review/test writer.md',
        '---\nname: test writer\ndescription: "d"\ntools: Read, Grep\n'
            'model: sonnet\neffort: high\n---\n\nBody',
      );

      build();

      expect(
        workspace.read('/out/claude/demo/agents/test-writer.md'),
        '---\nname: test-writer\ndescription: "d"\ntools: Read, Grep\n'
        'model: sonnet\neffort: high\n---\n\nBody\n',
      );
    });

    test(
      'the Claude installer registers the marketplace and installs the plugin',
      () {
        build(['--marketplace', 'store']);

        var installer = workspace.read('/out/claude/install.sh');
        expect(installer, contains('claude'));
        expect(installer, contains('marketplace'));
        expect(installer, contains('demo@store'));
      },
    );
  });

  group('Codex marketplace', () {
    test('without a display name there is no interface', () {
      build();

      expect(
        workspace.readJson('/out/codex/.agents/plugins/marketplace.json'),
        {
          'name': 'demo',
          'plugins': [
            {
              'name': 'demo',
              'source': {'source': 'local', 'path': './demo'},
              'policy': {
                'installation': 'AVAILABLE',
                'authentication': 'ON_INSTALL',
              },
              'category': 'Productivity',
            },
          ],
        },
      );
    });

    test('--display-name and --category go into the marketplace', () {
      build(['--display-name', 'My Store', '--category', 'Coding']);

      var marketplace = workspace.readJson(
        '/out/codex/.agents/plugins/marketplace.json',
      );
      expect(marketplace['interface'], {'displayName': 'My Store'});
      var plugin =
          (marketplace['plugins'] as List).single as Map<String, dynamic>;
      expect(plugin['category'], 'Coding');
    });

    test('the installer only copies agents when there are agents', () {
      build();
      expect(
        workspace.read('/out/codex/install.sh'),
        contains('.codex/agents'),
      );

      workspace.fileSystem.deleteFolder('/src/agents');
      workspace.fileSystem.deleteFolder('/out');
      build();

      expect(
        workspace.read('/out/codex/install.sh'),
        isNot(contains('.codex/agents')),
      );
      expect(workspace.filesUnder('/out/codex/demo/.codex'), isEmpty);
    });
  });

  group('VS Code', () {
    test('the root has the catalog that lists the plugin', () {
      build();

      expect(
        workspace.readJson('/out/vscode/.github/plugin/marketplace.json'),
        {
          'name': 'demo',
          'owner': {'name': 'demo'},
          'plugins': [
            {'name': 'demo', 'source': './demo', 'version': '0.1.0'},
          ],
        },
      );
    });

    test(
      'the catalog uses --marketplace, --author, --description and --version',
      () {
        build([
          '--marketplace',
          'store',
          '--author',
          'Ana',
          '--description',
          'D',
          '--version',
          '1.2.3',
        ]);

        expect(
          workspace.readJson('/out/vscode/.github/plugin/marketplace.json'),
          {
            'name': 'store',
            'description': 'D',
            'owner': {'name': 'Ana'},
            'plugins': [
              {
                'name': 'demo',
                'source': './demo',
                'description': 'D',
                'version': '1.2.3',
              },
            ],
          },
        );
      },
    );

    test('the Copilot agent file maps tools and effort', () {
      workspace.write(
        '/src/agents/Review/test writer.md',
        '---\nname: test writer\ndescription: "d"\n'
            'tools: Read, Grep, Glob, Skill\nmodel: sonnet\neffort: low\n---\n'
            '\nBody',
      );

      build();

      expect(
        workspace.read(
          '/out/vscode/demo/com.github.copilot/agents/test-writer.agent.md',
        ),
        '---\nname: test-writer\ndescription: "d"\n'
        "tools: ['read', 'search']\nreasoning-effort: low\n---\n\nBody\n",
      );
    });

    test('without agents there is no Copilot folder', () {
      workspace.fileSystem.deleteFolder('/src/agents');

      build();

      expect(workspace.filesUnder('/out/vscode'), [
        '.github/plugin/marketplace.json',
        'demo/plugin.json',
        'demo/skills/alpha/SKILL.md',
        'demo/skills/alpha/notes/extra.md',
        'demo/skills/global-instructions/SKILL.md',
      ]);
    });
  });

  group('prompts', () {
    test('without --prompts there is no global-instructions skill', () {
      var result = workspace.builder(withoutPrompts()).build();

      expect(
        workspace.exists(
          '/out/claude/demo/skills/global-instructions/SKILL.md',
        ),
        isFalse,
      );
      expect(result.skills, 1);
    });

    test('with --prompts the skill has frontmatter and the text unchanged', () {
      workspace.write('/src/prompts.md', '# Rules\n\nAlways this way.\n');

      build();

      var skill = workspace.read(
        '/out/claude/demo/skills/global-instructions/SKILL.md',
      );
      expect(
        skill,
        startsWith('---\nname: global-instructions\ndescription: '),
      );
      expect(skill, endsWith('---\n\n# Rules\n\nAlways this way.\n'));
    });

    test('the result counts the global-instructions skill', () {
      var result = workspace.builder(workspace.options()).build();

      expect(result.skills, 2);
    });
  });

  group('agents', () {
    test('nested folders count, only .md (in any case)', () {
      workspace
        ..write('/src/agents/Deep/More/Alpha.MD', '---\nname: alpha\n---\nA')
        ..write('/src/agents/readme.txt', 'ignored')
        ..write('/src/agents/note.md.bak', 'ignored');

      build();

      expect(workspace.filesUnder('/out/claude/demo/agents'), [
        'alpha.md',
        'test-writer.md',
      ]);
    });

    test('the file name counts when the frontmatter has no name', () {
      workspace.write('/src/agents/My Agent.md', 'Body');

      build();

      expect(workspace.exists('/out/claude/demo/agents/my-agent.md'), isTrue);
    });

    test('--agents points to another folder', () {
      workspace.write('/others/zeta.md', '---\nname: zeta\n---\nZ');

      build(['--agents', '/others']);

      expect(workspace.filesUnder('/out/claude/demo/agents'), ['zeta.md']);
    });

    test('agents are counted once, not per harness', () {
      var result = workspace.builder(workspace.options()).build();

      expect(result.agents, 1);
    });
  });

  group('MCP', () {
    test('with or without mcpServers the output is the same', () {
      workspace
        ..write(
          '/src/wrapped.json',
          '{"mcpServers": {"s": {"command": "run"}}}',
        )
        ..write('/src/bare.json', '{"s": {"command": "run"}}');

      build(['--mcp', '/src/wrapped.json']);
      var wrapped = workspace.filesUnder('/out');
      var claude = workspace.read('/out/claude/demo/.mcp.json');
      var codex = workspace.read('/out/codex/demo/mcp.json');
      workspace.fileSystem.deleteFolder('/out');
      build(['--mcp', '/src/bare.json']);

      expect(workspace.filesUnder('/out'), wrapped);
      expect(workspace.read('/out/claude/demo/.mcp.json'), claude);
      expect(workspace.read('/out/codex/demo/mcp.json'), codex);
    });

    test('without --mcp no MCP file is written', () {
      build();

      expect(
        workspace.filesUnder('/out').where((a) => a.contains('mcp')),
        isEmpty,
      );
    });
  });

  group('validation', () {
    test('a skill folder without SKILL.md is reported', () {
      workspace.write('/src/skills/gama/readme.md', 'x');

      var error = buildFailure();

      expect(error.message, contains('skill "gama" has no SKILL.md'));
      expect(error.exitCode, BuildException.validationExitCode);
    });

    test('a skill that is not kebab-case is reported', () {
      workspace.write('/src/skills/Bad_Name/SKILL.md', 'x');

      expect(
        buildFailure().message,
        contains('skill "Bad_Name" is not kebab-case'),
      );
    });

    test('only excluded skills is the same as no skills', () {
      var error = buildFailure(['--exclude', 'alpha,private']);

      expect(error.message, contains('no skill directories under'));
      expect(error.exitCode, BuildException.validationExitCode);
    });

    test('a skill without a name in the frontmatter is accepted', () {
      workspace.write('/src/skills/gama/SKILL.md', 'no frontmatter');

      build();

      expect(workspace.exists('/out/claude/demo/skills/gama/SKILL.md'), isTrue);
    });

    test('every problem comes together, numbered in the count', () {
      workspace
        ..write('/src/skills/gama/readme.md', 'x')
        ..write('/src/skills/beta/SKILL.md', '---\nname: other\n---\n');

      var error = buildFailure(['--name', 'Bad Name']);

      expect(error.message, startsWith('3 problem(s):'));
      expect(
        error.message,
        contains('plugin name "Bad Name" is not kebab-case'),
      );
      expect(error.message, contains('skill "gama" has no SKILL.md'));
      expect(error.message, contains('frontmatter name "other" differs'));
    });

    test(
      'a plugin name with uppercase, underscore or a stray hyphen fails',
      () {
        for (var name in ['Demo', 'my_plugin', '-demo', 'demo-', 'de--mo']) {
          expect(
            buildFailure(['--name', name]).message,
            contains('kebab-case'),
            reason: name,
          );
        }
      },
    );

    test('a name with digits and hyphens is accepted', () {
      build(['--name', 'plugin-2-b']);

      expect(workspace.exists('/out/claude/plugin-2-b'), isTrue);
    });

    test(
      'failing validation does not delete the output, even with --clean --yes',
      () {
        workspace.write('/out/old.txt', 'old');

        buildFailure(['--clean', '--yes', '--name', 'Bad']);

        expect(workspace.read('/out/old.txt'), 'old');
      },
    );

    test('an unknown target also does not delete the output', () {
      workspace.write('/out/old.txt', 'old');

      buildFailure(['--clean', '--yes', '--targets', 'nothing']);

      expect(workspace.read('/out/old.txt'), 'old');
    });
  });

  group('--clean', () {
    test('with no existing output there is nothing to ask', () {
      var questions = 0;
      PluginBuilder(
        workspace.options(extra: ['--clean']),
        environment: workspace.environment,
        confirm: (_) {
          questions++;
          return false;
        },
      ).build();

      expect(questions, 0);
      expect(workspace.exists('/out/claude/demo'), isTrue);
    });

    test('the question names the folder that will be deleted', () {
      workspace.write('/out/old.txt', 'old');
      String? question;

      PluginBuilder(
        workspace.options(extra: ['--clean']),
        environment: workspace.environment,
        confirm: (q) {
          question = q;
          return true;
        },
      ).build();

      expect(question, contains('/out'));
      expect(workspace.exists('/out/old.txt'), isFalse);
    });

    test('refuses when out contains the agents folder', () {
      workspace
        ..write('/out/agents/a.md', 'a')
        ..write('/out/old.txt', 'old');

      var error = buildFailure(['--clean', '--yes', '--agents', '/out/agents']);

      expect(error.message, contains('--clean would delete /out/agents'));
      expect(workspace.exists('/out/old.txt'), isTrue);
    });

    test('refuses when out contains the prompts file', () {
      workspace.write('/out/prompts.md', 'x');

      var error = buildFailure([
        '--clean',
        '--yes',
        '--prompts',
        '/out/prompts.md',
      ]);

      expect(error.message, contains('/out/prompts.md'));
      expect(workspace.exists('/out/prompts.md'), isTrue);
    });

    test('refuses when out contains the MCP file', () {
      workspace.write('/out/mcp.json', '{}');

      var error = buildFailure(['--clean', '--yes', '--mcp', '/out/mcp.json']);

      expect(error.message, contains('/out/mcp.json'));
      expect(workspace.exists('/out/mcp.json'), isTrue);
    });

    test('a sibling folder whose name starts the same way is not confused', () {
      workspace
        ..write('/out-extra/agents/a.md', 'a')
        ..write('/out/old.txt', 'old');

      build(['--clean', '--yes', '--agents', '/out-extra/agents']);

      expect(workspace.exists('/out/old.txt'), isFalse);
      expect(workspace.exists('/out-extra/agents/a.md'), isTrue);
    });
  });

  group('result and execution', () {
    test('--targets keeps the order asked for in the result', () {
      var result = workspace
          .builder(workspace.options(extra: ['--targets', 'vscode,claude']))
          .build();

      expect(result.harnesses, ['vscode', 'claude']);
    });

    test('without --targets the result lists every built-in harness', () {
      var result = workspace.builder(workspace.options()).build();

      expect(result.harnesses, [
        for (final harness in builtInHarnesses) harness.id,
      ]);
    });

    test('building twice gives the same files and the same content', () {
      build();
      var files = workspace.filesUnder('/out');
      var content = {
        for (final file in files) file: workspace.read('/out/$file'),
      };

      build();

      expect(workspace.filesUnder('/out'), files);
      for (var file in files) {
        expect(workspace.read('/out/$file'), content[file], reason: file);
      }
    });

    test('without --clean an old file in the output is kept', () {
      workspace.write('/out/claude/demo/old.txt', 'old');

      build();

      expect(workspace.read('/out/claude/demo/old.txt'), 'old');
    });

    test(
      'the JSON written is indented with two spaces and ends with a line break',
      () {
        build();

        var text = workspace.read(
          '/out/claude/demo/.claude-plugin/plugin.json',
        );
        expect(text, startsWith('{\n  "name"'));
        expect(text, endsWith('}\n'));
      },
    );
  });

  group('progress log', () {
    List<String> logLines(List<String> extra) {
      var lines = <String>[];
      PluginBuilder(
        workspace.options(extra: extra),
        environment: workspace.environment,
        log: lines.add,
      ).build();
      return lines;
    }

    test('announces the reading of the agents and each harness', () {
      var lines = logLines(['--targets', 'claude']);

      expect(lines, contains('Parsing 1 agent(s)...'));
      expect(lines, contains('Building demo for claude into /out/claude...'));
      expect(lines, contains('Copying skills...'));
    });

    test('logs each file written', () {
      var lines = logLines(['--targets', 'claude']);

      expect(lines, contains('Wrote .claude-plugin/plugin.json'));
      expect(lines, contains('Wrote agents/test-writer.md'));
    });

    test('--verbose adds each copied file and each agent', () {
      var lines = logLines(['--targets', 'claude', '--verbose']);

      expect(lines, contains('  alpha/SKILL.md'));
      expect(lines, contains('  alpha/notes/extra.md'));
      expect(lines, contains('  claude: agents/test-writer.md'));
      expect(lines, contains('  skipped private (excluded)'));
    });

    test('without --verbose the details do not appear', () {
      var lines = logLines(['--targets', 'claude']);

      expect(lines, isNot(contains('  alpha/SKILL.md')));
      expect(lines, isNot(contains('  claude: agents/test-writer.md')));
    });

    test('announces the cleaning before deleting', () {
      workspace.write('/out/old.txt', 'old');

      var lines = logLines(['--clean', '--yes', '--targets', 'claude']);

      expect(lines, contains('Cleaning /out...'));
      expect(
        lines.indexOf('Cleaning /out...'),
        lessThan(lines.indexOf('Copying skills...')),
      );
    });
  });
}
