/// Searches for names in the plain-text output of a CLI.
extension WordSearch on String {
  /// Whether [word] appears whole: with no letter, digit, `_`, `-`, `.` or `/`
  /// stuck before or after it, so that a piece of a URL does not count.
  bool containsWord(String word) => RegExp(
    '(^|[^A-Za-z0-9_./-])${RegExp.escape(word)}(\$|[^A-Za-z0-9_./-])',
    multiLine: true,
  ).hasMatch(this);
}
