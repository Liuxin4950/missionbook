import '../../application/backup/backup_models.dart';
import '../../application/backup/backup_service.dart';
import 'local_resources_base.dart';

export '../../application/backup/backup_models.dart';

const backupFormatName = 'mission-book-backup';
const backupManifestEntry = 'manifest.json';
const backupDatabaseEntryName = 'database.json';
const backupConversationsEntryName = 'assistant-conversations.json';
const backupReadmeEntry = 'README.txt';
const backupDevelopmentManifestEntry = 'development/manifest.json';
const backupDevelopmentSessionsPrefix = 'development/sessions/';

const backupCredentialPolicy = 'excluded';
const backupExcludes = [
  'drafts',
  'temporaryFiles',
  'notificationMetadata',
  'credentials',
];

const maxBackupEntries = 20000;
const maxBackupDatabaseBytes = 512 * 1024 * 1024;
const maxBackupConversationsBytes = 512 * 1024 * 1024;
const maxBackupDevelopmentSessionBytes = 64 * 1024 * 1024;
const maxBackupAttachmentBytes = 20 * 1024 * 1024;
const maxBackupSpeechEntryBytes = 512 * 1024 * 1024;
const maxBackupMetadataEntryBytes = 4 * 1024 * 1024;
const maxBackupTotalBytesNative = 4 * 1024 * 1024 * 1024;
const maxBackupTotalBytesWeb = 768 * 1024 * 1024;

const _metadataEntries = {
  backupManifestEntry,
  backupDatabaseEntryName,
  backupConversationsEntryName,
  backupReadmeEntry,
  localResourcesEntry,
};

const _localResourceSections = {
  'developmentSettings',
  'assistantSettings',
  'localPreferences',
};

final _attachmentOwner = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$');
final _attachmentFile = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}\.[a-z0-9]{1,8}$',
);
final _sha256 = RegExp(r'^[a-fA-F0-9]{64}$');

final class BackupManifestV3 {
  const BackupManifestV3({
    required this.schemaVersion,
    required this.schemaFingerprint,
    required this.exportedAt,
    required this.scope,
    required this.sections,
    required this.attachments,
  });

  static const formatVersion = 3;

  final int schemaVersion;
  final String schemaFingerprint;
  final DateTime exportedAt;

  /// 导出范围只在导出进程内有效，不写入包；解码时按 sections 重建。
  final BackupScope scope;
  final List<BackupSectionInfo> sections;
  final List<BackupAttachmentInfo> attachments;

  Map<String, Object?> toJson() {
    _validateManifestV3(this, maxBackupTotalBytesNative);
    return {
      'format': backupFormatName,
      'formatVersion': formatVersion,
      'databaseVersion': schemaVersion,
      'resources': [
        for (final section in sections)
          if (isBackupResourceSection(section.section)) section.section.name,
      ],
      'schemaFingerprint': schemaFingerprint,
      'exportedAt': exportedAt.toUtc().toIso8601String(),
      'sections': [
        for (final section in sections)
          {
            'name': section.section.name,
            'entry': section.entry,
            if (section.rows.isNotEmpty) 'rows': section.rows,
            if (section.bytes > 0) 'bytes': section.bytes,
            if (section.section == BackupSection.developmentSessions)
              'sessions': section.sessions,
          },
      ],
      'attachments': [
        for (final attachment in attachments)
          {
            'key': attachment.key,
            'bytes': attachment.bytes,
            'sha256': attachment.sha256,
          },
      ],
      'credentialPolicy': backupCredentialPolicy,
      'excludes': backupExcludes,
    };
  }

  factory BackupManifestV3.fromJson(Map<String, Object?> json) =>
      _parse(json, maxBackupTotalBytesNative);
}

int maxBackupEntryBytes(String entry) {
  final base = entry.split('#').first;
  if (base == backupDatabaseEntryName) return maxBackupDatabaseBytes;
  if (base == backupConversationsEntryName) return maxBackupConversationsBytes;
  if (base == backupDevelopmentManifestEntry) {
    return maxBackupMetadataEntryBytes;
  }
  if (base.startsWith(backupDevelopmentSessionsPrefix)) {
    return maxBackupDevelopmentSessionBytes;
  }
  if (base.startsWith('attachments/')) return maxBackupAttachmentBytes;
  if (base.startsWith(speechEntryPrefix)) return maxBackupSpeechEntryBytes;
  return maxBackupMetadataEntryBytes;
}

/// 与 `attachment_file_service.validateAttachmentKey` 同一形状；清单校验
/// 不能依赖界面侧图片服务，因此在这里独立表达。
void validateBackupAttachmentKey(String key) {
  final parts = key.split('/');
  if (parts.length != 3 ||
      parts.first != 'attachments' ||
      !_attachmentOwner.hasMatch(parts[1]) ||
      !_attachmentFile.hasMatch(parts[2])) {
    throw FormatException('备份附件条目名称无效：$key');
  }
}

