import 'package:material_ui/material_ui.dart';

import 'style.dart';

/// Schaltflächen unten in Dialogen: volle Breite, untereinander, die Hauptaktion oben.
/// „Abbrechen“ & Co. (TextButton) bekommen einen hellen Hintergrund wie die übrigen
/// Schaltflächen der App. Reihenfolge wie bisher übergeben – [Abbrechen, …, Hauptaktion].
class DialogActions extends StatelessWidget {
  const DialogActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final OutlinedBorder shape = k.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)) : const StadiumBorder();
    const size = Size.fromHeight(48);
    final theme = Theme.of(context);
    final buttons = children.reversed.toList();
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            backgroundColor: k.chip,
            foregroundColor: k.text,
            minimumSize: size,
            shape: k.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: k.border)) : StadiumBorder(side: BorderSide(color: k.border)),
            textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(minimumSize: size, shape: shape, textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: (theme.outlinedButtonTheme.style ?? const ButtonStyle()).merge(OutlinedButton.styleFrom(minimumSize: size, shape: shape)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < buttons.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            buttons[i],
          ],
        ],
      ),
    );
  }
}
