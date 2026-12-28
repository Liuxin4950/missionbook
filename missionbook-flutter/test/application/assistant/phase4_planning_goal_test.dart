import 'dart:convert';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_goal.dart';
import 'package:mission_book/application/assistant/planning_library.dart';

void main() {
  test('verifyPlanningGoal 强校验真实文件字数与内容标记，不达标时拒绝结项', () async {
    final library = _MemoryLibrary();
    await library.saveTextFile('小说阅读器.html', '<html><body>太短</body></html>');
    final goal = PlanningGoalSnapshot(
      sessionId: 's1',
      objective: '生成带夜间模式的小说阅读器',
      steps: const [
        PlanningGoalStep(
          id: '1',
          title: '生成 HTML 阅读器',
          status: PlanningGoalStepStatus.done,
        ),
      ],
      criteria: const [
        PlanningGoalCriterion(
          id: 'c1',
          description: '交付 HTML 阅读器且不少于 60 字、包含夜间模式',
          fileNameContains: '阅读器',
          requiredExtension: 'html',
          minCharacters: 60,
          requiredSubstrings: ['夜间模式'],
        ),
      ],
    );

    final failed = await verifyPlanningGoal(
      goal: goal,
      evidenceSummary: '已读取小说阅读器.html 并检查完成',
      library: library,
    );
    expect(failed.passed, isFalse);
    expect(
      failed.items.any((i) => !i.passed && i.evidence.contains('少于要求')),
      isTrue,
    );
    expect(
      failed.items.any((i) => !i.passed && i.evidence.contains('夜间模式')),
      isTrue,
    );

    // 返工补充完整内容后重新验收通过。
    await library.saveTextFile(
      '小说阅读器.html',
      '<html><body><h1>小说阅读器</h1><button>切换夜间模式</button><p>${'正文内容' * 30}</p></body></html>',
      overwrite: true,
    );
    final passed = await verifyPlanningGoal(
      goal: goal,
      evidenceSummary: '已返工补全目录与夜间模式按钮，并复核小说阅读器.html 实际字数与代码标记',
      library: library,
    );
    expect(passed.passed, isTrue);
    expect(passed.items.every((i) => i.passed), isTrue);
  });

  test('verifyPlanningGoal 在有未完成步骤或空证据时拒绝结项', () async {
    final goal = PlanningGoalSnapshot(
      sessionId: 's1',
      objective: '续写十章',
      steps: const [
        PlanningGoalStep(
          id: '1',
          title: '前五章',
          status: PlanningGoalStepStatus.done,
        ),
        PlanningGoalStep(
          id: '2',
          title: '后五章',
          status: PlanningGoalStepStatus.inProgress,
        ),
      ],
    );
    final report = await verifyPlanningGoal(
      goal: goal,
      evidenceSummary: '好了',
    );
    expect(report.passed, isFalse);
    expect(report.items.where((i) => !i.passed), hasLength(2));
  });

  test('PlanningGoalSnapshot 序列化与续轮提示完整保留缺口信息', () {
    final goal = PlanningGoalSnapshot(
      sessionId: 's-json',
      objective: '完成十章续写',
      roundsStarted: 3,
      maxGoalRounds: 20,
      steps: const [
        PlanningGoalStep(
          id: 's1',
          title: '前五章',
          status: PlanningGoalStepStatus.done,
        ),
        PlanningGoalStep(
          id: 's2',
          title: '第六章',
          status: PlanningGoalStepStatus.inProgress,
          note: '还差 800 字',
        ),
      ],
      lastVerification: PlanningGoalVerificationReport(
        passed: false,
        checkedAt: DateTime.utc(2026, 12, 20),
        summary: '验收未通过',
        items: const [
          PlanningGoalCheckResult(
            criterion: '最低字数',
            passed: false,
            evidence: '当前 2200 字少于 3000 字',
          ),
        ],
      ),
    );
    final decoded = PlanningGoalSnapshot.fromJson(goal.toJson());
    expect(decoded, isNotNull);
    expect(decoded!.objective, '完成十章续写');
    expect(decoded.completedStepCount, 1);
    expect(decoded.progressRatio, 0.5);

    final prompt = buildPlanningGoalContinuationPrompt(decoded);
    expect(prompt, contains('第 3/20 轮'));
    expect(prompt, contains('上次验收未通过'));
    expect(prompt, contains('当前 2200 字少于 3000 字'));
  });
}

class _MemoryLibrary implements PlanningLibrary {
  final Map<String, ({String name, String text})> _files = {};
  var _seq = 0;

  @override
  Future<Map<String, Object?>> saveTextFile(
    String name,
    String content, {
    bool overwrite = false,
    Map<String, Object?>? provenance,
  }) async {
    String? id;
    if (overwrite) {
      for (final entry in _files.entries) {
        if (entry.value.name == name) {
          id = entry.key;
          break;
        }
      }
    }
    id ??= 'f-${++_seq}';
    _files[id] = (name: name, text: content);
    return describe(id);
  }

  @override
  Future<Map<String, Object?>> describe(
    String id, {
    bool ensureIndex = false,
    CancellationToken? token,
  }) async {
    final f = _files[id] ?? (throw const FormatException('not found'));
    return {
      'fileId': id,
      'name': f.name,
      'kind': 'text',
      'extension': planningFileExtension(f.name) ?? 'txt',
      'characters': f.text.runes.length,
      'lines': f.text.split('\n').length,
      'bytes': utf8.encode(f.text).length,
    };
  }

  @override
  Future<Map<String, Object?>> list(
    int offset, {
    String? query,
    int limit = 12,
    String? category,
    String? sort,
  }) async => {
    'files': [for (final id in _files.keys) await describe(id)],
  };

  @override
  Future<Uint8List?> readOriginalBytes(
    String id, {
    int maxBytes = 20 * 1024 * 1024,
  }) async {
    final f = _files[id];
    if (f == null) return null;
    return Uint8List.fromList(utf8.encode(f.text));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
