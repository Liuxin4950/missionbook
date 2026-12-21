import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_display_widgets.dart';

void main() {
  for (final reverse in [false, true]) {
    testWidgets('真实拖动阅读历史时持续输出不抢滚动，reverse=$reverse', (tester) async {
      var count = 30;
      final scroll = AssistantOutputScroll(() {}, reverse: reverse);
      addTearDown(scroll.dispose);
      late StateSetter rebuild;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                height: 240,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    rebuild = setState;
                    return NotificationListener<UserScrollNotification>(
                      onNotification: scroll.userScrolled,
                      child: ListView.builder(
                        controller: scroll,
                        reverse: reverse,
                        itemExtent: 60,
                        itemCount: count,
                        itemBuilder: (_, index) => Text('消息 $index'),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      scroll.follow();
      await tester.pumpAndSettle();
      final latest = scroll.offset;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      await gesture.moveBy(const Offset(0, 32));
      await tester.pump();
      await gesture.moveBy(const Offset(0, 90));
      await tester.pump();
      final readingOffset = scroll.offset;
      expect((readingOffset - latest).abs(), greaterThan(24));
      for (var i = 0; i < 5; i++) {
        rebuild(() => count++);
        scroll.output(changed: true);
        await tester.pump(const Duration(milliseconds: 20));
        expect(scroll.offset, closeTo(readingOffset, 0.1));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      final restingOffset = scroll.offset;
      rebuild(() => count++);
      scroll.output(changed: true);
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(restingOffset, 0.1));
      expect(scroll.showJump, isTrue);

      // 向最新方向移动一小段还没到末尾时，也保持阅读位置。
      await tester.drag(find.byType(ListView), const Offset(0, -36));
      await tester.pumpAndSettle();
      final partialReturn = scroll.offset;
      rebuild(() => count++);
      scroll.output(changed: true);
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(partialReturn, 0.1));
      expect(scroll.showJump, isTrue);

      scroll.follow();
      await tester.pumpAndSettle();
      rebuild(() => count++);
      scroll.output(changed: true);
      await tester.pumpAndSettle();
      expect(
        scroll.offset,
        reverse
            ? scroll.position.minScrollExtent
            : scroll.position.maxScrollExtent,
      );
      expect(scroll.showJump, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('滚轮只离开末尾少量距离也暂停跟随，滚回末尾后恢复', (tester) async {
    var count = 30;
    late StateSetter rebuild;
    final scroll = AssistantOutputScroll(() {});
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (_, setState) {
            rebuild = setState;
            return NotificationListener<UserScrollNotification>(
              onNotification: scroll.userScrolled,
              child: ListView.builder(
                controller: scroll,
                itemExtent: 60,
                itemCount: count,
                itemBuilder: (_, index) => Text('消息 $index'),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    scroll.follow();
    await tester.pumpAndSettle();
    final latest = scroll.offset;
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    final center = tester.getCenter(find.byType(ListView));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -12)));
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(latest - 12, 0.1));
    rebuild(() => count++);
    scroll.output(changed: true);
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(latest - 12, 0.1));
    expect(scroll.showJump, isTrue);

    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 500)));
    await tester.pumpAndSettle();
    rebuild(() => count++);
    scroll.output(changed: true);
    await tester.pumpAndSettle();
    expect(scroll.offset, scroll.position.maxScrollExtent);
    expect(scroll.showJump, isFalse);
  });
}
