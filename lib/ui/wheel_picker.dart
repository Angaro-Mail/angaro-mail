import 'package:flutter/cupertino.dart' show CupertinoPicker, FixedExtentScrollController;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import 'dialog_actions.dart';
import 'style.dart';

/// Drehrad (wie bei iOS) für Auswahl ohne Tastatur – Geburtstag, Uhrzeiten.
/// Mehrere Räder stehen nebeneinander in einem gemeinsamen Rahmen mit hervorgehobener Mitte.
class WheelColumn {
  const WheelColumn({required this.label, required this.items, required this.index, required this.onChanged, this.flex = 1, this.looping = false, this.controller});
  final String? label;
  final List<String> items;
  final int index;
  final ValueChanged<int> onChanged;
  final int flex;
  final bool looping;
  final FixedExtentScrollController? controller;
}

class WheelPicker extends StatelessWidget {
  const WheelPicker({super.key, required this.columns, this.height = 200});
  final List<WheelColumn> columns;
  final double height;

  static const itemExtent = 40.0;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    // eigene Schrift der App (sonst nähme das Rad die Systemschrift)
    final font = Theme.of(context).textTheme.bodyLarge?.fontFamily;
    final hasLabels = columns.any((c) => c.label != null);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (hasLabels)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            for (final c in columns)
              Expanded(flex: c.flex, child: Text(c.label ?? '', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: k.sub))),
          ]),
        ),
      Container(
        height: height,
        decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(16), border: Border.all(color: k.border)),
        clipBehavior: Clip.antiAlias,
        child: Stack(children: [
          // hervorgehobene Mitte
          Center(
            child: Container(
              height: itemExtent,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(color: k.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
            ),
          ),
          Row(children: [
            for (final c in columns)
              Expanded(
                flex: c.flex,
                child: CupertinoPicker(
                  scrollController: c.controller ?? FixedExtentScrollController(initialItem: c.index),
                  itemExtent: itemExtent,
                  looping: c.looping,
                  diameterRatio: 1.6,
                  squeeze: 1.05,
                  selectionOverlay: const SizedBox.shrink(),
                  backgroundColor: Colors.transparent,
                  onSelectedItemChanged: (i) {
                    HapticFeedback.selectionClick();
                    c.onChanged(i);
                  },
                  children: [
                    for (var i = 0; i < c.items.length; i++)
                      Center(
                        child: Text(c.items[i],
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            softWrap: false,
                            style: TextStyle(fontFamily: font, fontSize: 18, color: i == c.index ? k.accent : k.text, fontWeight: i == c.index ? FontWeight.w700 : FontWeight.w500)),
                      ),
                  ],
                ),
              ),
          ]),
        ]),
      ),
    ]);
  }
}

/// Uhrzeit mit zwei Drehrädern (Stunden, Minuten) – Ersatz für den runden Zeitwähler
Future<TimeOfDay?> showWheelTimePicker(BuildContext context, {required TimeOfDay initial, String? title}) =>
    showDialog<TimeOfDay>(context: context, builder: (_) => _TimeDialog(initial: initial, title: title));

class _TimeDialog extends StatefulWidget {
  const _TimeDialog({required this.initial, this.title});
  final TimeOfDay initial;
  final String? title;

  @override
  State<_TimeDialog> createState() => _TimeDialogState();
}

class _TimeDialogState extends State<_TimeDialog> {
  late int _h = widget.initial.hour;
  late int _m = widget.initial.minute;
  late final _hc = FixedExtentScrollController(initialItem: _h);
  late final _mc = FixedExtentScrollController(initialItem: _m);

  @override
  void dispose() {
    _hc.dispose();
    _mc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String two(int n) => n.toString().padLeft(2, '0');
    return AlertDialog(actionsAlignment: MainAxisAlignment.center,
      constraints: const BoxConstraints(maxWidth: 300),
      title: Text(textAlign: TextAlign.center, widget.title ?? tr('Uhrzeit')),
      // schmal: Stunden und Minuten nah beieinander
      content: Center(
        heightFactor: 1,
        child: SizedBox(
          width: 170,
          child: WheelPicker(columns: [
            WheelColumn(label: tr('Std.'), items: [for (var h = 0; h < 24; h++) two(h)], index: _h, looping: true, controller: _hc, onChanged: (i) => setState(() => _h = i)),
            WheelColumn(label: tr('Min.'), items: [for (var m = 0; m < 60; m++) two(m)], index: _m, looping: true, controller: _mc, onChanged: (i) => setState(() => _m = i)),
          ]),
        ),
      ),
      actions: [DialogActions(children: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
        FilledButton(onPressed: () => Navigator.pop(context, TimeOfDay(hour: _h, minute: _m)), child: Text(tr('Übernehmen'))),
      ])],
    );
  }
}
