/// Which marketplace to install: the same for all clients.
final class MarketplaceConfig {
  const new({required this.url, required this.name, required this.plugin});

  /// URL of the marketplace's Git repository.
  final String url;

  /// Name of the marketplace, as it appears in `marketplace.json`.
  final String name;

  /// Name of the plugin inside the marketplace.
  final String plugin;

  /// The `plugin@marketplace` identifier that the clients use.
  String get pluginId => '$plugin@$name';
}

/// What happened to a client.
sealed class ClientResult {
  const new(this.message);

  final String message;
}

/// The requested operation worked: install, update or remove.
final class Synced extends ClientResult {
  const new(super.message);
}

/// Nothing was done, on purpose: client absent or confirmation refused.
final class Skipped extends ClientResult {
  const new(super.message);
}

/// Part was done and part was left out, because a confirmation was refused.
final class Partial extends ClientResult {
  const new(super.message);
}

/// A step failed.
final class Failed extends ClientResult {
  const new(super.message);
}

/// The client exists, but it cannot be automated; [message] says what to do.
final class ManualRequired extends ClientResult {
  const new(super.message);
}

/// How a result appears in the output of the executables.
extension ResultLabel on ClientResult {
  /// The short label; without [apply], a success is only simulated.
  String label({required bool apply}) => switch (this) {
    Synced() => apply ? 'ok' : 'simulated',
    Skipped() => 'skipped',
    Partial() => 'partial',
    Failed() => 'FAILED',
    ManualRequired() => 'manual',
  };
}

/// Joins the results of two steps on the same client.
extension ResultSequence on ClientResult {
  /// Both messages, with the type of the result that most needs attention:
  /// failure, then manual step. Something done together with something skipped
  /// is [Partial]. Without [next], it is this same result.
  ClientResult andThen(ClientResult? next) {
    if (next == null) return this;
    var text = '$message; ${next.message}';
    var both = [this, next];
    if (both.any((result) => result is Failed)) return Failed(text);
    if (both.any((result) => result is ManualRequired)) {
      return ManualRequired(text);
    }
    if (both.every((result) => result is Skipped)) {
      return Skipped(text);
    }
    if (both.every((result) => result is Synced)) {
      return Synced(text);
    }
    return Partial(text);
  }
}

/// An AI client that reads plugin marketplaces.
abstract interface class MarketplaceClient {
  /// The name used in `--client` and in the messages.
  String get name;

  /// Adds the marketplace and installs the plugin, or updates both if they are
  /// already there.
  Future<ClientResult> sync(MarketplaceConfig config);

  /// Uninstalls all the plugins of [marketplace] and removes the marketplace.
  ///
  /// [url] is the repository's, for the clients that store the address instead
  /// of the name.
  Future<ClientResult> uninstall(String marketplace, {String? url});
}
