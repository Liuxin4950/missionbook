import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'planning_library.dart';

/// 规划对话内「持续目标」的执行阶段（与 MissionBook 个人长期目标表完全独立）。
enum PlanningGoalPhase {
  active('进行中'),
  paused('已暂停'),
  blocked('受阻'),
  complete('已达成');

  const PlanningGoalPhase(this.label);
  final String label;
}

/// 持续目标子步骤状态。
enum PlanningGoalStepStatus {
  pending('待处理'),
  inProgress('进行中'),
  done('已完成'),
  failed('需返工');

  const PlanningGoalStepStatus(this.label);
  final String label;
}

class PlanningGoalStep {
  const PlanningGoalStep({
    required this.id,
    required this.title,
    this.status = PlanningGoalStepStatus.pending,
    this.note,
  });

  final String id;
  final String title;
  final PlanningGoalStepStatus status;
  final String? note;

  PlanningGoalStep copyWith({
    String? title,
    PlanningGoalStepStatus? status,
    String? note,
  }) => PlanningGoalStep(
    id: id,
    title: title ?? this.title,
    status: status ?? this.status,
    note: note ?? this.note,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'status': status.name,
    if (note != null && note!.isNotEmpty) 'note': note,
  };

  static PlanningGoalStep? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final title = (map['title'] as String?)?.trim() ?? '';
    if (title.isEmpty) return null;
    final id = (map['id'] as String?)?.trim();
    final statusName = map['status'] as String?;
    final status =
        PlanningGoalStepStatus.values
            .where((s) => s.name == statusName)
            .firstOrNull ??
        PlanningGoalStepStatus.pending;
    return PlanningGoalStep(
      id: id != null && id.isNotEmpty ? id : const Uuid().v4(),
      title: title,
      status: status,
      note: map['note'] as String?,
    );
  }
}

/// 可程序自动核验或基于证据复核的验收条件。
class PlanningGoalCriterion {
  const PlanningGoalCriterion({
    required this.id,
    required this.description,
    this.fileId,
    this.fileNameContains,
    this.requiredExtension,
    this.minCharacters,
    this.minLines,
    this.requiredSubstrings = const [],
  });

  final String id;
  final String description;
  final String? fileId;
  final String? fileNameContains;
  final String? requiredExtension;
  final int? minCharacters;
  final int? minLines;
  final List<String> requiredSubstrings;

  bool get hasAutomatedFileCheck =>
      (fileId != null && fileId!.isNotEmpty) ||
      (fileNameContains != null && fileNameContains!.isNotEmpty) ||
      (requiredExtension != null && requiredExtension!.isNotEmpty) ||
      minCharacters != null ||
      minLines != null ||
      requiredSubstrings.isNotEmpty;

  Map<String, Object?> toJson() => {
    'id': id,
    'description': description,
    'fileId': ?fileId,
    'fileNameContains': ?fileNameContains,
    'requiredExtension': ?requiredExtension,
    'minCharacters': ?minCharacters,
    'minLines': ?minLines,
    if (requiredSubstrings.isNotEmpty) 'requiredSubstrings': requiredSubstrings,
  };

  static PlanningGoalCriterion? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final desc = (map['description'] as String?)?.trim() ?? '';
    if (desc.isEmpty) return null;
    final id = (map['id'] as String?)?.trim();
    final rawSubstrings = map['requiredSubstrings'];
    return PlanningGoalCriterion(
      id: id != null && id.isNotEmpty ? id : const Uuid().v4(),
      description: desc,
      fileId: (map['fileId'] as String?)?.trim(),
      fileNameContains: (map['fileNameContains'] as String?)?.trim(),
      requiredExtension: (map['requiredExtension'] as String?)
          ?.trim()
          .toLowerCase()
          .replaceFirst('.', ''),
      minCharacters: map['minCharacters'] is int
          ? map['minCharacters']! as int
          : null,
      minLines: map['minLines'] is int ? map['minLines']! as int : null,
      requiredSubstrings: rawSubstrings is List
          ? [
              for (final item in rawSubstrings)
                if (item is String && item.trim().isNotEmpty) item.trim(),
            ]
          : const [],
    );
  }
}

