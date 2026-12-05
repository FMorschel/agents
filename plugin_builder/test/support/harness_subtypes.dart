import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;

/// Finds, by reading the code in `lib/`, the harnesses that exist, without
/// depending on any hand-kept list.
abstract final class HarnessSubtypes {
  static const String _harnessOrigin =
      'package:plugin_builder/src/harness.dart';

  /// The `id` of each concrete subtype of `Harness`, by class name.
  ///
  /// Throws a [StateError] if one of them does not declare `id` as a string
  /// literal.
  static Future<Map<String, String>> ids() async {
    var folder = p.normalize(p.absolute('lib'));
    var collection = AnalysisContextCollection(includedPaths: [folder]);
    var ids = <String, String>{};
    try {
      var session = collection.contextFor(folder).currentSession;
      var files = Directory(folder)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'));
      for (var file in files) {
        var library = await session.getResolvedLibrary(p.normalize(file.path));
        // A `part` file is read along with its library.
        if (library is! ResolvedLibraryResult) continue;
        var types = <InterfaceElement>[
          ...library.element.classes.where(
            (declaration) => !declaration.isAbstract,
          ),
          ...library.element.enums,
        ];
        for (var type in types.where(_isHarness)) {
          ids[type.displayName] = await _id(type);
        }
      }
    } finally {
      await collection.dispose();
    }
    return ids;
  }

  static bool _isHarness(InterfaceElement type) => type.allSupertypes.any(
    (supertype) =>
        supertype.element.name == 'Harness' &&
        '${supertype.element.library.uri}' == _harnessOrigin,
  );

  /// The string returned by the `get id` of [type], or inherited from a
  /// superclass.
  static Future<String> _id(InterfaceElement type) async {
    InterfaceElement? current = type;
    while (current != null) {
      var getter = current.getGetter('id');
      if (getter != null && !getter.isAbstract) {
        var result = await getter.session?.getResolvedLibraryByElement(
          getter.library,
        );
        if (result is ResolvedLibraryResult) {
          var node = result.getFragmentDeclaration(getter.firstFragment)?.node;
          if (node case MethodDeclaration(
            body: ExpressionFunctionBody(
              expression: SimpleStringLiteral(:var value),
            ),
          )) {
            return value;
          }
        }
        break;
      }
      current = current.supertype?.element;
    }
    throw StateError(
      "${type.displayName}: declare `String get id => '...';` with a string "
      'literal',
    );
  }
}
