---
name: split-into-named-functions
description: "Use whenever you write or change a function or method in any language and its body grows past one job: many statements in a row, several steps or branches, or a block that needs a comment to say what it does. Splits it into small named functions that each do one part of the job, so the parent reads as a list of steps and repeated code is shared. Also use when a reviewer flags a long method or duplicated blocks. For where a new Dart helper lives, use `design-dart-class`; for moving code between files or layers, use `restructure-code`."
---

## Splitting into named functions

A function does one job, and its body reads as the steps of that job. When a body does several jobs, name each part and call it from a short parent.

This follows the single-responsibility principle and the Clean Code guidance that very large methods tend to hide responsibilities and make the code harder to understand. There is no fixed line-count threshold; use size as a signal to assess clarity and cohesion.

### When to split

Split when any of these is true for code you are writing or changing:

- The body has several distinct steps (validate, load, transform, save, notify) in one run of statements.
- A block needs a comment to say *what* it does (the name replaces the comment; `comment-code` still covers *why*).
- The same or nearly the same statements appear twice, or a second caller needs part of the body.
- The body mixes levels: high-level flow next to string building, index math or parsing.
- Nesting is deeper than two levels, or a branch holds more than a few lines.
- A change adds a step to a method that already does several things: extract the new step into its own function instead of growing the method body.

Don't split when the body is already one short job, when a part would be called once and its name only repeats its single line, or when the pieces share so much local state that each would need a long parameter list (reshape the data first, or leave it).

### How

1. **Name the steps** in plain words before touching code: "validate input, build the query, run it, map rows". Each step that holds more than a couple of statements becomes a function.
2. **Name by what the part does**, as a verb phrase (`buildQuery`, `mapRows`), never `part1` or `doRest`. If you can't name it without "and", it is two parts.
3. **One level of abstraction per function.** The parent only calls the parts, in order; details live in the parts.
4. **Keep parts pure where possible**: inputs in, result out, with side effects (I/O, state changes) left in the parent or in one clearly named part. This keeps them testable.
5. **Pass only what a part needs**, not the whole object. Return a value instead of mutating a passed-in one.
6. **Reuse before you add.** If a part matches code that already exists, call that and migrate the duplicate; don't write a second copy. Look for existing helpers first (`review-duplicate-code` describes semantic duplicates).
7. **Keep the public surface small**: parts are private unless callers outside need them. A part that is useful elsewhere may be shared, but only when a second caller exists now.
8. **Placement.** Parts live next to the code that uses them (private methods of the same class). In Dart never add a top-level function; follow `design-dart-class` ("Namespacing helpers"). Class layout follows `edit-dart-class`, and a project's own conventions win (`resolve-project-conventions`).

For example, `setTodosPedidosSincronizar` can coordinate adding the orders, confirming orders that have not been calculated, and validating, delegating each operation to its own method.

### Existing code

Apply this to code you are writing, or to a function you are already changing for the task. Don't split untouched long functions as a drive-by: that is an unrelated change (`preserve-existing-code`, `minimum-viable-change`). If you notice one, mention it and ask. When the user asks for the split itself, it is a behavior-preserving refactor: tests green first, then split, then tests again (`restructure-code`).

If splitting requires a new public API, component, or architectural change beyond the task, ask the user before expanding the scope.

### Check

- The parent reads as a list of steps and fits on one screen.
- Each part has one reason to change and a name that says what it does.
- Behavior is unchanged; existing tests still pass, and new parts with their own logic get tests (`write-dart-tests`).
- No part is only a one-line wrapper that adds a name nobody needed.

When reviewing, consider only functions or methods added or changed in the target. Flag mixed responsibilities when they make the flow harder to understand or change; do not treat length alone or style preference as a defect.

### Example

Before: one 40-line `save()` that validates, normalizes the name, builds the record, writes it and shows a message.

After:

```dart
Future<void> save() async {
  final error = _validate();
  if (error != null) return _showError(error);
  final record = _buildRecord();
  await _repository.write(record);
  _showSaved();
}
```

`save()` now reads as five steps; `_validate` and `_buildRecord` are pure and tested alone, and `_normalizeName`, used by both `_buildRecord` and the rename flow, exists once.
