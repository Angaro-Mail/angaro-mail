import 'package:angaro/ui/soft_edge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Schattenlinie oben erscheint erst beim Scrollen', (t) async {
    final c = ScrollController();
    await t.pumpWidget(MaterialApp(
      scrollBehavior: const AngaroScrollBehavior(),
      home: ListView.builder(controller: c, itemCount: 100, itemBuilder: (_, i) => SizedBox(height: 50, child: Text('$i'))),
    ));
    double opacity() => t.widget<AnimatedOpacity>(find.descendant(of: find.byType(ScrollTopShadow), matching: find.byType(AnimatedOpacity))).opacity;
    expect(opacity(), 0);
    c.jumpTo(200);
    await t.pump();
    expect(opacity(), 1);
    c.jumpTo(0);
    await t.pump();
    expect(opacity(), 0);
  });
}
