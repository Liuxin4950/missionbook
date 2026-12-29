import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/presentation/me/planning_backup_card.dart';

import '../../support/me_fakes.dart';

class _Backup extends Fake implements PlanningLibraryBackup {
  PlanningBackupOptions? requested;

  @override
  Future<int> estimate(PlanningBackupOptions options) async {
    requested = options;
    return 1024;
  }
}

void main() {
  testWidgets('窄屏资料库备份选项整行可点，标题保留边距，导出前可取消', (tester) async {
    final backup = _Backup();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: PlanningBackupCard(backup: backup, device: TestAppDevice()),
          ),
        ),
      ),
    );
    for (final label in ['带上原件', '带上解析结果']) {
      final tile = find.widgetWithText(CheckboxListTile, label);
      final row = tester.getRect(tile);
      expect(
        tester.getTopLeft(find.text(label)).dx - row.left,
        greaterThanOrEqualTo(AppMetrics.rowHorizontalInset),
      );
      expect(row.height, greaterThanOrEqualTo(AppMetrics.touchTargetMin));
      await tester.tapAt(Offset(row.left + 4, row.center.dy));
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(tile).value, isFalse);
    }
    await tester.tap(find.text('导出资料库'));
    // 确认框背后仍有不确定进度条，等弹窗入场即可。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(backup.requested, (originals: false, results: false));
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('取消')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
