import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../application/attachments/attachment_file_service.dart';
import '../../application/backup/backup_service.dart';
import '../speech/local_speech_types.dart';
import 'backup_writer.dart';
import 'local_resources_base.dart';

/// 平台级总上限：原生允许更大备份，Web 仍保持浏览器内存可控的 768 MiB。
const maxBackupBytes = maxBackupArchiveBytes;
const maxExpandedBackupBytes = maxExpandedBackupArchiveBytes;

const backupFormatVersion = 2;
const backupDatabaseEntry = 'database.json';
const assistantConversationsEntry = 'assistant-conversations.json';
const backupManifestEntry = 'manifest.json';
const developmentEntryPrefix = 'development/';
const developmentManifestEntry = 'development/manifest.json';
const maxBackupEntryCount = 20000;

/// ZIP 中央目录与条目白名单校验后的原始条目；不解析 JSON，也不执行任何内容。
final class BackupZipEntries {
  const BackupZipEntries(this.files);

  final Map<String, Uint8List> files;
}

/// 只读 ZIP 目录并逐条校验白名单、重名、目录/链接、条目数与大小上限。
/// 返回的字节仅用于后续 JSON 解析，绝不执行备份内 SQL、DDL 或脚本。
BackupZipEntries readBackupZipEntries(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > maxBackupBytes) {
    throw FormatException(
      '请选择非空且不超过 ${maxBackupBytes ~/ (1024 * 1024)} MiB 的 MissionBook ZIP 备份',
    );
  }
  // 先只读中央目录，不解压任何条目：archive 对 UNIX 符号链接条目会立即 readBytes。
  final directory = ZipDirectory();
  try {
    directory.read(InputMemoryStream(bytes));
  } on RangeError {
    throw const FormatException('缺少备份清单或数据库');
  } on Object {
    throw const FormatException('缺少备份清单或数据库');
  }
  if (directory.fileHeaders.length > maxBackupEntryCount) {
    throw const FormatException('备份文件数量过多');
  }
  final names = <String>{};
  for (final header in directory.fileHeaders) {
    if (!names.add(header.filename)) {
      throw const FormatException('备份包含重复文件');
    }
    final name = header.filename;
    if (name.endsWith('/') || name.endsWith('\\')) {
      throw const FormatException('备份不能包含目录或链接');
    }
    if (header.versionMadeBy >> 8 == 3 &&
        (header.externalFileAttributes >> 16) & 0xf000 == 0xa000) {
      throw const FormatException('备份不能包含目录或链接');
    }
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } on Object {
    throw const FormatException('缺少备份清单或数据库');
  }
  var expanded = 0;
  final files = <String, Uint8List>{};
  for (final file in archive) {
    final name = file.name;
    if (!file.isFile || file.symbolicLink != null) {
      throw const FormatException('备份不能包含目录或链接');
    }
    if (!_isAllowedEntry(name)) {
      throw FormatException('备份包含未知文件：$name');
    }
    expanded += file.size;
    if (file.size < 0 ||
        file.size > _entrySizeLimit(name) ||
        expanded > maxExpandedBackupBytes) {
      throw const FormatException('备份展开后超过允许大小');
    }
    final content = file.content;
    if (content.length != file.size || getCrc32(content) != file.crc32) {
      throw const FormatException('备份文件损坏，请重新导出');
    }
    files[name] = content;
  }
  return BackupZipEntries(files);
}

bool _isAllowedEntry(String name) {
  if (name == backupManifestEntry ||
      name == backupDatabaseEntry ||
      name == assistantConversationsEntry ||
      name == 'README.txt' ||
      name == localResourcesEntry ||
      name == developmentManifestEntry) {
    return true;
  }
  if (name.startsWith('${developmentEntryPrefix}sessions/')) {
    return RegExp(
      r'^development/sessions/[A-Za-z0-9][A-Za-z0-9_-]{0,127}\.zip$',
    ).hasMatch(name);
  }
  if (name.startsWith('attachments/')) {
    try {
      validateAttachmentKey(name);
    } on ArgumentError {
      return false;
    }
    return true;
  }
  if (name.startsWith(speechEntryPrefix)) {
    final modelName = name.substring(speechEntryPrefix.length);
    return senseVoiceFiles.any((model) => model.name == modelName);
  }
  return false;
}

int _entrySizeLimit(String name) {
  if (name == backupDatabaseEntry || name == assistantConversationsEntry) {
    return 512 * 1024 * 1024;
  }
  if (name.startsWith('${developmentEntryPrefix}sessions/')) {
    return 64 * 1024 * 1024;
  }
  if (name.startsWith('attachments/')) return AttachmentFileService.maxBytes;
  if (name.startsWith(speechEntryPrefix)) return 512 * 1024 * 1024;
  return 4 * 1024 * 1024;
}

