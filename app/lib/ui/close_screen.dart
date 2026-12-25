import 'package:material_ui/material_ui.dart';

/// Sluit het scherm of venster van [context], als dat nog bovenaan staat.
///
/// Voor sluiten na wachten (opslaan, versturen). Twee tikken vlak na elkaar
/// wachten allebei, en een gewone `pop` sloot dan ook het scherm eronder: bij
/// het hoofdscherm bleef er een leeg scherm over dat nergens op reageerde.
void closeScreen<T>(BuildContext context, [T? result]) {
  if (!context.mounted) return;
  if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop(result);
}
