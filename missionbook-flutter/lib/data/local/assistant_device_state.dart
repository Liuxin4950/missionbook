import 'dart:convert';

import 'package:drift/drift.dart';

import 'app_database.dart';

const _prefix = 'assistant_device:';
const _executionStart = '${_prefix}execution_start:';

bool isLocalAssistantSetting(Object? key) =>
    key is String && (key.startsWith(_prefix) || key == 'pending_requests_v1');

/// 本机状态复用工作区的连接与事务，不进入任务事实或备份。
class AssistantDeviceState {
  const AssistantDeviceState(this.db);

  final AppDatabase db;

  Future<void> recordExecutionStart(String id, DateTime at) async {
    final epoch = at.millisecondsSinceEpoch;
    await (db.delete(db.appSettings)..where(
          (row) =>
              row.key.like('$_executionStart%') &
              row.updatedAt.isSmallerThanValue(
                epoch - const Duration(days: 90).inMilliseconds,
              ),
        ))
        .go();
    await _write('$_executionStart$id', epoch.toString(), epoch);
  }

  Future<DateTime?> executionStart(String id) async {
    final value = await _read('$_executionStart$id');
    final epoch = int.tryParse(value ?? '');
    return epoch == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(epoch, isUtc: true);
  }

  Future<Map<String, Object?>> load(String name) async {
    final value = await _read('$_prefix$name');
    if (value == null) return {};
    try {
      final map = jsonDecode(value);
      return map is Map<String, Object?> ? map : {};
    } on FormatException {
      return {};
    }
  }

  Future<void> save(String name, Map<String, Object?> value) => _write(
    '$_prefix$name',
    jsonEncode(value),
    DateTime.now().millisecondsSinceEpoch,
  );

  /// 读取可随助手分区备份同步的完整键名设置（不加 `assistant_device:` 前缀）。
  Future<Map<String, Object?>> loadSetting(String fullKey) async {
    final value = await _read(fullKey);
    if (value == null) return {};
    try {
      final map = jsonDecode(value);
      return map is Map<String, Object?> ? map : {};
    } on FormatException {
      return {};
    }
  }

  /// 保存可随助手分区备份同步的完整键名设置（不加 `assistant_device:` 前缀）。
  Future<void> saveSetting(String fullKey, Map<String, Object?> value) => _write(
    fullKey,
    jsonEncode(value),
    DateTime.now().millisecondsSinceEpoch,
  );

  Future<String?> _read(String key) async {
    final row = await (db.select(
      db.appSettings,
    )..where((row) => row.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _write(String key, String value, int at) => db
      .into(db.appSettings)
      .insertOnConflictUpdate(
        AppSettingsCompanion.insert(key: key, value: value, updatedAt: at),
      );
}
