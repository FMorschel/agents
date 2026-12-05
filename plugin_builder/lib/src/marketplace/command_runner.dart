import 'dart:convert';
import 'dart:io';

/// The result of a command run by a [CommandRunner].
final class CommandResult {
  const new({
    required this.exitCode,
    required this.output,
    required this.error,
  });

  final int exitCode;
  final String output;
  final String error;

  bool get succeeded => exitCode == 0;

  /// The first non-empty line of [error], or of [output] when the error is
  /// empty, to summarize a failure in one line.
  String get failureSummary {
    var text = error.trim().isEmpty ? output : error;
    return text
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => 'no message');
  }
}

/// Runs external programs; it exists so the marketplace clients can be tested
/// without really running `claude` or `codex`.
abstract interface class CommandRunner {
  /// Whether [executable] is on the PATH.
  bool exists(String executable);

  /// With [readOnly], the command only queries and never changes anything, so
  /// it runs even in a dry run.
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    bool readOnly = false,
  });
}

/// Runs the real commands and announces each one in `_output` before starting
/// it.
final class ProcessRunner implements CommandRunner {
  new(this._output);

  final StringSink _output;

  @override
  bool exists(String executable) {
    var lookup = Platform.isWindows ? 'where' : 'which';
    return Process.runSync(lookup, [executable]).exitCode == 0;
  }

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    bool readOnly = false,
  }) async {
    _output.writeln('  > $executable ${arguments.join(' ')}');
    // On Windows, `claude` and `codex` are usually `.cmd` scripts.
    var process = await Process.run(
      executable,
      arguments,
      runInShell: Platform.isWindows,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    return CommandResult(
      exitCode: process.exitCode,
      output: process.stdout as String,
      error: process.stderr as String,
    );
  }
}

extension SequentialRun on CommandRunner {
  /// Runs each argument list of [commands] in order and stops at the first one
  /// that fails. Returns that result, or `null` if all of them succeeded.
  Future<CommandResult?> runInSequence(
    String executable,
    List<List<String>> commands,
  ) async {
    for (var arguments in commands) {
      var result = await run(executable, arguments);
      if (!result.succeeded) return result;
    }
    return null;
  }
}

/// Simulates: the query commands (`readOnly`) run in `_real`, and the ones that
/// change something are only announced and count as successful.
final class DryRunRunner implements CommandRunner {
  new(this._real, this._output);

  final CommandRunner _real;
  final StringSink _output;

  @override
  bool exists(String executable) => _real.exists(executable);

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    bool readOnly = false,
  }) async {
    if (readOnly) {
      return await _real.run(executable, arguments, readOnly: true);
    }
    _output.writeln('  [simulation] > $executable ${arguments.join(' ')}');
    return const CommandResult(exitCode: 0, output: '', error: '');
  }
}
