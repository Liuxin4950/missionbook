import '../local/assistant_device_state.dart';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../application/backup/backup_service.dart';
import '../assistant/drift_session_store.dart';
import '../cloud/sync_local_settings.dart';
import '../local/app_database.dart';
import '../local/database_schema_helpers.dart';

import '../repositories/drift_mission_repository.dart';
import 'backup_manifest.dart' hide backupManifestEntry;
import 'backup_schema.dart';
import 'backup_writer.dart';
import 'backup_zip.dart' hide developmentManifestEntry;
import 'development_backup.dart';
import 'local_resources_base.dart';

/// 一次性读取并校验后的 v3 包；还是原样字节与行数据，写库由恢复器负责。
final class BackupArchiveV3 {
  const BackupArchiveV3({
    required this.formatVersion,
    required this.databaseVersion,
    required this.schemaFingerprint,
    required this.exportedAt,
    required this.sections,
    required this.rows,
    required this.attachments,
    required this.resourceFiles,
    required this.resourceKinds,
    required this.developmentFiles,
    required this.developmentSessions,
    required this.developmentFailures,
    required this.workspaces,
    required this.developmentBackupId,
  });

  final int formatVersion;
  final int databaseVersion;
  final String schemaFingerprint;
  final DateTime exportedAt;
  final List<BackupSectionInfo> sections;
  final Map<String, List<Map<String, Object?>>> rows;
  final Map<String, Uint8List> attachments;
  final Map<String, Uint8List> resourceFiles;
  final Set<BackupResource> resourceKinds;
  final Map<String, Uint8List> developmentFiles;
  final List<DevelopmentSessionArchive> developmentSessions;
  final List<String> developmentFailures;
  final List<String> workspaces;
  final String? developmentBackupId;
}

/// 校验、预览和恢复共用解析后的归档，避免复制每一行。
typedef PreparedBackup = ({
  BackupArchiveV3 archive,
  RestorePreview preview,
  String fingerprint,
  Set<String> businessFiles,
  Set<String> sessionFiles,
});

/// 调用方持有事务。每表读取一次，预览计数与覆盖确认使用同一批数据。
Future<({String fingerprint, Map<String, int> counts})> restoreSnapshot(
  AppDatabase database, {
  bool preview = false,
}) async {
  final counts = <String, int>{};
  final digests = <String, String>{};
  for (final table in database.allTables) {
    final name = table.actualTableName;
    // 后台调度、本机待办和会话续租不影响覆盖确认。
    if (name == 'analysis_jobs' || name == proactiveInboxTableName) {
      if (preview) {
        final row = await database
            .customSelect('SELECT COUNT(*) n FROM "$name"')
            .getSingle();
        counts[name] = row.read<int>('n');
      }
      continue;
    }
    final rows = await database.customSelect('SELECT * FROM "$name"').get();
    counts[name] = rows.length;
    final encoded = rows
        .where(
          (row) =>
              name != 'app_settings' ||
              !isCloudSyncLocalSetting(row.data['key']),
        )
        .map((row) {
          if (name != 'assistant_sessions') return jsonEncode(row.data);
          final value = Map<String, Object?>.of(row.data)
            ..remove('writer_token')
            ..remove('writer_lease_until');
          return jsonEncode(value);
        })
        .toList()
      ..sort();
    digests[name] = sha256.convert(utf8.encode(jsonEncode(encoded))).toString();
  }
  return (
    fingerprint: sha256.convert(utf8.encode(jsonEncode(digests))).toString(),
    counts: counts,
  );
}

