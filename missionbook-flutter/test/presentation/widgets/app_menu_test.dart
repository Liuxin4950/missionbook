import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/widgets/app_menu.dart';

void main() {
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets('窄屏操作菜单按平台定位、取消及返回唯一选择 $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        tester.view.physicalSize = const Size(320, 620);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final values = <int?>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Align(
                alignment: Alignment.topRight,
                child: Builder(
                  builder: (anchor) => IconButton(
                    tooltip: '更多',
                    icon: const Icon(Icons.more_horiz),
                    onPressed: () async {
                      values.add(
                        await showAppActions(anchor, const [
                          AppMenuAction(
                            1,
                            '下载为 Markdown (.md)',
                            Icons.download_outlined,
                          ),
                          AppMenuAction(
                            2,
                            '从这里分支',
                            Icons.call_split,
                            subtitle: '保留原会话',
                          ),
                        ]),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        final trigger = find.byTooltip('更多');
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        if (platform == TargetPlatform.windows) {
          expect(find.byType(BottomSheet), findsNothing);
          expect(tester.getTopLeft(find.text('从这里分支')).dy, lessThan(200));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          expect(find.byType(BottomSheet), findsOneWidget);
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        expect(values, [null]);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        await tester.tap(find.text('从这里分支'));
        await tester.pumpAndSettle();
        expect(values, [null, 2]);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
