import '../../application/assistant/planning_goal.dart';
import '../local/assistant_device_state.dart';

/// 持久化规划会话的持续目标到可随助手备份恢复的 `app_settings` 键（兼容读取旧 `assistant_device:` 键）。
class DeviceStatePlanningGoalStore implements PlanningGoalStore {
  const DeviceStatePlanningGoalStore(this._deviceState);

  final AssistantDeviceState _deviceState;

  static const keyPrefix = 'planning_goal_v1:';
  static String _keyFor(String sessionId) => '$keyPrefix$sessionId';
  static String _legacyKeyFor(String sessionId) => 'planning_goal:$sessionId';

  @override
  Future<PlanningGoalSnapshot?> load(String sessionId) async {
    var raw = await _deviceState.loadSetting(_keyFor(sessionId));
    if (raw.isEmpty) {
      raw = await _deviceState.load(_legacyKeyFor(sessionId));
    }
    if (raw.isEmpty || raw['deleted'] == true) return null;
    return PlanningGoalSnapshot.fromJson(raw);
  }

  @override
  Future<void> save(PlanningGoalSnapshot snapshot) =>
      _deviceState.saveSetting(_keyFor(snapshot.sessionId), snapshot.toJson());

  @override
  Future<void> delete(String sessionId) => _deviceState.saveSetting(
    _keyFor(sessionId),
    const {'deleted': true},
  );
}
