import 'dart:async';
import 'dart:convert';

import '../../domain/entities/assistant_knowledge.dart';
import '../../domain/repositories/assistant_knowledge_repository.dart';
import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/goal_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/entities/proactive_inbox.dart';
import '../../domain/entities/record_entities.dart';
import '../analysis/analysis_service.dart';
import '../errors/user_error_message.dart';
import '../goals/goal_service.dart';
import '../memory/assistant_knowledge_service.dart';
import '../missions/mission_service.dart';
import 'assistant_ports.dart';
import 'proactive_device_ownership.dart';
import 'proactive_diagnostics.dart';
import 'proactive_planner.dart';

/// 让路信号：主会话需要资源时主动停止本次生成，不记为失败。
final class ProactivePaused implements Exception {
  const ProactivePaused([this.message = '主动建议生成已暂停，稍后恢复']);

  final String message;

  @override
  String toString() => message;
}

/// 进程内主动编排：入箱、串行消费、让路、退避与孤儿清理。
class ProactiveOrchestrator {
  ProactiveOrchestrator({
    required ProactiveInboxStore store,
    required MissionService missions,
    required GoalService goals,
    required ProactivePlanner planner,
    AssistantKnowledgeService? knowledge,
    ProactiveDeviceOwnershipService? deviceOwnership,
    ProactiveDiagnostics? diagnostics,
    bool Function()? proactiveContactEnabled,
    required bool Function() mainBusy,
    Future<Map<String, Object?>?> Function(
      ProactiveInboxItem item,
      String draftPlanJson,
    )?
    tryAutoApply,
    DateTime Function()? clock,
    Duration consumeInterval = const Duration(seconds: 2),
    Duration maintenanceInterval = const Duration(minutes: 5),
  }) : _store = store,
       _missions = missions,
       _goals = goals,
       _planner = planner,
       _knowledge = knowledge,
       _deviceOwnership = deviceOwnership,
       _diagnostics = diagnostics,
       _proactiveContactEnabled = proactiveContactEnabled,
       _mainBusy = mainBusy,
       _tryAutoApply = tryAutoApply,
       _clock = clock ?? DateTime.now,
       _consumeInterval = consumeInterval,
       _maintenanceInterval = maintenanceInterval;

  /// 第 1/2/3 次失败后的等待时间；`attempts >= 3` 停留在 failed。
  static const _backoff = [
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
  ];
  static const _maxAttempts = 3;
  static const _maxDailyCheckInsPerGoal = 3;
  static const _reconcileDebounce = Duration(milliseconds: 400);
  static const _activeStatuses = {
    ProactiveInboxStatus.pending,
    ProactiveInboxStatus.generating,
    ProactiveInboxStatus.ready,
    ProactiveInboxStatus.seen,
    ProactiveInboxStatus.failed,
  };

  final ProactiveInboxStore _store;
  final MissionService _missions;
  final GoalService _goals;
  final ProactivePlanner _planner;
  final AssistantKnowledgeService? _knowledge;
  final ProactiveDeviceOwnershipService? _deviceOwnership;
  final ProactiveDiagnostics? _diagnostics;
  final bool Function()? _proactiveContactEnabled;
  final bool Function() _mainBusy;
  final Future<Map<String, Object?>?> Function(
    ProactiveInboxItem item,
    String draftPlanJson,
  )?
  _tryAutoApply;
  final DateTime Function() _clock;
  final Duration _consumeInterval;
  final Duration _maintenanceInterval;

  StreamSubscription<void>? _missionSubscription;
  StreamSubscription<void>? _goalSubscription;
  StreamSubscription<void>? _ownershipSubscription;
  Timer? _consumeTimer;
  Timer? _maintenanceTimer;
  Timer? _reconcileTimer;
  Timer? _kickTimer;
  Timer? _checkInTimer;
  Future<void>? _active;
  bool _wakeRequested = false;
  bool _started = false;
  bool _maintaining = false;
  final _pending = <Future<void>>{};
  final _autoApplyingIds = <String>{};
  Future<void>? _closing;

  // 关闭时一并等完启动、定时维护和外部信号，避免恢复后旧工作区再写入。
  Future<void> _track(Future<void> work) {
    _pending.add(work);
    return work.whenComplete(() => _pending.remove(work));
  }

  bool _disposed = false;

  /// 启动恢复、订阅与计时器安装；重复调用无副作用。
  Future<void> start() => _track(_start());

  Future<void> _start() async {
    if (_started || _disposed) return;
    _started = true;
    final now = _now();
    await _store.recoverGenerating(now: now);
    if (_disposed) return;
    await _store.expireDue(now: now);
    if (_disposed) return;
    _missionSubscription = _missions.changes.listen(
      (_) => _scheduleReconcile(),
    );
    _goalSubscription = _goals.changes.listen((_) => _scheduleReconcile());
    _ownershipSubscription = _deviceOwnership?.changes.listen(
      (_) => unawaited(onPrimaryDeviceClaimed()),
    );
    _maintenanceTimer = Timer.periodic(
      _maintenanceInterval,
      (_) => unawaited(_track(_maintain())),
    );
    await _maintain();
    if (!_disposed) unawaited(kick());
  }

