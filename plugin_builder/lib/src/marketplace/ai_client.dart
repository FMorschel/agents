/// The AI clients that the marketplace executables know: the single source of
/// the `--client` options.
enum AiClient {
  claudeCode('claude-code', harness: 'claude'),
  claudeDesktop('claude-desktop', harness: 'claude'),
  codex('codex', harness: 'codex'),
  vscode('vscode', harness: 'vscode');

  new(this.name, {required this.harness});

  /// The name used in `--client` and in the messages.
  final String name;

  /// The id of the harness that generates what this client reads; it is also
  /// the marketplace's default branch.
  final String harness;
}
