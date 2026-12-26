/// 仅控制本设备的自动同步；手动同步仍可使用。
class SyncPreferences {
  const SyncPreferences({this.automatic = true});

  final bool automatic;

  SyncPreferences copyWith({bool? automatic}) =>
      SyncPreferences(automatic: automatic ?? this.automatic);
}

/// 偏好属于设备状态，不包含在同步快照或本地备份中。
abstract interface class SyncPreferencesStore {
  Future<SyncPreferences> readSyncPreferences();
  Future<void> writeSyncPreferences(SyncPreferences preferences);
}