/// 单参数纯函数，供 compute 在隔离区解码。
BackupArchiveV3 decodeBackupArchiveV3(Uint8List bytes) {
  final entries = readBackupZipEntries(bytes);
  final manifestBytes = entries.files[backupManifestEntry];
  if (manifestBytes == null || manifestBytes.isEmpty) {
    throw const FormatException('缺少备份清单或数据库');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(manifestBytes));
  } on FormatException {
    throw const FormatException('备份清单不是有效 JSON');
  }
  if (decoded is! Map) {
    throw const FormatException('备份清单不是有效的对象');
  }
  final manifestJson = Map<String, Object?>.from(decoded);
  final manifest = BackupManifestV3.fromJson(manifestJson);
  if (manifest.sections.isEmpty) throw const FormatException('备份清单缺少分区');
  final sectionMap = {for (final info in manifest.sections) info.section: info};
  final declaredResources = manifestJson['resources'];
  if (declaredResources != null) {
    if (declaredResources is! List ||
        declaredResources.any((value) => value is! String)) {
      throw const FormatException('备份清单资源分区无效');
    }
    final expectedResources = {
      for (final section in sectionMap.keys)
        if (isBackupResourceSection(section)) section.name,
    };
    if (!setEquals(declaredResources.toSet(), expectedResources)) {
      throw const FormatException('备份清单资源分区与分区不一致');
    }
  }

  final databaseBytes = entries.files[backupDatabaseEntry];
  final hasDatabaseSection =
      sectionMap.containsKey(BackupSection.business) ||
      sectionMap.containsKey(BackupSection.memory) ||
      sectionMap.containsKey(BackupSection.assistant);
  if (hasDatabaseSection && (databaseBytes == null || databaseBytes.isEmpty)) {
    throw const FormatException('备份缺少数据库条目');
  }
  if (!hasDatabaseSection && databaseBytes != null) {
    throw const FormatException('备份包含未声明的数据库条目');
  }

  // 分区名、入口与上限由清单统一校验。这里仅核对归档中的实际文件。
  if (sectionMap.containsKey(BackupSection.assistantReadable)) {
    final bytes = entries.files[assistantConversationsEntry];
    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('备份缺少可读会话日志');
    }
    _validateConversations(bytes);
  }
  if (sectionMap.containsKey(BackupSection.speechModel) &&
      !entries.files.keys.any((name) => name.startsWith(speechEntryPrefix))) {
    throw const FormatException('备份缺少语音模型文件');
  }
  if (sectionMap.containsKey(BackupSection.developmentSessions) &&
      !entries.files.containsKey(developmentManifestEntry)) {
    throw const FormatException('备份缺少开发归档清单');
  }

  final localBytes = entries.files[localResourcesEntry];
  final localSectionKeys = <String>{};
  if (localBytes != null) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(localBytes));
    } on FormatException {
      throw const FormatException('本机资源清单不是有效 JSON');
    }
    if (decoded is! Map) {
      throw const FormatException('本机资源清单无效');
    }
    for (final entry in decoded.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String) {
        throw const FormatException('本机资源清单分区无效');
      }
      if (value is Map) {
        for (final field in value.entries) {
          if (field.key is! String || field.value is! String) {
            throw const FormatException('本机资源清单包含不支持的值');
          }
        }
      } else if (value is! String) {
        throw const FormatException('本机资源清单包含不支持的值');
      }
      localSectionKeys.add(key);
    }
  }
  final declaredLocalSections = <String>{};
  for (final section in sectionMap.keys) {
    if (section == BackupSection.assistantSettings ||
        section == BackupSection.localPreferences ||
        section == BackupSection.developmentSettings) {
      declaredLocalSections.add(section.name);
    }
  }
  for (final key in localSectionKeys) {
    final declared = switch (key) {
      'assistantSettings' || 'developmentSettings' => key,
      'localProfile' || 'motion' || 'reminders' => 'localPreferences',
      _ => null,
    };
    if (declared == null || !declaredLocalSections.contains(declared)) {
      throw const FormatException('本机资源清单包含未声明的分区');
    }
  }
  for (final declared in declaredLocalSections) {
    final present = declared == 'localPreferences'
        ? localSectionKeys.any(
            (key) => const {
              'localPreferences',
              'localProfile',
              'motion',
              'reminders',
            }.contains(key),
          )
        : localSectionKeys.contains(declared);
    if (!present) {
      throw FormatException('备份缺少本机资源分区：$declared');
    }
  }

  if (entries.files.containsKey(assistantConversationsEntry) &&
      !sectionMap.containsKey(BackupSection.assistantReadable)) {
    throw const FormatException('备份包含未声明的可读日志');
  }
  if (entries.files.keys.any((name) => name.startsWith(speechEntryPrefix)) &&
      !sectionMap.containsKey(BackupSection.speechModel)) {
    throw const FormatException('备份包含未声明的语音模型文件');
  }

  final tables = <String, List<Map<String, Object?>>>{};
  if (databaseBytes != null) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(databaseBytes));
    } on FormatException {
      throw const FormatException('备份数据库不是有效 JSON');
    }
    if (decoded is! Map ||
        decoded['schemaVersion'] != manifest.schemaVersion ||
        decoded['tables'] is! Map) {
      throw const FormatException('备份数据库内容无效');
    }
    for (final entry in (decoded['tables'] as Map).entries) {
      final name = entry.key;
      final rowList = entry.value;
      if (name is! String || rowList is! List) {
        throw const FormatException('备份表数据无效');
      }
      final parsed = <Map<String, Object?>>[];
      for (final row in rowList) {
        if (row is! Map) {
          throw const FormatException('备份行数据无效');
        }
        final values = <String, Object?>{};
        for (final field in row.entries) {
          if (field.key is! String ||
              !(field.value == null ||
                  field.value is num ||
                  field.value is String)) {
            throw const FormatException('备份行包含不支持的列或值');
          }
          values[field.key as String] = field.value;
        }
        parsed.add(values);
      }
      tables[name] = parsed;
    }
  }

  final attachments = <String, Uint8List>{};
  for (final BackupAttachmentInfo(:key, :bytes, sha256: digest)
      in manifest.attachments) {
    final content = entries.files[key];
    if (content == null || content.isEmpty) {
      throw const FormatException('备份缺少清单中的附件');
    }
    if (content.length != bytes) {
      throw const FormatException('附件字节数与清单不一致');
    }
    if (digest != sha256.convert(content).toString()) {
      throw const FormatException('附件 sha256 与清单不一致');
    }
    attachments[key] = content;
  }
  final actualAttachmentKeys = entries.files.keys
      .where((name) => name.startsWith('attachments/'))
      .toSet();
  if (actualAttachmentKeys.length != attachments.length) {
    throw const FormatException('附件文件与清单不一致');
  }

  final developmentFiles = <String, Uint8List>{
    for (final entry in entries.files.entries)
      if (entry.key.startsWith(developmentEntryPrefix)) entry.key: entry.value,
  };
  final developmentSessions = <DevelopmentSessionArchive>[];
  final developmentFailures = <String>[];
  final workspaces = <String>[];
  String? developmentBackupId;
  final hasDevelopmentSection = sectionMap.containsKey(
    BackupSection.developmentSessions,
  );
  if (hasDevelopmentSection) {
    final bytes = entries.files[developmentManifestEntry]!;
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const FormatException('开发归档清单不是有效 JSON');
    }
    if (decoded is! Map || decoded['version'] != 1) {
      throw const FormatException('开发归档清单无效');
    }
    final backupId = decoded['backupId'];
    if (backupId is String && backupId.isNotEmpty) {
      developmentBackupId = backupId;
    }
    final sessions = decoded['sessions'];
    final failed = decoded['failed'] ?? const <Object?>[];
    final workspaceList = decoded['workspaces'] ?? const <Object?>[];
    if (sessions is! List ||
        failed is! List ||
        !failed.every((value) => value is String) ||
        workspaceList is! List) {
      throw const FormatException('开发归档清单字段无效');
    }
    final usedEntries = <String>{};
    for (final value in sessions) {
      if (value is! Map) {
        throw const FormatException('开发归档会话无效');
      }
      final sessionId = value['sessionId'];
      final title = value['title'];
      final bytes = value['bytes'];
      final digest = value['sha256'];
      final entry = value['entry'];
      final updatedAt = DateTime.tryParse(value['updatedAt']?.toString() ?? '');
      if (sessionId is! String ||
          sessionId.isEmpty ||
          title is! String ||
          bytes is! int ||
          bytes < 0 ||
          digest is! String ||
          digest.isEmpty ||
          entry is! String ||
          updatedAt == null) {
        throw const FormatException('开发归档会话字段无效');
      }
      if (entry != '${developmentEntryPrefix}sessions/$sessionId.zip') {
        throw const FormatException('开发归档会话入口无效');
      }
      if (!usedEntries.add(entry)) {
        throw const FormatException('开发归档包含重复会话');
      }
      final content = entries.files[entry];
      if (content == null || content.isEmpty) {
        throw const FormatException('备份缺少开发归档会话');
      }
      if (content.length != bytes) {
        throw const FormatException('开发归档会话字节数与清单不一致');
      }
      if (digest != sha256.convert(content).toString()) {
        throw const FormatException('开发归档会话 sha256 与清单不一致');
      }
      developmentSessions.add(
        DevelopmentSessionArchive(
          sessionId: sessionId,
          title: title,
          updatedAt: updatedAt.toUtc(),
          bytes: bytes,
          sha256: digest,
          entry: entry,
        ),
      );
    }
    final actualSessionEntries = developmentFiles.keys
        .where((name) => name.startsWith('${developmentEntryPrefix}sessions/'))
        .toSet();
    if (!setEquals(actualSessionEntries, usedEntries)) {
      throw const FormatException('开发归档文件与清单不一致');
    }
    developmentFailures.addAll(failed.cast<String>());
    for (final value in workspaceList) {
      if (value is! Map || value['path'] is! String) {
        throw const FormatException('开发工作区清单无效');
      }
      workspaces.add(value['path'] as String);
    }
  } else if (developmentFiles.isNotEmpty) {
    throw const FormatException('备份包含未声明的开发环境条目');
  }

  final resourceFiles = <String, Uint8List>{
    // ignore: use_null_aware_elements
    if (localBytes != null) localResourcesEntry: localBytes,
    for (final entry in entries.files.entries)
      if (entry.key.startsWith(speechEntryPrefix)) entry.key: entry.value,
  };
  final resourceKinds = <BackupResource>{
    if (sectionMap.containsKey(BackupSection.assistantSettings))
      BackupResource.assistantSettings,
    if (sectionMap.containsKey(BackupSection.localPreferences))
      BackupResource.localPreferences,
    if (sectionMap.containsKey(BackupSection.speechModel))
      BackupResource.speechModel,
  };

  return BackupArchiveV3(
    formatVersion: BackupManifestV3.formatVersion,
    databaseVersion: manifest.schemaVersion,
    schemaFingerprint: manifest.schemaFingerprint,
    exportedAt: manifest.exportedAt.toUtc(),
    sections: manifest.sections,
    rows: tables,
    attachments: attachments,
    resourceFiles: resourceFiles,
    resourceKinds: resourceKinds,
    developmentFiles: developmentFiles,
    developmentSessions: developmentSessions,
    developmentFailures: developmentFailures,
    workspaces: workspaces,
    developmentBackupId: developmentBackupId,
  );
}