  /// 当前设备认领主动跟进主设备后，立即合并并重建活跃目标的必要检查。
  Future<void> onPrimaryDeviceClaimed() => _track(_resumeAndReconcile());

  /// 应用回到前台时立即重读任务事实，不等待下一次维护定时器。
  Future<void> onForegroundResumed() => _track(_resumeAndReconcile());

  Future<void> _resumeAndReconcile() async {
    if (!_started || _disposed) return;
    await _maintain();
    if (!_disposed) await kick();
  }

  /// 评价发布事务已同事务持久化复查待办；回调仅负责尽快唤醒消费，绝不重复入箱。
  Future<void> onAnalysisPublished(AnalysisWork work) =>
      _track(_wakeOnPublished(work));

  Future<void> _wakeOnPublished(AnalysisWork work) async {
    if (_disposed || work.scope != AnalysisScope.mission) return;
    await kick();
  }

  /// 单独通知才读详情，批量维护直接使用已取到的快照。
  Future<void> onExecutionChanged(String missionId) =>
      _track(_signal(missionId, _checkExecution));

  Future<void> _signal(
    String id,
    Future<void> Function(MissionDetail) publish,
  ) async {
    if (_disposed) return;
    try {
      final detail = await _missions.findDetail(missionId: id);
      if (!_disposed && detail != null) await publish(detail);
    } catch (_) {
      // 主动建议失败不阻塞任务写入。
    }
  }

  Future<void> _checkExecution(MissionDetail detail) async {
    final missionId = detail.mission.id;
    final events = detail.events;
    if (events.isEmpty) return;
    if (detail.failures.isNotEmpty) await _publishFailure(detail);
    if (_disposed || events.last.type == ExecutionEventType.end) return;
    final startIndex = events.lastIndexWhere(
      (e) => e.type == ExecutionEventType.start,
    );
    if (startIndex < 0) return;
    final start = events[startIndex];
    final cycle = events.skip(startIndex);
    if (!_isStuck(cycle)) return;
    final now = _now();
    await _store.upsert(
      ProactiveInboxDraft(
        id: '$missionId:stuck:${start.id}',
        kind: ProactiveInboxKind.recover,
        missionId: missionId,
        goalId: detail.mission.goalId,
        analysisVersion: detail.lastSequence,
        dedupeKey: '$missionId:stuck:${start.id}',
        expiresAt: now + 2 * 60 * 60 * 1000,
      ),
      now: now,
    );
    await kick();
  }

  /// 材料截止临近：每任务+截止时刻只入箱一次，统一经 ProactivePlanner 按当前角色评估。
  Future<void> onEvidenceNearDeadline(String missionId, DateTime deadlineAt) =>
      _track(
        _signal(missionId, (detail) async {
          final now = _now();
          final key =
              '$missionId:evidence:${deadlineAt.millisecondsSinceEpoch}';
          await _store.upsert(
            ProactiveInboxDraft(
              id: key,
              kind: ProactiveInboxKind.recover,
              missionId: missionId,
              goalId: detail.mission.goalId,
              analysisVersion: detail.lastSequence,
              dedupeKey: key,
            ),
            now: now,
          );
          await kick();
        }),
      );

  /// 失败事实（含材料超时）按任务和最后事件序号去重，统一经 ProactivePlanner 按当前角色评估。
  Future<void> onEvidenceFailed(String missionId) =>
      _track(_signal(missionId, _publishFailure));

  Future<void> _publishFailure(MissionDetail detail) async {
    if (detail.failures.isEmpty) return;
    final missionId = detail.mission.id;
    final sequence = detail.lastSequence;
    final now = _now();
    final key = '$missionId:evidence-failed:$sequence';
    await _store.upsert(
      ProactiveInboxDraft(
        id: key,
        kind: ProactiveInboxKind.recover,
        missionId: missionId,
        goalId: detail.mission.goalId,
        analysisVersion: sequence,
        dedupeKey: key,
      ),
      now: now,
    );
    await kick();
  }

  /// 单次串行消费；空闲时不轮询，主会话忙时仅挂单次退避唤醒。
  Future<void> kick() {
    if (_disposed || !_started) return Future.value();
    if (_active != null) {
      // 发布可能恰好落在一次空查询之后、让出消费权之前。合并信号，退出后再查一次。
      _wakeRequested = true;
      return Future.value();
    }
    if (_mainBusy()) {
      _armConsumeRetry();
      return Future.value();
    }
    _consumeTimer?.cancel();
    _consumeTimer = null;
    _wakeRequested = false;
    final future = _consumeOnce();
    _active = future;
    return future.whenComplete(() {
      _active = null;
      if (!_wakeRequested || _disposed || _consumeTimer?.isActive == true) {
        return;
      }
      if (_mainBusy()) {
        _armConsumeRetry();
      } else {
        _scheduleKick();
      }
    });
  }

