import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/sync_model_config_card.dart';

void main() {
  testWidgets('模型密钥上传需显式确认，取消不会启用', (tester) async {
    final toggles = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SyncModelConfigCard(
            enabled: false,
            busy: false,
            available: true,
            conflict: false,
            onSetEnabled: (value) async => toggles.add(value),
            onSync: () async {},
            onResolve: (_) async {},
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('model-sync-switch')));
    await tester.pumpAndSettle();
    expect(find.textContaining('未使用端到端加密'), findsWidgets);
    expect(find.textContaining('API 密钥'), findsWidgets);
    expect(toggles, isEmpty);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(toggles, isEmpty);

    await tester.tap(find.byKey(const Key('model-sync-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('model-sync-confirm-toggle')));
    await tester.pumpAndSettle();
    expect(toggles, [true]);
  });

  testWidgets('冲突替换须确认，关闭说明账号级删除', (tester) async {
    final toggles = <bool>[];
    final resolutions = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SyncModelConfigCard(
              enabled: true,
              busy: false,
              available: true,
              conflict: true,
              onSetEnabled: (value) async => toggles.add(value),
              onSync: () async {},
              onResolve: (value) async => resolutions.add(value),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('model-sync-use-remote')));
    await tester.pumpAndSettle();
    expect(find.textContaining('替换本机配置'), findsOneWidget);
    expect(resolutions, isEmpty);
    await tester.tap(find.byKey(const Key('model-sync-confirm-resolution')));
    await tester.pumpAndSettle();
    expect(resolutions, [true]);

    await tester.tap(find.byKey(const Key('model-sync-switch')));
    await tester.pumpAndSettle();
    expect(find.textContaining('所有设备'), findsWidgets);
    expect(find.textContaining('删除服务器保存'), findsOneWidget);
    expect(toggles, isEmpty);
    await tester.tap(find.byKey(const Key('model-sync-confirm-toggle')));
    await tester.pumpAndSettle();
    expect(toggles, [false]);
  });
}
