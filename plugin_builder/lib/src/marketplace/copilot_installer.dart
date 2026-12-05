import 'command_runner.dart';
import 'copilot_cli.dart';
import 'marketplace_client.dart';
import 'word_search.dart';

/// Installs or updates, through the `copilot plugin ...` CLI, a plugin from a
/// marketplace that is already registered: the registration in `settings.json`
/// alone does not install it.
final class CopilotInstaller {
  new(this._runner, {required this.apply});

  final CommandRunner _runner;

  /// If `false`, the message says what it would do.
  final bool apply;

  static const String _howToInstall =
      'install the Copilot CLI '
      '(https://docs.github.com/en/copilot/how-tos/copilot-cli/'
      'set-up-copilot-cli/install-copilot-cli) and run again; without it the '
      'plugin is not installed';

  /// Installs the plugin of [config], or updates it if it is already installed.
  /// Without the CLI, returns [ManualRequired].
  Future<ClientResult> install(MarketplaceConfig config) async {
    if (!await _runner.copilotAvailable()) {
      return const ManualRequired(_howToInstall);
    }
    var update = await _runner.run('copilot', [
      'plugin',
      'marketplace',
      'update',
      config.name,
    ]);
    if (!update.succeeded) return Failed(update.failureSummary);
    var list = await _runner.run('copilot', ['plugin', 'list'], readOnly: true);
    if (!list.succeeded) {
      return Failed('list plugins: ${list.failureSummary}');
    }
    var installed = list.output.containsWord(config.pluginId);
    var result = await _runner.run('copilot', [
      'plugin',
      if (installed) 'update' else 'install',
      config.pluginId,
    ]);
    if (!result.succeeded) return Failed(result.failureSummary);
    if (!apply) {
      return Synced(
        '${installed ? 'would update' : 'would install'} the plugin',
      );
    }
    return Synced(installed ? 'plugin updated' : 'plugin installed');
  }
}
