import 'dart:typed_data';

import 'backup_models.dart';

import '../settings/device_settings_ports.dart';

/// 1.0 备份格式基线：只接受当前 ZIP v3 备份。
const backupFormatVersion = 3;

/// 可勾选的本机资源。业务数据与材料原件是恢复必需的整体，始终一起导出，
/// 因此不在此列；这里只表达用户可以选择要不要带走的部分。
enum BackupResource {
  assistantSettings('助手设置（不含凭据）', '模型选择、语音、权限、人格与推理档位；不含 API Key，恢复后需重新填写'),
  localPreferences('本机资料与偏好', '姓名简介、动效与提醒偏好'),
  speechModel('离线语音模型', '已下载的 SenseVoice 模型，约 228 MiB');

  const BackupResource(this.label, this.description);
  final String label;
  final String description;
}

/// 默认带走助手设置与本机偏好，不带体积最大的语音模型；API Key 等凭据始终排除。
const defaultBackupResources = {
  BackupResource.assistantSettings,
  BackupResource.localPreferences,
};

/// 我的页面只依赖备份操作，不直接访问数据库或平台文件。
abstract interface class BackupExporter {
  /// 兼容入口：只指定本机资源，助手会话按全部导出。
  Future<Uint8List> create({
    Set<BackupResource> resources = defaultBackupResources,
  });

  /// 按分区范围导出；资源勾选包含在 [BackupScope.resources] 内。
  Future<Uint8List> createScoped(BackupScope scope);

  /// 按分区范围流式导出到设备；返回 null 表示用户取消。
  Future<String?> exportToDevice(
    BackupScope scope,
    AppDevice device,
    String fileName,
  );
}

/// 校验后的分区预览：展示将替换、将保留与仅归档的统计，恢复时只消费同一实例。
final class RestorePreview {
  const RestorePreview({
    required this.exportedAt,
    required this.formatVersion,
    required this.sections,
    required this.rows,
    required this.currentRows,
    required this.attachmentCount,
    required this.attachmentBytes,
    required this.developmentSessionCount,
    required this.developmentArchiveBytes,
    required this.warnings,
    this.backupMemoryMissingGoalNotes = 0,
    this.backupMemoryMissingGoalSkills = 0,
    this.backupMemoryMissingGoalRows = 0,
    this.localMemoryMissingInBackupNotes = 0,
    this.localMemoryMissingInBackupSkills = 0,
    this.localMemoryMissingInBackupRows = 0,
  });
  final DateTime exportedAt;
  final int formatVersion;
  final List<BackupSectionInfo> sections;
  final Map<String, int> rows, currentRows;
  final int attachmentCount, attachmentBytes;
  final int developmentSessionCount, developmentArchiveBytes;
  final int backupMemoryMissingGoalNotes;
  final int backupMemoryMissingGoalSkills;
  final int backupMemoryMissingGoalRows;
  final int localMemoryMissingInBackupNotes;
  final int localMemoryMissingInBackupSkills;
  final int localMemoryMissingInBackupRows;
  // 可读日志不回写，开发会话只归档，两者都不参与替换。
  static bool _canReplace(BackupSection section) =>
      section != BackupSection.assistantReadable &&
      section != BackupSection.developmentSessions;

  Set<BackupSection> get replaceable => {
    for (final info in sections)
      if (_canReplace(info.section)) info.section,
  };

  Set<BackupSection> keptAfter(Set<BackupSection> selected) => {
    for (final section in BackupSection.values)
      if (_canReplace(section) && !selected.contains(section)) section,
  };

  bool get hasArchive =>
      sections.any((info) => info.section == BackupSection.developmentSessions);

  static String _memoryCountLabel(int notes, int skills) {
    final parts = <String>[
      if (notes > 0) '$notes 条目标笔记',
      if (skills > 0) '$skills 项目标技能',
    ];
    return parts.isEmpty ? '部分目标关联记录' : parts.join('、');
  }

