import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'snapshot_sync_ports.dart';
import 'snapshot_sync_service.dart';
import 'sync_catalog.dart';
import 'sync_preferences.dart';
import 'sync_snapshot.dart';
import 'three_way_merge.dart';

enum DataLocation {
  local('本机'),
  cloud('云端'),
  both('本机与云端');

  const DataLocation(this.label);
  final String label;
}

enum DataCategory {
  sessions('助手会话', '规划会话、消息和会话文件夹，不含 DSH 会话'),
  tasks('任务与执行', '任务、排期、执行事件、报告和材料快照'),
  records('独立记录', '记录和附件，任务中已提交的材料副本会保留'),
  goals('目标与节点', '目标、节点、导入回执及目标专属笔记与技能。保留的任务、记录与个人记忆将解除关联'),
  memory('笔记与技能', '个人与目标 Markdown 笔记、独立技能及实测记录'),
  analysis('分析与总结', '已经生成的分析结果'),
  receipts('操作回执', '操作去重记录，删除后重复操作可能再次生效'),
  settings('业务设置', '随业务数据同步的偏好，不含账号和模型密钥'),
  history('同步历史', '旧快照和仅由这些快照引用的附件');

  const DataCategory(this.label, this.detail);
  final String label, detail;
}

typedef LocalDiskUsage = ({int? total, int historyBytes, int historyCount});
typedef CategoryUsage = ({int count, int bytes});

abstract interface class StorageLocal {
  Future<CapturedLocalSnapshot> captureLocalSnapshot();
  Future<LocalDiskUsage> localDiskUsage();
  Future<void> validateCleanup(SyncSnapshot snapshot);
  Future<void> applyCleanup(
    SyncSnapshot snapshot,
    String fingerprint,
    Set<DataCategory> selected,
  );
  String get cleanupDeviceId;
}

/// 预览和执行持有同一份数据。清理前校验本机指纹或云端各域版本，禁止跨账号套用。
class StorageReport {
  const StorageReport._(
    this.location,
    this.total,
    this.usage,
    this._snapshot,
    this._revision, {
    this.account,
    this.estimated = false,
    this.localTotal = 0,
    this.cloudTotal = 0,
    this.localUsage = const {},
    this.cloudUsage = const {},
    this.modelConfigEnabled = false,
    this.hasCloudSnapshots = false,
    Map<SyncScopeCategory, RemoteDomainHead> domainHeads = const {},
    StorageReport? localReport,
    StorageReport? cloudReport,
  }) : _domainHeads = domainHeads,
       _localReport = localReport,
       _cloudReport = cloudReport;

  final DataLocation location;
  final int total;
  final bool estimated;
  final Map<DataCategory, CategoryUsage> usage;
  final String? account;
  final int localTotal;
  final int cloudTotal;
  final Map<DataCategory, CategoryUsage> localUsage;
  final Map<DataCategory, CategoryUsage> cloudUsage;
  final bool modelConfigEnabled;
  final bool hasCloudSnapshots;
  final SyncSnapshot? _snapshot;
  final String _revision;
  final Map<SyncScopeCategory, RemoteDomainHead> _domainHeads;
  final StorageReport? _localReport;
  final StorageReport? _cloudReport;
}

DataCategory _category(
  SyncCatalog catalog,
  String table,
  Map<String, Object?> row,
) {
  final spec = catalog.tables[table];
  if (spec == null) throw const FormatException('数据表版本不匹配，请更新应用');
  return switch (spec.kind) {
    SyncAggregateKind.mission => DataCategory.tasks,
    SyncAggregateKind.goal => DataCategory.goals,
    SyncAggregateKind.record => DataCategory.records,
    SyncAggregateKind.session => DataCategory.sessions,
    SyncAggregateKind.assistantNote ||
    SyncAggregateKind.assistantSkill => DataCategory.memory,
    SyncAggregateKind.analysis => DataCategory.analysis,
    SyncAggregateKind.receipt =>
      row['kind'] == 'missionExecutionArchive'
          ? DataCategory.tasks
          : DataCategory.receipts,
    SyncAggregateKind.setting =>
      catalog.classifySettingKey(row['key']) ==
              SettingKeyClassification.sessionFolder
          ? DataCategory.sessions
          : DataCategory.settings,
  };
}

