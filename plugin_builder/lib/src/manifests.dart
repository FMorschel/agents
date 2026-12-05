import 'options.dart';

const String _portablePluginSchema =
    'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json';

/// Root `plugin.json` (Agent Plugins 1.0).
Map<String, dynamic> portableManifest(BuildOptions options) => {
  r'$schema': _portablePluginSchema,
  'name': options.name,
  'version': options.version,
  if (options.description != null) 'description': options.description,
  if (options.author != null) 'author': {'name': options.author},
  if (options.repository != null) 'repository': options.repository,
  if (options.license != null) 'license': options.license,
};

/// The `marketplace.json` in the format Claude Code and VS Code read.
extension MarketplaceCatalog on BuildOptions {
  /// The catalog with the collection's single plugin. With [withVersion], the
  /// plugin entry carries the version.
  Map<String, dynamic> marketplaceCatalog({bool withVersion = false}) => {
    'name': marketplace,
    if (description != null) 'description': description,
    'owner': {'name': author ?? marketplace},
    'plugins': [
      {
        'name': name,
        'source': './$name',
        if (description != null) 'description': description,
        if (withVersion) 'version': version,
      },
    ],
  };
}

/// The server map of an MCP config, whether or not it is wrapped in
/// `mcpServers`.
Map<String, dynamic> mcpServers(Map<String, dynamic> raw) {
  var servers = raw['mcpServers'];
  if (servers is Map) return servers.map((k, v) => MapEntry('$k', v));
  return raw;
}

/// Claude's `.mcp.json`. The neutral `${PLUGIN_ROOT}` and `${PLUGIN_DATA}`
/// placeholders of the source become Claude's.
Map<String, dynamic> claudeMcp(Map<String, dynamic> servers) => {
  'mcpServers': _forClaude(servers),
};

Object? _forClaude(Object? json) => switch (json) {
  String() =>
    json
        .replaceAll(r'${PLUGIN_ROOT}', r'${CLAUDE_PLUGIN_ROOT}')
        .replaceAll(r'${PLUGIN_DATA}', r'${CLAUDE_PLUGIN_DATA}'),
  Map() => json.map((k, v) => MapEntry(k, _forClaude(v))),
  List() => [for (final item in json) _forClaude(item)],
  _ => json,
};