  /// 仅恢复业务数据、保留本机记忆时，若本机目标记忆指向备份中不存在的目标，
  /// 禁止静默删除本机记忆或将目标记忆转为个人记忆，须在恢复前阻止并说明。
  String? selectionBlockingReason(Set<BackupSection> selected) {
    if (!selected.contains(BackupSection.business) ||
        selected.contains(BackupSection.memory) ||
        localMemoryMissingInBackupRows <= 0) {
      return null;
    }
    final detail = _memoryCountLabel(
      localMemoryMissingInBackupNotes,
      localMemoryMissingInBackupSkills,
    );
    if (replaceable.contains(BackupSection.memory)) {
      return '本机保留的「笔记与技能」中有 $detail 关联了此备份中不存在的目标。'
          '为保护已有记忆，不会静默删除或转为个人记忆；请同时勾选「笔记与技能」，'
          '或先在笔记/技能页手动处理后再仅恢复业务数据。';
    }
    return '此备份不含「笔记与技能」分区，且本机保留的记忆中有 $detail 关联了此备份中不存在的目标。'
        '为保护已有记忆，不会静默删除或转为个人记忆；请先在笔记/技能页手动处理这些目标条目，'
        '或改用包含记忆分区的备份后再恢复。';
  }

  /// 仅恢复记忆、保留本机业务数据时，明确告知缺失目标对应的备份记忆条目将被跳过。
  String? selectionImpactWarning(Set<BackupSection> selected) {
    if (!selected.contains(BackupSection.memory) ||
        selected.contains(BackupSection.business) ||
        backupMemoryMissingGoalRows <= 0) {
      return null;
    }
    final detail = _memoryCountLabel(
      backupMemoryMissingGoalNotes,
      backupMemoryMissingGoalSkills,
    );
    return '此备份中有 $detail 所属的目标不在本机。仅恢复「笔记与技能」时将跳过这些缺失目标的条目'
        '（不会转为个人记忆）；如需完整恢复，请同时勾选「业务数据」。';
  }

  final List<String> warnings;
}

class BackupRestoreResult {
  const BackupRestoreResult(this.counts, this.attachmentCount);
  final Map<String, int> counts;
  final int attachmentCount;
}

/// 业务库事务已提交、仅本机资源写回失败；提示层必须按“已恢复”说明，
/// 不能再说“原数据已保留”，否则用户会误以为旧数据仍在。
class BackupRestoreCommittedException implements Exception {
  const BackupRestoreCommittedException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 提交后本机资源失败的统一用户文案；恢复页与启动提示共用，避免两处走样。
const backupRestoreCommittedMessage = '业务数据已恢复，本机资源（设置/附件）写回失败，请重试写回或检查存储空间';

abstract interface class BackupRestorer {
  Future<RestorePreview> prepareRestore(Uint8List bytes);
  Future<BackupRestoreResult> restore(
    RestorePreview preview,
    Set<BackupSection> selection,
  );
}

/// 装配层负责暂停旧工作区并重建服务，恢复器负责数据原子性。
class ManagedBackupService implements BackupExporter, BackupRestorer {
  const ManagedBackupService({
    required this.exporter,
    required this.restorer,
    required this.runRestore,
  });
  final BackupExporter exporter;
  final BackupRestorer restorer;
  final Future<BackupRestoreResult> Function(
    Future<BackupRestoreResult> Function(),
  )
  runRestore;

  @override
  Future<Uint8List> create({
    Set<BackupResource> resources = defaultBackupResources,
  }) => exporter.create(resources: resources);

  @override
  Future<Uint8List> createScoped(BackupScope scope) =>
      exporter.createScoped(scope);

  @override
  Future<String?> exportToDevice(
    BackupScope scope,
    AppDevice device,
    String fileName,
  ) => exporter.exportToDevice(scope, device, fileName);

  @override
  Future<RestorePreview> prepareRestore(Uint8List bytes) =>
      restorer.prepareRestore(bytes);

  @override
  Future<BackupRestoreResult> restore(
    RestorePreview preview,
    Set<BackupSection> selection,
  ) => runRestore(() => restorer.restore(preview, selection));
}
