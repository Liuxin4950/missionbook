import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../application/attachments/attachment_file_service.dart';
import '../speech/local_speech_types.dart';
import 'backup_writer.dart';
import 'local_resources_base.dart';

/// 平台级总上限：原生允许更大备份，Web 仍保持浏览器内存可控的 768 MiB。
const maxBackupBytes = maxBackupArchiveBytes;
const maxExpandedBackupBytes = maxExpandedBackupArchiveBytes;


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