import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/backup/backup_models.dart';
import 'package:mission_book/application/backup/backup_service.dart';

void main() {
  test('默认范围固定业务全量、助手全部并关闭开发环境', () {
    const scope = BackupScope();

    expect(scope.business, isTrue);
    expect(scope.isEmpty, isFalse);
    expect(scope.assistant.mode, AssistantScopeMode.all);
    expect(scope.assistant.sessionIds, isEmpty);
    expect(scope.assistant.folders, isEmpty);
    expect(scope.assistant.includeAttachments, isTrue);
    expect(scope.assistant.includeReadableLog, isTrue);
    expect(scope.development.includeSettings, isFalse);
    expect(scope.development.includeSessionLogs, isFalse);
    expect(scope.development.sessionIds, isEmpty);
    expect(scope.development.includeWorkspaceFiles, isFalse);
    expect(scope.resources, defaultBackupResources);
  });

  test('四种助手范围分别保留会话、文件夹与时间边界', () {
    final from = DateTime.utc(2026, 1, 1);
    final to = DateTime.utc(2026, 12, 8);
    const sessions = AssistantScope(
      mode: AssistantScopeMode.sessions,
      sessionIds: {'s1', 's2'},
      includeAttachments: false,
      includeReadableLog: false,
    );
    const folders = AssistantScope(
      mode: AssistantScopeMode.folders,
      folders: {'工作', ''},
    );
    final range = AssistantScope(
      mode: AssistantScopeMode.range,
      from: from,
      to: to,
    );

    expect(sessions.mode, AssistantScopeMode.sessions);
    expect(sessions.sessionIds, {'s1', 's2'});
    expect(sessions.includeAttachments, isFalse);
    expect(sessions.includeReadableLog, isFalse);
    expect(folders.folders, {'工作', ''});
    expect(range.from, from);
    expect(range.to, to);
    expect(range.from!.isBefore(range.to!), isTrue);
  });

  test('开发范围按两个开关与选中会话独立构造', () {
    const development = DevelopmentScope(
      includeSettings: true,
      includeSessionLogs: true,
      sessionIds: {'s1'},
    );

    expect(development.includeSettings, isTrue);
    expect(development.includeSessionLogs, isTrue);
    expect(development.sessionIds, {'s1'});
    expect(development.includeWorkspaceFiles, isFalse);
  });
}