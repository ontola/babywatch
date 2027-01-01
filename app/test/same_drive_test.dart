import 'package:babywatch/atomic/same_drive.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dezelfde drive in een andere schrijfwijze of met een hint', () {
    expect(sameDrive('did:ad:abc', 'atomic:abc'), isTrue);
    expect(sameDrive('atomic:abc?drive=x', 'atomic:abc'), isTrue);
  });

  test('een andere drive is een ander gezin', () {
    expect(sameDrive('atomic:abc', 'atomic:abd'), isFalse);
    expect(sameDrive('atomic:abc', 'atomic:ABC'), isFalse);
  });
}
