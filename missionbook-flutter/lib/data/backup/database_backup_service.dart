import 'dart:convert';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show sha256;

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../application/attachments/attachment_coordinator.dart';
import '../../application/backup/backup_service.dart';
import '../../application/settings/device_settings_ports.dart';
import '../assistant/drift_session_store.dart';
import '../cloud/drift_mission_sync_replica.dart';
import '../local/app_database.dart';
import '../local/database_schema_helpers.dart';
import '../repositories/drift_mission_repository.dart';
import 'backup_manifest.dart';
import 'backup_schema.dart';
import 'backup_writer.dart';
import 'backup_zip.dart' hide backupManifestEntry;
import 'development_backup.dart';
import 'local_resources.dart';

/// 文件夹归属键与 [DriftSessionStore] 内的写入前缀保持一致。
const _folderKeyPrefix = 'assistant.sessionFolder.';

/// 开发偏好存安全存储；数据库内若出现同前缀键也不进入业务/助手分区。
const _developmentSettingPrefix = 'assistant_development_';

/// SQLite 参数上限前分批，避免选中会话很多时占位符超限。
const _queryBatch = 500;

/// 一次数据库事务捕获的一致快照；附件键闭包与行数据来自同一快照。
class _BackupSnapshot {
  const _BackupSnapshot({
    required this.tables,
    required this.sessions,
    required this.records,
    required this.sessionTable,
    required this.recordTable,
    required this.references,
    required this.fingerprint,
    required this.capturedAt,
  });

  final Map<String, List<Map<String, Object?>>> tables;
  final List<AssistantSession> sessions;
  final List<AssistantSessionRecord> records;
  final String sessionTable;
  final String recordTable;
  final Set<String> references;
  final String fingerprint;
  final DateTime capturedAt;
}

/// 事务只捕获数据库快照；附件在共享互斥保护下逐项读取，编码和压缩不占写锁。
class DatabaseBackupService implements BackupExporter {
  DatabaseBackupService({
    required this.database,
    required this.readAttachment,
    this.attachments,
    this.localResources,
    this.development,
    this.developmentSource,
  });
  final AppDatabase database;
  final Future<Uint8List> Function(String key) readAttachment;
  final AttachmentCoordinator? attachments;
  final LocalResourceStore? localResources;
  final DevelopmentBackupExporter? development;
  final DevelopmentSessionSource? developmentSource;

  @override
  Future<Uint8List> create({
    Set<BackupResource> resources = defaultBackupResources,
  }) => createScoped(BackupScope(resources: resources));

  @override
  Future<Uint8List> createScoped(BackupScope scope) async {
    // 开发会话走网络导出，必须在附件共享互斥之外完成。
    final developmentResult = await _collectDevelopment(scope);
    final files =
        await (attachments?.synchronized(
              () => _collectFiles(scope, developmentResult),
            ) ??
            _collectFiles(scope, developmentResult));
    return compute(_encode, files);
  }

  @override
  Future<String?> exportToDevice(
    BackupScope scope,
    AppDevice device,
    String fileName,
  ) async {
    final developmentResult = await _collectDevelopment(scope);
    return writeBackup(
      device: device,
      fileName: fileName,
      fill: (sink) =>
          attachments?.synchronized(
            () => _streamFiles(sink, scope, developmentResult),
          ) ??
          _streamFiles(sink, scope, developmentResult),
    );
  }

  /// 内存整包：附件读入后与元数据一并交给 isolate 编码。
  Future<Map<String, Uint8List>> _collectFiles(
    BackupScope scope,
    DevelopmentBackupResult? developmentResult,
  ) async {
    final snapshot = await _captureSnapshot(scope);
    final attachmentBytes = <String, Uint8List>{};
    final attachmentInfos = <BackupAttachmentInfo>[];
    if (scope.assistant.includeAttachments) {
      for (final key in snapshot.references) {
        final bytes = await readAttachment(key);
        attachmentBytes[key] = bytes;
        attachmentInfos.add(_attachmentInfo(key, bytes));
      }
    }
    final metadata = await _metadataFiles(
      scope: scope,
      developmentResult: developmentResult,
      snapshot: snapshot,
      attachments: attachmentInfos,
    );
    return {...metadata, ...attachmentBytes};
  }

