import 'dart:convert';
import 'dart:math' show min;

import 'package:file/file.dart';

import 'agent.dart';
import 'build_exception.dart';
import 'environment.dart';
import 'frontmatter.dart';
import 'harness.dart';
import 'harnesses/built_in.dart';
import 'manifests.dart';
import 'options.dart';
import 'skill_source.dart';

const String _kebab = r'^[a-z0-9]+(-[a-z0-9]+)*$';
const String _promptsSkillName = 'global-instructions';
const String _executablesFolderName = 'executables';
// The description limit the spec fixes. Each harness says in
// maxDescriptionLength whether an excess fails the build; without a failing
// harness, the warning uses this value.
const int _maxDescriptionLength = 1024;

/// How the frontmatter checks treat the selected harnesses: the description
/// limit, and whether each kind of problem fails the build or only warns.
typedef _FrontmatterRules = ({
  int descriptionLimit,
  bool descriptionBlocks,
  bool yamlBlocks,
});
const String _promptsDescription =
    'Standing instructions for how this collection wants work done. '
    'Load when a task depends on these preferences.';

/// Asks the user [question] and returns whether they said yes.
typedef Confirm = bool Function(String question);

/// What a build produced.
class BuildResult {
  const new({
    required this.skills,
    required this.agents,
    required this.harnesses,
  });

  /// Skills in each package, including `global-instructions`.
  final int skills;
  final int agents;

  /// Ids of the harnesses built, each in its own `out/<id>/` folder.
  final List<String> harnesses;
}

/// Parses a source collection once and builds one self-contained output
/// folder per [Harness]: `out/<harness id>/<plugin name>/` (the package) with
/// that client's marketplace and install files beside it.
class PluginBuilder {
  new(
    this.options, {
    this.environment = const BuildEnvironment(),
    this.harnesses = builtInHarnesses,
    this.confirm,
    void Function(String)? log,
  }) : _log = log ?? ((_) {});

  final BuildOptions options;

  /// Git and file-mode access; swap it in tests.
  final BuildEnvironment environment;

  /// The harnesses `--targets` can choose from.
  final List<Harness> harnesses;

  /// Asked before anything is deleted, unless `--yes` is set. Null means
  /// nobody can be asked, so such a step fails instead of running.
  final Confirm? confirm;
  final void Function(String) _log;

  /// Validates the source and writes every selected harness. Throws a
  /// [BuildException] when the source or a target is invalid; nothing is
  /// written in that case.
  BuildResult build() {
    var skillsDir = options.source.childDirectory('skills');
    if (!skillsDir.existsSync()) {
      throw BuildException('no skills/ directory under ${options.source.path}');
    }
    var selected = _selectHarnesses();
    var skills = SkillSource(
      collectionRoot: options.source,
      directory: skillsDir,
      gitFiles: environment.gitFiles,
      selection: options.fileSelection,
      exclude: options.exclude,
    );
    var problems = _validate(skills, rules: _frontmatterRules(selected));
    if (problems.isNotEmpty) {
      throw BuildException(
        '${problems.length} problem(s):\n'
        '${problems.map((p) => '  - $p').join('\n')}',
        exitCode: BuildException.validationExitCode,
      );
    }

    if (options.clean && options.out.existsSync()) {
      _checkCleanIsSafe();
      _confirmClean();
      _log('Cleaning ${options.out.path}...');
      options.out.deleteSync(recursive: true);
    }
    var agents = _loadAgents();
    var servers = _loadMcpServers();

    var skillCount = 0;
    for (var harness in selected) {
      var root = options.out.childDirectory(harness.id);
      var context = HarnessContext(
        options: options,
        agents: agents,
        mcpServers: servers,
        root: root,
        environment: environment,
        log: _log,
        verbose: _verbose,
      );
      _log('Building ${options.name} for ${harness.id} into ${root.path}...');
      _log('Copying skills...');
      skills.copyTo(
        context.package.childDirectory('skills'),
        onCopied: (path) => _verbose('  $path'),
      );
      if (options.prompts != null) _writePromptsSkill(context);
      _copyExecutables(context);
      harness.emit(context);
      skillCount = context.package
          .childDirectory('skills')
          .listSync()
          .whereType<Directory>()
          .length;
    }
    return BuildResult(
      skills: skillCount,
      agents: agents.length,
      harnesses: [for (final harness in selected) harness.id],
    );
  }

