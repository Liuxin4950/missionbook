import '../../application/assistant/planning_schedule.dart';
import '../local/assistant_device_state.dart';

class DeviceStatePlanningScheduleStore implements PlanningScheduleStore {
  const DeviceStatePlanningScheduleStore(this._deviceState);

  final AssistantDeviceState _deviceState;
  static const _stateKey = 'planning_scheduled_tasks_v1';

  @override
  Future<List<PlanningScheduledTask>> loadAll() async {
    final raw = await _deviceState.load(_stateKey);
    final items = raw['tasks'];
    if (items is! List) return const [];
    return [for (final item in items) ?PlanningScheduledTask.fromJson(item)];
  }

  @override
  Future<void> saveAll(List<PlanningScheduledTask> tasks) => _deviceState.save(
    _stateKey,
    {'tasks': [for (final task in tasks) task.toJson()]},
  );
}
