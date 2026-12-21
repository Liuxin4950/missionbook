/// 云端同步在本机保存的元数据键前缀；不进入业务同步、备份与恢复。
const legacyMissionSyncPrefix = 'cloud.missionSync.v1.';
const snapshotSyncSettingPrefix = 'cloud.snapshotSync.';

bool isCloudSyncLocalSetting(Object? key) =>
    key is String &&
    (key.startsWith(legacyMissionSyncPrefix) ||
        key.startsWith(snapshotSyncSettingPrefix));