  /// Refuses to delete an `out` that is, or contains, a build input.
  void _checkCleanIsSafe() {
    var paths = options.source.fileSystem.path;
    var out = options.out.path;
    var inputs = {
      options.source.path,
      options.agents.path,
      ?options.prompts?.path,
      ?options.mcp?.path,
      options.executables?.path ??
          options.source.childDirectory(_executablesFolderName).path,
    };
    for (var input in inputs) {
      if (out == input || paths.isWithin(out, input)) {
        throw BuildException(
          '--clean would delete $input, which the build reads '
          '(out is $out)',
        );
      }
    }
  }

  void _confirmClean() {
    if (options.yes) return;
    var ask = confirm;
    var approved =
        ask != null &&
        ask('--clean will delete ${options.out.path} and everything in it.');
    if (!approved) {
      throw const BuildException(
        '--clean was not confirmed; nothing was deleted '
        '(pass --yes to skip the question)',
      );
    }
  }

  List<Harness> _selectHarnesses() {
    var known = {for (final harness in harnesses) harness.id: harness};
    if (options.targets.isEmpty) return harnesses;
    return [
      for (final id in options.targets)
        known[id] ??
            (throw BuildException(
              'unknown target "$id" (expected one of ${known.keys.join(', ')})',
            )),
    ];
  }

  /// Reads each selected harness' description limit. A null limit only warns;
  /// any imposed limit makes an excess fail the build. The ignore flag turns
  /// every frontmatter problem into a warning except a missing closing `---`.
  _FrontmatterRules _frontmatterRules(List<Harness> selected) {
    var limits = [for (var harness in selected) harness.maxDescriptionLength];
    var ignore = options.ignoreFrontmatterValidation;
    return (
      descriptionLimit: limits.nonNulls
          .followedBy([_maxDescriptionLength])
          .reduce(min),
      descriptionBlocks: !ignore && limits.any((limit) => limit != null),
      yamlBlocks: !ignore,
    );
  }

  List<String> _validate(
    SkillSource skills, {
    required _FrontmatterRules rules,
  }) {
    var problems = <String>[];
    if (!RegExp(_kebab).hasMatch(options.name)) {
      problems.add('plugin name "${options.name}" is not kebab-case');
    }
    var names = skills.names;
    if (names.isEmpty) {
      problems.add('no skill directories under ${skills.directory.path}');
    }
    for (var name in names) {
      var skill = skills.directory.childDirectory(name).childFile('SKILL.md');
      if (!skill.existsSync()) {
        problems.add('skill "$name" has no SKILL.md');
        continue;
      }
      if (!RegExp(_kebab).hasMatch(name)) {
        problems.add('skill "$name" is not kebab-case');
      }
      var text = skill.readAsStringSync();
      var declared = Frontmatter.parse(text).fields['name'];
      if (declared != null && declared != name) {
        problems.add('skill "$name": frontmatter name "$declared" differs');
      }
      problems.addAll(
        _validateFrontmatter('skill "$name"', text, rules: rules),
      );
    }
    problems.addAll(_validateAgents(rules: rules));
    return problems;
  }

  List<String> _validateAgents({required _FrontmatterRules rules}) => [
    for (final file in _agentFiles())
      ..._validateFrontmatter(
        'agent "${_agentPath(file)}"',
        file.readAsStringSync(),
        rules: rules,
      ),
  ];

