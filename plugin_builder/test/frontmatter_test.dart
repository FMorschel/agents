import 'package:plugin_builder/src/agent.dart';
import 'package:plugin_builder/src/build_exception.dart';
import 'package:plugin_builder/src/escape.dart';
import 'package:plugin_builder/src/frontmatter.dart';
import 'package:test/test.dart';

void main() {
  group('Frontmatter.parse', () {
    test('splits the fields and the body', () {
      var f = Frontmatter.parse('---\nname: a\nmodel: b\n---\nBody\nend');

      expect(f.fields, {'name': 'a', 'model': 'b'});
      expect(f.body, 'Body\nend');
    });

    test('a text without frontmatter becomes only body', () {
      var f = Frontmatter.parse('# Title\nname: not-a-field');

      expect(f.fields, isEmpty);
      expect(f.body, '# Title\nname: not-a-field');
    });

    test('an empty text has neither fields nor body', () {
      var f = Frontmatter.parse('');

      expect(f.fields, isEmpty);
      expect(f.body, isEmpty);
    });

    test(
      'without a closing --- there is no frontmatter and the body is all',
      () {
        var f = Frontmatter.parse('---\nname: a\nBody');

        expect(f.fields, isEmpty);
        expect(f.body, '---\nname: a\nBody');
      },
    );

    test('frontmatter without fields leaves only the body', () {
      var f = Frontmatter.parse('---\n---\nBody');

      expect(f.fields, isEmpty);
      expect(f.body, 'Body');
    });

    test('CRLF line breaks are accepted', () {
      var f = Frontmatter.parse('---\r\nname: a\r\n---\r\nBody\r\n');

      expect(f.fields, {'name': 'a'});
      expect(f.body, 'Body');
    });

    test('indented, empty and colon-less lines are ignored', () {
      var f = Frontmatter.parse(
        '---\n'
        'name: a\n'
        'permission:\n'
        '  edit: deny\n'
        '\tpart: x\n'
        '\n'
        'loose\n'
        '---\n',
      );

      expect(f.fields, {'name': 'a'});
    });

    test('empty values do not become a field', () {
      var f = Frontmatter.parse('---\ntools:\nname: a\n---\n');

      expect(f.fields, {'name': 'a'});
    });

    test('the value keeps the colons that follow', () {
      var f = Frontmatter.parse('---\nurl: http://x:80/a\n---\n');

      expect(f.fields['url'], 'http://x:80/a');
    });

    test('double quotes are removed and escaped ones are resolved', () {
      var f = Frontmatter.parse(
        '---\ndescription: "says \\"hi\\" and \\\\ backslash"\n---\n',
      );

      expect(f.fields['description'], r'says "hi" and \ backslash');
    });

    test('single quotes are removed and the doubled quote becomes one', () {
      var f = Frontmatter.parse("---\ndescription: 'it''s'\n---\n");

      expect(f.fields['description'], "it's");
    });

    test('a stray quote or an empty pair is not unwrapped wrongly', () {
      var f = Frontmatter.parse('---\na: "x\nb: \'\'\nc: "\n---\n');

      expect(f.fields['a'], '"x');
      expect(f.fields.containsKey('b'), isFalse);
      expect(f.fields['c'], '"');
    });

    test('spaces around the key and the value are trimmed', () {
      var f = Frontmatter.parse('---\n  \nname  :   a  \n---\n');

      expect(f.fields['name'], 'a');
    });
  });

  group('Frontmatter.yamlError', () {
    for (var (caso, texto) in [
      ('an empty text', ''),
      ('a text without frontmatter', '# a: b: c'),
      ('an empty frontmatter', '---\n---\na: b: c'),
      ('a valid YAML', '---\na: "b: c"\nm:\n  n: 1\n---\n'),
    ]) {
      test('there is no error in $caso', () {
        expect(Frontmatter.yamlError(texto), isNull);
      });
    }

    for (var texto in ['---', '---\na: b', '---\na: b: c']) {
      test('reports the missing closing --- in ${texto.length} characters', () {
        expect(Frontmatter.missingClosing(texto), isTrue);
        expect(Frontmatter.yamlError(texto), isNull);
      });
    }

    for (var texto in ['', '# a: b', '---\na: b\n---\n']) {
      test(
        'does not report a missing closing --- in ${texto.length} characters',
        () {
          expect(Frontmatter.missingClosing(texto), isFalse);
        },
      );
    }

    for (var quebra in ['\n', '\r\n']) {
      test(
        'reports the file line with a line break of length ${quebra.length}',
        () {
          var texto = ['---', 'a: 1', 'b: 2', 'c: d: e', '---'].join(quebra);

          expect(Frontmatter.yamlError(texto), startsWith('line 4: '));
        },
      );
    }
  });

  group('Frontmatter.fullValue', () {
    for (var (caso, texto, esperado) in [
      ('joins a folded block', '---\nd: >\n  a\n  b\n---\n', 'a b'),
      (
        'keeps the lines of a literal block',
        '---\nd: |\n  a\n  b\n---\n',
        'a\nb',
      ),
      ('reads line by line an invalid YAML', '---\nd: a: b\n---\n', 'a: b'),
      (
        'reads line by line a value that is not text',
        '---\nd: 12\n---\n',
        '12',
      ),
      (
        'reads line by line a YAML that is not a map',
        '---\nloose\n---\n',
        null,
      ),
      ('does not find a missing field', '---\na: b\n---\n', null),
      ('finds nothing without frontmatter', 'd: a', null),
    ]) {
      test(caso, () {
        expect(Frontmatter.fullValue(texto, 'd'), esperado);
      });
    }
  });

  group('yamlString', () {
    test('wraps in double quotes', () {
      expect(yamlString('hello'), '"hello"');
    });

    test('escapes quotes and backslashes, in that order', () {
      expect(yamlString(r'a "b" \c'), r'"a \"b\" \\c"');
    });

    test('the result reads back the same through Frontmatter', () {
      const original = r'says "hi", \ and: all';
      var f = Frontmatter.parse('---\nd: ${yamlString(original)}\n---\n');

      expect(f.fields['d'], original);
    });
  });

  group('slugify', () {
    test('lowercases, and spaces (repeated ones too) become one hyphen', () {
      expect(slugify('Test  Writer\tAgent'), 'test-writer-agent');
    });

    test('trims the edges', () {
      expect(slugify('  Review  '), 'review');
    });

    test('a name already in slug form does not change', () {
      expect(slugify('api-designer'), 'api-designer');
    });
  });

  group('BuildException', () {
    test('the default code is the usage one, and toString is the message', () {
      const error = BuildException('broke');

      expect(error.exitCode, BuildException.usageExitCode);
      expect(error.exitCode, 64);
      expect(error.toString(), 'broke');
    });

    test('the validation code is 2', () {
      expect(BuildException.validationExitCode, 2);
    });
  });

  group('Agent.parse', () {
    test('without description or tools, they are empty', () {
      var agent = Agent.parse('Body only', fallbackName: 'x');

      expect(agent.description, isEmpty);
      expect(agent.tools, isEmpty);
      expect(agent.model, isNull);
      expect(agent.effort, isNull);
      expect(agent.body, 'Body only');
    });

    test('the tools trim spaces and drop empty items', () {
      var agent = Agent.parse(
        '---\ntools:  Read ,, Grep ,\n---\nc',
        fallbackName: 'x',
      );

      expect(agent.tools, ['Read', 'Grep']);
    });

    test('the body is trimmed', () {
      var agent = Agent.parse(
        '---\nname: a\n---\n\n\n  Body  \n\n',
        fallbackName: 'x',
      );

      expect(agent.body, 'Body');
    });
  });
}
