import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'snapshot_sync_ports.dart';
import 'snapshot_sync_service.dart';
import 'sync_catalog.dart';
import 'sync_snapshot.dart';

enum DataLocation { local, cloud }

enum DataCategory {
  sessions('助手会话', '规划会话、消息和会话文件夹，不含 DSH 会话'),
  tasks('任务与执行', '任务、排期、执行事件、报告和材料快照'),
  records('独立记录', '记录和附件，任务中已提交的材料副本会保留'),
  goals('目标与节点', '目标、节点和导入回执。保留的任务、记录和记忆将解除关联'),
  memory('助手记忆', '记忆、主题和历史版本'),
  analysis('分析与总结', '已经生成的分析结果'),
  receipts('操作回执', '操作去重记录，删除后重复操作可能再次生效'),
  settings('业务设置', '随业务数据同步的偏好，不含账号和模型密钥'),
  history('同步历史', '旧快照和仅由这些快照引用的附件');

  const DataCategory(this.label, this.detail);
  final String label, detail;
}

typedef CloudDiskUsage = ({int version, int snapshots, int snapshotBytes, int fileBytes});
typedef LocalDiskUsage = ({int? total, int historyBytes, int historyCount});
typedef CategoryUsage = ({int count, int bytes});

abstract interface class StorageRemote implements SnapshotSyncRemote {
  Future<CloudDiskUsage> storageUsage(String token);
  Future<RemoteSnapshotHead?> replaceAndPrune(
    String token, {required int baseVersion, required String uploadId,
      required Uint8List bytes, required SyncSnapshot snapshot});
}

abstract interface class StorageLocal {
  Future<CapturedLocalSnapshot> captureLocalSnapshot();
  Future<LocalDiskUsage> localDiskUsage();
  Future<void> validateCleanup(SyncSnapshot snapshot);
  Future<void> applyCleanup(SyncSnapshot snapshot, String fingerprint, Set<DataCategory> selected);
  String get cleanupDeviceId;
}

/// 预览和执行持有同一份数据。清理前校验本机指纹或云端版本，禁止跨账号套用。
class StorageReport {
  const StorageReport._(this.location, this.total, this.usage, this._snapshot, this._revision,
      {this.account, this.estimated = false});
  final DataLocation location;
  final int total;
  final bool estimated;
  final Map<DataCategory, CategoryUsage> usage;
  final String? account;
  final SyncSnapshot? _snapshot;
  final String _revision;
}

DataCategory _category(SyncCatalog catalog, String table, Map<String,Object?> row) {
  final spec = catalog.tables[table];
  if (spec == null) throw const FormatException('数据表版本不匹配，请更新应用');
  return switch (spec.kind) {
    SyncAggregateKind.mission => DataCategory.tasks,
    SyncAggregateKind.goal => DataCategory.goals,
    SyncAggregateKind.record => DataCategory.records,
    SyncAggregateKind.session => DataCategory.sessions,
    SyncAggregateKind.memoryItem || SyncAggregateKind.memoryTopic => DataCategory.memory,
    SyncAggregateKind.analysis => DataCategory.analysis,
    SyncAggregateKind.receipt => row['kind'] == 'missionExecutionArchive'
        ? DataCategory.tasks : DataCategory.receipts,
    SyncAggregateKind.setting => catalog.classifySettingKey(row['key']) == SettingKeyClassification.sessionFolder
        ? DataCategory.sessions : DataCategory.settings,
  };
}

Map<DataCategory, CategoryUsage> _measure((SyncCatalog, SyncSnapshot) input) {
  final (catalog, snapshot) = input;
  final sizes = <DataCategory, int>{};
  final counts = <DataCategory, int>{};
  final fileSizes = {for (final file in snapshot.attachments) file.key: file.bytes};
  final seen = <String>{};
  for (final entry in snapshot.tables.entries) {
    for (final row in entry.value) {
      final section = _category(catalog, entry.key, row);
      var bytes = utf8.encode(jsonEncode(row)).length;
      if (entry.key == 'assistant_session_records' || row['attachment_storage_key'] != null || row['kind'] == 'missionExecutionArchive') {
        final keys = referencedAttachmentKeys(SyncDataset({entry.key: {'row': row}}));
        for (final key in keys) {
          if (seen.add(key)) bytes += fileSizes[key] ?? 0;
        }
      }
      sizes[section] = (sizes[section] ?? 0) + bytes;
      counts[section] = (counts[section] ?? 0) + 1;
    }
  }
  for (final (section, table) in const [
    (DataCategory.tasks,'missions'), (DataCategory.sessions,'assistant_sessions'),
    (DataCategory.goals,'goals'), (DataCategory.memory,'memory_items'),
  ]) {
    final count = snapshot.tables[table]?.length ?? 0;
    if (count > 0) counts[section] = count;
  }
  return {for (final key in sizes.keys) key: (count: counts[key]!, bytes: sizes[key]!)};
}

