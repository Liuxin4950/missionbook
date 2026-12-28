import '../../core/config/app_config.dart';

/// 云端同步在本机保存的元数据键前缀；不进入业务同步、备份与恢复。
const legacyMissionSyncPrefix = AppStorageKeys.cloudLegacyMissionSyncPrefix;
const snapshotSyncSettingPrefix = AppStorageKeys.cloudSnapshotSyncPrefix;

bool isCloudSyncLocalSetting(Object? key) =>
    AppStorageKeys.isCloudSyncLocalSetting(key);
