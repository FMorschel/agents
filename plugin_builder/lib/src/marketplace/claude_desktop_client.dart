import 'dart:io' show Platform;

import 'package:file/file.dart';

import 'ai_client.dart';
import 'marketplace_client.dart';

/// Claude Desktop.
///
/// The Code tab uses the Claude Code settings, already covered by
/// `ClaudeCodeClient`. The Cowork tab only adds marketplaces through the
/// interface: there is no CLI or documented file, so this client only detects
/// the application and says what to do.
final class ClaudeDesktopClient implements MarketplaceClient {
  new(this._fileSystem, this._installPaths, {this.ref = 'claude'});

  final FileSystem _fileSystem;

  /// Folders whose existence indicates the installed application.
  final List<String> _installPaths;

  /// Branch, tag or SHA of the repository that the user enters in Cowork.
  final String ref;

  /// Where the application usually is on each system (not confirmed).
  static List<String> defaultPaths(Map<String, String> environment) {
    var home = environment['HOME'] ?? environment['USERPROFILE'] ?? '';
    if (Platform.isWindows) {
      var local = environment['LOCALAPPDATA'];
      var roaming = environment['APPDATA'];
      return [
        if (local != null) ...[
          '$local\\AnthropicClaude',
          '$local\\Claude-Data\\claude_*',
        ],
        if (roaming != null) '$roaming\\Claude',
      ];
    }
    if (Platform.isMacOS) {
      return ['/Applications/Claude.app', '$home/Applications/Claude.app'];
    }
    return ['$home/.config/Claude'];
  }

  @override
  String get name => AiClient.claudeDesktop.name;

  @override
  Future<ClientResult> sync(MarketplaceConfig config) async {
    if (!_installPaths.any(_exists)) {
      return const Skipped('Claude Desktop not found');
    }
    return ManualRequired(
      'Code tab: uses the Claude Code settings (client claude-code). '
      'Cowork tab: no CLI; in Customize > Plugins > + > Add marketplace, enter '
      '${config.url} (branch $ref)',
    );
  }

  @override
  Future<ClientResult> uninstall(String marketplace, {String? url}) async {
    if (!_installPaths.any(_exists)) {
      return const Skipped('Claude Desktop not found');
    }
    return ManualRequired(
      'Code tab: uses the Claude Code settings (client claude-code). '
      'Cowork tab: no CLI; in Customize > Plugins, uninstall the plugins of '
      '$marketplace and remove the marketplace',
    );
  }

  /// Whether [path] exists. A `*` at the end stands for any suffix of the last
  /// segment (`Claude-Data\claude_*` matches `Claude-Data\claude_abc`).
  bool _exists(String path) {
    if (!path.endsWith('*')) {
      return _fileSystem.directory(path).existsSync();
    }
    var prefix = path.substring(0, path.length - 1);
    var separator = prefix.lastIndexOf(RegExp(r'[\\/]'));
    var folder = _fileSystem.directory(prefix.substring(0, separator));
    if (!folder.existsSync()) return false;
    var start = prefix.substring(separator + 1);
    return folder.listSync().any(
      (entry) => entry is Directory && entry.basename.startsWith(start),
    );
  }
}
