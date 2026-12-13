import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../application/attachments/attachment_file_service.dart';
import '../../application/backup/backup_service.dart';
import '../assistant/drift_session_store.dart';
import '../cloud/drift_mission_sync_replica.dart';
import '../local/app_database.dart';
import '../local/database_schema_helpers.dart';
import '../repositories/drift_mission_repository.dart';
import 'backup_archive.dart' hide developmentManifestEntry;
import 'backup_manifest.dart' hide backupManifestEntry;
import 'backup_schema.dart';
import 'backup_writer.dart';
import 'development_backup.dart';
import 'local_resources_base.dart';

/// v20 备份无行数据变化，只需在期望指纹中排除 v21 新增的本机队列。
const _tombstoneBackupVersion = 20;

/// 开发会话归档元数据；ZIP 本身只保存字节，绝不解压执行。
final class BackupDevelopmentSession {
  const BackupDevelopmentSession({
    required this.sessionId,
    required this.title,
    required this.updatedAt,
    required this.bytes,
    required this.sha256,
    required this.entry,
  });

  final String sessionId;
  final String title;
  final DateTime updatedAt;
  final int bytes;
  final String sha256;
  final String entry;
}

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
  final List<BackupDevelopmentSession> developmentSessions;
  final List<String> developmentFailures;
  final List<String> workspaces;
  final String? developmentBackupId;
}

/// T6 恢复器的唯一解码产物；同一实例只能被一次恢复消费。
final class PreparedBackup {
  const PreparedBackup({
    required this.formatVersion,
    required this.exportedAt,
    required this.schemaFingerprint,
    required this.sections,
    required this.tables,
    required this.attachments,
    required this.resources,
    required this.developmentFiles,
    required this.developmentArchive,
    required this.archive,
    required this.rows,
    required this.preview,
  });

  final int formatVersion;
  final DateTime exportedAt;
  final String schemaFingerprint;
  final List<BackupSectionInfo> sections;
  final Map<String, List<Map<String, Object?>>> tables;
  final Map<String, Uint8List> attachments;
  final Map<String, Uint8List> resources;
  final Map<String, Uint8List> developmentFiles;
  final DevelopmentArchive? developmentArchive;
  final BackupArchiveV3 archive;
  final Map<String, List<Map<String, Object?>>> rows;
  final RestorePreview preview;
}

/// 分派 v2/v3；必须在 compute 中调用，故保持顶层单参数纯函数。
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
  if (manifestJson['format'] != 'mission-book-backup') {
    throw const FormatException('不是支持的 MissionBook 备份');
  }
  final formatVersion = manifestJson['formatVersion'];
  if (formatVersion == backupFormatVersion) {
    return _fromV2(decodeBackupArchiveV2FromEntries(entries));
  }
  if (formatVersion != BackupManifestV3.formatVersion) {
    throw const FormatException('不是受支持的备份格式版本');
  }
  return _decodeBackupArchiveV3(entries, manifestJson);
}

BackupManifestV3 _parseManifest(Map<String, Object?> json) {
  try {
    return BackupManifestV3.fromJson(json);
  } catch (error) {
    if (error is FormatException) rethrow;
    throw const FormatException('备份清单不完整');
  }
}

BackupArchiveV3 _fromV2(Map<String, Object?> payload) {
  final tables = (payload['tables'] as Map).cast<String, List<Object?>>();
  final rows = <String, List<Map<String, Object?>>>{
    for (final entry in tables.entries)
      entry.key: [
        for (final row in entry.value) Map<String, Object?>.from(row as Map),
      ],
  };
  final resources = (payload['resources'] as Map).cast<String, Uint8List>();
  final kinds = (payload['resourceKinds'] as List).cast<BackupResource>();
  final sections = <BackupSectionInfo>[];
  final businessRows = <String, int>{};
  final assistantRows = <String, int>{};
  for (final entry in rows.entries) {
    final target =
        entry.key == 'assistant_sessions' ||
            entry.key == 'assistant_session_records'
        ? assistantRows
        : businessRows;
    target[entry.key] = entry.value.length;
  }
  sections.add(
    BackupSectionInfo(
      section: BackupSection.business,
      entry: backupDatabaseEntry,
      rows: businessRows,
    ),
  );
  sections.add(
    BackupSectionInfo(
      section: BackupSection.assistant,
      entry: backupDatabaseEntry,
      rows: assistantRows,
    ),
  );
  sections.add(
    BackupSectionInfo(
      section: BackupSection.assistantReadable,
      entry: assistantConversationsEntry,
    ),
  );
  if (kinds.contains(BackupResource.assistantSettings)) {
    sections.add(
      BackupSectionInfo(
        section: BackupSection.assistantSettings,
        entry: '$localResourcesEntry#assistantSettings',
      ),
    );
  }
  if (kinds.contains(BackupResource.localPreferences)) {
    sections.add(
      BackupSectionInfo(
        section: BackupSection.localPreferences,
        entry: '$localResourcesEntry#localPreferences',
      ),
    );
  }
  if (kinds.contains(BackupResource.speechModel)) {
    sections.add(
      BackupSectionInfo(
        section: BackupSection.speechModel,
        entry: speechEntryPrefix,
      ),
    );
  }
  return BackupArchiveV3(
    formatVersion: backupFormatVersion,
    databaseVersion: payload['version'] as int,
    schemaFingerprint: payload['schemaFingerprint'] as String,
    exportedAt: DateTime.parse(payload['exportedAt'] as String).toUtc(),
    sections: sections,
    rows: rows,
    attachments: (payload['attachments'] as Map).cast<String, Uint8List>(),
    resourceFiles: resources,
    resourceKinds: kinds.toSet(),
    developmentFiles: const {},
    developmentSessions: const [],
    developmentFailures: const [],
    workspaces: const [],
    developmentBackupId: null,
  );
}

