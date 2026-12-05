import 'dart:io' show Platform;

import 'package:file/file.dart';

import 'confirmer.dart';
import 'json_settings.dart';
import 'marketplace_client.dart';

/// Turns on automatic updates for a marketplace in the Claude Code user's
/// `settings.json`, where the CLI has no command for it.
///
/// Writes `autoUpdate` in the marketplace's entry and
/// `FORCE_AUTOUPDATE_PLUGINS` in `env`, without which `DISABLE_AUTOUPDATER`
/// also turns off the update of the plugins. When this installer is the one
/// that creates the variable, it notes that in `env`, so that uninstalling
/// knows it may delete it.
final class ClaudeAutoUpdate {
  new(
    FileSystem fileSystem,
    String settingsPath,
    Confirmer confirmer, {
    required bool apply,
  }) : _settings = JsonSettings(
         fileSystem,
         settingsPath,
         confirmer,
         apply: apply,
       );

  final JsonSettings _settings;

  static const String _variable = 'FORCE_AUTOUPDATE_PLUGINS';

  /// Present in `env` when the [_variable] was created here.
  static const String _annotation = 'PLUGIN_BUILDER_CREATED_FORCE_AUTOUPDATE';

  /// The path of the user's `settings.json`, honoring `CLAUDE_CONFIG_DIR`.
  static String defaultPath(Map<String, String> environment) {
    var home = environment['HOME'] ?? environment['USERPROFILE'] ?? '';
    var separator = Platform.pathSeparator;
    var folder = environment['CLAUDE_CONFIG_DIR'] ?? '$home$separator.claude';
    return '$folder${separator}settings.json';
  }

  /// Turns on automatic updates for the marketplace of [config].
  ///
  /// [ref] is only used when the file does not declare the marketplace yet.
  ClientResult enable(MarketplaceConfig config, {required String ref}) =>
      _settings.change(
        (json) {
          var marketplaces = JsonSettings.object(
            json,
            'extraKnownMarketplaces',
          );
          var variables = JsonSettings.object(json, 'env');
          var entry = marketplaces.putIfAbsent(
            config.name,
            () => <String, Object?>{
              'source': {'source': 'git', 'url': config.url, 'ref': ref},
            },
          );
          if (entry is! Map<String, Object?>) {
            throw const FormatException('the entry is not an object');
          }
          if (entry['autoUpdate'] == true && variables[_variable] == '1') {
            return false;
          }
          entry['autoUpdate'] = true;
          if (!variables.containsKey(_variable)) variables[_annotation] = '1';
          variables[_variable] = '1';
          return true;
        },
        alreadyDone: 'automatic update already on',
        simulated: 'would turn on automatic updates',
        question: 'to turn on automatic updates',
        refused: 'automatic updates not turned on: change not confirmed',
        done: 'automatic updates turned on',
      );

  /// Deletes what is left of [marketplace] in the `settings.json`, or returns
  /// `null` if there is nothing.
  ///
  /// `FORCE_AUTOUPDATE_PLUGINS` only goes away if it was created by [enable]
  /// and no other marketplace in the file asks for automatic updates, provided
  /// that [marketplace] was here or was [removedByCli]. If the user set it, it
  /// stays.
  ClientResult? disable(String marketplace, {required bool removedByCli}) =>
      _settings.withdraw(
        (json) {
          var deleted = JsonSettings.deleteMarketplace(json, marketplace);
          if (!deleted && !removedByCli) return false;
          var others = json['extraKnownMarketplaces'];
          var otherUses =
              others is Map &&
              others.values.any(
                (entry) => entry is Map && entry['autoUpdate'] == true,
              );
          if (otherUses) return deleted;
          if (json['env'] case Map<String, Object?> variables
              when variables.containsKey(_annotation)) {
            variables.remove(_annotation);
            if (variables[_variable] == '1') variables.remove(_variable);
            return true;
          }
          return deleted;
        },
        simulated: 'would clean up the marketplace leftovers',
        question: 'to clean up the marketplace leftovers',
        refused: 'settings.json not cleaned: change not confirmed',
        done: 'marketplace leftovers deleted',
      );
}
