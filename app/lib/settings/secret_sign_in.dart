import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// Maakt van geplakte tekst een Atomic-secret, of geeft `null` als het er geen
/// is. Een mail- of notitie-app breekt een lange regel af of zet er
/// aanhalingstekens omheen; dat mag. Zo valt een halve of verkeerde sleutel op
/// voordat de app er een lokale store mee opent en gaat zoeken.
String? parseSecret(String pasted) {
  final compact = pasted.replaceAll(RegExp('[\\s\u200B-\u200D\u2060\uFEFF"\'`“”‘’]'), '');
  if (compact.isEmpty) return null;
  try {
    final json = jsonDecode(utf8.decode(_decode(compact)));
    if (json is! Map || json['subject'] is! String) return null;
    return _decode(json['privateKey'] as String).length == 32 ? compact : null;
  } catch (_) {
    return null;
  }
}

/// Base64 in beide alfabetten, met of zonder opvulling.
List<int> _decode(String s) => base64.decode(base64.normalize(s));

/// Vraagt om de geheime sleutel (de Atomic-secret). Geeft hem terug, of `null`
/// bij annuleren. Een ongeldige sleutel meldt het venster zelf.
Future<String?> askSecret(BuildContext context) =>
    showDialog<String>(context: context, builder: (_) => const _SecretDialog());

class _SecretDialog extends StatefulWidget {
  const _SecretDialog();

  @override
  State<_SecretDialog> createState() => _SecretDialogState();
}

class _SecretDialogState extends State<_SecretDialog> {
  final _field = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() {
    final secret = parseSecret(_field.text);
    if (secret == null) {
      setState(() => _error = 'Dit is geen hele geheime sleutel. Kopieer hem opnieuw.');
      return;
    }
    Navigator.of(context).pop(secret);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Inloggen met geheime sleutel'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text(
              'Kopieer je geheime sleutel (secret) op je andere apparaat via Instellingen, Atomic, '
              'en plak hem hier. Laat Babywatch daar open staan: je gezin komt rechtstreeks van dat apparaat.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _field,
              autofocus: true,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Geheime sleutel',
                errorText: _error,
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuleren')),
          FilledButton(onPressed: _submit, child: const Text('Inloggen')),
        ],
      );
}
