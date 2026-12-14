import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/backup/backup_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/backup/backup_manifest.dart';
import 'package:mission_book/presentation/me/backup_restore_card.dart';
import 'package:mission_book/presentation/me/restore_scope_page.dart'
    show developmentArchiveNotice;

/// 页面只依赖契约接口；用固定预览驱动校验、勾选与恢复调用。
class _FakeRestorer implements BackupRestorer {
  _FakeRestorer(this.preview, {this.failure});

  final RestorePreview preview;
  final Object? failure;
  int prepareCalls = 0;
  int restoreCalls = 0;
  Set<BackupSection>? restoredWith;

  @override
  Future<RestorePreview> prepareRestore(Uint8List bytes) async {
    prepareCalls++;
    if (failure != null) throw failure!;
    return preview;
  }

  @override
  Future<BackupRestoreResult> restore(
    RestorePreview preview,
    Set<BackupSection> selection,
  ) async {
    restoreCalls++;
    restoredWith = {...selection};
    return const BackupRestoreResult(<String, int>{}, 0);
  }
}

/// 可替换分区由备份内容推导：业务与助手会话可替换，开发会话只归档。
RestorePreview _v3Preview() => RestorePreview(
  exportedAt: DateTime.utc(2026, 12, 8),
  formatVersion: 3,
  sections: [
    BackupSectionInfo(
      section: BackupSection.business,
      entry: 'database.json',
      rows: const {'missions': 2},
      bytes: 2048,
    ),
    BackupSectionInfo(
      section: BackupSection.assistant,
      entry: 'database.json',
      rows: const {'assistant_sessions': 3},
      bytes: 4096,
    ),
    BackupSectionInfo(
      section: BackupSection.developmentSessions,
      entry: 'development/manifest.json',
      bytes: 1024,
      sessions: 1,
    ),
  ],
  rows: const {'missions': 2},
  currentRows: const {'missions': 1},
  attachmentCount: 1,
  attachmentBytes: 1024,
  developmentSessionCount: 1,
  developmentArchiveBytes: 1024,
  warnings: const ['附件 1 个缺失'],
);


Future<void> _mount(
  WidgetTester tester,
  BackupRestorer restorer, {
  Future<Uint8List?> Function()? pick,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(1)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: BackupRestoreCard(
            restorer: restorer,
            selectBackup:
                pick ?? () async => Uint8List.fromList(const [1, 2, 3]),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('校验后展示三组分区，确认只传入选中分区与仅归档', (tester) async {
    final restorer = _FakeRestorer(_v3Preview());
    await _mount(tester, restorer);
    await tester.ensureVisible(find.byKey(const Key('backup-select-import')));
    await tester.tap(find.byKey(const Key('backup-select-import')));
    await tester.pumpAndSettle();

    expect(restorer.prepareCalls, 1);
    expect(find.textContaining('备份格式：v3 分区备份'), findsOneWidget);
    expect(find.textContaining('将替换：'), findsOneWidget);
    expect(find.textContaining('将保留：'), findsOneWidget);
    expect(find.textContaining('仅归档：'), findsOneWidget);
    expect(find.text(developmentArchiveNotice), findsOneWidget);
    expect(find.text('替换选中分区并恢复'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('backup-confirm-import')));
    await tester.tap(find.byKey(const Key('backup-confirm-import')));
    await tester.pumpAndSettle();
    expect(find.text('用所选分区替换当前数据？'), findsOneWidget);
    await tester.tap(find.text('替换并恢复'));
    await tester.pumpAndSettle();

    expect(restorer.restoreCalls, 1);
    // 只提交可替换分区：开发会话归档不进恢复，避免误以为会注入开发环境。
    expect(restorer.restoredWith, {
      BackupSection.business,
      BackupSection.assistant,
    });
    expect(find.text('备份已恢复'), findsOneWidget);
  });


  testWidgets('损坏备份只显示校验原因，不提供恢复入口', (tester) async {
    final restorer = _FakeRestorer(
      _v3Preview(),
      failure: const FormatException('缺少备份清单或数据库'),
    );
    await _mount(tester, restorer);
    await tester.tap(find.byKey(const Key('backup-select-import')));
    await tester.pumpAndSettle();

    expect(find.text('缺少备份清单或数据库'), findsOneWidget);
    expect(find.byKey(const Key('backup-confirm-import')), findsNothing);
    expect(restorer.restoreCalls, 0);
  });

  testWidgets('取消选择不请求校验', (tester) async {
    final restorer = _FakeRestorer(_v3Preview());
    await _mount(tester, restorer, pick: () async => null);
    await tester.tap(find.byKey(const Key('backup-select-import')));
    await tester.pumpAndSettle();

    expect(find.text('已取消选择'), findsOneWidget);
    expect(restorer.prepareCalls, 0);
  });
}