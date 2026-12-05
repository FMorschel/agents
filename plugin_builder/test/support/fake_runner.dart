import 'package:plugin_builder/src/marketplace/command_runner.dart';

/// A runner that records the calls and returns fixed outputs.
class FakeRunner implements CommandRunner {
  new({
    this.installed = const {'claude', 'codex'},
    this.responses = const {},
    this.failsOn,
  });

  final Set<String> installed;

  /// Output per `executable arguments`.
  final Map<String, String> responses;

  /// A command (`executable arguments`) that exits with code 1.
  final String? failsOn;

  final List<String> calls = [];

  @override
  bool exists(String executable) => installed.contains(executable);

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    bool readOnly = false,
  }) async {
    var command = '$executable ${arguments.join(' ')}';
    calls.add(command);
    var failed = command == failsOn;
    return CommandResult(
      exitCode: failed ? 1 : 0,
      output: responses[command] ?? '',
      error: failed ? 'went wrong\nmore details' : '',
    );
  }
}