  /// 设备导出：附件逐项读出即写入归档，避免把全部附件同时驻留内存。
  Future<void> _streamFiles(
    BackupWriteSink sink,
    BackupScope scope,
    DevelopmentBackupResult? developmentResult,
  ) async {
    final snapshot = await _captureSnapshot(scope);
    final attachmentInfos = <BackupAttachmentInfo>[];
    if (scope.assistant.includeAttachments) {
      for (final key in snapshot.references) {
        final bytes = await readAttachment(key);
        attachmentInfos.add(_attachmentInfo(key, bytes));
        await sink.addBytes(key, bytes);
      }
    }
    final metadata = await _metadataFiles(
      scope: scope,
      developmentResult: developmentResult,
      snapshot: snapshot,
      attachments: attachmentInfos,
    );
    for (final entry in metadata.entries) {
      await sink.addBytes(entry.key, entry.value);
    }
  }

  BackupAttachmentInfo _attachmentInfo(String key, Uint8List bytes) =>
      BackupAttachmentInfo(
        key: key,
        bytes: bytes.length,
        sha256: sha256.convert(bytes).toString(),
      );

  /// 在一个事务内读取行数据与附件键闭包，保证导出侧一致快照。
  Future<_BackupSnapshot> _captureSnapshot(BackupScope scope) async {
    final sessionTable = database.assistantSessions.actualTableName;
    final recordTable = database.assistantSessionRecords.actualTableName;
    return database.transaction(() async {
      final assistant = scope.assistant;
      final sessions = await database.select(database.assistantSessions).get();
      final folderRows = await (database.select(
        database.appSettings,
      )..where((table) => table.key.like('$_folderKeyPrefix%'))).get();
      final folderBySession = <String, String>{
        for (final row in folderRows)
          row.key.substring(_folderKeyPrefix.length): row.value,
      };
      // 范围在快照内先解析成会话集合，再据此裁剪行数据。
      final sessionIds = _selectSessionIds(
        sessions,
        folderBySession,
        assistant,
      );
      final records = await _selectSessionRecords(sessionIds);
      final tables = <String, List<Map<String, Object?>>>{};
      for (final table in database.allTables) {
        final actual = table.actualTableName;
        // 本机待办队列不进入备份，恢复后由恢复器清空。
        if (actual == sessionTable ||
            actual == recordTable ||
            actual == proactiveInboxTableName) {
          continue;
        }
        final name = actual.replaceAll('"', '""');
        tables[actual] =
            (await database.customSelect('SELECT * FROM "$name"').get())
                .map((row) => row.data)
                .where(
                  (row) =>
                      actual != 'app_settings' ||
                      _keepSetting(row['key'], sessionIds),
                )
                .toList();
      }
      tables[sessionTable] = await _selectRows(sessionTable, 'id', sessionIds);
      tables[recordTable] = await _selectRows(
        recordTable,
        'session_id',
        sessionIds,
      );
      final references = <String>{
        ...await DriftMissionRepository(database).referencedAttachmentKeys(),
        // 会话记录当前不引用附件；保留扫描点，未来外置后自动纳入闭包。
        ..._referencedAttachmentKeys(records),
      };
      return _BackupSnapshot(
        tables: tables,
        sessions: [
          for (final session in sessions)
            if (sessionIds.contains(session.id)) session,
        ],
        records: records,
        sessionTable: sessionTable,
        recordTable: recordTable,
        references: references,
        fingerprint: await schemaFingerprint(database),
        capturedAt: DateTime.now().toUtc(),
      );
    });
  }

