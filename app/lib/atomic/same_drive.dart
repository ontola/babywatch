/// Wijzen twee adressen naar dezelfde drive? `did:ad:` en `atomic:` zijn twee
/// schrijfwijzen van hetzelfde, en achter een `?` staat alleen een hint waar
/// de drive te vinden is.
bool sameDrive(String a, String b) => _bare(a) == _bare(b);

String _bare(String s) => s.split('?').first.replaceFirst(RegExp(r'^(did:ad:|atomic:)'), '');
