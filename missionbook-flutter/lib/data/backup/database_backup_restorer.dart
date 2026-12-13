import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Table, TableInfo;
import 'package:uuid/uuid.dart';

import '../../application/attachments/attachment_coordinator.dart';
import '../../application/attachments/attachment_file_service.dart';
import '../../application/backup/backup_service.dart';
import '../local/app_database.dart';
import '../local/database_schema_helpers.dart';
import 'backup_archive.dart' hide developmentManifestEntry;
import 'backup_archive_v3.dart';
import 'backup_manifest.dart' hide backupManifestEntry;
import 'development_archive_store.dart';
import 'development_backup.dart';
import 'local_resources.dart';

typedef _Rows = Map<String, List<Map<String, Object?>>>;

/// 文件夹归属键与 [DriftSessionStore] 内的写入前缀保持一致；
/// 开发偏好只走安全存储白名单，数据库内同前缀键不进入业务恢复。
const _folderKeyPrefix = 'assistant.sessionFolder.';
const _developmentSettingPrefix = 'assistant_development_';
const _assistantSettingPrefix = 'assistant_';
const _assistantTableNames = {
  'assistant_sessions',
  'assistant_session_records',
};
const _appSettingsTableName = 'app_settings';

/// 一次校验后保留的解析结果；用预览实例做身份键，恢复只能消费同一实例。
class _PendingRestore {
  _PendingRestore({
    required this.owner,
    required this.prepared,
    required this.snapshotFingerprint,
  });

  final DatabaseBackupRestorer owner;
  final PreparedBackup prepared;
  final String snapshotFingerprint;
  bool used = false;
}

/// 先在隔离库校验（由 `prepareBackupArchive` 完成），再按选中分区在一个
/// 数据库事务内替换表与设置键，附件换新键并重映射，提交后写开发归档。
class DatabaseBackupRestorer implements BackupRestorer {
  DatabaseBackupRestorer({
    required this.database,
    required this.files,
    required this.attachments,
    this.localResources,
    DevelopmentArchiveStore? developmentArchives,
  }) : developmentArchives =
           developmentArchives ?? createDevelopmentArchiveStore();

  final AppDatabase database;
  final AttachmentStore files;
  final AttachmentCoordinator attachments;
  final LocalResourceStore? localResources;
  final DevelopmentArchiveStore developmentArchives;

  _PendingRestore? _pending;

  @override
  Future<RestorePreview> prepareRestore(Uint8List bytes) async {
    final prepared = await prepareBackupArchive(
      database: database,
      bytes: bytes,
    );
    final snapshot = await database.transaction(_fingerprint);
    _pending = _PendingRestore(
      owner: this,
      prepared: prepared,
      snapshotFingerprint: snapshot,
    );
    return prepared.preview;
  }