/// 包内条目白名单：固定元数据、附件、语音模型、开发清单与开发会话 ZIP。
/// 目录、链接、路径穿越与嵌套开发会话目录一律拒绝。
void validateBackupEntryName(String entry) {
  if (entry.isEmpty || entry.contains('\\') || entry.startsWith('/')) {
    throw FormatException('备份条目名称无效：$entry');
  }
  final hashIndex = entry.indexOf('#');
  final base = hashIndex == -1 ? entry : entry.substring(0, hashIndex);
  if (hashIndex != -1) {
    final fragment = entry.substring(hashIndex + 1);
    if (base != localResourcesEntry ||
        !_localResourceSections.contains(fragment)) {
      throw FormatException('备份条目名称无效：$entry');
    }
  }
  if (base == speechEntryPrefix) return;
  if (base.startsWith('attachments/')) {
    validateBackupAttachmentKey(base);
    return;
  }
  if (_metadataEntries.contains(base)) return;
  if (base == backupDevelopmentManifestEntry) return;
  if (base.startsWith(backupDevelopmentSessionsPrefix)) {
    final name = base.substring(backupDevelopmentSessionsPrefix.length);
    if (name.isEmpty ||
        name.startsWith('.') ||
        name.contains('/') ||
        name.contains('..') ||
        !name.endsWith('.zip')) {
      throw FormatException('备份开发会话条目名称无效：$entry');
    }
    return;
  }
  if (base.startsWith(speechEntryPrefix)) {
    final rest = base.substring(speechEntryPrefix.length);
    for (final segment in rest.split('/')) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        throw FormatException('备份语音模型条目名称无效：$entry');
      }
    }
    return;
  }
  throw FormatException('备份包含未支持的条目：$entry');
}

BackupManifestV3 _parse(Map<String, Object?> json, int maxTotalBytes) {
  if (json['format'] != backupFormatName) {
    throw const FormatException('不是支持的 MissionBook 备份清单');
  }
  if (json['formatVersion'] != BackupManifestV3.formatVersion) {
    throw const FormatException('备份清单版本不受支持');
  }
  final schemaVersion = json['databaseVersion'];
  if (schemaVersion is! int || schemaVersion < 1) {
    throw const FormatException('备份清单缺少数据库版本');
  }
  final fingerprint = json['schemaFingerprint'];
  if (fingerprint is! String || fingerprint.isEmpty) {
    throw const FormatException('备份清单缺少结构指纹');
  }
  final exportedAt = DateTime.tryParse(json['exportedAt']?.toString() ?? '');
  if (exportedAt == null) {
    throw const FormatException('备份清单缺少导出时间');
  }
  final rawSections = json['sections'];
  if (rawSections is! List) {
    throw const FormatException('备份清单缺少分区列表');
  }
  final sections = <BackupSectionInfo>[];
  final sectionNames = <BackupSection>{};
  for (final raw in rawSections) {
    if (raw is! Map) throw const FormatException('备份分区条目无效');
    final name = raw['name'];
    final section = name is String
        ? BackupSection.values.where((value) => value.name == name).firstOrNull
        : null;
    if (section == null) {
      throw FormatException('备份包含未知分区：${name ?? '空'}');
    }
    if (!sectionNames.add(section)) {
      throw FormatException('备份分区重复：${section.name}');
    }
    final entry = raw['entry'];
    if (entry is! String) throw const FormatException('备份分区缺少条目名称');
    validateBackupEntryName(entry);
    _validateSectionEntry(section, entry);
    final bytes = _decodeManifestInt(raw['bytes'], label: '分区字节');
    if (bytes > maxBackupEntryBytes(entry)) {
      throw FormatException('备份分区 ${section.name} 超过单条目上限');
    }
    sections.add(
      BackupSectionInfo(
        section: section,
        entry: entry,
        rows: _decodeRows(raw['rows']),
        bytes: bytes,
        sessions: _decodeManifestInt(raw['sessions'], label: '开发会话数'),
      ),
    );
  }
  final rawAttachments = json['attachments'];
  if (rawAttachments is! List) {
    throw const FormatException('备份清单缺少附件列表');
  }
  final attachments = <BackupAttachmentInfo>[];
  final attachmentKeys = <String>{};
  for (final raw in rawAttachments) {
    if (raw is! Map) throw const FormatException('备份附件清单无效');
    final key = raw['key'];
    if (key is! String || !attachmentKeys.add(key)) {
      throw const FormatException('备份附件清单无效');
    }
    validateBackupAttachmentKey(key);
    final bytes = _decodeManifestInt(raw['bytes'], label: '附件字节');
    if (bytes > maxBackupAttachmentBytes) {
      throw const FormatException('备份附件超过单条目上限');
    }
    final sha256 = raw['sha256'];
    if (sha256 is! String || !_sha256.hasMatch(sha256)) {
      throw const FormatException('备份附件缺少有效校验值');
    }
    attachments.add(
      BackupAttachmentInfo(key: key, bytes: bytes, sha256: sha256),
    );
  }
  final manifest = BackupManifestV3(
    schemaVersion: schemaVersion,
    schemaFingerprint: fingerprint,
    exportedAt: exportedAt.toUtc(),
    scope: _scopeFromSections(sections),
    sections: sections,
    attachments: attachments,
  );
  _validateManifestV3(manifest, maxTotalBytes);
  return manifest;
}