class PlanningGoalCheckResult {
  const PlanningGoalCheckResult({
    required this.criterion,
    required this.passed,
    required this.evidence,
  });

  final String criterion;
  final bool passed;
  final String evidence;

  Map<String, Object?> toJson() => {
    'criterion': criterion,
    'passed': passed,
    'evidence': evidence,
  };

  static PlanningGoalCheckResult? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final criterion = map['criterion'] as String?;
    final evidence = map['evidence'] as String?;
    if (criterion == null || evidence == null) return null;
    return PlanningGoalCheckResult(
      criterion: criterion,
      passed: map['passed'] == true,
      evidence: evidence,
    );
  }
}

class PlanningGoalVerificationReport {
  const PlanningGoalVerificationReport({
    required this.passed,
    required this.checkedAt,
    required this.summary,
    this.items = const [],
  });

  final bool passed;
  final DateTime checkedAt;
  final String summary;
  final List<PlanningGoalCheckResult> items;

  Map<String, Object?> toJson() => {
    'passed': passed,
    'checkedAt': checkedAt.toUtc().toIso8601String(),
    'summary': summary,
    'items': [for (final item in items) item.toJson()],
  };

  static PlanningGoalVerificationReport? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final summary = map['summary'] as String?;
    final checkedRaw = map['checkedAt'] as String?;
    if (summary == null || checkedRaw == null) return null;
    final checkedAt = DateTime.tryParse(checkedRaw);
    if (checkedAt == null) return null;
    final rawItems = map['items'];
    return PlanningGoalVerificationReport(
      passed: map['passed'] == true,
      checkedAt: checkedAt.toUtc(),
      summary: summary,
      items: rawItems is List
          ? [for (final item in rawItems) ?PlanningGoalCheckResult.fromJson(item)]
          : const [],
    );
  }
}

class PlanningGoalBlockedReason {
  const PlanningGoalBlockedReason({required this.code, required this.message});

  final String code;
  final String message;

  Map<String, Object?> toJson() => {'code': code, 'message': message};

  static PlanningGoalBlockedReason? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final code = (map['code'] as String?)?.trim() ?? '';
    final message = (map['message'] as String?)?.trim() ?? '';
    if (code.isEmpty || message.isEmpty) return null;
    return PlanningGoalBlockedReason(code: code, message: message);
  }
}