  void _armConsumeRetry([Duration? delay]) {
    if (_disposed || _consumeTimer?.isActive == true) return;
    _consumeTimer = Timer(delay ?? _consumeInterval, () {
      _consumeTimer = null;
      unawaited(kick());
    });
  }

  Future<void> _consumeOnce() async {
    try {
      final silent = _proactiveContactEnabled?.call() == false;
      if (silent) {
        if (await _knowledge?.isAutoLearningEnabled() != true ||
            await _knowledge?.isMemoryContextEnabled() != true) {
          final pending = await _store.list(
            statuses: const {ProactiveInboxStatus.pending},
          );
          final now = _now();
          if (pending.any((item) => item.availableAt <= now)) {
            _diagnostics?.recordSuppressedContactDisabled();
          }
          return;
        }
      }
      if (await _deviceOwnership?.isSecondaryDevice() == true) {
        _diagnostics?.recordSuppressedSecondaryDevice();
        return;
      }
      final item = await _store.claimNext(now: _now(), reviewsOnly: silent);
      if (item == null) return;
      if (_disposed) {
        await _safeRelease(item.id, _now());
        return;
      }
      _wakeRequested = true;
      await _generate(item, silent: silent);
    } finally {
      await _armNextCheckInTimer();
    }
  }

  Future<void> _generate(
    ProactiveInboxItem item, {
    required bool silent,
  }) async {
    var now = _now();
    if (!await _isCurrentGeneration(item, now: now)) return;
    try {
      final result = await _planner.generate(item, silent: silent);
      if (_disposed) {
        await _safeRelease(item.id, _now());
        return;
      }
      now = _now();
      final context = result.contextJson == null
          ? Map<String, Object?>.of(item.context ?? const <String, Object?>{})
          : Map<String, Object?>.from(jsonDecode(result.contextJson!) as Map);
      bool contactAllowed() =>
          !silent && _proactiveContactEnabled?.call() != false;
      var needsReplan = false;
      Future<bool> commit() async {
        if (_disposed || !await _isCurrentGeneration(item, now: now)) {
          return false;
        }
        if (!await _store.isContextSnapshotCurrent(
          goalId: item.goalId,
          missionId: item.missionId,
          context: context,
          itemId: item.id,
          analysisVersion: item.analysisVersion,
        )) {
          return false;
        }
        if (result.hasKnowledgeUpdates) {
          await _applyKnowledgeUpdates(item, result, context);
        }
        // 知识更新完成后立即重新核验决策依据（例如本轮遗忘了所读笔记或停用了所读技能）；
        // 若依据已失效，绝不保存依赖旧上下文的 nextCheckIn / 追问 / 草案，交由下一轮重算。
        final basisStillCurrent =
            !result.hasKnowledgeUpdates ||
            await _store.isContextSnapshotCurrent(
              goalId: item.goalId,
              missionId: item.missionId,
              context: context,
              itemId: item.id,
              analysisVersion: item.analysisVersion,
            );
        if (!basisStillCurrent) {
          needsReplan = true;
          return true;
        }
        if (contactAllowed() && result.nextCheckIn != null) {
          await _applyNextCheckIn(item, result.nextCheckIn!, now: now);
        }
        return true;
      }

      // 评价版本、实际读到的知识与后续写入在同一事务内校验，安静决策也不例外。
      final knowledge = _knowledge;
      final committed = knowledge == null
          ? await commit()
          : await knowledge.repository.commitLearningDecision(
              result.knowledgeRevision,
              commit,
            );
      if (!committed) {
        _diagnostics?.recordSuppressedStaleDecision();
        await _safeRelease(item.id, now);
        return;
      }
      if (needsReplan) {
        if (contactAllowed() &&
            (!result.isNoAction || result.nextCheckIn != null)) {
          _diagnostics?.recordSuppressedStaleDecision();
          await _safeRelease(item.id, now);
          return;
        }
        if (!contactAllowed()) {
          _diagnostics?.recordSuppressedContactDisabled();
        }
        await _store.expireById(item.id, now: now);
        return;
      }
      _diagnostics?.recordDecision(switch (result.decision) {
        ProactiveDecision.none => 'none',
        ProactiveDecision.microQuestion => 'micro_question',
        ProactiveDecision.directPlan => 'direct_plan',
      });
      if (!contactAllowed()) {
        _diagnostics?.recordSuppressedContactDisabled();
      }
      if (result.isNoAction || !contactAllowed()) {
        await _store.expireById(item.id, now: now);
        return;
      }
      var question = result.question;
      var quickReplies = result.quickReplies;
      var draftPlanJson = result.draftPlanJson;
      final decisionContextJson = context.isEmpty ? null : jsonEncode(context);
      final effectiveItem = decisionContextJson == null
          ? item
          : ProactiveInboxItem(
              id: item.id,
              kind: item.kind,
              missionId: item.missionId,
              goalId: item.goalId,
              analysisVersion: item.analysisVersion,
              dedupeKey: item.dedupeKey,
              status: item.status,
              question: item.question,
              quickRepliesJson: item.quickRepliesJson,
              draftPlanJson: item.draftPlanJson,
              contextJson: decisionContextJson,
              error: item.error,
              attempts: item.attempts,
              availableAt: item.availableAt,
              createdAt: item.createdAt,
              updatedAt: item.updatedAt,
              expiresAt: item.expiresAt,
              consumedAt: item.consumedAt,
            );
      // 若本轮遗忘了所读笔记或停用了所读技能，原草案/追问可能依赖已失效信息，
      // 必须退回队列按最新事实重新规划，绝不绕过失效检查直接发布。
      if (decisionContextJson != null &&
          !await _store.isContextSnapshotCurrent(
            goalId: effectiveItem.goalId,
            missionId: effectiveItem.missionId,
            context: effectiveItem.context,
            itemId: effectiveItem.id,
            analysisVersion: effectiveItem.analysisVersion,
          )) {
        _diagnostics?.recordSuppressedStaleDecision();
        await _safeRelease(item.id, now);
        return;
      }
      // 仅在确认主设备归属且允许主动执行时尝试自动改期；同步未确认时严格退回本地草案。
      var appliedReceipt = false;
      if (result.decision == ProactiveDecision.directPlan &&
          draftPlanJson != null &&
          _tryAutoApply != null) {
        final authority =
            await _deviceOwnership?.evaluateAuthority() ??
            ProactiveDeviceAuthority.primaryConfirmed;
        if (authority != ProactiveDeviceAuthority.primaryConfirmed) {
          _diagnostics?.recordSuppressedUnconfirmedSync();
        } else if (contactAllowed() && !_disposed) {
          _autoApplyingIds.add(item.id);
          final Map<String, Object?>? receipt;
          try {
            receipt = await _tryAutoApply(effectiveItem, draftPlanJson);
          } finally {
            _autoApplyingIds.remove(item.id);
          }
          if (receipt != null) {
            _diagnostics?.recordAutoRescheduleApplied();
            appliedReceipt = true;
            question = '已自动调整后续排期：$question';
            quickReplies = const ['撤销本次调整'];
            draftPlanJson = jsonEncode(receipt);
          } else {
            _diagnostics?.recordAutoRescheduleBlocked();
          }
        }
      }
      now = _now();
      if (!appliedReceipt && !contactAllowed()) {
        await _store.expireById(item.id, now: now);
        return;
      }
      if (!appliedReceipt && !await _isCurrentGeneration(item, now: now)) {
        return;
      }
      await _store.completeGeneration(
        item.id,
        question: question,
        quickRepliesJson: jsonEncode(quickReplies),
        draftPlanJson: draftPlanJson,
        contextJson: decisionContextJson,
        now: now,
      );
    } on AnalysisInterrupted {
      await _safeRelease(item.id, now);
    } on ProactivePaused {
      await _safeRelease(item.id, now);
    } catch (error) {
      now = _now();
      final current = await _store.findById(item.id);
      if (current?.status != ProactiveInboxStatus.generating) return;
      final attempts = item.attempts;
      final index = (attempts - 1).clamp(0, _backoff.length - 1);
      await _safeFail(
        item.id,
        error: userErrorMessage(error, fallback: '主动建议生成失败，稍后自动重试'),
        availableAt: now + _backoff[index].inMilliseconds,
        now: now,
      );
    }
  }

