import 'dart:io';

/// Asks the user before an action that replaces something existing.
abstract interface class Confirmer {
  /// `true` if the action may go ahead. With no one to ask, it is `false`.
  bool confirm(String question);
}

/// Never allows: the default for whoever has no one to ask.
final class DenyingConfirmer implements Confirmer {
  const new();

  @override
  bool confirm(String question) => false;
}

/// Asks in the terminal; with [assumeYes] (`--yes`) it answers yes without
/// asking.
final class TerminalConfirmer implements Confirmer {
  new({required this.assumeYes});

  final bool assumeYes;

  @override
  bool confirm(String question) {
    if (assumeYes) return true;
    if (!stdin.hasTerminal) return false;
    stdout.write('$question [y/N] ');
    var answer = stdin.readLineSync()?.trim().toLowerCase() ?? '';
    return answer == 'y' || answer == 'yes';
  }
}
