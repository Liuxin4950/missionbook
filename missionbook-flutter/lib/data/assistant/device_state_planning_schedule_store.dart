import '../../application/assistant/planning_schedule.dart';
import '../local/assistant_device_state.dart';

/// 持久化规划定时任务到可随助手备份恢复的 `app_settings` 键（兼容读取旧 `assistant_device:` 键）。
class DeviceStatePlanningScheduleStore implements PlanningScheduleStore {
  const DeviceStatePlanningScheduleStore(this._deviceState);

  final AssistantDeviceState _deviceState;
  static const stateKey = 'planning_scheduled_tasks_v1';

  @override
  Future<List<PlanningScheduledTask>> loadAll() async {
    final raw = await _deviceState.readSetting(
      stateKey,
      includeLegacyDeviceKey: true,
    );
    if (raw == null) return const [];
    final items = raw['tasks'];
    if (items is! List) throw const FormatException('定时任务列表格式错误');
    final ids = <String>{};
    return items.map((item) {
      final task = PlanningScheduledTask.fromJson(item);
      if (task == null || !ids.add(task.id)) {
        throw const FormatException('定时任务内容错误或编号重复');
      }
      return task;
    }).toList();
  }

  @override
  Future<void> saveAll(List<PlanningScheduledTask> tasks) =>
      _deviceState.saveSetting(stateKey, {
        'tasks': [for (final task in tasks) task.toJson()],
      });
}
