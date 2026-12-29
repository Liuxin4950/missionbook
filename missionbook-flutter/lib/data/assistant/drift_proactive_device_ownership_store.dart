import '../../application/assistant/proactive_device_ownership.dart';
import '../local/app_database.dart';

/// 将主动跟进主设备标识读写到 `app_settings`（随目标域同步至各端）。
class DriftProactiveDeviceOwnershipStore
    implements ProactiveDeviceOwnershipStore {
  DriftProactiveDeviceOwnershipStore(this.db);

  final AppDatabase db;

  @override
  Future<String?> readPrimaryDeviceId() async {
    final row = await (db.select(
      db.appSettings,
    )..where((t) => t.key.equals(proactivePrimaryDeviceSettingKey)))
        .getSingleOrNull();
    final value = row?.value.trim();
    return value == null || value.isEmpty ? null : value;
  }

  @override
  Future<void> writePrimaryDeviceId(String deviceId, {required int now}) async {
    final trimmed = deviceId.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('deviceId 不能为空');
    }
    await db
        .into(db.appSettings)
        .insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: proactivePrimaryDeviceSettingKey,
            value: trimmed,
            updatedAt: now,
          ),
        );
  }
}
