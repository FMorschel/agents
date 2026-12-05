import 'dart:convert';

import 'package:file/file.dart';

import 'confirmer.dart';
import 'marketplace_client.dart';

/// A client's `settings.json`, changed by keys and written back.
///
/// A file that will be changed first gets a `.bak` copy and requires
/// confirmation; one that is not valid JSON is not touched. Without [apply],
/// nothing is written and nothing is asked.
final class JsonSettings {
  new(this._fileSystem, this.path, this._confirmer, {required this.apply});

  final FileSystem _fileSystem;
  final String path;
  final Confirmer _confirmer;

  /// If `false`, it only describes what it would do.
  final bool apply;

  /// The content of the file, or `null` if it is missing or is not a JSON
  /// object.
  Map<String, Object?>? read() {
    var file = _fileSystem.file(path);
    if (!file.existsSync()) return null;
    try {
      var json = jsonDecode(file.readAsStringSync());
      return json is Map<String, Object?> ? json : null;
    } on FormatException {
      return null;
    }
  }

  /// Applies [mutate] to the content and writes the result. [mutate] returns
  /// `false` when there is nothing to change, and throws [FormatException] when
  /// the content does not have the expected format.
  ClientResult change(
    bool Function(Map<String, Object?> json) mutate, {
    required String alreadyDone,
    required String simulated,
    required String question,
    required String refused,
    required String done,
  }) {
    var file = _fileSystem.file(path);
    var original = file.existsSync() ? file.readAsStringSync() : '';
    Object? json;
    try {
      json = original.trim().isEmpty
          ? <String, Object?>{}
          : jsonDecode(original);
    } on FormatException {
      return Failed('invalid JSON in ${file.path}');
    }
    if (json is! Map<String, Object?>) {
      return Failed('unexpected format in ${file.path}');
    }
    try {
      if (!mutate(json)) return Synced(alreadyDone);
    } on FormatException {
      return Failed('unexpected format in ${file.path}');
    }
    if (!apply) return Synced('$simulated in ${file.path}');
    if (original.trim().isNotEmpty) {
      var copy = '${file.path}.bak';
      if (!_confirmer.confirm(
        'Change ${file.path} $question '
        '(the copy $copy will be written or replaced)?',
      )) {
        return Skipped(refused);
      }
      _fileSystem.file(copy).writeAsStringSync(original);
    }
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(json)}\n',
    );
    return Synced('$done in ${file.path}');
  }

  /// Like [change], for a [mutate] that deletes something: returns `null` when
  /// there is nothing to delete.
  ClientResult? withdraw(
    bool Function(Map<String, Object?> json) mutate, {
    required String simulated,
    required String question,
    required String refused,
    required String done,
  }) {
    var changed = false;
    var result = change(
      (json) => changed = mutate(json),
      alreadyDone: '',
      simulated: simulated,
      question: question,
      refused: refused,
      done: done,
    );
    return !changed && result is Synced ? null : result;
  }

  /// Deletes from [json] the entry of [marketplace] in `extraKnownMarketplaces`
  /// and its plugins in `enabledPlugins`; `true` if there was anything.
  static bool deleteMarketplace(Map<String, Object?> json, String marketplace) {
    var changed = false;
    if (json['extraKnownMarketplaces'] case Map<String, Object?> marketplaces
        when marketplaces.containsKey(marketplace)) {
      marketplaces.remove(marketplace);
      changed = true;
    }
    if (json['enabledPlugins'] case Map<String, Object?> plugins) {
      var before = plugins.length;
      plugins.removeWhere((id, _) => id.endsWith('@$marketplace'));
      changed = changed || plugins.length != before;
    }
    return changed;
  }

  /// The object at [key] of [parent], created empty if it is missing. Throws
  /// [FormatException] if the value is not an object.
  static Map<String, Object?> object(Map<String, Object?> parent, String key) {
    var value = parent.putIfAbsent(key, () => <String, Object?>{});
    if (value is! Map<String, Object?>) {
      throw FormatException('"$key" is not an object');
    }
    return value;
  }
}
