import 'dart:io' show Platform;

import 'package:file/file.dart';

import 'confirmer.dart';
import 'json_settings.dart';
import 'marketplace_client.dart';

/// Registers the marketplace and enables the plugin in `~/.copilot/settings.json`,
/// which the Copilot agent runtime in VS Code reads.
///
/// An entry for the same marketplace with another source (a local folder, for
/// example) is replaced by the repository's.
final class CopilotRegistry {
  new(
    this._fileSystem,
    String settingsPath,
    Confirmer confirmer, {
    required bool apply,
  }) : _settings = JsonSettings(
         _fileSystem,
         settingsPath,
         confirmer,
         apply: apply,
       );

  final FileSystem _fileSystem;
  final JsonSettings _settings;

  /// The path of the user's Copilot `settings.json`.
  static String defaultPath(Map<String, String> environment) {
    var home = environment['HOME'] ?? environment['USERPROFILE'] ?? '';
    var separator = Platform.pathSeparator;
    return '$home$separator.copilot${separator}settings.json';
  }

  /// Whether Copilot is on this machine: the folder of its `settings.json`
  /// exists.
  bool get available => _fileSystem.file(_settings.path).parent.existsSync();

  /// Registers the marketplace of [config] at [ref], with automatic updates,
  /// and enables the plugin.
  ClientResult register(MarketplaceConfig config, {required String ref}) =>
      _settings.change(
        (json) {
          var marketplaces = JsonSettings.object(
            json,
            'extraKnownMarketplaces',
          );
          var entry = JsonSettings.object(marketplaces, config.name);
          var plugins = JsonSettings.object(json, 'enabledPlugins');
          var source = <String, Object?>{
            'source': 'git',
            'url': config.url,
            'ref': ref,
          };
          if (_sameSource(entry['source'], source) &&
              entry['autoUpdate'] == true &&
              plugins[config.pluginId] == true) {
            return false;
          }
          entry['source'] = source;
          entry['autoUpdate'] = true;
          plugins[config.pluginId] = true;
          return true;
        },
        alreadyDone: 'Copilot: already registered',
        simulated: 'Copilot: would register the marketplace',
        question: 'to register the marketplace in Copilot',
        refused: 'Copilot: change not confirmed; nothing was changed',
        done: 'Copilot: marketplace registered',
      );

  /// Deletes the registration of [marketplace] and of its plugins, or returns
  /// `null` if there is nothing.
  ClientResult? remove(String marketplace) => _settings.withdraw(
    (json) => JsonSettings.deleteMarketplace(json, marketplace),
    simulated: 'Copilot: would delete the marketplace registration',
    question: 'to delete the marketplace registration in Copilot',
    refused: 'Copilot: registration kept: change not confirmed',
    done: 'Copilot: marketplace registration deleted',
  );

  /// The URL that [marketplace] is registered with, if it is.
  String? registeredUrl(String marketplace) => switch (_settings
      .read()?['extraKnownMarketplaces']) {
    Map<String, Object?> marketplaces => switch (marketplaces[marketplace]) {
      {'source': {'url': String url}} => url,
      _ => null,
    },
    _ => null,
  };

  /// Whether there are still installed plugin files of [marketplace].
  bool hasInstalledPlugins(String marketplace) => _fileSystem
      .file(_settings.path)
      .parent
      .childDirectory('installed-plugins')
      .childDirectory(marketplace)
      .existsSync();

  static bool _sameSource(Object? current, Map<String, Object?> expected) =>
      current is Map &&
      current.length == expected.length &&
      expected.entries.every((field) => current[field.key] == field.value);
}
