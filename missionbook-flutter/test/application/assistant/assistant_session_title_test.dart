import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  AssistantController? controller;
  final now = DateTime.utc(2026, 12, 7, 5);

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    settings = MemoryAssistantSettingsStore()..profileId = 'deepseek-chat';
  });

  tearDown(() async {
    await controller?.close();
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  test('首条消息的 emoji 跨 32 边界时标题不出现替换字符或孤立代理', () async {
    final model = ScriptedModel([(_) => textResponse('回答')]);
    final result = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
      clock: () => now,
    );
    controller = result;
    await result.initialize();

    // 31 个 a + 1 个 emoji 正好 32 个码点；再加一个字符触发截断，
    // 旧实现按 UTF-16 code unit 截断会把 emoji 切成孤立代理。
    final input = '${'a' * 31}😀b';
    await result.send(input);

    final title = result.conversations.single.title;
    expect(title, '${'a' * 31}😀…');
    expect(title.contains('\uFFFD'), isFalse);
    expect(_hasLoneSurrogate(title), isFalse);
  });
}

bool _hasLoneSurrogate(String value) {
  final units = value.codeUnits;
  for (var index = 0; index < units.length; index++) {
    final unit = units[index];
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      final next = index + 1 < units.length ? units[index + 1] : null;
      if (next == null || next < 0xDC00 || next > 0xDFFF) return true;
      index++;
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
      return true;
    }
  }
  return false;
}
