import 'dart:convert';

import 'package:yaml/yaml.dart';

/// A Markdown file split into its top-level `key: value` frontmatter fields
/// and the body that follows.
///
/// Only single-line scalar fields are read; indented lines (nested maps,
/// continuation lines) and empty values are skipped.
class Frontmatter {
  const new({required this.fields, required this.body});

  /// Splits [text]. A file without a closing `---` has no frontmatter.
  factory parse(String text) {
    var lines = const LineSplitter().convert(text);
    if (lines.isEmpty || lines.first.trim() != '---') {
      return Frontmatter(fields: const {}, body: lines.join('\n'));
    }
    var end = lines.indexWhere((line) => line.trim() == '---', 1);
    if (end == -1) {
      return Frontmatter(fields: const {}, body: lines.join('\n'));
    }
    var fields = <String, String>{};
    for (var line in lines.sublist(1, end)) {
      if (line.isEmpty || line.startsWith(' ') || line.startsWith('\t')) {
        continue;
      }
      var colon = line.indexOf(':');
      if (colon == -1) continue;
      var value = _unquote(line.substring(colon + 1).trim());
      if (value.isNotEmpty) {
        fields[line.substring(0, colon).trim()] = value;
      }
    }
    return Frontmatter(fields: fields, body: lines.sublist(end + 1).join('\n'));
  }

  final Map<String, String> fields;
  final String body;

  /// Whether [text] opens its frontmatter with `---` and never closes it. The
  /// client would read the file as having no frontmatter and lose the fields
  /// the author meant to declare.
  static bool missingClosing(String text) =>
      _opensFrontmatter(text) && _yamlSection(text) == null;

  /// Why the frontmatter of [text] is not valid YAML, with the file line, or
  /// `null` if it is valid or there is no closed frontmatter to read.
  static String? yamlError(String text) {
    var yaml = _yamlSection(text);
    if (yaml == null) return null;
    try {
      loadYaml(yaml);
      return null;
    } on YamlException catch (error) {
      var line = error.span?.start.line;
      // The section starts on the file's second line and lines count from zero.
      return line == null
          ? error.message
          : 'line ${line + 2}: ${error.message}';
    }
  }

  /// The value of [field] in [text] as a YAML reader sees it, with blocks
  /// (`|`, `>`) and continuation lines, without the edge spaces.
  ///
  /// If the frontmatter is not valid YAML or the value is not text, the value
  /// from [Frontmatter.parse] is used.
  static String? fullValue(String text, String field) {
    var yaml = _yamlSection(text);
    if (yaml != null) {
      try {
        var fields = loadYaml(yaml);
        if (fields is Map) {
          var value = fields[field];
          if (value is String) return value.trim();
        }
      } on YamlException {
        // Falls back to the line-by-line reading.
      }
    }
    return Frontmatter.parse(text).fields[field];
  }

  static bool _opensFrontmatter(String text) =>
      const LineSplitter().convert(text).firstOrNull?.trim() == '---';

  /// The lines between the `---` of [text], or `null` if there is no
  /// frontmatter.
  static String? _yamlSection(String text) {
    if (!_opensFrontmatter(text)) return null;
    var lines = const LineSplitter().convert(text);
    var end = lines.indexWhere((line) => line.trim() == '---', 1);
    if (end == -1) return null;
    return lines.sublist(1, end).join('\n');
  }
}

String _unquote(String value) {
  if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
    return value
        .substring(1, value.length - 1)
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', r'\');
  }
  if (value.length >= 2 && value.startsWith("'") && value.endsWith("'")) {
    return value.substring(1, value.length - 1).replaceAll("''", "'");
  }
  return value;
}
