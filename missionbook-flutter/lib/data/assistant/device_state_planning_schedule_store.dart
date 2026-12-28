import '../../application/assistant/planning_schedule.dart';
import '../local/assistant_device_state.dart';

/// 持久化规划定时任务到可随助手备份恢复的 `app_settings` 键（兼容读取旧 `assistant_device:` 键）。
class DeviceStatePlanningScheduleStore implements PlanningScheduleStore {
  const DeviceStatePlanningScheduleStore(this._deviceState);

  final AssistantDeviceState _deviceState;
  static const stateKey = 'planning_scheduled_tasks_v1';

  @override
  Future<List<PlanningScheduledTask>> loadAll() async {
    var raw = await _deviceState.loadSetting(stateKey);
    if (raw.isEmpty) {
      raw = await _deviceState.load(stateKey);
    }
    final items = raw['tasks'];
    if (items is! List) return const [];
    return [for (final item in items) ?PlanningScheduledTask.fromJson(item)];
  }

  @override
  Future<void> saveAll(List<PlanningScheduledTask> tasks) =>
      _deviceState.saveSetting(
        stateKey,
        {'tasks': [for (final task in tasks) task.toJson()]},
      );
}