  /// 后台规划的可选笔记与技能更新共用唯一应用层写入口，受自动学习开关和版本一致性约束。
  Future<void> _applyKnowledgeUpdates(
    ProactiveInboxItem item,
    ProactiveGenerationResult result,
    Map<String, Object?> context,
  ) async {
    final knowledge = _knowledge;
    if (knowledge == null) return;
    if (!await knowledge.isAutoLearningEnabled() ||
        !await knowledge.isMemoryContextEnabled()) {
      _diagnostics?.recordAutoLearningBlocked();
      return;
    }
    final notes = context['noteRevisions'] is Map
        ? Map<String, Object?>.from(context['noteRevisions'] as Map)
        : <String, Object?>{};
    final skills = context['skillRevisions'] is Map
        ? Map<String, Object?>.from(context['skillRevisions'] as Map)
        : <String, Object?>{};
    final versions = context['boundAnalysisVersions'] as Map<String, Object?>?;
    final goalId = item.goalId?.trim();
    final hasGoal = goalId != null && goalId.isNotEmpty;
    final sourceRefs = <String>[
      if (versions != null)
        for (final entry in versions.entries)
          'mission:${entry.key}:v${entry.value}'
      else if (item.missionId != null && item.missionId!.trim().isNotEmpty)
        'mission:${item.missionId!.trim()}:v${item.analysisVersion}',
      if (hasGoal) 'goal:$goalId',
    ];
    final forgottenNoteIds = <String>{};
    for (final update in result.noteUpdates) {
      final scopeKind = update.scopeKind;
      if (scopeKind == KnowledgeScopeKind.goal && !hasGoal) continue;
      final targetGoalId = scopeKind == KnowledgeScopeKind.goal ? goalId : null;
      try {
        if (update.action == 'forget') {
          final forgotten = await knowledge.forgetNote(
            scopeKind: scopeKind,
            goalId: targetGoalId,
            title: update.title,
            actor: KnowledgeActor.aiAuto,
          );
          forgottenNoteIds.add(forgotten.noteId);
          _diagnostics?.recordAutoLearningWrite();
        } else if (update.contentMd != null) {
          final saved = await knowledge.writeNote(
            scopeKind: scopeKind,
            goalId: targetGoalId,
            title: update.title,
            contentMd: update.contentMd!,
            origin: NoteOrigin.aiObserved,
            actor: KnowledgeActor.aiAuto,
            sourceRefs: sourceRefs,
            expiresAt: update.expiresAt,
          );
          notes[saved.noteId] = saved.revision;
          context['noteRevisions'] = notes;
          _diagnostics?.recordAutoLearningWrite();
        }
      } on KnowledgeConflictException {
        _diagnostics?.recordAutoLearningBlocked();
        // 已被忘记、受用户权威保护或自动学习关闭时按规则跳过单条。
      } on ArgumentError {
        // 参数不合约束时跳过该条，不阻断主规划交付。
      }
    }
    // 先提交技能效果检验，再执行技能状态/正文更新：
    // 这样同轮有效验收后可顺畅转正，验收被拒时也能阻止跳过实测直接转正。
    final allowed = context['applicationIds'] as List?;
    for (final outcome in result.skillOutcomes) {
      if (allowed?.contains(outcome.applicationId) != true) continue;
      try {
        await knowledge.updateSkillApplicationOutcome(
          applicationId: outcome.applicationId,
          goalId: goalId,
          status: outcome.status,
          note: outcome.note,
        );
      } on KnowledgeConflictException {
        _diagnostics?.recordAutoLearningBlocked();
      }
    }
    // 必须在 noteUpdates 之后再构建 readNotes，防止本轮已遗忘的笔记被后续技能重新引用。
    final readNotes = [
      for (final id in notes.keys)
        if (!forgottenNoteIds.contains(id)) 'note:$id',
    ];
    final mutatedSkillIds = <String>{};
    final seenSkillNames = <String>{};
    for (final update in result.skillUpdates) {
      if (!seenSkillNames.add(normalizeSkillName(update.name))) continue;
      final scopeKind = update.scopeKind;
      if (scopeKind == KnowledgeScopeKind.goal && !hasGoal) continue;
      final targetGoalId = scopeKind == KnowledgeScopeKind.goal ? goalId : null;
      try {
        final existing = await knowledge.findSkillByName(update.name);
        if (existing != null &&
            (existing.scopeKind != scopeKind ||
                existing.goalId != targetGoalId ||
                !existing.status.isSelectable)) {
          _diagnostics?.recordAutoLearningBlocked();
          continue;
        }
        final SkillWriteResult saved;
        if (existing != null &&
            update.contentMd == null &&
            update.description == null &&
            update.status != null) {
          saved = await knowledge.updateSkillStatus(
            id: existing.id,
            status: update.status!,
            actor: KnowledgeActor.aiAuto,
          );
        } else {
          final desc = update.description ?? existing?.description;
          final body = update.contentMd ?? existing?.contentMd;
          if (desc == null || body == null) continue;
          saved = await knowledge.saveSkill(
            id: existing?.id,
            name: update.name,
            description: desc,
            contentMd: body,
            scopeKind: scopeKind,
            goalId: targetGoalId,
            actor: KnowledgeActor.aiAuto,
            status: update.status,
            evidenceRefs: [...readNotes, ...sourceRefs],
            expectedOutcome: update.expectedOutcome,
            reason: update.reason,
          );
        }
        if (saved.status != 'unchanged') {
          mutatedSkillIds.add(saved.skillId);
        }
        skills[saved.skillId] = saved.revision;
        context['skillRevisions'] = skills;
      } on KnowledgeConflictException {
        _diagnostics?.recordAutoLearningBlocked();
        // 已停用、未通过实测转正或受保护技能按规则跳过/留建议。
      } on ArgumentError {
        // 忽略保留名或超长正文。
      }
    }
    // 本轮修改了某个技能时，模型实际阅读的是旧版正文，无法确定草案采用的是旧版还是新版；
    // 宁可不记录模糊采纳，绝不把 pendingAppliedSkill 自动替换为新版或错记到旧版。
    final pendingApplied = context['pendingAppliedSkill'];
    if (pendingApplied is Map &&
        mutatedSkillIds.contains(pendingApplied['skillId'])) {
      context.remove('pendingAppliedSkill');
    }
  }