BackupArchiveV3 _decodeBackupArchiveV3(
  BackupZipEntries entries,
  Map<String, Object?> manifestJson,
) {
  final manifest = _parseManifest(manifestJson);

  final fingerprint = manifestJson['schemaFingerprint'];
  if (fingerprint is! String || fingerprint.isEmpty) {
    throw const FormatException('备份清单缺少结构指纹');
  }
  if (manifest.sections.isEmpty) {
    throw const FormatException('备份清单缺少分区');
  }
  final sectionMap = <BackupSection, BackupSectionInfo>{};
  for (final info in manifest.sections) {
    if (sectionMap.containsKey(info.section)) {
      throw const FormatException('备份清单包含重复分区');
    }
    sectionMap[info.section] = info;
  }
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
      sectionMap.containsKey(BackupSection.assistant);
  if (hasDatabaseSection && (databaseBytes == null || databaseBytes.isEmpty)) {
    throw const FormatException('备份缺少数据库条目');
  }
  if (!hasDatabaseSection && databaseBytes != null) {
    throw const FormatException('备份包含未声明的数据库条目');
  }

  for (final info in manifest.sections) {
    final section = info.section;
    if (section == BackupSection.business ||
        section == BackupSection.assistant) {
      if (info.entry != backupDatabaseEntry) {
        throw const FormatException('数据库分区入口无效');
      }
    } else if (section == BackupSection.assistantReadable) {
      if (info.entry != assistantConversationsEntry) {
        throw const FormatException('可读日志分区入口无效');
      }
      final bytes = entries.files[assistantConversationsEntry];
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException('备份缺少可读会话日志');
      }
      _validateConversations(bytes);
    } else if (section == BackupSection.speechModel) {
      if (info.entry != speechEntryPrefix) {
        throw const FormatException('语音模型分区入口无效');
      }
      if (!entries.files.keys.any(
        (name) => name.startsWith(speechEntryPrefix),
      )) {
        throw const FormatException('备份缺少语音模型文件');
      }
    } else if (section == BackupSection.developmentSessions) {
      if (info.entry != developmentManifestEntry) {
        throw const FormatException('开发归档分区入口无效');
      }
      if (!entries.files.containsKey(developmentManifestEntry)) {
        throw const FormatException('备份缺少开发归档清单');
      }
    } else {
      if (info.entry != '$localResourcesEntry#${section.name}') {
        throw const FormatException('本机资源分区入口无效');
      }
      if (!entries.files.containsKey(localResourcesEntry)) {
        throw const FormatException('备份缺少本机资源条目');
      }
    }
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
  final rawAttachments = manifestJson['attachments'];
  if (rawAttachments is! List) {
    throw const FormatException('备份清单缺少附件列表');
  }
  for (final value in rawAttachments) {
    if (value is! Map) {
      throw const FormatException('附件清单条目无效');
    }
    final key = value['key'];
    final bytes = value['bytes'];
    final digest = value['sha256'];
    if (key is! String || bytes is! int || digest is! String) {
      throw const FormatException('附件清单条目无效');
    }
    if (attachments.containsKey(key)) {
      throw const FormatException('附件清单包含重复条目');
    }
    try {
      validateAttachmentKey(key);
    } on ArgumentError {
      throw const FormatException('附件清单包含无效路径');
    }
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
  final developmentSessions = <BackupDevelopmentSession>[];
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
        BackupDevelopmentSession(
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
    schemaFingerprint: fingerprint,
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
  // v19/v20 由指纹排除新增列与索引、行升级 no-op/墓碑升级兼容，不新增包格式版本。
  if (version != database.schemaVersion &&
      version != legacyBackupVersion &&
      version != _tombstoneBackupVersion) {
    throw const FormatException('备份数据库版本与当前应用不一致，请使用对应版本导出或恢复');
  }
  if (archive.schemaFingerprint !=
      await restoreSchemaFingerprint(database, version)) {
    throw const FormatException('备份结构指纹与当前应用不一致，请重新导出备份');
  }
  final rows = <String, List<Map<String, Object?>>>{
    for (final entry in archive.rows.entries)
      entry.key: [
        for (final row in entry.value) Map<String, Object?>.from(row),
      ],
  };
  if (version != database.schemaVersion) {
    upgradeBackupRows(rows, version);
  }
  rows['app_settings']?.removeWhere(
    (row) =>
        DriftSessionStore.isDerivedSetting(row['key']) ||
        DriftMissionSyncReplica.isLocalSetting(row['key']),
  );
  final names = database.allTables
      .map((table) => table.actualTableName)
      .toSet();
  if (archive.formatVersion == backupFormatVersion) {
    // v2 是全量业务快照：要求覆盖除本机队列外的全部当前表，inbox 可缺也可含。
    final required = names.difference({proactiveInboxTableName});
    if (!required.every(rows.containsKey)) {
      throw const FormatException('备份表不完整或不属于当前应用');
    }
  } else if (!names.containsAll(rows.keys)) {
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
  await _validateV2WithIsolatedDatabase(rows, archive);
  final developmentArchive =
      archive.developmentFiles.containsKey(developmentManifestEntry)
      ? DevelopmentArchive(
          backupId: archive.developmentBackupId ?? '',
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
        )
      : null;
  final currentRows = <String, int>{
    for (final table in database.allTables)
      table.actualTableName:
          (await database
                  .customSelect(
                    'SELECT COUNT(*) n FROM "${table.actualTableName}"',
                  )
                  .getSingle())
              .read<int>('n'),
  };
  final replaceable = <BackupSection>{
    for (final info in archive.sections)
      if (info.section != BackupSection.developmentSessions &&
          info.section != BackupSection.assistantReadable)
        info.section,
  };
  final kept = archive.formatVersion == backupFormatVersion
      ? <BackupSection>{}
      : BackupSection.values
            .where(
              (section) =>
                  section != BackupSection.developmentSessions &&
                  section != BackupSection.assistantReadable &&
                  !replaceable.contains(section),
            )
            .toSet();
  final developmentArchiveBytes = archive.developmentFiles.entries
      .where(
        (entry) => entry.key.startsWith('${developmentEntryPrefix}sessions/'),
      )
      .fold<int>(0, (sum, entry) => sum + entry.value.length);
  final warnings = <String>[
    ...archive.developmentFailures,
    if (archive.attachments.isEmpty) '备份未包含附件',
    if (archive.formatVersion == backupFormatVersion) '这是旧版 v2 备份，将按全量替换业务数据恢复',
  ];
  final preview = RestorePreview(
    exportedAt: archive.exportedAt,
    formatVersion: archive.formatVersion,
    sections: archive.sections,
    rows: <String, int>{
      for (final entry in rows.entries) entry.key: entry.value.length,
    },
    currentRows: currentRows,
    attachmentCount: archive.attachments.length,
    attachmentBytes: archive.attachments.values.fold<int>(
      0,
      (sum, bytes) => sum + bytes.length,
    ),
    developmentSessionCount: archive.developmentSessions.length,
    developmentArchiveBytes: developmentArchiveBytes,
    replaceable: replaceable,
    kept: kept,
    warnings: warnings,
  );
  return PreparedBackup(
    formatVersion: archive.formatVersion,
    exportedAt: archive.exportedAt,
    schemaFingerprint: archive.schemaFingerprint,
    sections: archive.sections,
    tables: rows,
    attachments: archive.attachments,
    resources: archive.resourceFiles,
    developmentFiles: archive.developmentFiles,
    developmentArchive: developmentArchive,
    archive: archive,
    rows: rows,
    preview: preview,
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

/// v2 仍按全量替换语义校验附件闭包与任务详情；v3 分区包允许缺少未导出表。
Future<void> _validateV2WithIsolatedDatabase(
  Map<String, List<Map<String, Object?>>> rows,
  BackupArchiveV3 archive,
) async {
  final stage = await openBackupValidationDatabase();
  try {
    await replaceAllRows(stage, rows);
    final referenced = await DriftMissionRepository(
      stage,
    ).referencedAttachmentKeys();
    if (!setEquals(referenced, archive.attachments.keys.toSet())) {
      throw const FormatException('备份附件缺失或引用与清单不一致');
    }
    for (final key in referenced) {
      try {
        validateAttachmentKey(key);
      } on ArgumentError {
        throw const FormatException('备份附件引用无效');
      }
    }
    final details = await DriftMissionRepository(stage).findAllDetails();
    if (details.length != (rows['missions']?.length ?? 0)) {
      throw const FormatException('任务方案或排期缺失');
    }
    for (final detail in details) {
      detail.phase;
    }
  } finally {
    await stage.close();
  }
}
