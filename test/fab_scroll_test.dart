import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:angaro/ui/kit.dart';

void main() {
  testWidgets('FabScrollState wird beim Scrollen nach unten schmal', (t) async {
    final fab = FabScrollState();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NotificationListener<ScrollNotification>(
          onNotification: fab.onScroll,
          child: RefreshIndicator(
            onRefresh: () async {},
            child: CustomScrollView(slivers: [
              SliverList(delegate: SliverChildBuilderDelegate((c, i) => SizedBox(height: 80, child: Text('$i')), childCount: 60)),
            ]),
          ),
        ),
      ),
    ));
    expect(fab.value, isFalse);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await t.pump();
    expect(fab.value, isTrue);
    await t.drag(find.byType(CustomScrollView), const Offset(0, 800));
    await t.pump();
    expect(fab.value, isFalse);
  });
}
