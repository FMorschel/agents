import 'package:plugin_builder/plugin_builder.dart';
import 'package:plugin_builder/src/manifests.dart';
import 'package:test/test.dart';

import 'support/memory_workspace.dart';

void main() {
  late MemoryWorkspace workspace;

  setUp(() => workspace = MemoryWorkspace());

  BuildOptions options([List<String> extra = const []]) =>
      workspace.options(extra: extra);

  group('portableManifest', () {
    test(
      'only carries name, version and schema when nothing else is given',
      () {
        expect(portableManifest(options()), {
          r'$schema':
              'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json',
          'name': 'demo',
          'version': '0.1.0',
        });
      },
    );

    test('carries description, author, repository and license when given', () {
      var manifest = portableManifest(
        options([
          '--version',
          '2.3.4',
          '--description',
          'A plugin',
          '--author',
          'Jane',
          '--repository',
          'https://example.dev/repo',
          '--license',
          'MIT',
        ]),
      );

      expect(manifest, {
        r'$schema':
            'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json',
        'name': 'demo',
        'version': '2.3.4',
        'description': 'A plugin',
        'author': {'name': 'Jane'},
        'repository': 'https://example.dev/repo',
        'license': 'MIT',
      });
    });
  });

  group('mcpServers', () {
    test('unwraps the mcpServers map', () {
      expect(
        mcpServers({
          'mcpServers': {
            'a': {'command': 'x'},
          },
        }),
        {
          'a': {'command': 'x'},
        },
      );
    });

    test('a map without mcpServers is already the server map', () {
      var raw = {
        'a': {'command': 'x'},
      };

      expect(mcpServers(raw), raw);
    });

    test('an mcpServers that is not a map is not unwrapped', () {
      var raw = {'mcpServers': 'text'};

      expect(mcpServers(raw), raw);
    });
  });

  group('claudeMcp', () {
    test('wraps the servers in mcpServers', () {
      expect(
        claudeMcp({
          'a': {'command': 'x'},
        }),
        {
          'mcpServers': {
            'a': {'command': 'x'},
          },
        },
      );
    });

    test('unwrapping and wrapping again gives the same file', () {
      var original = {
        'mcpServers': {
          'a': {'command': 'x'},
        },
      };

      expect(claudeMcp(mcpServers(original)), original);
    });

    test("the neutral placeholders become Claude's", () {
      expect(
        claudeMcp({
          'a': {
            'command': r'${PLUGIN_ROOT}/bin/run',
            'args': [r'${PLUGIN_ROOT}/x', '--y'],
            'env': {'DB': r'${PLUGIN_DATA}/db'},
          },
        }),
        {
          'mcpServers': {
            'a': {
              'command': r'${CLAUDE_PLUGIN_ROOT}/bin/run',
              'args': [r'${CLAUDE_PLUGIN_ROOT}/x', '--y'],
              'env': {'DB': r'${CLAUDE_PLUGIN_DATA}/db'},
            },
          },
        },
      );
    });
  });
}
