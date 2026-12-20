import '../../application/assistant/planning_goal.dart';
import '../local/assistant_device_state.dart';

/// 复用本机 `AssistantDeviceState` 持久化规划会话的持续目标（无需额外 DB 迁移）。
class DeviceStatePlanningGoalStore implements PlanningGoalStore {
  const DeviceStatePlanningGoalStore(this._deviceState);

  final AssistantDeviceState _deviceState;

  static String _keyFor(String sessionId) => 'planning_goal:$sessionId';

  @override
  Future<PlanningGoalSnapshot?> load(String sessionId) async {
    final raw = await _deviceState.load(_keyFor(sessionId));
    if (raw.isEmpty || raw['deleted'] == true) return null;
    return PlanningGoalSnapshot.fromJson(raw);
  }

  @override
  Future<void> save(PlanningGoalSnapshot snapshot) =>
      _deviceState.save(_keyFor(snapshot.sessionId), snapshot.toJson());

  @override
  Future<void> delete(String sessionId) => _deviceState.save(
    _keyFor(sessionId),
    const {'deleted': true},
  );
}
