import 'package:flutter_test/flutter_test.dart';
import 'package:strata/auto_health.dart';

void main() {
  test('skips blocked batches and chooses the quickest working proxy',
      () async {
    final candidates = List.generate(72, (i) => 'node-$i');
    final checked = <String>[];
    final result = await findWorkingProxy(candidates, (tag) async {
      checked.add(tag);
      if (tag == 'node-61') return 650;
      if (tag == 'node-63') return 420;
      return null;
    });
    expect(result, (tag: 'node-63', delay: 420, index: 63));
    expect(checked.length, 64);
  });

  test('wraps the scan offset and respects the candidate cap', () async {
    final checked = <String>[];
    final result = await findWorkingProxy(
      ['a', 'b', 'c'],
      (tag) async {
        checked.add(tag);
        return tag == 'a' ? 100 : null;
      },
      start: 2,
      maxCandidates: 2,
      batchSize: 1,
    );
    expect(result, (tag: 'a', delay: 100, index: 0));
    expect(checked, ['c', 'a']);
  });
}
