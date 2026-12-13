import '../../application/goals/goal_file_picker.dart';
import '../../domain/entities/goal_entities.dart';
import '../platform/file_picker.dart';

GoalFilePicker createGoalFilePicker() => PlatformGoalFilePicker();

class PlatformGoalFilePicker implements GoalFilePicker {
  @override
  Future<GoalImportSource?> pickSource() async {
    final file = await pickPlatformFile(
      label: '目标大纲 JSON',
      extensions: const ['json'],
      mimeTypes: const ['application/json', 'text/json'],
      confirmButtonText: '导入目标大纲',
    );
    if (file == null) return null;
    if (!file.name.toLowerCase().endsWith('.json')) {
      throw const FormatException('请选择 .json 文件');
    }
    if (file.length > GoalImportLimits.fileBytes) {
      throw const FormatException('文件超过 32 MiB 限制');
    }
    return GoalImportSource(
      name: file.name,
      length: file.length,
      openRead: file.openRead,
    );
  }
}
