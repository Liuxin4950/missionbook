import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/about_page.dart';
import 'package:mission_book/presentation/me/data_backup_page.dart';
import 'package:mission_book/presentation/me/privacy_policy_page.dart';

import '../../support/me_fakes.dart';

void main() {
  final pages = <String, Widget Function()>{
    '关于': () => const AboutPage(),
    '隐私政策': () => const PrivacyPolicyPage(),
    '数据备份': () => DataBackupPage(
      backup: TestBackup(),
      device: TestAppDevice(),
    ),
  };

  for (final entry in pages.entries) {
    testWidgets('${entry.key}页多尺寸与字号不溢出并铺满宽度', (tester) async {
      for (final width in [320.0, 390.0, 600.0, 840.0, 1200.0]) {
        for (final scale in [1.0, 2.0]) {
          tester.view.physicalSize = Size(width, 1000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 1000),
                  textScaler: TextScaler.linear(scale),
                ),
                child: entry.value(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: '${entry.key} 宽度 $width、字号 $scale 不应溢出',
          );
          await tester.pumpWidget(const SizedBox.shrink());
        }
      }

      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: entry.value()),
      );
      await tester.pumpAndSettle();
      final list = tester.getSize(find.byType(ListView).first);
      final expectedWidth = entry.key == '数据备份' ? 1160.0 : 760.0;
      expect(
        list.width,
        expectedWidth,
        reason: '${entry.key} 1440 宽应遵循对应设置容器限宽 $expectedWidth',
      );
      expect(tester.takeException(), isNull);
    });
  }
}