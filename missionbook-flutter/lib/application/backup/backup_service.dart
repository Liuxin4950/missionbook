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

/// 旧导入概览；T8 完成前保留，避免页面调用断链，新代码只用 [RestorePreview]。
class BackupRestorePlan {
  const BackupRestorePlan({
    required this.exportedAt,
    required this.counts,
    required this.currentCounts,
    required this.attachmentCount,
    required this.attachmentBytes,
    this.resources = const {},
  });
  final DateTime exportedAt;
  final Map<String, int> counts, currentCounts;
  final int attachmentCount, attachmentBytes;

  /// 这份备份实际带走的本机资源；恢复时只写回包内存在的类别。
  final Set<BackupResource> resources;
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
    required this.replaceable,
    required this.kept,
    required this.warnings,
  });
  final DateTime exportedAt;
  final int formatVersion;
  final List<BackupSectionInfo> sections;
  final Map<String, int> rows, currentRows;
  final int attachmentCount, attachmentBytes;
  final int developmentSessionCount, developmentArchiveBytes;
  final Set<BackupSection> replaceable;
  final Set<BackupSection> kept;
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