/// v2 兼容入口；v3 由 `backup_archive_v3.dart` 的 `decodeBackupArchiveV3` 分派。
Map<String, Object?> decodeBackupArchive(Uint8List bytes) =>
    decodeBackupArchiveV2FromEntries(readBackupZipEntries(bytes));

Map<String, Object?> decodeBackupArchiveV2FromEntries(
  BackupZipEntries entries,
) {
  final files = entries.files;
  if (files.keys.any((name) => name.startsWith(developmentEntryPrefix))) {
    throw const FormatException('备份包含不属于该版本的开发环境条目');
  }
  final manifestBytes = files[backupManifestEntry];
  final databaseBytes = files[backupDatabaseEntry];
  if (manifestBytes == null || databaseBytes == null) {
    throw const FormatException('缺少备份清单或数据库');
  }
  final manifest = jsonDecode(utf8.decode(manifestBytes));
  if (manifest is! Map ||
      manifest['format'] != 'mission-book-backup' ||
      manifest['formatVersion'] != backupFormatVersion ||
      manifest['databaseFormat'] != 'json') {
    throw const FormatException('不是支持的 MissionBook 完整备份');
  }
  final exportedAt = DateTime.tryParse(
    manifest['exportedAt']?.toString() ?? '',
  );
  final version = manifest['databaseVersion'];
  final fingerprint = manifest['schemaFingerprint'];
  if (exportedAt == null ||
      version is! int ||
      fingerprint is! String ||
      fingerprint.isEmpty ||
      manifest['attachments'] is! List) {
    throw const FormatException('备份清单不完整');
  }
  final attachments = <String, Uint8List>{};
  for (final name in manifest['attachments'] as List) {
    if (name is! String || attachments.containsKey(name)) {
      throw const FormatException('附件清单无效');
    }
    try {
      validateAttachmentKey(name);
    } on ArgumentError {
      throw const FormatException('附件清单无效');
    }
    final content = files[name];
    if (content == null || content.isEmpty) {
      throw const FormatException('备份缺少清单中的附件');
    }
    attachments[name] = content;
  }
  if (files.keys.where((name) => name.startsWith('attachments/')).length !=
      attachments.length) {
    throw const FormatException('附件文件与清单不一致');
  }
  final database = jsonDecode(utf8.decode(databaseBytes));
  if (database is! Map ||
      database['schemaVersion'] != version ||
      database['tables'] is! Map) {
    throw const FormatException('备份数据库内容无效');
  }
  final tables = <String, List<Map<String, Object?>>>{};
  for (final entry in (database['tables'] as Map).entries) {
    final name = entry.key;
    final rows = entry.value;
    if (name is! String || rows is! List) {
      throw const FormatException('备份表数据无效');
    }
    final parsed = <Map<String, Object?>>[];
    for (final row in rows) {
      if (row is! Map) throw const FormatException('备份行数据无效');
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
  final resourceFiles = <String, Uint8List>{
    for (final entry in files.entries)
      if (entry.key == localResourcesEntry ||
          entry.key.startsWith(speechEntryPrefix))
        entry.key: entry.value,
  };
  final Object? localSections = resourceFiles.containsKey(localResourcesEntry)
      ? jsonDecode(utf8.decode(resourceFiles[localResourcesEntry]!))
      : null;
  if (localSections != null && localSections is! Map) {
    throw const FormatException('本机资源清单无效');
  }
  final kinds = <BackupResource>[
    if (localSections is Map && localSections.containsKey('assistantSettings'))
      BackupResource.assistantSettings,
    if (localSections is Map &&
        (localSections.containsKey('localProfile') ||
            localSections.containsKey('motion') ||
            localSections.containsKey('reminders')))
      BackupResource.localPreferences,
    if (resourceFiles.keys.any((name) => name.startsWith(speechEntryPrefix)))
      BackupResource.speechModel,
  ];
  final declaredResources = manifest['resources'];
  if (declaredResources is! List ||
      !declaredResources.every((value) => value is String) ||
      declaredResources.toSet().length != declaredResources.length ||
      declaredResources.toSet().length != kinds.length ||
      !kinds.every((kind) => declaredResources.contains(kind.name))) {
    throw const FormatException('备份清单中的本机资源与文件内容不一致');
  }
  return {
    'version': version,
    'schemaFingerprint': fingerprint,
    'exportedAt': exportedAt.toUtc().toIso8601String(),
    'tables': tables,
    'attachments': attachments,
    'resources': resourceFiles,
    'resourceKinds': kinds,
  };
}
