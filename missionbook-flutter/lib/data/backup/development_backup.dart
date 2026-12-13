import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../../application/backup/backup_models.dart';

/// 开发会话归档与清单的固定入口名；读取方按前缀识别，不接受任意路径。
const developmentManifestEntry = 'development/manifest.json';
const developmentSessionsPrefix = 'development/sessions/';

/// 单个开发会话 ZIP 上限；超过的会话不写入包，只记入 failed。
const maxDevelopmentSessionBytes = 64 * 1024 * 1024;

/// 开发偏好白名单：设备相关的上次会话与凭据永不导出。
const developmentSettingsKeys = {
  'assistant_development_permission_preset',
  'assistant_development_backend',
  'assistant_development_model_selection',
};

final class DevelopmentExportException implements Exception {
  const DevelopmentExportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 一个已导出会话的元数据；字节内容在 [DevelopmentArchiveExport.entries]。
final class DevelopmentSessionArchive {
  const DevelopmentSessionArchive({
    required this.sessionId,
    required this.title,
    required this.updatedAt,
    required this.bytes,
    required this.sha256,
    required this.entry,
  });

  final String sessionId, title, entry;
  final DateTime updatedAt;
  final int bytes;
  final String sha256;

  Map<String, Object?> toJson() => {
    'sessionId': sessionId,
    'title': title,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'bytes': bytes,
    'sha256': sha256,
    'entry': entry,
  };
}

/// `development/manifest.json` 的内存形态；工作区只留路径与会话号。
final class DevelopmentArchive {
  const DevelopmentArchive({
    required this.backupId,
    this.sessions = const [],
    this.failed = const [],
    this.workspaces = const [],
  });

  final String backupId;
  final List<DevelopmentSessionArchive> sessions;
  final List<String> failed;
  final List<({String path, List<String> sessionIds})> workspaces;

  Map<String, Object?> toJson() => {
    'version': 1,
    'backupId': backupId,
    'sessions': [for (final session in sessions) session.toJson()],
    'failed': failed,
    'workspaces': [
      for (final workspace in workspaces)
        {'path': workspace.path, 'sessionIds': workspace.sessionIds},
    ],
  };
}

/// 一次开发环境采集的结果：本分区清单与 ZIP 条目，以及供顶层汇总的元数据。
final class DevelopmentBackupResult {
  const DevelopmentBackupResult({
    required this.archive,
    this.files = const {},
    this.warnings = const [],
  });

  final DevelopmentArchive archive;
  final Map<String, Uint8List> files;
  final List<String> warnings;

  bool get isEmpty => files.isEmpty;
  int get sessionBytes =>
      archive.sessions.fold(0, (sum, session) => sum + session.bytes);
}

/// 只从安全存储白名单读取开发偏好；不读取设备专属的上次会话。
Future<Map<String, String>> readDevelopmentSettings(
  FlutterSecureStorage storage,
) async {
  final values = <String, String>{};
  for (final key in developmentSettingsKeys) {
    final value = await storage.read(key: key);
    if (value != null && value.isNotEmpty) values[key] = value;
  }
  return values;
}

/// 开发环境归档采集器：偏好走安全存储白名单，会话走 DSH 导出接口。
final class DevelopmentBackupExporter {
  DevelopmentBackupExporter({
    FlutterSecureStorage? storage,
    String Function()? newBackupId,
    this.maxSessionBytes = maxDevelopmentSessionBytes,
  }) : _storage =
           storage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(encryptedSharedPreferences: true),
           ),
       _newBackupId = newBackupId ?? (() => const Uuid().v4());

  final FlutterSecureStorage _storage;
  final String Function() _newBackupId;
  final int maxSessionBytes;

  /// 未勾选开发偏好时返回空表，调用方不应写 `developmentSettings` 段。
  Future<Map<String, String>> collectSettings(DevelopmentScope scope) async =>
      scope.includeSettings
      ? readDevelopmentSettings(_storage)
      : const <String, String>{};

  /// 未勾选会话归档时返回零条目；勾选时总是生成清单（含空会话列表）。
  /// 顶层清单由调用方汇总，本方法只产出 `development/` 条目。
  Future<DevelopmentBackupResult> collect(
    DevelopmentScope scope, [
    DevelopmentSessionSource? source,
  ]) async {
    final backupId = _newBackupId();
    if (!scope.includeSessionLogs) {
      return DevelopmentBackupResult(
        archive: DevelopmentArchive(backupId: backupId),
      );
    }
    if (source == null || !source.connected) {
      return DevelopmentBackupResult(
        archive: DevelopmentArchive(backupId: backupId),
        warnings: ['开发环境未连接，无法导出会话归档'],
      );
    }
    final List<SessionSummary> summaries;
    try {
      summaries = await source.listSessions();
    } on Object catch (error) {
      throw DevelopmentExportException('读取开发会话列表失败：$error');
    }
    final byId = {
      for (final summary in summaries)
        if (!summary.isSubagent) summary.sessionId: summary,
    };
    // 未指定会话即导出全部顶层开发会话；指定时按用户选择，缺元数据也照常尝试。
    final targetIds = scope.sessionIds.isEmpty
        ? byId.keys.toList(growable: false)
        : scope.sessionIds.toList(growable: false);

    final sessions = <DevelopmentSessionArchive>[];
    final failed = <String>[];
    final files = <String, Uint8List>{};
    var fatalFailures = 0;
    for (final sessionId in targetIds) {
      final summary = byId[sessionId];
      final Uint8List bytes;
      try {
        bytes = await source.exportSession(sessionId);
      } on Object catch (error) {
        fatalFailures++;
        failed.add('$sessionId: ${error.toString()}');
        continue;
      }
      if (bytes.length > maxSessionBytes) {
        failed.add(
          '$sessionId: 会话归档超过 ${maxSessionBytes ~/ (1024 * 1024)} MiB 上限',
        );
        continue;
      }
      final entry =
          '$developmentSessionsPrefix${_sessionFileName(sessionId)}.zip';
      sessions.add(
        DevelopmentSessionArchive(
          sessionId: sessionId,
          title: summary?.title ?? sessionId,
          updatedAt: summary?.updatedAt.toUtc() ?? DateTime.now().toUtc(),
          bytes: bytes.length,
          sha256: sha256.convert(bytes).toString(),
          entry: entry,
        ),
      );
      files[entry] = bytes;
    }
    if (sessions.isEmpty && fatalFailures > 0) {
      throw DevelopmentExportException('开发会话归档全部失败：${failed.join(', ')}');
    }

    final successful = {for (final session in sessions) session.sessionId};
    final workspaces = <String, List<String>>{};
    for (final summary in summaries) {
      final path = summary.cwd?.trim();
      if (path == null ||
          path.isEmpty ||
          !successful.contains(summary.sessionId)) {
        continue;
      }
      (workspaces[path] ??= []).add(summary.sessionId);
    }
    final archive = DevelopmentArchive(
      backupId: backupId,
      sessions: sessions,
      failed: failed,
      workspaces: [
        for (final entry in workspaces.entries)
          (path: entry.key, sessionIds: entry.value),
      ],
    );
    files[developmentManifestEntry] = Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent('  ').convert(archive.toJson())),
    );
    return DevelopmentBackupResult(archive: archive, files: files);
  }
}

/// 会话号只用于文件名，必须清成 `[A-Za-z0-9_-]`，禁止路径分隔符进入条目名。
String _sessionFileName(String sessionId) {
  final safe = sessionId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return safe.isEmpty ? 'session' : safe;
}