Map<DataCategory, CategoryUsage> _measure((SyncCatalog, SyncSnapshot) input) {
  final (catalog, snapshot) = input;
  final sizes = <DataCategory, int>{};
  final counts = <DataCategory, int>{};
  final fileSizes = {
    for (final file in snapshot.attachments) file.key: file.bytes,
  };
  final seen = <String>{};
  for (final entry in snapshot.tables.entries) {
    for (final row in entry.value) {
      final section = _category(catalog, entry.key, row);
      var bytes = utf8.encode(jsonEncode(row)).length;
      if (entry.key == 'assistant_session_records' ||
          row['attachment_storage_key'] != null ||
          row['kind'] == 'missionExecutionArchive') {
        final keys = referencedAttachmentKeys(
          SyncDataset({
            entry.key: {'row': row},
          }),
        );
        for (final key in keys) {
          if (seen.add(key)) bytes += fileSizes[key] ?? 0;
        }
      }
      sizes[section] = (sizes[section] ?? 0) + bytes;
      counts[section] = (counts[section] ?? 0) + 1;
    }
  }
  for (final (section, table) in const [
    (DataCategory.tasks, 'missions'),
    (DataCategory.sessions, 'assistant_sessions'),
    (DataCategory.goals, 'goals'),
  ]) {
    final count = snapshot.tables[table]?.length ?? 0;
    if (count > 0) counts[section] = count;
  }
  final memoryCount =
      (snapshot.tables['assistant_notes']
              ?.where((r) => r['forgotten'] != 1)
              .length ??
          0) +
      (snapshot.tables['assistant_skills']
              ?.where((r) => r['status'] != 'deleted')
              .length ??
          0);
  if (memoryCount > 0) counts[DataCategory.memory] = memoryCount;
  return {
    for (final key in sizes.keys)
      key: (count: counts[key]!, bytes: sizes[key]!),
  };
}

/// 只变更选中的聚合以及保留行上失效的外键，按剩余引用重新建立附件清单。
SyncSnapshot cleanedSnapshot(
  SyncCatalog catalog,
  SyncSnapshot original,
  Set<DataCategory> categories,
  String deviceId,
) {
  final tables = <String, List<Map<String, Object?>>>{};
  final removedSkills = {
    if (categories.contains(DataCategory.goals))
      for (final skill in original.tables['assistant_skills'] ?? const [])
        if (skill['goal_id'] != null) skill['id'],
  };
  for (final entry in original.tables.entries) {
    final kept = tables[entry.key] = [];
    for (final row in entry.value) {
      if (categories.contains(_category(catalog, entry.key, row))) continue;
      // 目标专属内容随所属目标移除，其他目标和个人技能保持原作用域。
      if (categories.contains(DataCategory.goals) &&
          (entry.key == 'assistant_notes' || entry.key == 'assistant_skills') &&
          row['goal_id'] != null) {
        continue;
      }
      if (entry.key == 'assistant_skill_applications' &&
          removedSkills.contains(row['skill_id'])) {
        continue;
      }
      kept.add({
        ...row,
        if (categories.contains(DataCategory.goals)) ...{
          if (row.containsKey('goal_id')) 'goal_id': null,
          if (row.containsKey('goal_node_id')) 'goal_node_id': null,
          if (entry.key == 'assistant_sessions') 'node_id': null,
        },
        if (categories.contains(DataCategory.tasks) &&
            entry.key == 'assistant_sessions')
          'mission_id': null,
        if (categories.contains(DataCategory.tasks) &&
            entry.key == 'assistant_skill_applications')
          'mission_id': null,
      });
    }
  }
  final keys = referencedAttachmentKeys(SyncDataset.fromRows(catalog, tables));
  return SyncSnapshot(
    schemaVersion: original.schemaVersion,
    schemaFingerprint: original.schemaFingerprint,
    deviceId: deviceId,
    createdAt: DateTime.now().toUtc(),
    tables: tables,
    attachments: [
      for (final file in original.attachments)
        if (keys.contains(file.key)) file,
    ],
  );
}

class DataManagementService {
  DataManagementService({
    required this.local,
    required this.catalog,
    this.sync,
    required this.applyGuard,
    required this.onReload,
  });

  final StorageLocal local;
  final SyncCatalog catalog;
  final SnapshotSyncService? sync;
  final SnapshotApplyGuard applyGuard;
  final void Function(String notice) onReload;
  bool _deleting = false;

