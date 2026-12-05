import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:angaro_core/angaro_core.dart';

import 'style.dart';
import '../l10n/tr.dart';

/// Großes, zentriertes PIN-Feld (Tresor, App-Sperre) – wie im Webmailer.
class PinField extends StatelessWidget {
  const PinField({super.key, required this.controller, required this.hint, this.autofocus = false, this.onDone});

  final TextEditingController controller;
  final String hint;
  final bool autofocus;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    OutlineInputBorder border(Color c, [double w = 1]) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: w));
    return TextField(
      controller: controller,
      autofocus: autofocus,
      obscureText: true,
      obscuringCharacter: '●',
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      maxLength: 8,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 24, letterSpacing: 10, fontWeight: FontWeight.w700),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(fontSize: 14.5, letterSpacing: 0, fontWeight: FontWeight.w400, color: k.sub),
        counterText: '',
        filled: true,
        fillColor: k.chip,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: border(k.border),
        enabledBorder: border(k.border),
        focusedBorder: border(k.accent, 1.6),
      ),
      onSubmitted: (_) => onDone?.call(),
    );
  }
}

/// Schüttelt den Inhalt kurz, wenn sich [trigger] ändert (falsche PIN).
class Shake extends StatelessWidget {
  const Shake({super.key, required this.trigger, required this.child});

  final int trigger;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        key: ValueKey(trigger),
        tween: Tween(begin: trigger == 0 ? 1 : 0, end: 1),
        duration: const Duration(milliseconds: 420),
        builder: (context, t, child) =>
            Transform.translate(offset: Offset(math.sin(t * math.pi * 6) * 8 * (1 - t), 0), child: child),
        child: child,
      );
}

/// Schmales PIN-Fenster: Symbol im Kreis, Titel, Hinweis, große PIN-Felder.
/// [create]: festlegen mit Wiederholung. [check]: vorhandene PIN prüfen. Liefert die PIN oder null.
Future<String?> showPinDialog(
  BuildContext context, {
  required String title,
  String? text,
  required String hint,
  required String button,
  bool create = false,
  bool Function(String pin)? check,
  IconData icon = Icons.lock_outline_rounded,
}) {
  final a = TextEditingController(), b = TextEditingController();
  String? error;
  var shakes = 0;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        void fail(String e) {
          HapticFeedback.heavyImpact();
          set(() {
            error = e;
            shakes++;
          });
        }

        void submit() {
          if (!VaultPin.valid(a.text)) return fail(tr('Bitte 4 bis 8 Ziffern.'));
          if (create && a.text != b.text) {
            b.clear();
            return fail(tr('Die PINs stimmen nicht überein.'));
          }
          if (check != null && !check(a.text)) {
            a.clear();
            return fail(tr('Falsche PIN'));
          }
          Navigator.pop(ctx, a.text);
        }

        final k = AngaroColors.of(ctx);
        return Dialog(
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 26, 24, 18),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(color: k.accent.withValues(alpha: .15), shape: BoxShape.circle),
                    child: Icon(icon, color: k.accent, size: 28),
                  ),
                ),
                const SizedBox(height: 14),
                Text(title, textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.headlineSmall),
                if (text != null) ...[
                  const SizedBox(height: 8),
                  Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.45, color: k.sub)),
                ],
                const SizedBox(height: 18),
                Shake(
                  trigger: shakes,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    PinField(controller: a, hint: hint, autofocus: true, onDone: create ? null : submit),
                    if (create) ...[
                      const SizedBox(height: 10),
                      PinField(controller: b, hint: tr('PIN wiederholen'), onDone: submit),
                    ],
                  ]),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  child: error == null
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFFB4412B), fontWeight: FontWeight.w600)),
                        ),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: submit,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: Text(button),
                ),
                const SizedBox(height: 4),
                TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
              ]),
            ),
          ),
        );
      },
    ),
  );
}