  /// 应用 Astra 提出的下一次目标级检查（单目标至多一条 + 每日防循环预算 + 2h–30d 时间钳制）。
  Future<void> _applyNextCheckIn(
    ProactiveInboxItem item,
    ProactiveNextCheckIn nextCheckIn, {
    required int now,
  }) async {
    final goalId = item.goalId?.trim();
    if (goalId == null || goalId.isEmpty) return;
    if (nextCheckIn.cancel) {
      final cancelled = await _store.cancelPendingGoalCheckIns(
        goalId,
        now: now,
      );
      if (cancelled > 0) _diagnostics?.recordCheckInCancelled();
      return;
    }
    final since24h = now - const Duration(hours: 24).inMilliseconds;
    final recentRuns = await _store.countRecentGoalCheckIns(
      goalId,
      sinceMs: since24h,
    );
    final goal = await _goals.reader.findById(goalId);
    if (goal == null || goal.status != GoalStatus.active) return;
    final nowUtc = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
    final availableAt = nextCheckIn
        .resolveAvailableAt(nowUtc)
        .millisecondsSinceEpoch;
    final scheduled = await _store.scheduleGoalCheckIn(
      goalId: goalId,
      availableAt:
          recentRuns >= _maxDailyCheckInsPerGoal &&
              availableAt < now + const Duration(days: 1).inMilliseconds
          ? now + const Duration(days: 1).inMilliseconds
          : availableAt,
      purpose: nextCheckIn.purpose,
      expectedChange: nextCheckIn.expectedChange,
      goalUpdatedAt: goal.updatedAt.millisecondsSinceEpoch,
      now: now,
      sourceRef: 'proactive:${item.id}',
    );
    if (scheduled) _diagnostics?.recordCheckInScheduled();
  }

