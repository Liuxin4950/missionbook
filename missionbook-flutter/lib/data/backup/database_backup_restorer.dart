import 'dart:convert';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../../application/attachments/attachment_coordinator.dart';
import '../../application/attachments/attachment_file_service.dart';
import '../../application/backup/backup_service.dart';
import '../local/app_database.dart';
import '../local/database_schema_helpers.dart';

import 'backup_archive_v3.dart';
import 'backup_schema.dart';
import 'backup_manifest.dart' hide backupManifestEntry;
import 'development_archive_store.dart';
import 'development_backup.dart';
import 'local_resources.dart';

typedef _Rows = Map<String, List<Map<String, Object?>>>;

/// 文件夹归属键与 [DriftSessionStore] 内的写入前缀保持一致；
/// 开发偏好只走安全存储白名单，数据库内同前缀键不进入业务恢复。
const _folderKeyPrefix = 'assistant.sessionFolder.';
const _assistantSettingPrefix = 'assistant_';
const _assistantTableNames = {
  'assistant_sessions',
  'assistant_session_records',
};
const _appSettingsTableName = 'app_settings';

/// 一次校验后保留的解析结果；用预览实例做身份键，恢复只能消费同一实例。
class _PendingRestore {
  _PendingRestore(this.prepared);

  final PreparedBackup prepared;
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
    _pending = _PendingRestore(prepared);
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
        pending.used) {
      throw StateError('请重新选择备份并校验');
    }
    final prepared = pending.prepared;
    final archive = prepared.archive;
    final targets = Set<BackupSection>.unmodifiable(selection);
    if (targets.isEmpty) throw StateError('请选择要恢复的分区');
    if (!preview.replaceable.containsAll(targets)) {
      throw StateError('所选分区不可替换，请重新校验备份');
    }
    final blockingReason = preview.selectionBlockingReason(targets);
    if (blockingReason != null) {
      throw StateError(blockingReason);
    }
    pending.used = true;
    return attachments.synchronized(() async {
      final written = <String>[];
      var committed = false;
      try {
        // 同名原件也换新键，失败或断电不会覆盖当前数据库正在引用的文件。
        final remap = <String, String>{};
        final owner = 'restore-${const Uuid().v4()}';
        final selectedKeys = {
          if (targets.contains(BackupSection.business))
            ...prepared.businessFiles,
          if (targets.contains(BackupSection.assistant))
            ...prepared.sessionFiles,
        };
        for (final key in selectedKeys) {
          final content = archive.attachments[key]!;
          final extension = key.split('.').last;
          final newKey = 'attachments/$owner/${const Uuid().v4()}.$extension';
          await files.writeNew(newKey, content);
          written.add(newKey);
          remap[key] = newKey;
        }
        final rows = _remapRows(prepared, targets, remap);
        late _Rows appliedRows;
        await database.transaction(() async {
          // 先写一次空更新，确保后续指纹比对与替换在同一写事务内。
          await database.customStatement(
            'UPDATE missions SET updated_at=updated_at WHERE 0',
          );
          if ((await restoreSnapshot(database)).fingerprint !=
              pending.prepared.fingerprint) {
            throw StateError('校验后当前数据已变化，本次未恢复，请重新校验备份');
          }
          final effectiveRows = await _applyMemoryGoalBoundary(
            rows,
            business: targets.contains(BackupSection.business),
            memory: targets.contains(BackupSection.memory),
          );
          appliedRows = effectiveRows;
          await replaceBackupRows(
            database,
            effectiveRows,
            business: targets.contains(BackupSection.business),
            memory: targets.contains(BackupSection.memory),
            assistant: targets.contains(BackupSection.assistant),
          );
        });
        committed = true;
        // 数据库已提交；本机资源与开发归档写回失败不能谎报“原数据已保留”。
        try {
          await localResources?.apply(archive.resourceFiles, targets);
          if (archive.developmentFiles.isNotEmpty &&
              developmentArchives.supportsWrite) {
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
        return BackupRestoreResult({
          for (final entry in appliedRows.entries)
            entry.key: entry.value.length,
        }, written.length);
      } finally {
        if (committed && identical(_pending, pending)) _pending = null;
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

  /// 保护选择性恢复时的目标关联：
  /// - 仅恢复业务、保留本机记忆时，禁止静默删除或改写依赖缺失目标的本机记忆；
  /// - 仅恢复记忆、保留本机业务时，仅跳过所属目标不在本机的目标级条目（绝不转为个人记忆）。
  Future<_Rows> _applyMemoryGoalBoundary(
    _Rows rows, {
    required bool business,
    required bool memory,
  }) async {
    if (business && !memory) {
      final backupGoalIds = {
        for (final row in rows['goals'] ?? const <Map<String, Object?>>[])
          if (row['id'] is String) row['id'] as String,
      };
      for (final table in backupMemoryTableNames) {
        final localRefs = await database
            .customSelect(
              'SELECT DISTINCT goal_id FROM "$table" WHERE goal_id IS NOT NULL',
            )
            .get();
        for (final row in localRefs) {
          if (!backupGoalIds.contains(row.read<String>('goal_id'))) {
            throw StateError(
              '本机保留的「笔记与技能」包含此备份中不存在的目标关联。'
              '为保护已有记忆，未执行静默删除；请同时勾选「笔记与技能」或先手动处理后再试。',
            );
          }
        }
      }
      return rows;
    }
    if (!memory || business) return rows;
    final liveGoalRows = await database.customSelect('SELECT id FROM goals').get();
    final liveGoalIds = {
      for (final row in liveGoalRows) row.read<String>('id'),
    };
    final filtered = Map<String, List<Map<String, Object?>>>.of(rows);
    if (filtered.containsKey('assistant_notes')) {
      filtered['assistant_notes'] = [
        for (final row in filtered['assistant_notes']!)
          if (row['goal_id'] == null || liveGoalIds.contains(row['goal_id']))
            row,
      ];
    }
    final keptSkillIds = <Object?>{};
    if (filtered.containsKey('assistant_skills')) {
      filtered['assistant_skills'] = [
        for (final row in filtered['assistant_skills']!)
          if (row['goal_id'] == null || liveGoalIds.contains(row['goal_id']))
            row,
      ];
      for (final row in filtered['assistant_skills']!) {
        keptSkillIds.add(row['id']);
      }
    }
    if (filtered.containsKey('assistant_skill_applications')) {
      filtered['assistant_skill_applications'] = [
        for (final row in filtered['assistant_skill_applications']!)
          if (keptSkillIds.contains(row['skill_id']) &&
              (row['goal_id'] == null || liveGoalIds.contains(row['goal_id'])))
            row,
      ];
    }
    return filtered;
  }

  /// 只复制需要替换字段的行。校验快照保持不变，失败重试重新分配新键。
  _Rows _remapRows(
    PreparedBackup prepared,
    Set<BackupSection> targets,
    Map<String, String> remap,
  ) {
    final business = targets.contains(BackupSection.business);
    final memory = targets.contains(BackupSection.memory);
    final assistant = targets.contains(BackupSection.assistant);
    bool selected(String name) => _assistantTableNames.contains(name)
        ? assistant
        : backupMemoryTableNames.contains(name)
        ? memory
        : business;

    Map<String, Object?> rewrite(String table, Map<String, Object?> row) {
      if (table == 'assistant_sessions') {
        return {...row, 'writer_token': null, 'writer_lease_until': null};
      }
      if (remap.isEmpty) return row;
      const key = 'attachment_storage_key';
      if (remap[row[key]] case final replacement?) {
        return {...row, key: replacement};
      }
      if (table == 'assistant_session_records' &&
          prepared.sessionFiles.isNotEmpty) {
        final file = sessionFileReference(row);
        if (file != null && remap.containsKey(file.key)) {
          file.data[key] = remap[file.key];
          return {...row, 'data': jsonEncode(file.data)};
        }
      }
      if (table == 'operation_receipts' &&
          row['kind'] == 'missionExecutionArchive') {
        final archive = jsonDecode(row['result_json'] as String) as Map;
        var changed = false;
        for (final item in archive['evidence_records'] as List? ?? const []) {
          if (remap[item[key]] case final replacement?) {
            item[key] = replacement;
            changed = true;
          }
        }
        if (changed) return {...row, 'result_json': jsonEncode(archive)};
      }
      return row;
    }

    return {
      for (final entry in prepared.archive.rows.entries)
        if (entry.key == _appSettingsTableName)
          entry.key: [
            for (final row in entry.value)
              if (_isFolderKey(row['key'])
                  ? assistant
                  : isBackupMemorySettingKey(row['key'])
                  ? memory
                  : business && !_isAssistantKey(row['key']))
                row,
          ]
        else if (entry.key != proactiveInboxTableName && selected(entry.key))
          entry.key: [for (final row in entry.value) rewrite(entry.key, row)],
    };
  }

  DevelopmentArchive _developmentArchive(BackupArchiveV3 archive) =>
      DevelopmentArchive(
        backupId: archive.developmentBackupId ?? const Uuid().v4(),
        sessions: archive.developmentSessions,
        failed: archive.developmentFailures,
        workspaces: [
          for (final path in archive.workspaces)
            (path: path, sessionIds: const <String>[]),
        ],
      );

  bool _isFolderKey(Object? key) =>
      key is String && key.startsWith(_folderKeyPrefix);

  bool _isAssistantKey(Object? key) =>
      key is String && key.startsWith(_assistantSettingPrefix);
}