  /// The agent's path under the agents folder, with `/` separators, as the
  /// error messages name it.
  String _agentPath(File file) => options.agents.fileSystem.path
      .relative(file.path, from: options.agents.path)
      .replaceAll(r'\', '/');

  /// The frontmatter problems of [text], identified by [label]. A problem that
  /// [rules] does not make blocking is only logged as a warning.
  List<String> _validateFrontmatter(
    String label,
    String text, {
    required _FrontmatterRules rules,
  }) {
    var problems = <String>[];
    if (Frontmatter.missingClosing(text)) {
      problems.add('$label: the frontmatter is missing the closing ---');
    }
    var error = Frontmatter.yamlError(text);
    if (error != null) {
      _problemOrWarning(
        problems,
        blocks: rules.yamlBlocks,
        problem: '$label: the frontmatter is not valid YAML ($error)',
      );
    }
    var description = Frontmatter.fullValue(text, 'description');
    var limit = rules.descriptionLimit;
    if (description != null && description.length > limit) {
      _problemOrWarning(
        problems,
        blocks: rules.descriptionBlocks,
        problem:
            '$label: the description has ${description.length} characters '
            '(maximum $limit)',
      );
    }
    return problems;
  }

  /// Adds [problem] to [problems] when [blocks]; otherwise logs it as a
  /// warning.
  void _problemOrWarning(
    List<String> problems, {
    required bool blocks,
    required String problem,
  }) {
    if (blocks) {
      problems.add(problem);
    } else {
      _log('Warning: $problem.');
    }
  }

  void _writePromptsSkill(HarnessContext context) {
    context.writeInPackage(
      'skills/$_promptsSkillName/SKILL.md',
      '---\n'
          'name: $_promptsSkillName\n'
          'description: $_promptsDescription\n'
          '---\n\n'
          '${options.prompts!.readAsStringSync()}',
    );
  }

  /// Copies the executables folder (`executables/` of the source, or the one
  /// given in `executables`), when it exists, into the package, so the MCP
  /// config can point at a plugin binary such as
  /// `${PLUGIN_ROOT}/executables/x.exe`.
  void _copyExecutables(HarnessContext context) {
    var folder =
        options.executables ??
        options.source.childDirectory(_executablesFolderName);
    if (!folder.existsSync()) return;
    _log('Copying executables...');
    var destination = context.package.childDirectory(_executablesFolderName);
    for (var file in folder.listSync(recursive: true).whereType<File>()) {
      var relative = folder.fileSystem.path.relative(
        file.path,
        from: folder.path,
      );
      var copy = destination.childFile(relative);
      copy.parent.createSync(recursive: true);
      copy.writeAsBytesSync(file.readAsBytesSync());
      _verbose('  $relative');
    }
  }

  /// Every `.md` under the agents directory, parsed once for all harnesses.
  List<Agent> _loadAgents() {
    if (!options.agents.existsSync()) return const [];
    var files = _agentFiles();
    _log('Parsing ${files.length} agent(s)...');
    return [
      for (final file in files)
        Agent.parse(
          file.readAsStringSync(),
          fallbackName: file.basename.replaceAll(RegExp(r'\.md$'), ''),
        ),
    ];
  }

  /// The agent files, sorted by path; none when the agents folder is missing.
  List<File> _agentFiles() {
    if (!options.agents.existsSync()) return const [];
    return _markdownFiles(options.agents)
      ..sort((a, b) => a.path.compareTo(b.path));
  }

  List<File> _markdownFiles(Directory folder) => [
    for (final entity in folder.listSync())
      if (entity is Directory)
        ..._markdownFiles(entity)
      else if (entity is File && entity.path.toLowerCase().endsWith('.md'))
        entity,
  ];

  Map<String, dynamic>? _loadMcpServers() {
    var file = options.mcp;
    if (file == null) return null;
    Object? content;
    try {
      content = jsonDecode(file.readAsStringSync());
    } on FormatException {
      throw BuildException('malformed JSON MCP config: ${file.path}');
    }
    if (content is! Map<String, dynamic>) {
      throw const BuildException('the MCP config must be a JSON object');
    }
    return mcpServers(content);
  }

  void _verbose(String message) {
    if (options.verbose) _log(message);
  }
}