  Future<void> _safeRelease(String id, int now) async {
    try {
      final released = await _store.releaseGenerating(id, now: now);
      // 刚退回队列的同一条建议仍然可领取，零延迟续跑会反复抢占主会话。
      if (released > 0) _armConsumeRetry();
    } catch (_) {
      // 已被用户处理或过期时不再写；下一轮维护清理。
    }
  }

  Future<void> _safeFail(
    String id, {
    required String error,
    required int availableAt,
    required int now,
  }) async {
    try {
      await _store.failGeneration(
        id,
        error: error,
        availableAt: availableAt,
        now: now,
      );
    } catch (_) {
      // 状态已被并发变更时保持原状。
    }
  }

  /// 过期清理、孤儿任务/目标失效与失败重试。
  Future<void> _maintain() async {
    if (_disposed || _maintaining) return;
    _maintaining = true;
    try {
      final now = _now();
      final instant = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
      await _store.expireDue(now: now);
      await _store.expireStaleContexts(now: now);
      await _store.coalesceOverdueCheckIns(now: now);
      final canFollowUp =
          _proactiveContactEnabled?.call() != false &&
          await _deviceOwnership?.isSecondaryDevice() != true;
      final followUps = canFollowUp
          ? await _findFlexibleFollowUps(instant)
          : const <String, _FlexibleFollowUpCandidate>{};
      if (_disposed) return;
      // 执行中的任务由事实驱动受阻信号；去重键保证重复对账不重复入箱。
      final active = await _missions.reader.findActive();
      if (_disposed) return;
      for (final detail in active) {
        await _checkExecution(detail);
        if (_disposed) return;
      }
      final items = await _store.list(statuses: _activeStatuses);
      if (_disposed) return;
      final detailByMission = <String, ScheduledMission>{
        for (final detail in active) detail.mission.id: detail,
      };
      for (final candidate in followUps.values) {
        detailByMission[candidate.detail.mission.id] = candidate.detail;
      }
      final goalActive = <String, bool>{};
      for (final item in items) {
        final missionId = item.missionId;
        if (missionId != null && missionId.trim().isNotEmpty) {
          var detail = detailByMission[missionId];
          detail ??= await _missions.findDetail(missionId: missionId);
          if (detail == null) {
            if (!_hasUndoReceipt(item)) {
              await _store.expireById(item.id, now: now);
            }
            continue;
          }
          detailByMission[missionId] = detail;
          final followUp = FlexibleFollowUpIdentity.fromItem(item);
          if (followUp != null &&
              !_autoApplyingIds.contains(item.id) &&
              !_hasUndoReceipt(item) &&
              !followUp.isCurrent(detail, instant)) {
            await _store.expireById(item.id, now: now);
            continue;
          }
        }
        final goalId = item.goalId;
        if (goalId == null) continue;
        var isActive = goalActive[goalId];
        if (isActive == null) {
          final goal = await _goals.reader.findById(goalId);
          isActive = goal != null && goal.status == GoalStatus.active;
          goalActive[goalId] = isActive;
        }
        if (!isActive) {
          if (!_hasUndoReceipt(item)) {
            await _store.expireById(item.id, now: now);
          }
        }
      }
      if (_disposed) return;
      for (final candidate in followUps.values) {
        final detail = candidate.detail;
        await _store.upsert(
          ProactiveInboxDraft(
            id: candidate.identity.id,
            kind: ProactiveInboxKind.recover,
            missionId: detail.mission.id,
            goalId: detail.mission.goalId,
            analysisVersion: detail.schedule.revisionNumber,
            dedupeKey: candidate.identity.id,
          ),
          now: now,
        );
      }
      var bootstrappedGoalCheckIn = false;
      if (canFollowUp) {
        bootstrappedGoalCheckIn = await _bootstrapTasklessActiveGoals(
          existingItems: items,
          now: now,
        );
      }
      final retryable = items.where(
        (item) =>
            item.status == ProactiveInboxStatus.failed &&
            item.attempts < _maxAttempts &&
            item.availableAt <= now,
      );
      var retried = false;
      for (final item in retryable) {
        try {
          await _store.retryFailed(item.id, now: now);
          retried = true;
        } catch (_) {
          // 已被并发处理，跳过。
        }
      }
      final hasDuePending = items.any(
        (item) =>
            item.status == ProactiveInboxStatus.pending &&
            item.availableAt <= now,
      );
      await _armNextCheckInTimer();
      if ((retried ||
              hasDuePending ||
              followUps.isNotEmpty ||
              bootstrappedGoalCheckIn) &&
          !_disposed) {
        unawaited(kick());
      }
    } catch (_) {
      // 维护失败不影响后续计时器轮次。
    } finally {
      _maintaining = false;
    }
  }

