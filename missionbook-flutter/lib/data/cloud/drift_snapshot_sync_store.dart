import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import '../../application/attachments/attachment_file_service.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/data_management.dart';
import '../../application/cloud/sync_catalog.dart';
import '../../application/cloud/sync_preferences.dart';
import '../../application/cloud/sync_snapshot.dart';
import '../../application/cloud/three_way_merge.dart';
import '../../domain/entities/mission_entities.dart';
import '../assistant/drift_session_store.dart';
import '../backup/backup_archive_v3.dart' show restoreSnapshot;
import '../backup/backup_schema.dart' show replaceBackupRows, schemaFingerprint;
import '../backup/backup_writer.dart' show openBackupValidationDatabase;
import '../backup/database_row_capture.dart';
import '../local/app_database.dart';
import '../repositories/drift_mission_repository.dart';
import 'sync_aggregate_catalog.dart';
import 'sync_local_settings.dart';
import 'sync_snapshot_storage.dart';

/// Drift 本机存储：快照采集、基线/同步前快照文件、隔离校验、按聚合增量应用与附件稳定键存储。
class DriftSnapshotSyncStore
    implements SnapshotSyncStore, SyncPreferencesStore, StorageLocal {
  DriftSnapshotSyncStore({
    required this.database,
    required this.attachmentStore,
    required this.fileStorage,
    required this.deviceId,
    this.removeDeletedReferences,
    Future<T> Function<T>(Future<T> Function())? attachmentGuard,
    DateTime Function()? clock,
  }) : _attachmentGuard = attachmentGuard,
       _clock = clock ?? (() => DateTime.now().toUtc());

  final AppDatabase database;
  final AttachmentStore attachmentStore;
  final SnapshotSyncFileStorage fileStorage;
  final String Function() deviceId;
  final Future<void> Function(Set<String> candidates)? removeDeletedReferences;
  final Future<T> Function<T>(Future<T> Function())? _attachmentGuard;
  final DateTime Function() _clock;
  final Set<String> _pendingAttachmentKeys = {};

  /// 已下载但尚未由同步写入数据库引用的附件键，清理无引用文件时必须保留。
  Set<String> get pendingAttachmentKeys =>
      Set<String>.unmodifiable(_pendingAttachmentKeys);

  Future<T> _withAttachmentGuard<T>(Future<T> Function() action) {
    final guard = _attachmentGuard;
    return guard == null ? action() : guard(action);
  }

  static const _bindingKey = '${snapshotSyncSettingPrefix}binding';
  static const _lastSuccessKey = '${snapshotSyncSettingPrefix}lastSuccessAt';
  static const _conflictCountKey =
      '${snapshotSyncSettingPrefix}pendingConflicts';
  static const _automaticKey = '${snapshotSyncSettingPrefix}automatic';
  static const _scopeKey = '${snapshotSyncSettingPrefix}scope';

  @override
  Future<SyncPreferences> readSyncPreferences() async {
    final automatic = await _readSetting(_automaticKey) != 'false';
    final rawScope = await _readSetting(_scopeKey);
    SyncScope scope = SyncScope.all;
    if (rawScope != null && rawScope.trim().isNotEmpty) {
      try {
        scope = SyncScope.fromJson(jsonDecode(rawScope));
      } catch (_) {
        scope = SyncScope.all;
      }
    }
    return SyncPreferences(automatic: automatic, scope: scope);
  }

  @override
  Future<void> writeSyncPreferences(SyncPreferences preferences) =>
      database.transaction(() async {
        await _writeSetting(_automaticKey, preferences.automatic.toString());
        await _writeSetting(_scopeKey, jsonEncode(preferences.scope.toJson()));
      });

  late final Stream<void> _localChanges = database
      .tableUpdates(
        TableUpdateQuery.onAllTables([
          for (final table in database.allTables)
            if (syncAggregateCatalog.tables.containsKey(table.actualTableName))
              table,
        ]),
      )
      .map((_) {});

  @override
  Future<void> initialize() async {
    await (database.delete(
      database.appSettings,
    )..where((table) => table.key.like('$legacyMissionSyncPrefix%'))).go();
  }

  @override
  Future<SyncBinding?> readBinding() async {
    final raw = await _readSetting(_bindingKey);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map &&
          decoded['server'] is String &&
          decoded['account'] is String) {
        return SyncBinding(
          server: decoded['server'] as String,
          account: decoded['account'] as String,
        );
      }
    } catch (_) {
      // 绑定损坏时按无绑定处理并允许重新绑定，不删除业务数据。
    }
    return null;
  }

  @override
  Future<void> bind(String server, String account) =>
      database.transaction(() async {
        await _lock();
        final expected = jsonEncode({'server': server, 'account': account});
        final existing = await _readSetting(_bindingKey);
        if (existing == null) {
          await _writeSetting(_bindingKey, expected);
        } else if (existing != expected) {
          throw const SnapshotSyncBindingConflictException(
            '此工作区已关联其他同步账号，请在同步中心解除绑定后再同步',
          );
        }
      });

  @override
  Future<void> unbind() async {
    await database.transaction(() async {
      await _lock();
      await (database.delete(database.appSettings)..where(
            (table) =>
                table.key.like('$snapshotSyncSettingPrefix%') &
                table.key.isNotValue(_automaticKey) &
                table.key.isNotValue(_scopeKey),
          ))
          .go();
    });
    await fileStorage.clearBaseline();
  }

  @override
  Future<int?> readLastSuccessAt() async =>
      int.tryParse(await _readSetting(_lastSuccessKey) ?? '');

  @override
  Future<void> writeLastSuccessAt(DateTime at) =>
      _writeSetting(_lastSuccessKey, '${at.toUtc().millisecondsSinceEpoch}');

  @override
  Future<int> readPendingConflictCount() async =>
      int.tryParse(await _readSetting(_conflictCountKey) ?? '') ?? 0;

  @override
  Future<void> writePendingConflictCount(int count) =>
      _writeSetting(_conflictCountKey, '$count');

  @override
  Future<StoredBaseline?> readBaseline() => fileStorage.readBaseline();

  @override
  Future<void> saveBaseline(StoredBaseline baseline) =>
      fileStorage.saveBaseline(baseline);

  @override
  Future<void> clearBaseline() => fileStorage.clearBaseline();

  @override
  Future<List<PreSyncSnapshotInfo>> listPreSyncSnapshots() =>
      fileStorage.listPreSyncSnapshots();

  @override
  Future<SyncSnapshot> readPreSyncSnapshot(String name) =>
      fileStorage.readPreSyncSnapshot(name);

  @override
  Future<String> savePreSyncSnapshot(SyncSnapshot snapshot) =>
      fileStorage.savePreSyncSnapshot(snapshot);

  @override
  Stream<void> get localChanges => _localChanges;

  @override
  Future<CapturedLocalSnapshot> captureLocalSnapshot() async {
    final captured = await database.transaction(() async {
      final rows = await _readSyncTables();
      final dataFingerprint = (await restoreSnapshot(database)).fingerprint;
      return (rows: rows, fingerprint: dataFingerprint);
    });
    final dataset = SyncDataset.fromRows(syncAggregateCatalog, captured.rows);
    final keys = referencedAttachmentKeys(dataset);
    final attachments = <SnapshotAttachment>[];
    for (final key in keys.toList()..sort()) {
      try {
        validateAttachmentKey(key);
      } on ArgumentError {
        throw FormatException('本地引用包含无效附件键：$key');
      }
      final bytes = await attachmentStore.read(key);
      attachments.add(
        SnapshotAttachment(
          key: key,
          bytes: bytes.length,
          sha256: sha256Hex(bytes),
        ),
      );
    }
    final snapshot = SyncSnapshot(
      schemaVersion: database.schemaVersion,
      schemaFingerprint: await schemaFingerprint(database),
      deviceId: deviceId(),
      createdAt: _clock().toUtc(),
      tables: captured.rows,
      attachments: attachments,
    );
    return CapturedLocalSnapshot(
      snapshot: snapshot,
      fingerprint: captured.fingerprint,
    );
  }

  @override
  Future<bool> hasLocalChanges(
    SyncSnapshot baseline, {
    SyncScope scope = SyncScope.all,
  }) async {
    if (scope.isEmpty) return false;
    final current = await localContentDigest(scope: scope);
    final baselineData = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      baseline,
    );
    return current !=
        datasetAggregateDigest(
          syncAggregateCatalog,
          baselineData,
          scope: scope,
        );
  }

  @override
  Future<String> localContentDigest({SyncScope scope = SyncScope.all}) async {
    if (scope.isEmpty) return '';
    final rows = await database.transaction(_readSyncTables);
    final current = SyncDataset.fromRows(syncAggregateCatalog, rows);
    return datasetAggregateDigest(syncAggregateCatalog, current, scope: scope);
  }

  @override
  Future<String> localFingerprint() async =>
      (await database.transaction(() => restoreSnapshot(database))).fingerprint;

  @override
  Future<MergeResult> validateMerge(
    MergeResult merge, {
    required List<SnapshotAttachment> attachments,
    List<SnapshotAttachment>? remoteAttachments,
  }) async {
    final attachmentKeys = attachments.map((a) => a.key).toSet();
    final checkRemoteSeparately = !merge.scope.isAll;
    final remoteAttachmentKeys =
        (remoteAttachments ?? attachments).map((a) => a.key).toSet();

    Future<bool> validatePair(
      SyncDataset localCandidate,
      SyncDataset? remoteCandidate,
    ) async {
      if (!await _validateDataset(localCandidate, attachmentKeys)) {
        return false;
      }
      if (remoteCandidate != null &&
          !await _validateDataset(remoteCandidate, remoteAttachmentKeys)) {
        return false;
      }
      return true;
    }

    final changed = merge.aggregates.where((outcome) {
      if (!outcome.inScope || outcome.hasConflict) return false;
      if (outcome.synthetic) return true;
      final mergedDigest = aggregateDigestFromTables(outcome.mergedTables);
      if (mergedDigest != aggregateDigestFromTables(outcome.localTables)) {
        return true;
      }
      return checkRemoteSeparately &&
          mergedDigest != aggregateDigestFromTables(outcome.remoteTables);
    }).toList();
    if (changed.isEmpty) {
      if (!merge.hasConflicts &&
          !await validatePair(
            _copyDataset(merge.merged),
            checkRemoteSeparately ? _copyDataset(merge.remoteMerged) : null,
          )) {
        // 没有任何可归因的变更却校验失败：把由合并产生的会话另存标记为冲突。
        var result = merge;
        for (final outcome in merge.aggregates) {
          if (outcome.inScope && !outcome.hasConflict && outcome.synthetic) {
            result = result.markAggregateConflict(
              outcome.originAggregateId ?? outcome.aggregateId,
              reason: 'validation',
            );
          }
        }
        if (result.conflicts.isNotEmpty) return result;
      }
      return merge;
    }

    // 常规路径一次全量校验（细分同步时同时校验本机与云端视图）；通过则直接返回。
    if (!merge.hasConflicts) {
      final localCandidate = _copyDataset(merge.merged);
      final remoteCandidate = checkRemoteSeparately
          ? _copyDataset(merge.remoteMerged)
          : null;
      if (await validatePair(localCandidate, remoteCandidate)) return merge;
    }

    // 失败定位：把会参与合并的变更按“主聚合 + 其合成另存会话”分组，
    // 从全量合并结果出发，贪心求最小回退集合，避免跨聚合外键依赖因顺序被误判。
    final units = <_ChangeUnit>[];
    final syntheticByOrigin = <String, List<AggregateMergeOutcome>>{};
    for (final outcome in changed.where((outcome) => outcome.synthetic)) {
      final origin = outcome.originAggregateId;
      if (origin != null) {
        (syntheticByOrigin[origin] ??= []).add(outcome);
      }
    }
    for (final outcome in changed.where((outcome) => !outcome.synthetic)) {
      units.add(
        _ChangeUnit(
          conflictTargetId: outcome.aggregateId,
          outcomes: [
            outcome,
            ...?syntheticByOrigin.remove(outcome.aggregateId),
          ],
        ),
      );
    }
    for (final list in syntheticByOrigin.values) {
      for (final synthetic in list) {
        units.add(
          _ChangeUnit(
            conflictTargetId:
                synthetic.originAggregateId ?? synthetic.aggregateId,
            outcomes: [synthetic],
          ),
        );
      }
    }

    Future<bool> validWhenReverting(Set<int> revertIndices) async {
      final localCandidate = _copyDataset(merge.merged);
      final remoteCandidate = checkRemoteSeparately
          ? _copyDataset(merge.remoteMerged)
          : null;
      for (final index in revertIndices) {
        for (final outcome in units[index].outcomes) {
          _replaceAggregate(
            localCandidate,
            outcome.mergedTables,
            outcome.localTables,
          );
          if (remoteCandidate != null) {
            _replaceAggregate(
              remoteCandidate,
              outcome.mergedTables,
              outcome.remoteTables,
            );
          }
        }
      }
      return validatePair(localCandidate, remoteCandidate);
    }

    final all = {for (var index = 0; index < units.length; index++) index};
    if (!await validWhenReverting(all)) {
      // 本机基线本身未通过隔离校验时全部降级为冲突，避免静默写入损坏数据。
      var result = merge;
      for (final unit in units) {
        result = result.markAggregateConflict(
          unit.conflictTargetId,
          reason: 'validation',
        );
      }
      return result;
    }
    var selected = Set<int>.from(all);
    var improved = true;
    while (improved) {
      improved = false;
      for (final index in selected.toList()) {
        final trial = Set<int>.from(selected)..remove(index);
        if (await validWhenReverting(trial)) {
          selected = trial;
          improved = true;
        }
      }
    }
    var result = merge;
    for (final index in selected) {
      result = result.markAggregateConflict(
        units[index].conflictTargetId,
        reason: 'validation',
      );
    }
    return result;
  }

  @override
  Future<ApplySyncResult> applyMerged(
    MergeResult merge, {
    required String expectedLocalFingerprint,
    required SyncSnapshot preSyncSnapshot,
  }) => _withAttachmentGuard(() async {
    await fileStorage.savePreSyncSnapshot(preSyncSnapshot);
    var changedRows = 0;
    await _applyChanges(expectedLocalFingerprint, () async {
      for (final outcome in merge.aggregates) {
        if (!outcome.inScope || outcome.hasConflict) continue;
        if (aggregateDigestFromTables(outcome.mergedTables) ==
            aggregateDigestFromTables(outcome.localTables)) {
          continue;
        }
        changedRows += await _writeDelta(outcome.localTables, outcome.mergedTables);
      }
    });
    _pendingAttachmentKeys.clear();
    return ApplySyncResult(changedRows: changedRows);
  });

  Future<int> _writeDelta(Map<String,Map<String,SyncRow>> local,
      Map<String,Map<String,SyncRow>> merged) async {
    var changedRows = 0;
        final tables = <String>{
          ...local.keys,
          ...merged.keys,
        };
        for (final table in tables) {
          final spec = syncAggregateCatalog.tables[table];
          if (spec == null) continue;
          final localRows =
              local[table] ?? const <String, SyncRow>{};
          final mergedRows =
              merged[table] ?? const <String, SyncRow>{};
          final keys = <String>{...localRows.keys, ...mergedRows.keys};
          for (final key in keys) {
            final oldRow = localRows[key];
            final newRow = mergedRows[key];
            if (jsonValuesEqual(oldRow, newRow)) continue;
            if (newRow == null && oldRow != null) {
              await _deleteRow(spec, oldRow);
              changedRows++;
            } else if (newRow != null) {
              if (oldRow != null) {
                await _deleteRow(spec, oldRow);
              }
              await _insertRow(spec, newRow);
              changedRows++;
            }
          }
        }
    return changedRows;
  }

  Future<void> _applyChanges(String expectedLocalFingerprint, Future<void> Function() apply) async {
    await database.transaction(() async {
      await database.customStatement(
        'UPDATE missions SET updated_at=updated_at WHERE 0',
      );
      final current = await restoreSnapshot(database);
      if (current.fingerprint != expectedLocalFingerprint) {
        throw const SnapshotSyncLocalChangedException('本机数据已变化，请重新同步');
      }
      final triggers = await database
          .customSelect(
            "SELECT name,sql FROM sqlite_master WHERE type='trigger'",
          )
          .get();
      await database.customStatement('PRAGMA defer_foreign_keys=ON');
      for (final trigger in triggers) {
        final name = trigger.read<String>('name').replaceAll('"', '""');
        await database.customStatement('DROP TRIGGER "$name"');
      }
      await apply();
      // 记忆使用计数不参与同步；同步删除记忆条目时清理指向已删除条目的本机计数行。
      await database.customStatement(
        'DELETE FROM memory_usage WHERE item_id NOT IN (SELECT id FROM memory_items)',
      );
      for (final trigger in triggers) {
        await database.customStatement(trigger.read<String>('sql'));
      }
      if ((await database.customSelect('PRAGMA foreign_key_check').get())
          .isNotEmpty) {
        throw const FormatException('同步数据关联损坏，应用已回滚');
      }
    });
  }

  @override
  String get cleanupDeviceId => deviceId();

  @override
  Future<LocalDiskUsage> localDiskUsage() => fileStorage.diskUsage();

  @override
  Future<void> validateCleanup(SyncSnapshot snapshot) async {
    if (snapshot.schemaVersion != database.schemaVersion ||
        snapshot.schemaFingerprint != await schemaFingerprint(database) ||
        snapshot.tables.keys.toSet().difference(syncAggregateCatalog.tables.keys.toSet()).isNotEmpty ||
        !snapshot.tables.keys.toSet().containsAll(syncAggregateCatalog.tables.keys)) {
      throw const SnapshotSyncSchemaMismatchException('数据结构与当前应用不一致，请更新应用后重试。');
    }
    final dataset = SyncDataset.fromSnapshot(syncAggregateCatalog, snapshot);
    final keys = snapshot.attachments.map((a) => a.key).toSet();
    if (!keys.containsAll(referencedAttachmentKeys(dataset)) || !await _validateDataset(dataset, keys)) {
      throw const SnapshotSyncException('数据关联校验失败，未执行删除。');
    }
  }

  @override
  Future<void> applyCleanup(SyncSnapshot snapshot, String fingerprint, Set<DataCategory> selected) =>
      _withAttachmentGuard(() async {
    final retained = SyncDataset.fromSnapshot(syncAggregateCatalog, snapshot);
    final removed = {...await fileStorage.preSyncAttachmentKeys()};
    await _applyChanges(fingerprint, () async {
      final current = SyncDataset.fromRows(syncAggregateCatalog, await _readSyncTables());
      removed.addAll(referencedAttachmentKeys(current));
      await _writeDelta(current.tables, retained.tables);
      if (selected.contains(DataCategory.sessions)) {
        final settings = await database.select(database.appSettings).get();
        final caches = settings.where((row) => DriftSessionStore.isDerivedSetting(row.key) ||
            row.key.startsWith(sessionFolderSettingPrefix));
        for (final cache in caches) {
          await (database.delete(database.appSettings)..where((t) => t.key.equals(cache.key))).go();
        }
      }
      if (selected.contains(DataCategory.tasks)) {
        await database.customStatement('DELETE FROM proactive_inbox');
        await database.customStatement("DELETE FROM analysis_jobs WHERE scope='mission'");
      }
      if (selected.contains(DataCategory.goals)) {
        await database.customStatement('UPDATE proactive_inbox SET goal_id=NULL');
        await database.customStatement("DELETE FROM analysis_jobs WHERE scope IN ('goal','node')");
      }
      if (selected.contains(DataCategory.analysis)) {
        await database.customStatement('DELETE FROM analysis_jobs');
      }
      await savePendingUpload(null);
      await writePendingConflictCount(0);
    });
    await fileStorage.clearHistory();
    removed.removeAll(referencedAttachmentKeys(retained));
    removed.removeAll(_pendingAttachmentKeys);
    if (removeDeletedReferences case final cleanup?) {
      await cleanup(removed);
    } else {
      for (final key in removed) {
        validateAttachmentKey(key);
        await attachmentStore.delete(key);
      }
    }
  });

  @override
  Future<void> restorePreSyncSnapshot(
    SyncSnapshot snapshot,
  ) => _withAttachmentGuard(() async {
    if (snapshot.schemaVersion != database.schemaVersion ||
        snapshot.schemaFingerprint != await schemaFingerprint(database)) {
      throw const SnapshotSyncSchemaMismatchException('同步前快照与当前数据库版本不一致，无法还原');
    }
    final dataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      snapshot,
    ).retainCatalog(syncAggregateCatalog);
    final attachmentKeys = snapshot.attachments.map((a) => a.key).toSet();
    if (!await _validateDataset(dataset, attachmentKeys)) {
      throw const FormatException('同步前快照校验不通过，未还原');
    }
    final rows = dataset.toRows();
    final catalogTables = syncAggregateCatalog.tables.keys.toSet();
    await database.transaction(() async {
      await database.customStatement(
        'UPDATE missions SET updated_at=updated_at WHERE 0',
      );
      final triggers = await database
          .customSelect(
            "SELECT name,sql FROM sqlite_master WHERE type='trigger'",
          )
          .get();
      await database.customStatement('PRAGMA defer_foreign_keys=ON');
      for (final trigger in triggers) {
        final name = trigger.read<String>('name').replaceAll('"', '""');
        await database.customStatement('DROP TRIGGER "$name"');
      }
      for (final table in catalogTables) {
        if (table == 'app_settings') {
          final existing = await database
              .customSelect('SELECT key FROM app_settings')
              .get();
          for (final row in existing) {
            final key = row.read<String>('key');
            if (syncAggregateCatalog.classifySettingKey(key) !=
                SettingKeyClassification.excluded) {
              await database.customStatement(
                'DELETE FROM app_settings WHERE key=?',
                [key],
              );
            }
          }
        } else {
          await database.customStatement('DELETE FROM "$table"');
        }
      }
      for (final table in database.allTables) {
        final name = table.actualTableName;
        if (!catalogTables.contains(name)) continue;
        final tableRows = rows[name];
        if (tableRows == null) continue;
        final columns = table.$columns.map((c) => c.$name).toList();
        final sql =
            'INSERT INTO "$name" (${columns.map((c) => '"$c"').join(',')}) VALUES (${List.filled(columns.length, '?').join(',')})';
        for (final row in tableRows) {
          await database.customStatement(sql, [
            for (final column in columns) row[column],
          ]);
        }
      }
      await database.customStatement(
        'DELETE FROM memory_usage WHERE item_id NOT IN (SELECT id FROM memory_items)',
      );
      for (final trigger in triggers) {
        await database.customStatement(trigger.read<String>('sql'));
      }
      if ((await database.customSelect('PRAGMA foreign_key_check').get())
          .isNotEmpty) {
        throw const FormatException('同步前快照关联损坏，还原已回滚');
      }
    });
    await fileStorage.clearBaseline();
    await writePendingConflictCount(0);
  });

  @override
  Future<bool> hasAttachment(String key) async =>
      (await attachmentStore.listKeys()).contains(key);

  @override
  Future<Uint8List> readAttachment(String key) => attachmentStore.read(key);

  @override
  Future<void> writeAttachment(
    SnapshotAttachment attachment,
    Uint8List bytes,
  ) => _withAttachmentGuard(() async {
    try {
      validateAttachmentKey(attachment.key);
    } on ArgumentError {
      throw const FormatException('附件存储键无效');
    }
    if (bytes.length != attachment.bytes ||
        sha256Hex(bytes) != attachment.sha256) {
      throw const FormatException('附件校验值不匹配，未写入');
    }
    final keys = await attachmentStore.listKeys();
    if (keys.contains(attachment.key)) {
      final existing = await attachmentStore.read(attachment.key);
      if (existing.length == attachment.bytes &&
          sha256Hex(existing) == attachment.sha256) {
        return;
      }
      throw SnapshotSyncException('本机附件 ${attachment.key} 与云端同键内容不同，已保留本机附件');
    }
    await attachmentStore.writeNew(attachment.key, bytes);
    _pendingAttachmentKeys.add(attachment.key);
  });

  @override
  Future<Set<String>> preservedAttachmentKeys() =>
      fileStorage.preSyncAttachmentKeys();

  @override
  Future<PendingUpload?> readPendingUpload() async => PendingUpload.tryFromJson(
    await _readSetting('${snapshotSyncSettingPrefix}pendingUpload'),
  );

  @override
  Future<void> savePendingUpload(PendingUpload? upload) async {
    if (upload == null) {
      await (database.delete(database.appSettings)..where(
            (table) =>
                table.key.equals('${snapshotSyncSettingPrefix}pendingUpload'),
          ))
          .go();
    } else {
      await _writeSetting(
        '${snapshotSyncSettingPrefix}pendingUpload',
        jsonEncode(upload.toJson()),
      );
    }
  }

  Future<Map<String, List<Map<String, Object?>>>> _readSyncTables() async {
    final tables = syncAggregateCatalog.tables.keys.toSet();
    final captured = await captureDatabaseRows(
      database,
      tables: tables,
      filter: (table, row) =>
          table != 'app_settings' ||
          syncAggregateCatalog.classifySettingKey(row['key']) !=
              SettingKeyClassification.excluded,
    );
    final rows = captured.tables;
    final sessionRows =
        rows['assistant_sessions'] ?? const <Map<String, Object?>>[];
    final sessionIds = {for (final row in sessionRows) row['id'] as String};
    final settingsRows = rows['app_settings'] ?? const <Map<String, Object?>>[];
    rows['app_settings'] = [
      for (final row in settingsRows)
        if (syncAggregateCatalog.classifySettingKey(row['key']) !=
                SettingKeyClassification.sessionFolder ||
            sessionIds.contains(
              (row['key'] as String).substring(
                sessionFolderSettingPrefix.length,
              ),
            ))
          row,
    ];
    rows['assistant_sessions'] = [
      for (final row in sessionRows)
        {...row, 'writer_token': null, 'writer_lease_until': null},
    ];
    return rows;
  }

  SyncDataset _copyDataset(SyncDataset source) => SyncDataset({
    for (final table in syncAggregateCatalog.tables.keys)
      table: {
        for (final row
            in (source.tables[table] ?? const <String, SyncRow>{}).entries)
          row.key: Map<String, Object?>.of(row.value),
      },
  });

  void _replaceAggregate(
    SyncDataset target,
    Map<String, Map<String, SyncRow>> remove,
    Map<String, Map<String, SyncRow>> add,
  ) {
    final tables = {...remove.keys, ...add.keys};
    for (final table in tables) {
      final map = target.tables[table] ??= <String, SyncRow>{};
      for (final key in remove[table]?.keys ?? const <String>[]) {
        map.remove(key);
      }
      for (final row in (add[table] ?? const <String, SyncRow>{}).entries) {
        map[row.key] = Map<String, Object?>.of(row.value);
      }
    }
  }

  Future<bool> _validateDataset(
    SyncDataset dataset,
    Set<String> attachmentKeys,
  ) async {
    final rows = dataset.toRows();
    if (!_validateColumnsAndOwnership(rows)) return false;
    for (final entry in rows.entries) {
      for (final row in entry.value) {
        for (final field in row.entries) {
          if ((field.key.endsWith('_json') ||
                  (entry.key == 'assistant_session_records' &&
                      field.key == 'data')) &&
              field.value is String) {
            try {
              jsonDecode(field.value as String);
            } on FormatException {
              return false;
            }
          }
        }
      }
    }
    try {
      _validateSessionSequences(rows);
    } on FormatException {
      return false;
    }
    final stage = await openBackupValidationDatabase();
    try {
      await stage.transaction(() => replaceBackupRows(stage, rows));
      final repository = DriftMissionRepository(stage);
      final details = await repository.findAllDetails();
      if (details.length != (rows['missions']?.length ?? 0)) return false;
      if (details
              .where((detail) => detail.phase == MissionPhase.running)
              .length >
          1) {
        return false;
      }
      final business = await repository.businessAttachmentKeys();
      final sessions = await repository.sessionAttachmentKeys();
      if (!attachmentKeys.containsAll(business) ||
          !attachmentKeys.containsAll(sessions)) {
        return false;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      await stage.close();
    }
  }

  bool _validateColumnsAndOwnership(
    Map<String, List<Map<String, Object?>>> rows,
  ) {
    final expectedColumns = <String, Set<String>>{};
    for (final table in database.allTables) {
      final name = table.actualTableName;
      if (!syncAggregateCatalog.tables.containsKey(name)) continue;
      expectedColumns[name] = {
        for (final column in table.$columns) column.$name,
      };
    }
    for (final entry in rows.entries) {
      final expected = expectedColumns[entry.key];
      if (expected == null) continue;
      for (final row in entry.value) {
        if (row.length != expected.length ||
            !row.keys.every(expected.contains)) {
          return false;
        }
      }
    }
    final nodes = <String, Map<String, Object?>>{};
    for (final row in rows['goal_nodes'] ?? const <Map<String, Object?>>[]) {
      final id = row['id'];
      if (id is! String) return false;
      nodes[id] = row;
    }
    for (final node in nodes.values) {
      final parentId = node['parent_node_id'];
      if (parentId != null) {
        final parent = nodes[parentId];
        if (parent == null || parent['goal_id'] != node['goal_id']) {
          return false;
        }
      }
      var current = node;
      final seen = <String>{};
      while (true) {
        final id = current['id'];
        if (id is! String || !seen.add(id)) return false;
        final nextId = current['parent_node_id'];
        if (nextId == null) break;
        final next = nodes[nextId];
        if (next == null) return false;
        current = next;
      }
    }
    for (final row in rows['missions'] ?? const <Map<String, Object?>>[]) {
      final nodeId = row['goal_node_id'];
      if (nodeId == null) continue;
      final node = nodes[nodeId];
      if (node == null || node['goal_id'] != row['goal_id']) return false;
    }
    for (final row in rows['records'] ?? const <Map<String, Object?>>[]) {
      final nodeId = row['goal_node_id'];
      if (nodeId == null) continue;
      final node = nodes[nodeId];
      if (node == null || node['goal_id'] != row['goal_id']) return false;
    }
    return true;
  }

  void _validateSessionSequences(Map<String, List<Map<String, Object?>>> rows) {
    final recordRows = rows['assistant_session_records'];
    if (recordRows == null) return;
    final sequences = <String, List<int>>{};
    for (final row in recordRows) {
      final sessionId = row['session_id'];
      final sequence = row['sequence'];
      if (sessionId is! String || sequence is! int) {
        throw const FormatException('会话记录缺少会话号或序号');
      }
      (sequences[sessionId] ??= []).add(sequence);
    }
    for (final list in sequences.values) {
      list.sort();
      for (var index = 0; index < list.length; index++) {
        if (list[index] != index) {
          throw const FormatException('会话日志序号不连续');
        }
      }
    }
  }

  Future<void> _deleteRow(SyncTableSpec spec, Map<String, Object?> row) {
    final where = spec.primaryKey
        .map((c) => '${_quoteIdentifier(c)}=?')
        .join(' AND ');
    return database.customStatement(
      'DELETE FROM ${_quoteIdentifier(spec.table)} WHERE $where',
      [for (final column in spec.primaryKey) row[column]],
    );
  }

  Future<void> _insertRow(SyncTableSpec spec, Map<String, Object?> row) {
    final columns = row.keys.toList();
    final sql =
        'INSERT INTO ${_quoteIdentifier(spec.table)} (${columns.map(_quoteIdentifier).join(',')}) '
        'VALUES (${List.filled(columns.length, '?').join(',')})';
    return database.customStatement(sql, [for (final c in columns) row[c]]);
  }

  static String _quoteIdentifier(String value) =>
      '"${value.replaceAll('"', '""')}"';

  Future<void> _lock() => database.customStatement(
    'UPDATE analysis_jobs SET source_version=source_version WHERE 0',
  );

  Future<String?> _readSetting(String key) async => (await (database.select(
    database.appSettings,
  )..where((row) => row.key.equals(key))).getSingleOrNull())?.value;

  Future<void> _writeSetting(String key, String value) => database
      .into(database.appSettings)
      .insertOnConflictUpdate(
        AppSettingsCompanion.insert(
          key: key,
          value: value,
          updatedAt: _clock().toUtc().millisecondsSinceEpoch,
        ),
      );
}

class _ChangeUnit {
  const _ChangeUnit({required this.conflictTargetId, required this.outcomes});

  final String conflictTargetId;
  final List<AggregateMergeOutcome> outcomes;
}
