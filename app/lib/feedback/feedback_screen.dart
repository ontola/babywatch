import 'package:material_ui/material_ui.dart';

import '../ui/close_screen.dart';
import '../ui/theme.dart';
import 'reporter.dart';

/// Vrije tekst naar de makers, met zichtbaar wat er nog meer meegaat.
class FeedbackScreen extends StatefulWidget {
  FeedbackScreen({super.key, required this.from, Reporter? reporter}) : reporter = reporter ?? Reporter.instance;

  /// Naam van het scherm waar de knop zat.
  final String from;
  final Reporter reporter;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  final _message = TextEditingController();
  final _contact = TextEditingController();
  late final _context = widget.reporter.context();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.reporter.sendFeedback(
        message: _message.text,
        contact: _contact.text,
        screen: widget.from,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = 'Versturen lukte niet. Controleer je internet en probeer het nog eens.';
      });
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    closeScreen<void>(context);
    messenger?.showSnackBar(const SnackBar(content: Text('Verstuurd. Dank je wel!')));
  }

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(color: BabyColors.muted, fontSize: 13, height: 1.5);
    final errorId = widget.reporter.lastErrorId;
    return Scaffold(
      appBar: AppBar(title: const Text('Feedback')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Werkt er iets niet, of mis je iets? Schrijf het hier. '
            'Zet er liever geen namen of gegevens van je baby in.'),
        const SizedBox(height: 16),
        TextField(
          controller: _message,
          autofocus: true,
          minLines: 5,
          maxLines: 12,
          maxLength: 4000,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
              labelText: 'Je bericht', alignLabelWithHint: true, border: OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _contact,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: const InputDecoration(
              labelText: 'E-mailadres (hoeft niet)',
              helperText: 'Alleen als je antwoord wilt',
              border: OutlineInputBorder()),
        ),
        const SizedBox(height: 16),
        FutureBuilder(
          future: _context,
          builder: (context, snap) => Text(
            [
              'Dit gaat mee met je bericht:',
              'Scherm: ${widget.from}',
              if (snap.data case final c?) ...['Versie: ${c.versionLabel}', 'Systeem: ${c.platformLabel}'],
              if (errorId != null) 'Foutmelding: ${errorId.substring(0, 8)}',
              'Verder niets: geen logboek, camerabeeld of namen.',
            ].join('\n'),
            style: small,
          ),
        ),
        const SizedBox(height: 16),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!)),
        ListenableBuilder(
          listenable: _message,
          builder: (context, _) => FilledButton.icon(
            onPressed: _sending || _message.text.trim().isEmpty ? null : _send,
            icon: const Icon(Icons.send_outlined),
            label: Text(_sending ? 'Versturen...' : 'Versturen'),
          ),
        ),
      ]),
    );
  }
}

/// Schakelaar voor automatische foutmeldingen. Staat uit tot je hem aanzet.
class CrashReportsSwitch extends StatefulWidget {
  CrashReportsSwitch({super.key, Reporter? reporter}) : reporter = reporter ?? Reporter.instance;

  final Reporter reporter;

  @override
  State<CrashReportsSwitch> createState() => _CrashReportsSwitchState();
}

class _CrashReportsSwitchState extends State<CrashReportsSwitch> {
  @override
  Widget build(BuildContext context) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        secondary: const Icon(Icons.bug_report_outlined),
        title: const Text('Fouten automatisch melden'),
        subtitle: const Text('Stuurt het soort fout, de plek in de code, de versie en het systeem. '
            'Nooit iets uit het logboek, de camera of je gezin.'),
        value: widget.reporter.crashReports,
        onChanged: (on) async {
          await widget.reporter.setCrashReports(on);
          if (mounted) setState(() {});
        },
      );
}