  Future<bool> _isCurrentGeneration(
    ProactiveInboxItem item, {
    required int now,
  }) async {
    final current = await _store.findById(item.id);
    if (current?.status != ProactiveInboxStatus.generating) return false;
    if (!await _store.isContextCurrent(item.id)) {
      await _store.expireStaleContexts(now: now);
      return false;
    }
    final followUp = FlexibleFollowUpIdentity.fromItem(item);
    if (followUp == null) return true;
    final missionId = item.missionId;
    if (missionId == null) {
      await _store.expireById(item.id, now: now);
      return false;
    }
    final detail = await _missions.findDetail(missionId: missionId);
    final instant = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
    if (detail != null && followUp.isCurrent(detail, instant)) return true;
    await _store.expireById(item.id, now: now);
    return false;
  }

  bool _hasUndoReceipt(ProactiveInboxItem item) =>
      item.draftPlanJson != null &&
      item.question?.startsWith('已自动调整后续排期：') == true &&
      item.quickReplies.length == 1 &&
      item.quickReplies.single == '撤销本次调整';

  Future<Map<String, _FlexibleFollowUpCandidate>> _findFlexibleFollowUps(
    DateTime instant,
  ) async {
    final byIdentity = <String, _FlexibleFollowUpCandidate>{};
    final byMission = <String, ScheduledMission>{};
    for (final date in _utcDateNeighborhood(instant)) {
      final scheduled = await _missions.findScheduledOn(scheduledDate: date);
      for (final detail in scheduled) {
        if (detail.schedule.timePolicy != TimePolicy.flexible) continue;
        final identity = FlexibleFollowUpIdentity(
          missionId: detail.mission.id,
          scheduleId: detail.schedule.id,
          stage: FlexibleFollowUpStage.evening,
        );
        if (!identity.isCurrent(detail, instant)) continue;
        byIdentity[identity.id] = _FlexibleFollowUpCandidate(
          identity: identity,
          detail: detail,
        );
        byMission[detail.mission.id] = detail;
      }
    }

    var offset = 0;
    while (true) {
      final page = await _missions.findOverdueFlexible(
        limit: 100,
        offset: offset,
      );
      for (final detail in page.items) {
        final identity = FlexibleFollowUpIdentity(
          missionId: detail.mission.id,
          scheduleId: detail.schedule.id,
          stage: FlexibleFollowUpStage.morning,
        );
        if (!identity.isCurrent(detail, instant)) continue;
        byIdentity[identity.id] = _FlexibleFollowUpCandidate(
          identity: identity,
          detail: detail,
        );
        byMission[detail.mission.id] = detail;
      }
      final nextOffset = page.nextOffset;
      if (nextOffset == null || nextOffset <= offset) break;
      offset = nextOffset;
    }

    final existing = await _store.list(statuses: _activeStatuses);
    for (final item in existing) {
      final identity = FlexibleFollowUpIdentity.fromItem(item);
      if (identity == null || _autoApplyingIds.contains(item.id)) continue;
      final missionId = item.missionId;
      final detail = missionId == null
          ? null
          : byMission[missionId] ??
                await _missions.findDetail(missionId: missionId);
      if (_hasUndoReceipt(item) ||
          (detail != null && identity.isCurrent(detail, instant))) {
        continue;
      }
      await _store.expireById(item.id, now: instant.millisecondsSinceEpoch);
    }
    return byIdentity;
  }

  List<String> _utcDateNeighborhood(DateTime instant) {
    final date = DateTime.utc(instant.year, instant.month, instant.day);
    return [
      for (var dayOffset = -1; dayOffset <= 1; dayOffset++)
        _formatDate(date.add(Duration(days: dayOffset))),
    ];
  }

  String _formatDate(DateTime date) => FlexibleFollowUpIdentity.dateKey(date);

  void _scheduleReconcile() {
    if (_disposed) return;
    _reconcileTimer?.cancel();
    _reconcileTimer = Timer(
      _reconcileDebounce,
      () => unawaited(_track(_maintain())),
    );
  }

  void _scheduleKick() {
    if (_disposed) return;
    _kickTimer?.cancel();
    _kickTimer = Timer(Duration.zero, () => unawaited(kick()));
  }