  @override
  Future<BackupRestoreResult> restore(
    RestorePreview preview,
    Set<BackupSection> selection,
  ) async {
    final pending = _pending;
    if (pending == null ||
        !identical(preview, pending.prepared.preview) ||
        !identical(pending.owner, this) ||
        pending.used) {
      throw StateError('请重新选择备份并校验');
    }
    final prepared = pending.prepared;
    final archive = prepared.archive;
    final legacy = preview.formatVersion == backupFormatVersion;
    // v2 备份仍按全量替换：selection 由 preview.replaceable 决定。
    final targets = legacy ? preview.replaceable : selection;
    final available = {for (final info in archive.sections) info.section};
    if (!available.containsAll(targets)) {
      throw StateError('所选分区不在本次备份中，请重新校验备份');
    }
    pending.used = true;
    return attachments.synchronized(() async {
      final written = <String>[];
      var committed = false;
      try {
        // 同名原件也换新键，失败或断电不会覆盖当前数据库正在引用的文件。
        final remap = <String, String>{};
        final owner = 'restore-${const Uuid().v4()}';
        for (final key in _referencedAttachmentKeys(prepared.rows, targets)) {
          final content = archive.attachments[key];
          // 未导出或清单外的附件按“缺失附件”处理，保留原键交给上层提示。
          if (content == null) continue;
          final extension = key.split('.').last;
          final newKey = 'attachments/$owner/${const Uuid().v4()}.$extension';
          await files.writeNew(newKey, content);
          written.add(newKey);
          remap[key] = newKey;
        }
        final rows = _remapRows(prepared.rows, targets, remap);
        await database.transaction(() async {
          // 先写一次空更新，确保后续指纹比对与替换在同一写事务内。
          await database.customStatement(
            'UPDATE missions SET updated_at=updated_at WHERE 0',
          );
          if (await _fingerprint() != pending.snapshotFingerprint) {
            throw StateError('校验后当前数据已变化，本次未恢复，请重新校验备份');
          }
          await _replaceSections(database, rows, targets);
          // 本机待办队列不备份也不回填；恢复成功后必然为空。
          await database.customStatement(
            'DELETE FROM "$proactiveInboxTableName"',
          );
        });
        committed = true;
        // 数据库已提交；本机资源与开发归档写回失败不能谎报“原数据已保留”。
        try {
          await localResources?.apply(
            archive.resourceFiles,
            legacy ? null : targets,
          );
          if (!legacy && archive.developmentFiles.isNotEmpty) {
            await developmentArchives.writeArchives(
              _developmentArchive(archive),
              archive.developmentFiles,
            );
          }
        } catch (error) {
          throw BackupRestoreCommittedException(
            '$backupRestoreCommittedMessage（$error）',
          );
        }
        return BackupRestoreResult(preview.rows, written.length);
      } finally {
        if (!committed) {
          // 写入阶段失败已整体回滚，同一份校验计划仍可重试。
          pending.used = false;
          for (final key in written) {
            try {
              await files.delete(key);
            } catch (_) {
              /* 新孤立文件由下次启动清理。 */
            }
          }
        }
      }
    });
  }

  /// 选中分区映射到的表名；`app_settings` 由分区键过滤单独处理，
  /// `proactive_inbox` 是本机队列，不随任何分区覆盖。
  Set<String> _targetTables(Set<BackupSection> targets) => {
    for (final table in database.allTables)
      if (table.actualTableName != _appSettingsTableName &&
          table.actualTableName != proactiveInboxTableName &&
          (_assistantTableNames.contains(table.actualTableName)
              ? targets.contains(BackupSection.assistant)
              : targets.contains(BackupSection.business)))
        table.actualTableName,
  };

  /// 只写选中分区行实际引用的附件；未选行引用的原件保持原状。
  Set<String> _referencedAttachmentKeys(
    _Rows rows,
    Set<BackupSection> targets,
  ) {
    final keys = <String>{};
    void collect(Object? value) {
      if (value is Map) {
        for (final entry in value.entries) {
          if (entry.key == 'attachment_storage_key' && entry.value is String) {
            final key = entry.value as String;
            if (key.isNotEmpty) keys.add(key);
          } else {
            collect(entry.value);
          }
        }
      } else if (value is List) {
        for (final item in value) {
          collect(item);
        }
      }
    }

    for (final name in _targetTables(targets)) {
      for (final row in rows[name] ?? const []) {
        final storageKey = row['attachment_storage_key'];
        if (storageKey is String && storageKey.isNotEmpty) keys.add(storageKey);
        final result = row['result_json'];
        if (result is String) {
          try {
            collect(jsonDecode(result));
          } catch (_) {
            /* 已由校验阶段拒绝非法 JSON；此处仅防御。 */
          }
        }
        if (name == 'assistant_session_records') {
          final data = row['data'];
          if (data is String) {
            try {
              collect(jsonDecode(data));
            } catch (_) {
              /* 同上。 */
            }
          }
        }
      }
    }
    return keys;
  }