/// 规划对话内的持续目标快照（支持 CAS 版本号、步骤进度、可校验验收项与续轮预算）。
class PlanningGoalSnapshot {
  PlanningGoalSnapshot({
    String? id,
    required this.sessionId,
    this.revision = 1,
    required this.objective,
    this.phase = PlanningGoalPhase.active,
    this.autoContinue = true,
    List<PlanningGoalStep> steps = const [],
    List<PlanningGoalCriterion> criteria = const [],
    this.roundsStarted = 0,
    this.maxGoalRounds = 32,
    this.blockedReason,
    this.lastVerification,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : id = id ?? 'pgoal-${const Uuid().v4()}',
       steps = List.unmodifiable(steps),
       criteria = List.unmodifiable(criteria),
       createdAt = (createdAt ?? DateTime.now()).toUtc(),
       updatedAt = (updatedAt ?? DateTime.now()).toUtc();

  final String id;
  final String sessionId;
  final int revision;
  final String objective;
  final PlanningGoalPhase phase;
  final bool autoContinue;
  final List<PlanningGoalStep> steps;
  final List<PlanningGoalCriterion> criteria;
  final int roundsStarted;
  final int maxGoalRounds;
  final PlanningGoalBlockedReason? blockedReason;
  final PlanningGoalVerificationReport? lastVerification;
  final DateTime createdAt;
  final DateTime updatedAt;

  int get completedStepCount =>
      steps.where((s) => s.status == PlanningGoalStepStatus.done).length;

  double get progressRatio {
    if (phase == PlanningGoalPhase.complete) return 1.0;
    if (steps.isEmpty) {
      return maxGoalRounds > 0
          ? (roundsStarted / maxGoalRounds).clamp(0.0, 0.95)
          : 0.0;
    }
    return (completedStepCount / steps.length).clamp(0.0, 1.0);
  }

  PlanningGoalSnapshot copyWith({
    int? revision,
    String? objective,
    PlanningGoalPhase? phase,
    bool? autoContinue,
    List<PlanningGoalStep>? steps,
    List<PlanningGoalCriterion>? criteria,
    int? roundsStarted,
    int? maxGoalRounds,
    PlanningGoalBlockedReason? blockedReason,
    bool clearBlockedReason = false,
    PlanningGoalVerificationReport? lastVerification,
    bool clearLastVerification = false,
    DateTime? updatedAt,
  }) => PlanningGoalSnapshot(
    id: id,
    sessionId: sessionId,
    revision: revision ?? this.revision,
    objective: objective ?? this.objective,
    phase: phase ?? this.phase,
    autoContinue: autoContinue ?? this.autoContinue,
    steps: steps ?? this.steps,
    criteria: criteria ?? this.criteria,
    roundsStarted: roundsStarted ?? this.roundsStarted,
    maxGoalRounds: maxGoalRounds ?? this.maxGoalRounds,
    blockedReason: clearBlockedReason
        ? null
        : blockedReason ?? this.blockedReason,
    lastVerification: clearLastVerification
        ? null
        : lastVerification ?? this.lastVerification,
    createdAt: createdAt,
    updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'sessionId': sessionId,
    'revision': revision,
    'objective': objective,
    'phase': phase.name,
    'autoContinue': autoContinue,
    'steps': [for (final s in steps) s.toJson()],
    'criteria': [for (final c in criteria) c.toJson()],
    'roundsStarted': roundsStarted,
    'maxGoalRounds': maxGoalRounds,
    'blockedReason': ?blockedReason?.toJson(),
    'lastVerification': ?lastVerification?.toJson(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  static PlanningGoalSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final id = (map['id'] as String?)?.trim() ?? '';
    final sessionId = (map['sessionId'] as String?)?.trim() ?? '';
    final objective = (map['objective'] as String?)?.trim() ?? '';
    if (id.isEmpty || sessionId.isEmpty || objective.isEmpty) return null;
    final phase =
        PlanningGoalPhase.values
            .where((p) => p.name == map['phase'])
            .firstOrNull ??
        PlanningGoalPhase.paused;
    final rawSteps = map['steps'];
    final rawCriteria = map['criteria'];
    return PlanningGoalSnapshot(
      id: id,
      sessionId: sessionId,
      revision: map['revision'] is int && (map['revision']! as int) > 0
          ? map['revision']! as int
          : 1,
      objective: objective,
      phase: phase,
      autoContinue: map['autoContinue'] is bool
          ? map['autoContinue']! as bool
          : true,
      steps: rawSteps is List
          ? [for (final item in rawSteps) ?PlanningGoalStep.fromJson(item)]
          : const [],
      criteria: rawCriteria is List
          ? [for (final item in rawCriteria) ?PlanningGoalCriterion.fromJson(item)]
          : const [],
      roundsStarted: map['roundsStarted'] is int
          ? (map['roundsStarted']! as int).clamp(0, 10000)
          : 0,
      maxGoalRounds: map['maxGoalRounds'] is int
          ? (map['maxGoalRounds']! as int).clamp(1, 512)
          : 32,
      blockedReason: PlanningGoalBlockedReason.fromJson(map['blockedReason']),
      lastVerification: PlanningGoalVerificationReport.fromJson(
        map['lastVerification'],
      ),
      createdAt: map['createdAt'] is String
          ? DateTime.tryParse(map['createdAt']! as String)
          : null,
      updatedAt: map['updatedAt'] is String
          ? DateTime.tryParse(map['updatedAt']! as String)
          : null,
    );
  }
}

/// 持续目标的持久化端口（按会话隔离保存）。
abstract interface class PlanningGoalStore {
  Future<PlanningGoalSnapshot?> load(String sessionId);
  Future<void> save(PlanningGoalSnapshot snapshot);
  Future<void> delete(String sessionId);
}

class MemoryPlanningGoalStore implements PlanningGoalStore {
  final Map<String, PlanningGoalSnapshot> _items = {};

  @override
  Future<PlanningGoalSnapshot?> load(String sessionId) async =>
      _items[sessionId];

  @override
  Future<void> save(PlanningGoalSnapshot snapshot) async {
    _items[snapshot.sessionId] = snapshot;
  }

  @override
  Future<void> delete(String sessionId) async {
    _items.remove(sessionId);
  }
}

/// 基于真实资料库产物与提交证据的程序级验收器：
/// 杜绝模型仅口头宣称“已完成”却未满足字数/文件/内容约束。
Future<PlanningGoalVerificationReport> verifyPlanningGoal({
  required PlanningGoalSnapshot goal,
  required String evidenceSummary,
  List<String> deliverableFileIds = const [],
  PlanningLibrary? library,
  DateTime? now,
}) async {
  final checkedAt = (now ?? DateTime.now()).toUtc();
  final results = <PlanningGoalCheckResult>[];
  final trimmedEvidence = evidenceSummary.trim();

  if (trimmedEvidence.length < 10) {
    results.add(
      const PlanningGoalCheckResult(
        criterion: '验收依据完整性',
        passed: false,
        evidence: '未提供有效的实际核对依据（需说明实际读取的文件、实测字数/章节或运行检查结果）。',
      ),
    );
  } else {
    results.add(
      PlanningGoalCheckResult(
        criterion: '验收依据完整性',
        passed: true,
        evidence: trimmedEvidence,
      ),
    );
  }

  final unfinishedSteps = goal.steps
      .where((step) => step.status != PlanningGoalStepStatus.done)
      .toList();
  if (goal.steps.isNotEmpty) {
    results.add(
      PlanningGoalCheckResult(
        criterion: '任务步骤清单',
        passed: unfinishedSteps.isEmpty,
        evidence: unfinishedSteps.isEmpty
            ? '全部 ${goal.steps.length} 项步骤已标记完成'
            : '仍有 ${unfinishedSteps.length} 项步骤未完成：${unfinishedSteps.map((s) => s.title).join('、')}',
      ),
    );
  }

  List<Map<String, Object?>>? cachedFiles;
  Future<List<Map<String, Object?>>> listFiles() async {
    if (cachedFiles != null) return cachedFiles!;
    if (library == null) return cachedFiles = const [];
    final all = <Map<String, Object?>>[];
    int? offset = 0;
    while (offset != null && all.length < 2000) {
      final page = await library.list(offset, limit: 50);
      final raw = page['files'];
      if (raw is List) {
        for (final item in raw) {
          if (item is Map) all.add(Map<String, Object?>.from(item));
        }
      }
      final next = page['nextOffset'];
      offset = next is int && next > offset ? next : null;
    }
    return cachedFiles = all;
  }

  // 校验声明的交付文件真实存在。
  if (deliverableFileIds.isNotEmpty && library != null) {
    for (final fileId in deliverableFileIds) {
      try {
        final info = await library.describe(fileId);
        final name = info['name'] as String? ?? fileId;
        final chars = info['characters'] as int?;
        final bytes = info['bytes'] as int?;
        results.add(
          PlanningGoalCheckResult(
            criterion: '交付文件核验（$name）',
            passed: true,
            evidence:
                '文件存在（fileId=$fileId${chars != null ? '，${formatPlanningCharCount(chars)}' : ''}${bytes != null ? '，${formatPlanningBytes(bytes)}' : ''}）',
          ),
        );
      } catch (_) {
        results.add(
          PlanningGoalCheckResult(
            criterion: '交付文件核验（$fileId）',
            passed: false,
            evidence: '资料库中不存在 fileId=$fileId 的文件，无法通过验收。',
          ),
        );
      }
    }
  }

  // 逐条执行结构化验收标准。
  for (final criterion in goal.criteria) {
    if (!criterion.hasAutomatedFileCheck) {
      results.add(
        PlanningGoalCheckResult(
          criterion: criterion.description,
          passed: trimmedEvidence.length >= 10,
          evidence: trimmedEvidence.length >= 10
              ? '已提交人工核对说明'
              : '缺少核对说明',
        ),
      );
      continue;
    }
    if (library == null) {
      results.add(
        PlanningGoalCheckResult(
          criterion: criterion.description,
          passed: false,
          evidence: '当前环境未挂载资料库，无法核验文件约束。',
        ),
      );
      continue;
    }
    Map<String, Object?>? matched;
    if (criterion.fileId != null && criterion.fileId!.isNotEmpty) {
      try {
        matched = await library.describe(criterion.fileId!);
      } catch (_) {
        matched = null;
      }
    } else {
      final all = await listFiles();
      final candidates = <Map<String, Object?>>[];
      for (final file in all) {
        final name = (file['name'] as String? ?? '').toLowerCase();
        final ext =
            ((file['extension'] as String?) ?? planningFileExtension(name) ?? '')
                .toLowerCase();
        if (criterion.fileNameContains != null &&
            criterion.fileNameContains!.isNotEmpty &&
            !name.contains(criterion.fileNameContains!.toLowerCase())) {
          continue;
        }
        if (criterion.requiredExtension != null &&
            criterion.requiredExtension!.isNotEmpty &&
            ext != criterion.requiredExtension!.toLowerCase()) {
          continue;
        }
        candidates.add(file);
      }
      if (candidates.isNotEmpty) {
        // 优先匹配本次交付声明的 fileId，其次匹配字符数最多的候选文件。
        matched =
            candidates
                .where((f) => deliverableFileIds.contains(f['fileId']))
                .firstOrNull ??
            (candidates..sort(
                  (a, b) => ((b['characters'] as int?) ?? 0).compareTo(
                    (a['characters'] as int?) ?? 0,
                  ),
                ))
                .first;
      }
    }
    if (matched == null) {
      results.add(
        PlanningGoalCheckResult(
          criterion: criterion.description,
          passed: false,
          evidence: '未找到满足条件的资料库文件（请确认文件已写入并保存到资料库）。',
        ),
      );
      continue;
    }
    final fileId = matched['fileId'] as String;
    final fileName = matched['name'] as String? ?? fileId;
    final detailed = await library.describe(fileId, ensureIndex: true);
    final actualChars = detailed['characters'] as int? ?? 0;
    final actualLines = detailed['lines'] as int? ?? 0;
    final failures = <String>[];
    if (criterion.minCharacters != null &&
        actualChars < criterion.minCharacters!) {
      failures.add(
        '实测字数 $actualChars 少于要求的 ${criterion.minCharacters} 字',
      );
    }
    if (criterion.minLines != null && actualLines < criterion.minLines!) {
      failures.add('实测行数 $actualLines 少于要求的 ${criterion.minLines} 行');
    }
    if (criterion.requiredSubstrings.isNotEmpty) {
      String text = '';
      if (detailed['kind'] == 'text') {
        try {
          final bytes = await library.readOriginalBytes(
            fileId,
            maxBytes: 16 * 1024 * 1024,
          );
          text = bytes == null ? '' : utf8.decode(bytes, allowMalformed: true);
        } on FormatException {
          text = '';
        }
      }
      if (text.isEmpty) {
        // 对 PDF/DOCX/XLSX/EPUB 或超大文本文件，通过抽取正文接口安全检索。
        final buffer = StringBuffer();
        var cursor = 0;
        for (var i = 0; i < 8; i++) {
          try {
            final chunk = await library.read(
              fileId,
              cursor,
              null,
              maxChars: 60000,
            );
            final part = chunk['text'] as String? ?? '';
            if (part.isNotEmpty) buffer.write(part);
            final next = chunk['nextOffset'];
            if (chunk['hasMore'] != true || next is! int || next <= cursor) {
              break;
            }
            cursor = next;
          } on FormatException {
            break;
          }
        }
        text = buffer.toString();
      }
      final missing = [
        for (final needle in criterion.requiredSubstrings)
          if (!text.contains(needle)) needle,
      ];
      if (missing.isNotEmpty) {
        failures.add('文件缺少必需内容标记：${missing.join('、')}');
      }
    }
    if (failures.isEmpty) {
      results.add(
        PlanningGoalCheckResult(
          criterion: criterion.description,
          passed: true,
          evidence:
              '已核验「$fileName」（实测 $actualChars 字、$actualLines 行）满足全部条件',
        ),
      );
    } else {
      results.add(
        PlanningGoalCheckResult(
          criterion: criterion.description,
          passed: false,
          evidence: '「$fileName」未通过：${failures.join('；')}',
        ),
      );
    }
  }

  final allPassed = results.isNotEmpty && results.every((r) => r.passed);
  final passedCount = results.where((r) => r.passed).length;
  final summary = allPassed
      ? '验收通过（$passedCount/${results.length} 项核验达标）'
      : '验收未通过（$passedCount/${results.length} 项达标），需根据缺口自动返工';

  return PlanningGoalVerificationReport(
    passed: allPassed,
    checkedAt: checkedAt,
    summary: summary,
    items: results,
  );
}

/// 构造当前持续目标的会话上下文，让模型知道本轮处于持续目标模式。
String buildPlanningGoalContext(PlanningGoalSnapshot goal) {
  if (!goal.autoContinue) {
    final buffer = StringBuffer()
      ..writeln('当前会话已建立执行计划（${goal.phase.label}）：${goal.objective}');
    if (goal.steps.isNotEmpty) {
      buffer.writeln(
        '步骤进度（${goal.completedStepCount}/${goal.steps.length}）：'
        '${goal.steps.map((s) => '[${s.status.label}] ${s.title}').join('；')}',
      );
    }
    if (goal.criteria.isNotEmpty) {
      buffer.writeln('验收标准：${goal.criteria.map((c) => c.description).join('；')}');
    }
    if (goal.blockedReason case final blocked?) {
      buffer.writeln('上次受阻原因：${blocked.message}');
    }
    buffer.write(
      '可按需调用 planningGoal(method="update") 同步步骤；完成后可选调用 planningGoal(method="post", scope="verify") 提交核对依据。',
    );
    return buffer.toString().trim();
  }
  final buffer = StringBuffer()
    ..writeln('当前会话已开启持续目标（${goal.phase.label}）：${goal.objective}')
    ..writeln('已推进 ${goal.roundsStarted}/${goal.maxGoalRounds} 轮。');
  if (goal.criteria.isNotEmpty) {
    buffer.writeln('硬性验收标准：');
    for (final criterion in goal.criteria) {
      buffer.writeln('  - ${criterion.description}');
    }
  }
  buffer.writeln(
    '请围绕该目标推进实际交付；每完成一个阶段请调用 planningGoal(method="update") 同步步骤状态；'
    '全部满足后请调用 planningGoal(method="post", scope="verify") 提交实际文件与证据完成验收；'
    '仅在确需用户决策或外部授权时调用 planningGoal(method="post", scope="block")。',
  );
  return buffer.toString().trim();
}

/// 构造持续目标自动续轮提示，驱动模型检查实情、推进剩余步骤并在完成后调用验收工具。
String buildPlanningGoalContinuationPrompt(PlanningGoalSnapshot goal) {
  final buffer = StringBuffer()
    ..writeln('[持续目标自动续轮 · 第 ${goal.roundsStarted}/${goal.maxGoalRounds} 轮]')
    ..writeln('目标：${goal.objective}');
  if (goal.steps.isNotEmpty) {
    buffer.writeln('当前步骤进度（${goal.completedStepCount}/${goal.steps.length}）：');
    for (final step in goal.steps) {
      final icon = switch (step.status) {
        PlanningGoalStepStatus.done => '✓',
        PlanningGoalStepStatus.inProgress => '◉',
        PlanningGoalStepStatus.failed => '✗',
        PlanningGoalStepStatus.pending => '○',
      };
      buffer.writeln(
        '  $icon [${step.id}] ${step.title}${step.note == null ? '' : '（${step.note}）'}',
      );
    }
  }
  if (goal.criteria.isNotEmpty) {
    buffer.writeln('硬性验收标准：');
    for (final c in goal.criteria) {
      buffer.writeln('  - ${c.description}');
    }
  }
  if (goal.lastVerification case final last? when !last.passed) {
    buffer.writeln('上次验收未通过，必须先修复以下缺口再重新验收：');
    for (final item in last.items.where((i) => !i.passed)) {
      buffer.writeln('  - ${item.criterion}：${item.evidence}');
    }
  }
  buffer.writeln(
    '请以资料库真实文件和工具执行结果为准继续推进未完成部分。'
    '每完成一个阶段请调用 planningGoal(method="update") 同步步骤状态；'
    '全部满足后请调用 planningGoal(method="post", scope="verify") 提交实际文件与证据完成验收；'
    '仅在确需用户决策或外部授权时调用 planningGoal(method="post", scope="block")。',
  );
  return buffer.toString().trim();
}