  /// 停止计时器与订阅；数据库与 Store 由装配方关闭。
  Future<void> dispose() => _closing ??= _dispose();

  /// 为尚无任务且无活跃待办的当前目标建立初始检查（24 小时内已运行过的目标不重复自唤醒）。
  Future<bool> _bootstrapTasklessActiveGoals({
    required List<ProactiveInboxItem> existingItems,
    required int now,
  }) async {
    final goals = await _goals.reader.findGoals(filter: GoalFilter.current);
    if (goals.isEmpty || _disposed) return false;
    final busyGoalIds = <String>{
      for (final item in existingItems)
        if (item.goalId != null && item.goalId!.trim().isNotEmpty)
          item.goalId!.trim(),
    };
    final since24h = now - const Duration(hours: 24).inMilliseconds;
    var scheduledAny = false;
    for (final goal in goals) {
      if (_disposed) break;
      if (goal.status != GoalStatus.active) continue;
      if (busyGoalIds.contains(goal.id)) continue;
      final recentRuns = await _store.countRecentGoalCheckIns(
        goal.id,
        sinceMs: since24h,
      );
      if (recentRuns > 0) continue;
      final goalMissions = await _missions.reader.findForGoal(goal.id);
      final hasLiveMission = goalMissions.any(
        (detail) => detail.mission.cancelledAt == null,
      );
      if (hasLiveMission) continue;
      final ok = await _store.scheduleGoalCheckIn(
        goalId: goal.id,
        availableAt: now,
        purpose: '目标尚无关联任务，评估当前进展并提出第一步建议或下次检查时间',
        expectedChange: '确认第一步行动或等待条件',
        goalUpdatedAt: goal.updatedAt.millisecondsSinceEpoch,
        now: now,
        sourceRef: 'goal_bootstrap:${goal.id}',
      );
      if (ok) scheduledAny = true;
    }
    return scheduledAny;
  }

  /// 为最早到期的未来待办（含可重试 failed）挂单次定时器，应用运行期间自动按时唤醒且不空转轮询。
  Future<void> _armNextCheckInTimer() async {
    _checkInTimer?.cancel();
    _checkInTimer = null;
    if (_disposed || !_started) return;
    final scheduled = await _store.list(
      statuses: const {
        ProactiveInboxStatus.pending,
        ProactiveInboxStatus.failed,
      },
    );
    final now = _now();
    int? earliest;
    var needsMaintain = false;
    for (final item in scheduled) {
      if (item.status == ProactiveInboxStatus.failed &&
          item.attempts >= _maxAttempts) {
        continue;
      }
      if (item.availableAt > now) {
        if (earliest == null || item.availableAt < earliest) {
          earliest = item.availableAt;
          needsMaintain = item.status == ProactiveInboxStatus.failed;
        }
      }
    }
    if (earliest == null || _disposed) return;
    final delayMs = earliest - now;
    // 防止超长定时器溢出，单次最长挂 1 小时，到期后继续重算。
    final cappedMs = delayMs > const Duration(hours: 1).inMilliseconds
        ? const Duration(hours: 1).inMilliseconds
        : delayMs;
    _checkInTimer = Timer(Duration(milliseconds: cappedMs), () {
      _checkInTimer = null;
      if (needsMaintain) {
        unawaited(_track(_maintain()));
      } else {
        unawaited(kick());
      }
    });
  }

  Future<void> _dispose() async {
    _disposed = true;
    _started = false;
    _kickTimer?.cancel();
    _consumeTimer?.cancel();
    _maintenanceTimer?.cancel();
    _reconcileTimer?.cancel();
    _checkInTimer?.cancel();
    await _missionSubscription?.cancel();
    await _goalSubscription?.cancel();
    await _ownershipSubscription?.cancel();
    await Future.wait([..._pending, ?_active]);
  }

  int _now() => _clock().millisecondsSinceEpoch;

  /// 两次暂停、两次延长或一次超过 15 分钟的暂停均提示受阻。
  bool _isStuck(Iterable<ExecutionEvent> cycle) {
    var extensions = 0;
    DateTime? pausedAt;
    var pauses = 0;
    for (final event in cycle) {
      switch (event.type) {
        case ExecutionEventType.pause:
          if (++pauses >= 2) return true;
          pausedAt = event.occurredAt;
        case ExecutionEventType.extend:
          if (++extensions >= 2) return true;
        case ExecutionEventType.resume ||
            ExecutionEventType.end ||
            ExecutionEventType.stop:
          if (pausedAt != null &&
              event.occurredAt.difference(pausedAt) >
                  const Duration(minutes: 15)) {
            return true;
          }
          pausedAt = null;
        default:
          break;
      }
    }
    return pausedAt != null &&
        _clock().difference(pausedAt) > const Duration(minutes: 15);
  }
}

class _FlexibleFollowUpCandidate {
  const _FlexibleFollowUpCandidate({
    required this.identity,
    required this.detail,
  });

  final FlexibleFollowUpIdentity identity;
  final ScheduledMission detail;
}