  _Rows _remapRows(
    _Rows source,
    Set<BackupSection> targets,
    Map<String, String> remap,
  ) {
    final tableNames = _targetTables(targets);
    final result = <String, List<Map<String, Object?>>>{};
    for (final entry in source.entries) {
      if (entry.key != _appSettingsTableName &&
          !tableNames.contains(entry.key)) {
        continue;
      }
      result[entry.key] = [
        for (final row in entry.value)
          {
            for (final field in row.entries)
              field.key: _remapField(row, entry.key, field, remap),
          },
      ];
    }
    return result;
  }

  Object? _remapField(
    Map<String, Object?> row,
    String table,
    MapEntry<String, Object?> field,
    Map<String, String> remap,
  ) {
    final value = field.value;
    if (field.key == 'attachment_storage_key' && value is String) {
      // 缺失附件保留原键，由上层按“来源附件不在本机”处理。
      return remap[value] ?? value;
    }
    if (table == 'assistant_sessions' &&
        {'writer_token', 'writer_lease_until'}.contains(field.key)) {
      return null;
    }
    if (table == 'operation_receipts' &&
        row['kind'] == 'missionExecutionArchive' &&
        field.key == 'result_json' &&
        value is String) {
      return jsonEncode(_remapArchive(jsonDecode(value), remap));
    }
    if (table == 'assistant_session_records' &&
        field.key == 'data' &&
        value is String) {
      return jsonEncode(_remapArchive(jsonDecode(value), remap));
    }
    return value;
  }

  Object? _remapArchive(Object? value, Map<String, String> remap) {
    if (value is List) {
      return [for (final item in value) _remapArchive(item, remap)];
    }
    if (value is Map) {
      return {
        for (final entry in value.entries)
          entry.key:
              entry.key == 'attachment_storage_key' && entry.value is String
              ? remap[entry.value] ?? entry.value
              : _remapArchive(entry.value, remap),
      };
    }
    return value;
  }

  /// 只删除并写入选中分区的表；未选表与未选设置键保持当前值。
  Future<void> _replaceSections(
    AppDatabase db,
    _Rows rows,
    Set<BackupSection> targets,
  ) async {
    final triggers = await db
        .customSelect("SELECT name,sql FROM sqlite_master WHERE type='trigger'")
        .get();
    await db.customStatement('PRAGMA defer_foreign_keys=ON');
    for (final trigger in triggers) {
      final name = trigger.read<String>('name').replaceAll('"', '""');
      await db.customStatement('DROP TRIGGER "$name"');
    }
    final tableNames = _targetTables(targets);
    for (final table in db.allTables.toList().reversed) {
      final name = table.actualTableName;
      if (name == _appSettingsTableName ||
          !tableNames.contains(name) ||
          !rows.containsKey(name)) {
        continue;
      }
      await db.customStatement('DELETE FROM "$name"');
    }
    for (final table in db.allTables) {
      final name = table.actualTableName;
      if (name == _appSettingsTableName || !tableNames.contains(name)) {
        continue;
      }
      final tableRows = rows[name];
      if (tableRows == null) continue;
      await _insertRows(db, table, tableRows);
    }
    final settingsTable = db.allTables
        .where((table) => table.actualTableName == _appSettingsTableName)
        .firstOrNull;
    final settings = rows[_appSettingsTableName];
    if (settingsTable != null && settings != null) {
      // business 只替换业务设置键；文件夹、开发偏好与助手本机设置保留。
      if (targets.contains(BackupSection.business)) {
        await db.customStatement(
          'DELETE FROM "$_appSettingsTableName" '
          'WHERE key NOT GLOB ? AND key NOT GLOB ? AND key NOT GLOB ?',
          [
            '$_folderKeyPrefix*',
            '$_developmentSettingPrefix*',
            '$_assistantSettingPrefix*',
          ],
        );
        await _insertRows(db, settingsTable, [
          for (final row in settings)
            if (!_isFolderKey(row['key']) &&
                !_isDevelopmentKey(row['key']) &&
                !_isAssistantKey(row['key']))
              row,
        ]);
      }
      // assistant 只替换选中会话的文件夹归属键，不触碰其他设置。
      if (targets.contains(BackupSection.assistant)) {
        await db.customStatement(
          'DELETE FROM "$_appSettingsTableName" WHERE key GLOB ?',
          ['$_folderKeyPrefix*'],
        );
        await _insertRows(db, settingsTable, [
          for (final row in settings)
            if (_isFolderKey(row['key'])) row,
        ]);
      }
    }
    for (final trigger in triggers) {
      await db.customStatement(trigger.read<String>('sql'));
    }
    if ((await db.customSelect('PRAGMA foreign_key_check').get()).isNotEmpty) {
      throw const FormatException('备份数据关联损坏，恢复已回滚');
    }
  }