  /// 除附件字节外的全部条目；附件只以清单信息参与，字节由调用方按需写出。
  Future<Map<String, Uint8List>> _metadataFiles({
    required BackupScope scope,
    required DevelopmentBackupResult? developmentResult,
    required _BackupSnapshot snapshot,
    required List<BackupAttachmentInfo> attachments,
  }) async {
    final databaseJson = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'schemaVersion': database.schemaVersion,
          'tables': snapshot.tables,
        }),
      ),
    );
    final result = <String, Uint8List>{backupDatabaseEntry: databaseJson};
    final sessions = snapshot.sessions;
    final records = [...snapshot.records];
    Uint8List? conversationsJson;
    if (scope.assistant.includeReadableLog) {
      // 可阅读的会话日志与 SQL 使用同一事务快照，只含选中会话。
      records.sort((a, b) => a.sequence.compareTo(b.sequence));
      final bySession = <String, List<Map<String, Object?>>>{};
      for (final record in records) {
        (bySession[record.sessionId] ??= []).add({
          'sequence': record.sequence,
          'timestamp': DateTime.fromMillisecondsSinceEpoch(
            record.timestamp,
            isUtc: true,
          ).toIso8601String(),
          'type': record.type,
          'data': jsonDecode(record.data),
          'version': record.version,
          'ignorable': record.ignorable,
        });
      }
      conversationsJson = Uint8List.fromList(
        utf8.encode(
          const JsonEncoder.withIndent('  ').convert({
            'format': 'mission-book-assistant-conversations',
            'version': 1,
            'conversations': [
              for (final session in sessions)
                {
                  'id': session.id,
                  'title': session.title,
                  'createdAt': DateTime.fromMillisecondsSinceEpoch(
                    session.createdAt,
                    isUtc: true,
                  ).toIso8601String(),
                  'updatedAt': DateTime.fromMillisecondsSinceEpoch(
                    session.updatedAt,
                    isUtc: true,
                  ).toIso8601String(),
                  'missionId': session.missionId,
                  'goalId': session.goalId,
                  'nodeId': session.nodeId,
                  'records': bySession[session.id] ?? [],
                },
            ],
          }),
        ),
      );
      result['assistant-conversations.json'] = conversationsJson;
    }
    final local =
        await localResources?.collect(
          scope.resources,
          development: scope.development,
        ) ??
        const <String, Uint8List>{};
    result.addAll(local);
    if (developmentResult != null) result.addAll(developmentResult.files);
    final localSections = local.containsKey(localResourcesEntry)
        ? jsonDecode(utf8.decode(local[localResourcesEntry]!)) as Map
        : const <String, Object?>{};
    final localBytes = local[localResourcesEntry]?.length ?? 0;
    final speechBytes = local.entries
        .where((entry) => entry.key.startsWith(speechEntryPrefix))
        .fold<int>(0, (sum, entry) => sum + entry.value.length);
    final hasAssistantSettings = localSections.containsKey('assistantSettings');
    final hasLocalPreferences =
        localSections.containsKey('localProfile') ||
        localSections.containsKey('motion') ||
        localSections.containsKey('reminders');
    final hasSpeech = local.keys.any(
      (name) => name.startsWith(speechEntryPrefix),
    );
    final hasDevelopmentSettings = localSections.containsKey(
      'developmentSettings',
    );
    final developmentSessions =
        developmentResult != null && !developmentResult.isEmpty
        ? developmentResult
        : null;
    final sessionRows = snapshot.tables[snapshot.sessionTable]?.length ?? 0;
    final recordRows = snapshot.tables[snapshot.recordTable]?.length ?? 0;
    final sections = <BackupSectionInfo>[
      BackupSectionInfo(
        section: BackupSection.business,
        entry: backupDatabaseEntry,
        rows: {
          for (final entry in snapshot.tables.entries)
            if (entry.key != snapshot.sessionTable &&
                entry.key != snapshot.recordTable)
              entry.key: entry.value.length,
        },
        bytes: databaseJson.length,
      ),
      BackupSectionInfo(
        section: BackupSection.assistant,
        entry: backupDatabaseEntry,
        rows: {
          snapshot.sessionTable: sessionRows,
          snapshot.recordTable: recordRows,
        },
        bytes: databaseJson.length,
      ),
      if (conversationsJson != null)
        BackupSectionInfo(
          section: BackupSection.assistantReadable,
          entry: 'assistant-conversations.json',
          rows: {'conversations': sessions.length},
          bytes: conversationsJson.length,
        ),
      if (hasDevelopmentSettings)
        BackupSectionInfo(
          section: BackupSection.developmentSettings,
          entry: '$localResourcesEntry#developmentSettings',
          rows: const {},
          bytes: localBytes,
        ),
      if (developmentSessions != null)
        BackupSectionInfo(
          section: BackupSection.developmentSessions,
          entry: backupDevelopmentManifestEntry,
          rows: const {},
          bytes: developmentSessions.sessionBytes,
          sessions: developmentSessions.archive.sessions.length,
        ),
      if (hasAssistantSettings)
        BackupSectionInfo(
          section: BackupSection.assistantSettings,
          entry: '$localResourcesEntry#assistantSettings',
          rows: const {},
          bytes: localBytes,
        ),
      if (hasLocalPreferences)
        BackupSectionInfo(
          section: BackupSection.localPreferences,
          entry: '$localResourcesEntry#localPreferences',
          rows: const {},
          bytes: localBytes,
        ),
      if (hasSpeech)
        BackupSectionInfo(
          section: BackupSection.speechModel,
          entry: speechEntryPrefix,
          rows: const {},
          bytes: speechBytes,
        ),
    ];
    final manifest = BackupManifestV3(
      schemaVersion: database.schemaVersion,
      schemaFingerprint: snapshot.fingerprint,
      exportedAt: snapshot.capturedAt,
      scope: scope,
      sections: sections,
      attachments: attachments,
    );
    result['manifest.json'] = Uint8List.fromList(
      utf8.encode(
        const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
      ),
    );
    result['README.txt'] = Uint8List.fromList(
      utf8.encode(
        _readme(
          sessionRows: sessionRows,
          recordRows: recordRows,
          includeReadableLog: conversationsJson != null,
          hasDevelopmentSettings: hasDevelopmentSettings,
          developmentSessionCount:
              developmentSessions?.archive.sessions.length ?? 0,
          developmentFailedCount:
              developmentSessions?.archive.failed.length ?? 0,
          hasAssistantSettings: hasAssistantSettings,
          hasLocalPreferences: hasLocalPreferences,
          hasSpeech: hasSpeech,
        ),
      ),
    );
    return result;
  }

  Future<DevelopmentBackupResult?> _collectDevelopment(
    BackupScope scope,
  ) async {
    if (!scope.development.includeSessionLogs) return null;
    final exporter = development;
    if (exporter == null) {
      throw const DevelopmentExportException('开发环境未连接，无法导出会话归档');
    }
    return exporter.collect(scope.development, developmentSource);
  }

  /// 按 [AssistantScope] 把会话行收窄成会话编号集合；空指定会话等价于全部。
  Set<String> _selectSessionIds(
    List<AssistantSession> sessions,
    Map<String, String> folderBySession,
    AssistantScope scope,
  ) {
    switch (scope.mode) {
      case AssistantScopeMode.all:
        return {for (final session in sessions) session.id};
      case AssistantScopeMode.sessions:
        if (scope.sessionIds.isEmpty) {
          return {for (final session in sessions) session.id};
        }
        return {
          for (final session in sessions)
            if (scope.sessionIds.contains(session.id)) session.id,
        };
      case AssistantScopeMode.range:
        final from = scope.from?.toUtc().millisecondsSinceEpoch;
        final to = scope.to?.toUtc().millisecondsSinceEpoch;
        return {
          for (final session in sessions)
            if ((from == null || session.updatedAt >= from) &&
                (to == null || session.updatedAt <= to))
              session.id,
        };
      case AssistantScopeMode.folders:
        // 未分组会话的文件夹值为 null，按空串匹配。
        return {
          for (final session in sessions)
            if (scope.folders.contains(folderBySession[session.id] ?? ''))
              session.id,
        };
    }
  }

  Future<List<AssistantSessionRecord>> _selectSessionRecords(
    Set<String> sessionIds,
  ) async {
    if (sessionIds.isEmpty) return const [];
    final result = <AssistantSessionRecord>[];
    final list = sessionIds.toList();
    for (var start = 0; start < list.length; start += _queryBatch) {
      final chunk = list.sublist(
        start,
        math.min(start + _queryBatch, list.length),
      );
      final query = database.select(database.assistantSessionRecords)
        ..where((table) => table.sessionId.isIn(chunk));
      result.addAll(await query.get());
    }
    return result;
  }

  Future<List<Map<String, Object?>>> _selectRows(
    String table,
    String column,
    Set<String> values,
  ) async {
    if (values.isEmpty) return const [];
    final result = <Map<String, Object?>>[];
    final list = values.toList();
    final name = table.replaceAll('"', '""');
    final quotedColumn = column.replaceAll('"', '""');
    for (var start = 0; start < list.length; start += _queryBatch) {
      final chunk = list.sublist(
        start,
        math.min(start + _queryBatch, list.length),
      );
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = await database
          .customSelect(
            'SELECT * FROM "$name" WHERE "$quotedColumn" IN ($placeholders)',
            variables: [for (final value in chunk) Variable<String>(value)],
          )
          .get();
      result.addAll(rows.map((row) => row.data));
    }
    return result;
  }

  /// 非派生设置保留；文件夹键只保留选中会话；开发键不进入本次分区。
  bool _keepSetting(Object? key, Set<String> sessionIds) {
    if (key is! String) return true;
    if (DriftSessionStore.isDerivedSetting(key)) return false;
    if (DriftMissionSyncReplica.isLocalSetting(key)) return false;
    if (key.startsWith(_developmentSettingPrefix)) return false;
    if (key.startsWith(_folderKeyPrefix)) {
      return sessionIds.contains(key.substring(_folderKeyPrefix.length));
    }
    return true;
  }

  Set<String> _referencedAttachmentKeys(List<AssistantSessionRecord> records) {
    final keys = <String>{};
    for (final record in records) {
      final data = jsonDecode(record.data);
      final key = data is Map ? data['attachment_storage_key'] : null;
      if (key is String && key.isNotEmpty) keys.add(key);
    }
    return keys;
  }

  String _readme({
    required int sessionRows,
    required int recordRows,
    required bool includeReadableLog,
    required bool hasDevelopmentSettings,
    required int developmentSessionCount,
    required int developmentFailedCount,
    required bool hasAssistantSettings,
    required bool hasLocalPreferences,
    required bool hasSpeech,
  }) {
    return 'Mission Book 本地备份\n\n'
        '本 ZIP 未加密，包含会话日志、业务正文等敏感信息：请勿公开分享或上传到不受控的存储位置；API Key 等凭据不在包内，恢复后需重新填写；已导出的旧备份无法追溯加密或清除。\n\n'
        '本次包含：\n'
        '- 业务数据：database.json 中的全部业务表，恢复要求完整业务快照，不支持按任务勾选。\n'
        '- 助手会话：$sessionRows 个选中会话、$recordRows 条会话记录，写入 database.json。\n'
        '- 助手会话原始日志：${includeReadableLog ? 'assistant-conversations.json，只含选中会话。' : '本次未勾选，不生成该条目。'}\n'
        '- 开发偏好：${hasDevelopmentSettings ? 'local-resources.json 的 developmentSettings 段，仅含白名单键；不含上次会话与凭据。' : '未包含。'}\n'
        '- 开发会话归档：${developmentSessionCount > 0 || developmentFailedCount > 0 ? '$developmentSessionCount 个会话写入 development/sessions/，失败 $developmentFailedCount 个；仅归档，不会自动导入开发环境。' : '未包含。'}\n'
        '- 助手设置：${hasAssistantSettings ? 'local-resources.json 的 assistantSettings 段，不含 API Key 等凭据。' : '未包含。'}\n'
        '- 本机资料与偏好：${hasLocalPreferences ? 'local-resources.json 的 localPreferences 段。' : '未包含。'}\n'
        '- 离线语音模型：${hasSpeech ? 'speech/ 下已校验的模型原件。' : '未包含。'}\n'
        '本次不包含：\n'
        '- API Key 等凭据与安全存储中的凭据、上次会话记录。\n'
        '- 未发送草稿、临时文件与通知元数据。\n'
        '- 开发工作区源码、环境变量与依赖缓存（只记录路径清单）。\n'
        '记忆的“彻底清除”只清除数据库记忆表、版本、派生行与含正文的记忆操作回执；本包中的原始会话日志、对话简报与其中的工具回执不改写，模型服务商日志与助手已生成回复也不追溯。\n'
        '在应用的数据备份页选择 ZIP，核对范围并确认后可恢复全部业务数据；包内存在的本机资源会一并写回，未包含的类别保留目标设备当前值。\n'
        '不含未发送草稿与缓存文件。\n';
  }

  static Uint8List _encode(Map<String, Uint8List> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }
}