void _validateConversations(Uint8List bytes) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const FormatException('可读会话日志不是有效 JSON');
  }
  if (decoded is! Map ||
      decoded['format'] != 'mission-book-assistant-conversations' ||
      decoded['conversations'] is! List) {
    throw const FormatException('可读会话日志内容无效');
  }
}

/// 校验并保留解析结果；调用方在 `restore` 里只能消费同一实例。
Future<PreparedBackup> prepareBackupArchive({
  required AppDatabase database,
  required Uint8List bytes,
}) async {
  final archive = await compute(decodeBackupArchiveV3, bytes);
  final version = archive.databaseVersion;
  if (version != database.schemaVersion) {
    throw const FormatException('备份数据库版本与当前应用不一致，请使用对应版本导出或恢复');
  }
  if (archive.schemaFingerprint != await schemaFingerprint(database)) {
    throw const FormatException('备份结构指纹与当前应用不一致，请重新导出备份');
  }
  final rows = archive.rows;
  // 选中的分区会先清表，缺表绝不能当成空表。
  final sections = archive.sections.map((info) => info.section).toSet();
  for (final table in database.allTables) {
    final name = table.actualTableName;
    if (name == proactiveInboxTableName) continue;
    final section =
        name == 'assistant_sessions' || name == 'assistant_session_records'
        ? BackupSection.assistant
        : backupMemoryTableNames.contains(name)
        ? BackupSection.memory
        : BackupSection.business;
    if (sections.contains(section) && !rows.containsKey(name)) {
      throw FormatException('备份缺少数据表：$name');
    }
  }
  rows['app_settings']?.removeWhere(
    (row) =>
        isLocalAssistantSetting(row['key']) ||
        DriftSessionStore.isDerivedSetting(row['key']) ||
        isCloudSyncLocalSetting(row['key']),
  );
  final names = database.allTables
      .map((table) => table.actualTableName)
      .toSet();
  if (!names.containsAll(rows.keys)) {
    throw const FormatException('备份包含未知的表');
  }
  for (final table in database.allTables) {
    final tableRows = rows[table.actualTableName];
    if (tableRows == null) continue;
    final columns = table.$columns.map((column) => column.$name).toSet();
    for (final row in tableRows) {
      if (!setEquals(row.keys.toSet(), columns)) {
        throw const FormatException('备份列与当前结构不一致');
      }
      for (final entry in row.entries) {
        if ((entry.key.endsWith('_json') ||
                (table.actualTableName == 'assistant_session_records' &&
                    entry.key == 'data')) &&
            entry.value is String) {
          try {
            jsonDecode(entry.value as String);
          } on FormatException {
            throw const FormatException('备份行包含无效 JSON');
          }
        }
      }
    }
  }
  _validateSessionSequences(rows);
  final files = await _validateWithIsolatedDatabase(rows, archive);
  final localState = await database.transaction(() async {
    final snapshot = await restoreSnapshot(database, preview: true);
    final goalRows = await database.customSelect('SELECT id FROM goals').get();
    final noteRows = await database
        .customSelect(
          'SELECT goal_id, forgotten FROM assistant_notes WHERE goal_id IS NOT NULL',
        )
        .get();
    final skillRows = await database
        .customSelect(
          'SELECT goal_id, status FROM assistant_skills WHERE goal_id IS NOT NULL',
        )
        .get();
    final appRows = await database
        .customSelect(
          'SELECT goal_id FROM assistant_skill_applications WHERE goal_id IS NOT NULL',
        )
        .get();
    return (
      snapshot: snapshot,
      goalIds: {for (final row in goalRows) row.read<String>('id')},
      noteRows: noteRows,
      skillRows: skillRows,
      appRows: appRows,
    );
  });
  final snapshot = localState.snapshot;
  final localGoalIds = localState.goalIds;
  final backupGoalIds = {
    for (final row in rows['goals'] ?? const <Map<String, Object?>>[])
      if (row['id'] is String) row['id'] as String,
  };
  var backupMissingGoalNotes = 0;
  var backupMissingGoalSkills = 0;
  var backupMissingGoalRows = 0;
  for (final row in rows['assistant_notes'] ?? const <Map<String, Object?>>[]) {
    final goalId = row['goal_id'];
    if (goalId is String && !localGoalIds.contains(goalId)) {
      backupMissingGoalRows++;
      if (row['forgotten'] != 1) backupMissingGoalNotes++;
    }
  }
  final skippedBackupSkillIds = <Object?>{};
  for (final row in rows['assistant_skills'] ?? const <Map<String, Object?>>[]) {
    final goalId = row['goal_id'];
    if (goalId is String && !localGoalIds.contains(goalId)) {
      backupMissingGoalRows++;
      skippedBackupSkillIds.add(row['id']);
      if (row['status'] != 'deleted') backupMissingGoalSkills++;
    }
  }
  for (final row
      in rows['assistant_skill_applications'] ?? const <Map<String, Object?>>[]) {
    final goalId = row['goal_id'];
    if (skippedBackupSkillIds.contains(row['skill_id']) ||
        (goalId is String && !localGoalIds.contains(goalId))) {
      backupMissingGoalRows++;
    }
  }
  var localMissingInBackupNotes = 0;
  var localMissingInBackupSkills = 0;
  var localMissingInBackupRows = 0;
  for (final row in localState.noteRows) {
    final goalId = row.read<String>('goal_id');
    if (!backupGoalIds.contains(goalId)) {
      localMissingInBackupRows++;
      if (row.read<int>('forgotten') != 1) localMissingInBackupNotes++;
    }
  }
  for (final row in localState.skillRows) {
    final goalId = row.read<String>('goal_id');
    if (!backupGoalIds.contains(goalId)) {
      localMissingInBackupRows++;
      if (row.read<String>('status') != 'deleted') localMissingInBackupSkills++;
    }
  }
  for (final row in localState.appRows) {
    final goalId = row.read<String>('goal_id');
    if (!backupGoalIds.contains(goalId)) {
      localMissingInBackupRows++;
    }
  }
  final developmentArchiveBytes = archive.developmentFiles.entries
      .where(
        (entry) => entry.key.startsWith('${developmentEntryPrefix}sessions/'),
      )
      .fold<int>(0, (sum, entry) => sum + entry.value.length);
  final warnings = <String>[
    ...archive.developmentFailures,
    if (archive.attachments.isEmpty) '备份未包含附件',
  ];
  final preview = RestorePreview(
    exportedAt: archive.exportedAt,
    formatVersion: archive.formatVersion,
    sections: List.unmodifiable(archive.sections),
    rows: <String, int>{
      for (final entry in rows.entries) entry.key: entry.value.length,
    },
    currentRows: snapshot.counts,
    attachmentCount: archive.attachments.length,
    attachmentBytes: archive.attachments.values.fold<int>(
      0,
      (sum, bytes) => sum + bytes.length,
    ),
    developmentSessionCount: archive.developmentSessions.length,
    developmentArchiveBytes: developmentArchiveBytes,
    warnings: warnings,
    backupMemoryMissingGoalNotes: backupMissingGoalNotes,
    backupMemoryMissingGoalSkills: backupMissingGoalSkills,
    backupMemoryMissingGoalRows: backupMissingGoalRows,
    localMemoryMissingInBackupNotes: localMissingInBackupNotes,
    localMemoryMissingInBackupSkills: localMissingInBackupSkills,
    localMemoryMissingInBackupRows: localMissingInBackupRows,
  );
  return (
    archive: archive,
    preview: preview,
    fingerprint: snapshot.fingerprint,
    businessFiles: files.business,
    sessionFiles: files.sessions,
  );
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
  for (final sequence in sequences.values) {
    sequence.sort();
    for (var i = 0; i < sequence.length; i++) {
      if (sequence[i] != i) {
        throw const FormatException('会话日志序号不连续，无法完整恢复');
      }
    }
  }
}

/// 在隔离库校验附件闭包与任务详情；分区包允许缺少未导出表。
Future<({Set<String> business, Set<String> sessions})>
_validateWithIsolatedDatabase(
  Map<String, List<Map<String, Object?>>> rows,
  BackupArchiveV3 archive,
) async {
  final stage = await openBackupValidationDatabase();
  try {
    await stage.transaction(() => replaceBackupRows(stage, rows));
    final missions = DriftMissionRepository(stage);
    final business = await missions.businessAttachmentKeys();
    final sessions = await missions.sessionAttachmentKeys();
    // 业务原件必须齐全。会话独占文件允许不导出，但包内每个文件必须有来源。
    final included = archive.attachments.keys.toSet();
    if (!included.containsAll(business) ||
        included.any(
          (key) => !business.contains(key) && !sessions.contains(key),
        )) {
      throw const FormatException('备份附件缺失或引用与清单不一致');
    }
    final details = await missions.findAllDetails();
    if (details.length != (rows['missions']?.length ?? 0)) {
      throw const FormatException('任务方案或排期缺失');
    }
    return (business: business, sessions: sessions.intersection(included));
  } finally {
    await stage.close();
  }
}