  Future<void> _insertRows(
    AppDatabase db,
    TableInfo<Table, dynamic> table,
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return;
    final columns = table.$columns.map((column) => column.$name).toList();
    final sql =
        'INSERT INTO "${table.actualTableName}" '
        '(${columns.map((name) => '"$name"').join(',')}) '
        'VALUES (${List.filled(columns.length, '?').join(',')})';
    for (final row in rows) {
      await db.customStatement(sql, [
        for (final column in columns) row[column],
      ]);
    }
  }

  DevelopmentArchive _developmentArchive(BackupArchiveV3 archive) =>
      DevelopmentArchive(
        backupId: _developmentBackupId(archive),
        sessions: [
          for (final session in archive.developmentSessions)
            DevelopmentSessionArchive(
              sessionId: session.sessionId,
              title: session.title,
              updatedAt: session.updatedAt,
              bytes: session.bytes,
              sha256: session.sha256,
              entry: session.entry,
            ),
        ],
        failed: [for (final message in archive.developmentFailures) message],
        workspaces: [
          for (final path in archive.workspaces)
            (path: path, sessionIds: const <String>[]),
        ],
      );

  /// 归档目录沿用导出时写入清单的 backupId，便于追溯；缺失时退化为新 ID。
  String _developmentBackupId(BackupArchiveV3 archive) {
    final raw = archive.developmentFiles[developmentManifestEntry];
    if (raw == null) return const Uuid().v4();
    try {
      final decoded = jsonDecode(utf8.decode(raw));
      final id = decoded is Map ? decoded['backupId'] : null;
      if (id is String && id.isNotEmpty) return id;
    } catch (_) {
      /* 清单结构已在校验阶段检查，这里只防御读取失败。 */
    }
    return const Uuid().v4();
  }

  bool _isFolderKey(Object? key) =>
      key is String && key.startsWith(_folderKeyPrefix);

  bool _isDevelopmentKey(Object? key) =>
      key is String && key.startsWith(_developmentSettingPrefix);

  bool _isAssistantKey(Object? key) =>
      key is String && key.startsWith(_assistantSettingPrefix);

  /// 校验后、提交前的原数据快照，用来拒绝“校验后数据已变化”的覆盖。
  Future<String> _fingerprint() async {
    final snapshot = <String, List<String>>{};
    for (final table in database.allTables) {
      // 后台队列调度、会话续租、使用计数与本机待办队列不是需要用户覆盖确认的业务内容。
      if (table.actualTableName == 'analysis_jobs' ||
          table.actualTableName == 'memory_usage' ||
          table.actualTableName == proactiveInboxTableName) {
        continue;
      }
      final rows = await database
          .customSelect('SELECT * FROM "${table.actualTableName}"')
          .get();
      snapshot[table.actualTableName] = rows.map((row) {
        final value = Map<String, Object?>.from(row.data);
        if (table.actualTableName == 'assistant_sessions') {
          value.remove('writer_token');
          value.remove('writer_lease_until');
        }
        return jsonEncode(value);
      }).toList()..sort();
    }
    return sha256.convert(utf8.encode(jsonEncode(snapshot))).toString();
  }
}
