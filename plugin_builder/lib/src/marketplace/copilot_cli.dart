import 'command_runner.dart';

/// How to tell whether the `copilot` CLI can be used.
extension CopilotAvailability on CommandRunner {
  /// Whether the `copilot` CLI is installed and answers.
  ///
  /// VS Code puts a `copilot` shortcut on the PATH that only fails while the
  /// CLI is not installed, so the executable existing is not enough.
  Future<bool> copilotAvailable() async {
    if (!exists('copilot')) return false;
    var version = await run('copilot', ['--version'], readOnly: true);
    return version.succeeded;
  }
}
