import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/backup/backup_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/backup/backup_manifest.dart';
import 'package:mission_book/presentation/me/restore_scope_page.dart';

/// 可替换分区由备份内容推导；开发会话归档只归档，不进可替换集合。
RestorePreview _preview() => RestorePreview(
  exportedAt: DateTime.utc(2026, 12, 8),
  formatVersion: 3,
  sections: [
    BackupSectionInfo(
      section: BackupSection.business,
      entry: 'database.json',
      rows: const {'missions': 3},
      bytes: 3072,
    ),
    BackupSectionInfo(
      section: BackupSection.assistant,
      entry: 'database.json',
      rows: const {'assistant_sessions': 2},
      bytes: 1024,
    ),
    BackupSectionInfo(
      section: BackupSection.developmentSessions,
      entry: 'development/manifest.json',
      bytes: 2048,
      sessions: 2,
    ),
  ],
  rows: const {'missions': 3},
  currentRows: const {'missions': 1},
  attachmentCount: 0,
  attachmentBytes: 0,
  developmentSessionCount: 2,
  developmentArchiveBytes: 2048,
  warnings: const [],
);

Future<void> _open(
  WidgetTester tester,
  RestorePreview preview, {
  Set<BackupSection>? initial,
  void Function(Set<BackupSection>?)? onResult,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (context) => TextButton(
              key: const Key('open-scope'),
              onPressed: () => Navigator.of(context)
                  .push<Set<BackupSection>>(
                    MaterialPageRoute(
                      builder: (_) =>
                          RestoreScopePage(preview: preview, initial: initial),
                    ),
                  )
                  .then(onResult ?? (_) {}),
              child: const Text('打开分区选择'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('open-scope')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('展示三组分区，取消最后一个可替换分区后禁止提交', (tester) async {
    Set<BackupSection>? result;
    await _open(
      tester,
      _preview(),
      initial: const {BackupSection.business},
      onResult: (value) => result = value,
    );

    expect(find.text('将替换'), findsOneWidget);
    expect(find.text('将保留'), findsOneWidget);
    expect(find.text('仅归档'), findsOneWidget);
    expect(find.text(developmentArchiveNotice), findsOneWidget);
    expect(find.textContaining('备份 3 行 · 当前 1 行'), findsOneWidget);
    expect(find.byKey(const Key('restore-scope-business')), findsOneWidget);
    expect(find.byKey(const Key('restore-scope-assistant')), findsOneWidget);
    // 开发会话归档只写入归档目录，不提供替换开关。
    expect(
      find.byKey(const Key('restore-scope-developmentSessions')),
      findsNothing,
    );

    await tester.ensureVisible(
      find.byKey(const Key('restore-scope-business')),
    );
    await tester.tap(find.byKey(const Key('restore-scope-business')));
    await tester.pumpAndSettle();

    final disabled = tester.widget<FilledButton>(
      find.byKey(const Key('restore-scope-confirm')),
    );
    expect(disabled.onPressed, isNull);
    expect(result, isNull);

    await tester.tap(find.byKey(const Key('restore-scope-business')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('restore-scope-confirm')));
    final enabled = tester.widget<FilledButton>(
      find.byKey(const Key('restore-scope-confirm')),
    );
    expect(enabled.onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('restore-scope-confirm')));
    await tester.pumpAndSettle();

    expect(result, {BackupSection.business});
  });


  testWidgets('大字号与深色模式下三组说明可滚动且不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: RestoreScopePage(preview: _preview()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('将替换'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text(developmentArchiveNotice),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(developmentArchiveNotice), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}