  Future<StorageReport> inspect(DataLocation location) async {
    if (location == DataLocation.local) {
      return _inspectLocal();
    }
    if (location == DataLocation.cloud) {
      return _inspectCloud();
    }
    // 双端模式先检云端，未登录或未授权时立刻给出清晰引导。
    final cloudReport = await _inspectCloud();
    final localReport = await _inspectLocal();
    final combinedUsage = <DataCategory, CategoryUsage>{};
    for (final category in DataCategory.values) {
      final localItem = localReport.usage[category];
      final cloudItem = cloudReport.usage[category];
      if (localItem == null && cloudItem == null) continue;
      combinedUsage[category] = (
        count: (localItem?.count ?? 0) + (cloudItem?.count ?? 0),
        bytes: (localItem?.bytes ?? 0) + (cloudItem?.bytes ?? 0),
      );
    }
    return StorageReport._(
      DataLocation.both,
      localReport.total + cloudReport.total,
      Map.unmodifiable(combinedUsage),
      null,
      'both',
      account: cloudReport.account,
      estimated: localReport.estimated,
      localTotal: localReport.total,
      cloudTotal: cloudReport.total,
      localUsage: localReport.usage,
      cloudUsage: cloudReport.usage,
      modelConfigEnabled: cloudReport.modelConfigEnabled,
      hasCloudSnapshots: cloudReport.hasCloudSnapshots,
      localReport: localReport,
      cloudReport: cloudReport,
    );
  }

  Future<StorageReport> _inspectLocal() async {
    final captured = await local.captureLocalSnapshot();
    final disk = await local.localDiskUsage();
    final usage = await compute(_measure, (catalog, captured.snapshot));
    if (disk.historyCount > 0) {
      usage[DataCategory.history] = (
        count: disk.historyCount,
        bytes: disk.historyBytes,
      );
    }
    final unmodifiable = Map<DataCategory, CategoryUsage>.unmodifiable(usage);
    final total =
        disk.total ?? usage.values.fold<int>(0, (n, e) => n + e.bytes);
    return StorageReport._(
      DataLocation.local,
      total,
      unmodifiable,
      captured.snapshot,
      captured.fingerprint,
      estimated: disk.total == null,
      localTotal: total,
      localUsage: unmodifiable,
    );
  }

  Future<StorageReport> _inspectCloud() async {
    final service = sync;
    if (service == null) throw const SnapshotSyncException('当前构建没有配置云端服务。');
    final account = service.currentAccountId();
    if (account == null) {
      throw const SnapshotSyncException('请先登录云端账号并授权本机同步。');
    }
    final remote = service.remote;
    final head = await service.storageCall(account, remote.headDomains);
    service.updateCachedRemoteHead(head);
    final total = head.totalDiskBytes;
    if (head.isEmpty) {
      return StorageReport._(
        DataLocation.cloud,
        total,
        const {},
        null,
        '0',
        account: account,
        cloudTotal: total,
        modelConfigEnabled: head.modelConfig.enabled,
        hasCloudSnapshots: false,
      );
    }

    final domainDatasets = <SyncDataset>[];
    final attachmentsByKey = <String, SnapshotAttachment>{};
    int? schemaVersion;
    String? schemaFingerprint;
    String? deviceId;
    DateTime? latestCreatedAt;

    for (final entry in head.domains.entries) {
      final domain = entry.key;
      final dHead = entry.value;
      final bytes = await service.storageCall(
        account,
        (token) => remote.downloadDomainSnapshot(token, domain, dHead.version),
      );
      if (sha256Hex(bytes) != dHead.sha256 || bytes.length != dHead.size) {
        throw const SnapshotSyncException('云端快照校验失败，未执行清理。');
      }
      final snap = await compute(SyncSnapshot.decodeGzip, bytes);
      if (snap.domain != domain.name) {
        throw const SnapshotSyncException('云端分域快照标识不一致，未执行清理。');
      }
      schemaVersion ??= snap.schemaVersion;
      schemaFingerprint ??= snap.schemaFingerprint;
      if (snap.schemaVersion != schemaVersion ||
          snap.schemaFingerprint != schemaFingerprint) {
        throw const SnapshotSyncSchemaMismatchException(
          '云端各域数据结构版本不一致，请更新应用后重试。',
        );
      }
      deviceId ??= snap.deviceId;
      if (latestCreatedAt == null || snap.createdAt.isAfter(latestCreatedAt)) {
        latestCreatedAt = snap.createdAt;
      }
      domainDatasets.add(
        extractDomainDataset(
          catalog,
          SyncDataset.fromSnapshot(catalog, snap),
          domain,
        ),
      );
      for (final file in snap.attachments) {
        final existing = attachmentsByKey[file.key];
        if (existing != null &&
            (existing.sha256 != file.sha256 || existing.bytes != file.bytes)) {
          throw const SnapshotSyncException('云端附件校验冲突，未执行清理。');
        }
        attachmentsByKey[file.key] = file;
      }
    }

    final assembledDataset = SyncDataset.unionAll(catalog, domainDatasets);
    final assembledAttachments = [
      for (final key in attachmentsByKey.keys.toList()..sort())
        attachmentsByKey[key]!,
    ];
    final assembled = SyncSnapshot(
      schemaVersion: schemaVersion!,
      schemaFingerprint: schemaFingerprint!,
      deviceId: deviceId!,
      createdAt: latestCreatedAt!,
      tables: assembledDataset.toRows(),
      attachments: assembledAttachments,
    );
    await local.validateCleanup(assembled);
    final usage = await compute(_measure, (catalog, assembled));
    var historyCount = 0;
    var historyBytes = 0;
    for (final dHead in head.domains.values) {
      if (dHead.historyCount > 1) {
        historyCount += dHead.historyCount - 1;
        historyBytes += dHead.historyBytes - dHead.size;
      }
    }
    if (historyCount > 0) {
      usage[DataCategory.history] = (count: historyCount, bytes: historyBytes);
    }
    final unmodifiable = Map<DataCategory, CategoryUsage>.unmodifiable(usage);
    return StorageReport._(
      DataLocation.cloud,
      total,
      unmodifiable,
      assembled,
      'v2',
      account: account,
      cloudTotal: total,
      cloudUsage: unmodifiable,
      modelConfigEnabled: head.modelConfig.enabled,
      hasCloudSnapshots: true,
      domainHeads: Map.unmodifiable(head.domains),
    );
  }