/// 只变更选中的聚合以及保留行上失效的外键，按剩余引用重新建立附件清单。
SyncSnapshot cleanedSnapshot(SyncCatalog catalog, SyncSnapshot original,
    Set<DataCategory> categories, String deviceId) {
  final tables = <String, List<Map<String, Object?>>>{};
  for (final entry in original.tables.entries) {
    final kept = tables[entry.key] = [];
    for (final row in entry.value) {
      if (categories.contains(_category(catalog, entry.key, row))) continue;
      kept.add({
        ...row,
        if (categories.contains(DataCategory.goals)) ...{
          if (row.containsKey('goal_id')) 'goal_id': null,
          if (row.containsKey('goal_node_id')) 'goal_node_id': null,
          if (entry.key == 'assistant_sessions') 'node_id': null,
        },
        if (categories.contains(DataCategory.tasks) && entry.key == 'assistant_sessions') 'mission_id': null,
      });
    }
  }
  final keys = referencedAttachmentKeys(SyncDataset.fromRows(catalog, tables));
  return SyncSnapshot(schemaVersion: original.schemaVersion, schemaFingerprint: original.schemaFingerprint,
    deviceId: deviceId, createdAt: DateTime.now().toUtc(), tables: tables,
    attachments: [for (final file in original.attachments) if (keys.contains(file.key)) file]);
}

class DataManagementService {
  DataManagementService({required this.local, required this.catalog, this.sync,
      required this.applyGuard, required this.onReload});
  final StorageLocal local;
  final SyncCatalog catalog;
  final SnapshotSyncService? sync;
  final SnapshotApplyGuard applyGuard;
  final void Function(String notice) onReload;
  bool _deleting = false;

  Future<StorageReport> inspect(DataLocation location) async {
    if (location == DataLocation.local) {
      final captured = await local.captureLocalSnapshot();
      final disk = await local.localDiskUsage();
      final usage = await compute(_measure, (catalog,captured.snapshot));
      if (disk.historyCount > 0) {
        usage[DataCategory.history] = (count: disk.historyCount, bytes: disk.historyBytes);
      }
      return StorageReport._(location, disk.total ?? usage.values.fold<int>(0,(n,e)=>n+e.bytes),
          Map.unmodifiable(usage), captured.snapshot, captured.fingerprint, estimated: disk.total == null);
    }
    final service = sync;
    if (service == null) throw const SnapshotSyncException('当前构建没有配置云端服务。');
    final account = service.currentAccountId();
    if (account == null) throw const SnapshotSyncException('请先登录云端账号并授权本机同步。');
    final remote = service.remote as StorageRemote;
    final disk = await service.storageCall(account, remote.storageUsage);
    final total = disk.snapshotBytes + disk.fileBytes;
    if (disk.version == 0) {
      return StorageReport._(location, total, const {}, null, '0', account: account);
    }
    final head = await service.storageCall(account, remote.headSnapshot);
    if (head == null || head.version != disk.version) throw const SnapshotSyncException('云端已变化，请刷新后重试。');
    final bytes = await service.storageCall(account, (token) => remote.downloadSnapshot(token,head.version));
    if (sha256Hex(bytes) != head.sha256 || bytes.length != head.size) {
      throw const SnapshotSyncException('云端快照校验失败，未执行清理。');
    }
    final snapshot = await compute(SyncSnapshot.decodeGzip, bytes);
    await local.validateCleanup(snapshot);
    final usage = await compute(_measure, (catalog,snapshot));
    if (disk.snapshots > 1) {
      usage[DataCategory.history] = (count: disk.snapshots - 1, bytes: disk.snapshotBytes - head.size);
    }
    return StorageReport._(location, total, Map.unmodifiable(usage), snapshot,
        head.version.toString(), account: account);
  }

  Future<void> delete(StorageReport report, Set<DataCategory> selection) async {
    final selected = Set<DataCategory>.unmodifiable(selection);
    final original = report._snapshot;
    if (_deleting || original == null || selected.isEmpty ||
        !report.usage.keys.toSet().containsAll(selected)) {
      throw const SnapshotSyncException('请重新检查要删除的数据。');
    }
    _deleting = true;
    var stopped = false;
    var applied = false;
    try {
      final cleaned = cleanedSnapshot(catalog,original,selected,local.cleanupDeviceId);
      await local.validateCleanup(cleaned);
      Future<void> action() async {
        if (report.location == DataLocation.cloud) {
          final service = sync!;
          final remote = service.remote as StorageRemote;
          final encoded = await compute(_encode, cleaned);
          final uploadId = const Uuid().v4();
          final saved = await service.storageCall(report.account!, (token) =>
              remote.replaceAndPrune(token, baseVersion: int.parse(report._revision),
                uploadId: uploadId, bytes: encoded, snapshot: cleaned));
          if (saved == null) throw const SnapshotSyncException('其他设备已更新云端，未删除。请刷新后重新选择。');
          if (saved.sha256 != sha256Hex(encoded)) throw const SnapshotSyncException('无法确认云端结果，请刷新核对。');
        } else {
          await applyGuard(() async {
            stopped = true;
            await local.applyCleanup(cleaned, report._revision, selected);
            applied = true;
          });
        }
      }
      if (sync case final service?) {
        await service.runStorageCleanup(action);
      } else {
        await action();
      }
    } finally {
      _deleting = false;
      if (stopped) onReload(applied ? '本机所选数据已删除' : '清理未全部完成，请重新检查数据');
    }
  }

  static Uint8List _encode(SyncSnapshot snapshot) => snapshot.encodeGzip();
}
