import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_display_widgets.dart';

void main() {
  testWidgets('从最新位置向上读消息时，流式更新停止自动拉回末尾', (tester) async {
    var changes = 0;
    final scroll = AssistantOutputScroll(() => changes++);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 200,
          child: ListView(
            controller: scroll,
            children: [
              for (var index = 0; index < 30; index++) Text('消息 $index'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();

    final context = tester.element(find.byType(ListView));
    scroll.userScrolled(
      UserScrollNotification(
        context: context,
        metrics: scroll.position,
        direction: ScrollDirection.reverse,
      ),
    );
    final latestOffset = scroll.offset;
    scroll.output(changed: true);
    await tester.pump();

    expect(scroll.showJump, isTrue);
    expect(scroll.offset, latestOffset);
    expect(changes, greaterThan(0));
  });
}