  Future<void> delete(StorageReport report, Set<DataCategory> selection) async {
    final selected = Set<DataCategory>.unmodifiable(selection);
    if (_deleting ||
        selected.isEmpty ||
        !report.usage.keys.toSet().containsAll(selected)) {
      throw const SnapshotSyncException('请重新检查要删除的数据。');
    }
    if (report.location == DataLocation.both) {
      await _deleteBoth(report, selected);
      return;
    }
    final original = report._snapshot;
    if (original == null) {
      throw const SnapshotSyncException('请重新检查要删除的数据。');
    }
    _deleting = true;
    var stopped = false;
    var applied = false;
    try {
      final cleaned = cleanedSnapshot(
        catalog,
        original,
        selected,
        local.cleanupDeviceId,
      );
      await local.validateCleanup(cleaned);
      Future<void> action() async {
        if (report.location == DataLocation.cloud) {
          await _commitCloudCleanup(report, original, cleaned, selected);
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
      if (stopped) {
        onReload(applied ? '本机所选数据已删除' : '清理未全部完成，请重新检查数据');
      }
    }
  }

  /// 双端统一清理：先双侧隔离校验，再按“云端优先 → 本机执行”顺序清理。
  /// 若云端发生并发冲突或网络异常，立即中止且不改动本机任何数据。
  Future<void> _deleteBoth(
    StorageReport report,
    Set<DataCategory> selected,
  ) async {
    final localReport = report._localReport;
    final cloudReport = report._cloudReport;
    final service = sync;
    if (localReport == null || cloudReport == null || service == null) {
      throw const SnapshotSyncException('请重新检查要删除的数据。');
    }
    final cloudSelected = selected.intersection(cloudReport.usage.keys.toSet());
    final localSelected = selected.intersection(localReport.usage.keys.toSet());
    if (cloudSelected.isEmpty && localSelected.isEmpty) {
      throw const SnapshotSyncException('所选数据已为空，无需清理。');
    }

    _deleting = true;
    var stopped = false;
    var applied = false;
    try {
      SyncSnapshot? cleanedCloud;
      if (cloudSelected.isNotEmpty) {
        final cloudOriginal = cloudReport._snapshot;
        if (cloudOriginal == null) {
          throw const SnapshotSyncException('请重新检查云端数据。');
        }
        cleanedCloud = cleanedSnapshot(
          catalog,
          cloudOriginal,
          cloudSelected,
          local.cleanupDeviceId,
        );
        await local.validateCleanup(cleanedCloud);
      }

      SyncSnapshot? cleanedLocal;
      if (localSelected.isNotEmpty) {
        final localOriginal = localReport._snapshot;
        if (localOriginal == null) {
          throw const SnapshotSyncException('请重新检查本机数据。');
        }
        cleanedLocal = cleanedSnapshot(
          catalog,
          localOriginal,
          localSelected,
          local.cleanupDeviceId,
        );
        await local.validateCleanup(cleanedLocal);
      }

      await service.runStorageCleanup(() async {
        Set<SyncScopeCategory> committedCloudDomains = const {};
        if (cleanedCloud != null) {
          committedCloudDomains = await _commitCloudCleanup(
            cloudReport,
            cloudReport._snapshot!,
            cleanedCloud,
            cloudSelected,
          );
        }
        if (cleanedLocal != null) {
          await applyGuard(() async {
            stopped = true;
            await local.applyCleanup(
              cleanedLocal!,
              localReport._revision,
              localSelected,
            );
            applied = true;
          });
        } else {
          for (final domain in committedCloudDomains) {
            await service.store.clearDomainBaseline(domain);
          }
        }
      });
    } finally {
      _deleting = false;
      if (stopped) {
        onReload(applied ? '本机与云端所选数据已删除' : '清理未全部完成，请重新检查数据');
      }
    }
  }

  Future<Set<SyncScopeCategory>> _commitCloudCleanup(
    StorageReport report,
    SyncSnapshot original,
    SyncSnapshot cleaned,
    Set<DataCategory> selected,
  ) async {
    final service = sync!;
    final remote = service.remote;
    final originalDataset = SyncDataset.fromSnapshot(catalog, original);
    final cleanedDataset = SyncDataset.fromSnapshot(catalog, cleaned);
    final uploads = <SyncScopeCategory, DomainCommitPayload>{};
    final pruneDomains = <SyncScopeCategory, int>{};
    final attachmentByKey = {
      for (final file in cleaned.attachments) file.key: file,
    };

    for (final entry in report._domainHeads.entries) {
      final domain = entry.key;
      final dHead = entry.value;
      final beforeDom = extractDomainDataset(catalog, originalDataset, domain);
      final afterDom = extractDomainDataset(catalog, cleanedDataset, domain);
      if (canonicalJson(beforeDom.toRows()) !=
          canonicalJson(afterDom.toRows())) {
        final refKeys = referencedAttachmentKeys(afterDom);
        final domSnapshot = SyncSnapshot(
          domain: domain.name,
          schemaVersion: cleaned.schemaVersion,
          schemaFingerprint: cleaned.schemaFingerprint,
          deviceId: cleaned.deviceId,
          createdAt: cleaned.createdAt,
          tables: afterDom.toRows(),
          attachments: [
            for (final key in refKeys.toList()..sort()) ?attachmentByKey[key],
          ],
        );
        final encoded = await compute(_encode, domSnapshot);
        uploads[domain] = DomainCommitPayload(
          domain: domain,
          baseVersion: dHead.version,
          sha256: sha256Hex(encoded),
          bytes: encoded,
          snapshot: domSnapshot,
        );
      } else if (selected.contains(DataCategory.history) &&
          dHead.historyCount > 1) {
        pruneDomains[domain] = dHead.version;
      }
    }

    if (uploads.isEmpty && pruneDomains.isEmpty) {
      throw const SnapshotSyncException('所选云端数据已为空，无需清理。');
    }

    final saved = await service.storageCall(
      report.account!,
      (token) => remote.commitDomains(
        token,
        commitId: const Uuid().v4(),
        deviceId: cleaned.deviceId,
        schemaVersion: cleaned.schemaVersion,
        schemaFingerprint: cleaned.schemaFingerprint,
        domains: uploads,
        pruneDomains: pruneDomains,
        cleanup: true,
      ),
    );
    if (saved == null) {
      throw const SnapshotSyncException('其他设备已更新云端，未删除。请刷新后重新选择。');
    }
    for (final entry in uploads.entries) {
      final committedHead = saved.committed[entry.key];
      if (committedHead == null || committedHead.sha256 != entry.value.sha256) {
        throw const SnapshotSyncException('无法确认云端结果，请刷新核对。');
      }
    }
    service.updateCachedRemoteHead(saved.head);
    return uploads.keys.toSet();
  }

  static Uint8List _encode(SyncSnapshot snapshot) => snapshot.encodeGzip();
}
