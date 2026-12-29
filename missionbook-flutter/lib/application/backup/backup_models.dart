import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';

import 'backup_service.dart';

/// 备份分区类型属于应用层契约；数据层只负责清单解析与校验。
/// 一个可独立导出与替换的数据分区。`rows` 只在导出侧统计，恢复不依赖它。
enum BackupSection {
  business('business', 'database.json'),
  memory('memory', 'database.json'),
  assistant('assistant', 'database.json'),
  assistantReadable('assistantReadable', 'assistant-conversations.json'),
  developmentSettings(
    'developmentSettings',
    'local-resources.json#developmentSettings',
  ),
  developmentSessions('developmentSessions', 'development/manifest.json'),
  assistantSettings(
    'assistantSettings',
    'local-resources.json#assistantSettings',
  ),
  localPreferences('localPreferences', 'local-resources.json#localPreferences'),
  speechModel('speechModel', 'speech/');

  const BackupSection(this.name, this.entry);

  final String name;
  final String entry;
}

final class BackupSectionInfo {
  const BackupSectionInfo({
    required this.section,
    required this.entry,
    this.rows = const {},
    this.bytes = 0,
    this.sessions = 0,
  });

  final BackupSection section;
  final String entry;
  final Map<String, int> rows;
  final int bytes;
  final int sessions;
}

final class BackupAttachmentInfo {
  const BackupAttachmentInfo({
    required this.key,
    required this.bytes,
    required this.sha256,
  });

  final String key;
  final int bytes;
  final String sha256;
}

/// 本机资源类分区由用户在导出范围里单独勾选，清单的 `resources` 字段只列这些。
bool isBackupResourceSection(BackupSection section) =>
    section == BackupSection.assistantSettings ||
    section == BackupSection.localPreferences ||
    section == BackupSection.developmentSettings ||
    section == BackupSection.speechModel;

/// 助手会话的导出范围。四种模式互斥；未选择具体会话时由界面阻止提交，
/// 导出侧把空 [sessionIds] 等价于全部，避免两处各自解释“空集”。
enum AssistantScopeMode { all, range, folders, sessions }

/// `range` 按会话 `updatedAt` 闭区间过滤，任一端为 null 表示不设限。
/// `folders` 的文件夹名来自 `AssistantConversationSummary.folderName`，
/// null 视为未分组，由空串选择。
final class AssistantScope {
  const AssistantScope({
    this.mode = AssistantScopeMode.all,
    this.sessionIds = const {},
    this.folders = const {},
    this.from,
    this.to,
    this.includeAttachments = true,
    this.includeReadableLog = true,
  });

  final AssistantScopeMode mode;
  final Set<String> sessionIds;
  final Set<String> folders;
  final DateTime? from;
  final DateTime? to;
  final bool includeAttachments;
  final bool includeReadableLog;

  AssistantScope withFiles({bool? attachments, bool? readableLog}) =>
      AssistantScope(
        mode: mode,
        sessionIds: sessionIds,
        folders: folders,
        from: from,
        to: to,
        includeAttachments: attachments ?? includeAttachments,
        includeReadableLog: readableLog ?? includeReadableLog,
      );

  /// 列表预估与数据库快照共用毫秒精度的闭区间。未分组使用空串。
  bool includes(String id, int updatedAt, String? folder) => switch (mode) {
    AssistantScopeMode.all => true,
    AssistantScopeMode.sessions =>
      sessionIds.isEmpty || sessionIds.contains(id),
    AssistantScopeMode.folders => folders.contains(folder ?? ''),
    AssistantScopeMode.range =>
      (from == null || updatedAt >= from!.millisecondsSinceEpoch) &&
          (to == null || updatedAt <= to!.millisecondsSinceEpoch),
  };
}

/// 开发环境导出范围。两个开关默认关闭；工作区文件 v1 固定不导出内容。
final class DevelopmentScope {
  const DevelopmentScope({
    this.includeSettings = false,
    this.includeSessionLogs = false,
    this.sessionIds = const {},
  });

  final bool includeSettings;
  final bool includeSessionLogs;
  final Set<String> sessionIds;
}

/// 导出范围整体。业务数据始终全量导出，因此永远不为空。
final class BackupScope {
  const BackupScope({
    this.includeMemory = true,
    this.assistant = const AssistantScope(),
    this.development = const DevelopmentScope(),
    this.resources = defaultBackupResources,
  });

  final bool includeMemory;
  final AssistantScope assistant;
  final DevelopmentScope development;
  final Set<BackupResource> resources;
}

/// 开发会话源：把「列出会话 / 导出会话」从 DshClient 解耦出来。
///
/// 采集侧（DatabaseBackupService、DevelopmentBackupExporter）只依赖本接口，
/// DshClient 的连接细节由适配器提供（T10）。
abstract interface class DevelopmentSessionSource {
  /// 会话源是否可用；false 时采集侧产生零归档而不是抛错。
  bool get connected;

  /// 列出可导出的开发会话摘要。
  Future<List<SessionSummary>> listSessions();

  /// 导出指定会话的 ZIP 字节。
  Future<Uint8List> exportSession(String sessionId);
}

/// 把开发模式控制器持有的 [DshClient] 接到备份域只读接口。
///
/// 控制器会在连接建立/断开时替换内部客户端，因此适配器按需从回调读取最新
/// 实例，而不是缓存连接建立时的那个客户端。
final class DevelopmentSessionSourceAdapter
    implements DevelopmentSessionSource {
  const DevelopmentSessionSourceAdapter(this._client);

  final DshClient? Function() _client;

  @override
  bool get connected => _client() != null;

  @override
  Future<List<SessionSummary>> listSessions() async {
    final client = _client();
    if (client == null) return const <SessionSummary>[];
    return client.listSessions();
  }

  @override
  Future<Uint8List> exportSession(String sessionId) async {
    final client = _client();
    if (client == null) {
      throw StateError('开发环境未连接，无法导出会话归档');
    }
    return client.exportSessionLog(sessionId);
  }
}
