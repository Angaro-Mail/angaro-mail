// Rand für Fenster und Blätter im Angaro-Stil: runde Ecken + Farbstreifen oben (Pink → Akzent),
// wie die Fenster im Webmailer und die Anmeldeseiten. Über das Theme für alle Dialoge und Bottom Sheets.
import 'package:material_ui/material_ui.dart';

class StripeBorder extends RoundedRectangleBorder {
  const StripeBorder({super.borderRadius, super.side, required this.from, required this.to, this.height = 5});

  final Color from, to;
  final double height;

  @override
  StripeBorder copyWith({BorderSide? side, BorderRadiusGeometry? borderRadius}) =>
      StripeBorder(side: side ?? this.side, borderRadius: borderRadius ?? this.borderRadius, from: from, to: to, height: height);

  @override
  StripeBorder scale(double t) => StripeBorder(side: side.scale(t), borderRadius: borderRadius * t, from: from, to: to, height: height * t);

  // keine Mischformen beim Animieren – der Streifen bleibt
  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => this;
  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => this;

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    canvas.save();
    canvas.clipRRect(borderRadius.resolve(textDirection).toRRect(rect));
    canvas.drawRect(
      Rect.fromLTWH(rect.left, rect.top, rect.width, height),
      Paint()..shader = LinearGradient(colors: [from, to]).createShader(Rect.fromLTWH(rect.left, rect.top, rect.width, height)),
    );
    canvas.restore();
    super.paint(canvas, rect, textDirection: textDirection);
  }

  @override
  bool operator ==(Object other) => other is StripeBorder && super == other && other.from == from && other.to == to && other.height == height;

  @override
  int get hashCode => Object.hash(super.hashCode, from, to, height);
}