void _validateManifestV3(BackupManifestV3 manifest, int maxTotalBytes) {
  if (manifest.schemaVersion < 1) {
    throw const FormatException('备份清单缺少数据库版本');
  }
  if (manifest.schemaFingerprint.isEmpty) {
    throw const FormatException('备份清单缺少结构指纹');
  }
  final sectionNames = <BackupSection>{};
  var totalBytes = 0;
  for (final section in manifest.sections) {
    if (!sectionNames.add(section.section)) {
      throw FormatException('备份分区重复：${section.section.name}');
    }
    validateBackupEntryName(section.entry);
    _validateSectionEntry(section.section, section.entry);
    if (section.bytes < 0) throw const FormatException('备份分区字节数无效');
    if (section.bytes > maxBackupEntryBytes(section.entry)) {
      throw FormatException('备份分区 ${section.section.name} 超过单条目上限');
    }
    if (section.sessions < 0) throw const FormatException('备份开发会话数无效');
    if (section.rows.values.any((value) => value < 0)) {
      throw const FormatException('备份分区条数无效');
    }
    totalBytes += section.bytes;
  }
  final attachmentKeys = <String>{};
  for (final attachment in manifest.attachments) {
    validateBackupAttachmentKey(attachment.key);
    if (!attachmentKeys.add(attachment.key)) {
      throw const FormatException('备份附件重复');
    }
    if (attachment.bytes < 0 || attachment.bytes > maxBackupAttachmentBytes) {
      throw const FormatException('备份附件超过单条目上限');
    }
    if (!_sha256.hasMatch(attachment.sha256)) {
      throw const FormatException('备份附件缺少有效校验值');
    }
    totalBytes += attachment.bytes;
  }
  if (manifest.sections.length + manifest.attachments.length >
      maxBackupEntries) {
    throw const FormatException('备份条目数量超过上限');
  }
  if (totalBytes > maxTotalBytes) {
    throw const FormatException('备份展开后超过允许大小');
  }
}

void _validateSectionEntry(BackupSection section, String entry) {
  final expected = switch (section) {
    BackupSection.business ||
    BackupSection.assistant => backupDatabaseEntryName,
    BackupSection.assistantReadable => backupConversationsEntryName,
    BackupSection.developmentSettings =>
      '$localResourcesEntry#developmentSettings',
    BackupSection.developmentSessions => backupDevelopmentManifestEntry,
    BackupSection.assistantSettings => '$localResourcesEntry#assistantSettings',
    BackupSection.localPreferences => '$localResourcesEntry#localPreferences',
    BackupSection.speechModel => speechEntryPrefix,
  };
  final matches = section == BackupSection.speechModel
      ? entry.startsWith(speechEntryPrefix)
      : entry == expected;
  if (!matches) {
    throw FormatException('备份分区 ${section.name} 的条目名称无效');
  }
}

int _decodeManifestInt(Object? value, {required String label}) {
  if (value == null) return 0;
  if (value is! int || value < 0) throw FormatException('备份$label无效');
  return value;
}

Map<String, int> _decodeRows(Object? value) {
  if (value == null) return const {};
  if (value is! Map) throw const FormatException('备份分区条数无效');
  final rows = <String, int>{};
  for (final entry in value.entries) {
    final count = entry.value;
    if (entry.key is! String || count is! int || count < 0) {
      throw const FormatException('备份分区条数无效');
    }
    rows[entry.key as String] = count;
  }
  return rows;
}

BackupScope _scopeFromSections(List<BackupSectionInfo> sections) {
  final names = sections.map((section) => section.section).toSet();
  return BackupScope(
    business: names.contains(BackupSection.business),
    development: DevelopmentScope(
      includeSettings: names.contains(BackupSection.developmentSettings),
      includeSessionLogs: names.contains(BackupSection.developmentSessions),
    ),
    resources: {
      if (names.contains(BackupSection.assistantSettings))
        BackupResource.assistantSettings,
      if (names.contains(BackupSection.localPreferences))
        BackupResource.localPreferences,
      if (names.contains(BackupSection.speechModel)) BackupResource.speechModel,
    },
  );
}
