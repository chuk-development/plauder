import 'package:flutter_test/flutter_test.dart';
import 'package:plauder/ui/diff.dart';

void main() {
  test('word diff marks removed and added words', () {
    final d = wordDiff('du hat recht', 'du hast recht');
    expect(d.where((t) => t.op == DiffOp.delete).single.text, 'hat');
    expect(d.where((t) => t.op == DiffOp.insert).single.text, 'hast');
  });
}
