import 'package:plugin_builder/src/marketplace/marketplace_client.dart';
import 'package:test/test.dart';

void main() {
  const synced = Synced('s');
  const skipped = Skipped('i');
  const manual = ManualRequired('m');
  const failed = Failed('f');
  const partial = Partial('p');

  group('andThen', () {
    for (var (first, second, expected) in [
      (synced, synced, isA<Synced>()),
      (synced, skipped, isA<Partial>()),
      (skipped, synced, isA<Partial>()),
      (skipped, skipped, isA<Skipped>()),
      (partial, synced, isA<Partial>()),
      (partial, skipped, isA<Partial>()),
      (partial, manual, isA<ManualRequired>()),
      (partial, failed, isA<Failed>()),
      (skipped, manual, isA<ManualRequired>()),
      (manual, skipped, isA<ManualRequired>()),
      (manual, failed, isA<Failed>()),
      (failed, synced, isA<Failed>()),
    ]) {
      test('${first.message} followed by ${second.message}', () {
        var result = first.andThen(second);

        expect(result, expected);
        expect(result.message, '${first.message}; ${second.message}');
      });
    }

    test('without a next one, it is the same result', () {
      expect(synced.andThen(null), same(synced));
    });
  });

  group('label', () {
    for (var (result, apply, label) in [
      (synced, true, 'ok'),
      (synced, false, 'simulated'),
      (skipped, false, 'skipped'),
      (partial, true, 'partial'),
      (failed, false, 'FAILED'),
      (manual, false, 'manual'),
    ]) {
      test('${result.message} with apply $apply is $label', () {
        expect(result.label(apply: apply), label);
      });
    }
  });
}
