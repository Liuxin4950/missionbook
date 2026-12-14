import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/backup/backup_models.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/backup_scope_page.dart';

class _Result<T> {
  T? value;
}

List<AssistantConversationSummary> _conversations() => [
  AssistantConversationSummary(
    id: 's1',
    title: '论文写作',
    createdAt: DateTime(2026, 12, 1),
    updatedAt: DateTime(2026, 12, 2, 10),
    folderName: '课程',
  ),
  AssistantConversationSummary(
    id: 's2',
    title: '项目排期',
    createdAt: DateTime(2026, 12, 1),
    updatedAt: DateTime(2026, 12, 3, 9),
  ),
];

void _useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<_Result<BackupScope>> _openScope(
  WidgetTester tester, {
  BackupScope initial = const BackupScope(),
  bool dshConnected = false,
}) async {
  final result = _Result<BackupScope>();
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const Key('open-scope'),
              onPressed: () async {
                result.value = await Navigator.of(context).push<BackupScope>(
                  MaterialPageRoute(
                    builder: (_) => BackupScopePage(
                      initial: initial,
                      conversations: _conversations(),
                      dshConnected: dshConnected,
                    ),
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('open-scope')));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('范围页展示业务只读卡片、助手细化入口与默认全关的开发开关', (
    tester,
  ) async {
    _useLargeSurface(tester);
    await _openScope(tester, dshConnected: false);

    expect(find.text('业务数据'), findsOneWidget);
    expect(find.textContaining('v1 不支持按任务勾选'), findsOneWidget);
    expect(find.byKey(const Key('backup-scope-business')), findsOneWidget);
    expect(
      find.byKey(const Key('backup-scope-assistant-refine')),
      findsOneWidget,
    );

    final settings = tester.widget<SwitchListTile>(
      find.byKey(const Key('backup-scope-development-settings')),
    );
    expect(settings.value, isFalse);
    final sessions = tester.widget<SwitchListTile>(
      find.byKey(const Key('backup-scope-development-sessions')),
    );
    expect(sessions.value, isFalse);
    expect(sessions.onChanged, isNull);
    expect(find.textContaining('本机 DSH 未连接'), findsOneWidget);

    final workspace = tester.widget<SwitchListTile>(
      find.byKey(const Key('backup-scope-development-workspace')),
    );
    expect(workspace.value, isFalse);
    expect(workspace.onChanged, isNull);
    expect(find.textContaining('v1 只记录工作区路径清单'), findsOneWidget);
  });

  testWidgets('细化页选择指定会话后确认返回 BackupScope', (tester) async {
    _useLargeSurface(tester);
    final result = await _openScope(tester, dshConnected: true);

    await tester.tap(find.byKey(const Key('backup-scope-assistant-refine')));
    await tester.pumpAndSettle();
    expect(find.text('助手会话范围'), findsOneWidget);

    await tester.tap(find.byKey(const Key('assistant-scope-mode-sessions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-scope-session-s1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-scope-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('助手会话范围'), findsNothing);
    expect(find.textContaining('指定会话（1 个）'), findsOneWidget);

    await tester.tap(find.byKey(const Key('backup-scope-confirm')));
    await tester.pumpAndSettle();

    expect(result.value, isNotNull);
    expect(result.value!.assistant.mode, AssistantScopeMode.sessions);
    expect(result.value!.assistant.sessionIds, {'s1'});
  });

  testWidgets('DSH 连接后可勾选开发会话归档且工作区文件仍禁用', (tester) async {
    _useLargeSurface(tester);
    final result = await _openScope(tester, dshConnected: true);

    final sessions = tester.widget<SwitchListTile>(
      find.byKey(const Key('backup-scope-development-sessions')),
    );
    expect(sessions.onChanged, isNotNull);
    await tester.tap(
      find.byKey(const Key('backup-scope-development-sessions')),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const Key('backup-scope-development-sessions')),
          )
          .value,
      isTrue,
    );

    final workspace = tester.widget<SwitchListTile>(
      find.byKey(const Key('backup-scope-development-workspace')),
    );
    expect(workspace.onChanged, isNull);

    await tester.tap(find.byKey(const Key('backup-scope-confirm')));
    await tester.pumpAndSettle();
    expect(result.value!.development.includeSessionLogs, isTrue);
    // 工作区文件在 v1 不导出，提交的范围里也不存在该开关位。
    expect(result.value!.development.includeSettings, isFalse);
  });
}