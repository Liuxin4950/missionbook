import '../entities/execution_entities.dart';
import '../entities/mission_entities.dart';
import '../entities/record_entities.dart';
import 'mission_misc_rules.dart';
import 'record_rules.dart';

/// 校验一条执行事件的字段组合；不修改对象，也不读写数据库。
///
/// validateExecutionEvent 意为“校验执行事件”，由业务入口主动调用。
/// verificationPolicy 来自所属任务，决定结束事件是否需要材料选择。
/// 通过时正常返回；不合法时抛出 ArgumentError（参数错误异常），中断当前调用。
/// 序号连续、前后时间、动作流转、排期归属及操作重试由后续时间线和事务校验。
// void 表示不返回结果值；调用方通过“是否抛出异常”判断本次检查是否通过。
void validateExecutionEvent(
  ExecutionEvent event, // event：调用方传入的那一条事件对象。
  VerificationPolicy verificationPolicy, // verificationPolicy：所属任务的材料策略。
) {
  // id 是事件编号，missionId 是所属任务编号。
  // trim() 去掉首尾空白，isEmpty 判断是否为空，|| 表示任一条件成立。
  // 这里只检查，不会把去空白后的文本重新写回原对象。
  if (event.id.trim().isEmpty || event.missionId.trim().isEmpty) {
    throw ArgumentError('事件编号和任务编号不能为空');
  }
  if (event.sequence < 1) {
    // sequence：这条事件在同一任务中的顺序号。
    throw ArgumentError('事件序号必须从 1 开始');
  }
  // occurredAt 是发生时刻；isUtc 判断是否采用 UTC，! 表示取反。
  if (!event.occurredAt.isUtc) {
    throw ArgumentError('事件发生时刻必须使用 UTC');
  }

  if (event.isRetrospective) {
    if (event.type != ExecutionEventType.end ||
        event.sequence != 1 ||
        event.reason == null ||
        event.reason!.trim().isEmpty) {
      throw ArgumentError('补记仅适用于无执行记录的任务，必须提供明确依据');
    }
  }

  // 可空类型只约束“允许 null”；这里根据动作进一步约束何时必填。
  // type 是动作类型；ExecutionEventType.start 表示“开始”。
  if (event.type == ExecutionEventType.start || event.isRetrospective) {
    // revisionId：从事件中取出的排期版本编号；final 表示之后不重新赋值。
    final revisionId = event.scheduleRevisionId;
    if (revisionId == null || revisionId.trim().isEmpty) {
      throw ArgumentError('开始事件必须指定排期版本');
    }
  } else if (event.scheduleRevisionId != null) {
    throw ArgumentError('只有开始事件可以携带排期版本');
  }

  // extend 表示“延长”；grantedDurationMinutes 是本次增加的分钟数。
  if (event.type == ExecutionEventType.extend) {
    final minutes = event.grantedDurationMinutes;
    // minutes 是取出的分钟数；null 表示没有提供，<= 0 表示非正数。
    // 时间线读取保留旧版本已保存的正数额度；新命令的上限在事务写入口单独校验。
    if (minutes == null || minutes <= 0) {
      throw ArgumentError('延长事件必须提供大于 0 的增加分钟数');
    }
  } else if (event.grantedDurationMinutes != null) {
    throw ArgumentError('只有延长事件可以携带增加分钟数');
  }

  // pause 携带暂停原因；end 携带用户完成依据原话（助手 END 必填，页面按钮结束可省略）。
  if (event.type != ExecutionEventType.pause &&
      event.type != ExecutionEventType.end &&
      event.reason != null) {
    throw ArgumentError('只有暂停或结束事件可以携带原因或依据');
  }

  // end 表示“结束”；userReportedResult 是用户报告的完成或未完成结果。
  if (event.type == ExecutionEventType.end) {
    if (event.userReportedResult == null) {
      throw ArgumentError('结束事件必须提供用户报告结果');
    }
  } else if (event.userReportedResult != null) {
    throw ArgumentError('只有结束事件可以携带用户报告结果');
  }

  // 只有这一种组合需要 true/false；其他组合必须用 null 表达“不适用”。
  // needsEvidenceChoice 意为“需要材料选择”，保存下面三个条件共同判断的结果。
  // completed 是“报告完成”，optionalEvidence 是“材料可选策略”。
  final needsEvidenceChoice =
      event.type == ExecutionEventType.end &&
      event.userReportedResult == UserReportedResult.completed &&
      verificationPolicy == VerificationPolicy.optionalEvidence;
  if (needsEvidenceChoice) {
    // submitOptionalEvidence：true 稍后提交材料，false 直接结束，null 未提供选择。
    if (event.submitOptionalEvidence == null) {
      throw ArgumentError('可选材料任务报告完成时，必须选择是否稍后提交材料');
    }
  } else if (event.submitOptionalEvidence != null) {
    throw ArgumentError('当前事件不适用可选材料选择，必须为空');
  }
  // 执行到这里表示字段检查通过，控制权返回调用方，继续其后面的代码。
}

/// 校验一个任务的完整执行时间线；调用方必须按 sequence 升序提供全部事件。
///
/// validateExecutionHistory 意为“校验执行历史”。这里只读取传入的事实，
/// 不排序、不改数据、不保存；关系或流转不合法时抛出 ArgumentError。
/// 排期版本归属、全局唯一执行中任务、END 失败记录和重试身份仍需事务校验。
void validateExecutionHistory(
  Mission mission, // mission：这条时间线所属的任务，提供编号、取消事实和材料策略。
  List<ExecutionEvent> events, // events：该任务的完整事件列表，不是分页或某天的片段。
) {
  // 只需要判断是否合法时，调用同一核心，忽略返回的执行状态即可。
  _replayExecutionHistory(mission, events);
}

/// derivePreEndMissionPhase 意为“推导执行结束前的任务阶段”。
///
/// 这是测试/教学用的限定入口：只处理待开始、执行中、已暂停、已取消。
/// 完整七阶段查询用 deriveMissionPhase，它还需要报告、正式材料和失败记录
/// 等关联事实；不得把此入口作为完整任务阶段查询。
/// 合法 END 暂抛 UnsupportedError；非法时间线仍先抛 ArgumentError。
MissionPhase derivePreEndMissionPhase(
  Mission mission, // 调用方提供的所属任务。
  List<ExecutionEvent> events, // 按序号排列的完整执行事件。
) {
  // replay 意为“按顺序重放、推演”。核心一次遍历同时校验并算出执行状态。
  // 这里不再先校验一次，然后另外循环计算同一套动作转换。
  final state = _replayExecutionHistory(mission, events);
  return _phaseBeforeEnd(mission, state);
}

MissionPhase _phaseBeforeEnd(Mission mission, _ExecutionState state) {
  if (mission.cancelledAt != null) {
    // 核心已经确认取消任务没有事件，因此不会用取消掩盖非法历史。
    return MissionPhase.cancelled;
  }

  // 将执行状态映射为任务阶段；这里只转换结果，不再处理每一条动作。
  switch (state) {
    case _ExecutionState.notStarted:
      return MissionPhase.notStarted;
    case _ExecutionState.running:
      return MissionPhase.running;
    case _ExecutionState.paused:
      return MissionPhase.paused;
    case _ExecutionState.stopped:
      return MissionPhase.reportPending;
    case _ExecutionState.ended:
      // 执行已结束，不足以确定材料是否仍待提交，所以不能直接返回 closed。
      throw UnsupportedError('此函数只推导结束前阶段；END后的阶段需要报告及材料相关事实');
  }
}

/// 完整阶段查询：重用唯一执行时间线，再结合材料/放弃/失败事实推导。
/// 调用者必须加载全部关联记录；本函数不补记超时，不根据当前时间猜状态。
MissionPhase deriveMissionPhase(
  Mission mission,
  List<ExecutionEvent> events,
  List<FailureRecord> failures,
  List<Evidence> evidence,
  MissionScheduleRevision schedule,
) {
  final state = _replayExecutionHistory(mission, events);
  // 材料自身校验与任务结果分开，任何阶段都允许保留相关材料。
  final byId = <String, Evidence>{};
  final replaced = <String>{};
  for (final item in evidence) {
    validateContentDraft(item);
    if (item.missionId != mission.id ||
        byId.containsKey(item.id) ||
        item.submissionId.trim().isEmpty ||
        !item.submittedAt.isUtc) {
      throw const FormatException('材料身份、所属任务或提交时间不一致');
    }
    byId[item.id] = item;
  }
  for (final item in evidence) {
    if (item.supersedesEvidenceId == null) continue;
    final parent = byId[item.supersedesEvidenceId];
    if (parent == null ||
        parent.type != item.type ||
        !replaced.add(parent.id) ||
        item.submissionId != item.id ||
        item.submittedAt.isBefore(parent.submittedAt)) {
      throw const FormatException('材料修正关系不一致');
    }
    final visited = <String>{item.id};
    Evidence? cursor = parent;
    while (cursor != null) {
      if (!visited.add(cursor.id)) throw const FormatException('材料修正不能循环');
      cursor = byId[cursor.supersedesEvidenceId];
    }
  }
  if (state != _ExecutionState.ended) {
    if (failures.isNotEmpty || mission.evidenceWaivedAt != null) {
      throw const FormatException('未结束任务不能有失败或放弃事实');
    }
    return _phaseBeforeEnd(mission, state);
  }
  final end = events.last;
  if (schedule.missionId != mission.id ||
      events.first.scheduleRevisionId != schedule.id) {
    throw const FormatException('执行绑定的排期与当前任务不一致');
  }
  if (end.userReportedResult == UserReportedResult.notCompleted) {
    if (failures.length != 1 ||
        failures.single.trigger != userMarkedNotCompletedTrigger ||
        failures.single.missionId != mission.id ||
        failures.single.occurredAt != end.occurredAt ||
        mission.evidenceWaivedAt != null) {
      throw const FormatException('未完成报告的失败事实不一致');
    }
    return MissionPhase.closed;
  }
  final needsEvidence =
      mission.verificationPolicy == VerificationPolicy.requiredEvidence ||
      (mission.verificationPolicy == VerificationPolicy.optionalEvidence &&
          end.submitOptionalEvidence == true);
  if (!needsEvidence) {
    if (failures.isNotEmpty || mission.evidenceWaivedAt != null) {
      throw const FormatException('直接结束任务的失败事实不一致');
    }
    return MissionPhase.closed;
  }
  if (mission.evidenceWaivedAt != null) {
    if (mission.verificationPolicy != VerificationPolicy.optionalEvidence ||
        mission.evidenceWaivedAt!.isBefore(end.occurredAt) ||
        failures.isNotEmpty) {
      throw const FormatException('放弃材料事实不一致');
    }
    return MissionPhase.closed;
  }
  final deadline = schedule.evidenceDeadlineAt;
  if (mission.verificationPolicy == VerificationPolicy.requiredEvidence &&
      deadline == null) {
    throw const FormatException('强制材料缺少截止时间');
  }
  if (failures.isNotEmpty) {
    final effective = deadline != null && deadline.isAfter(end.occurredAt)
        ? deadline
        : end.occurredAt;
    if (mission.verificationPolicy != VerificationPolicy.requiredEvidence ||
        failures.length != 1 ||
        failures.single.trigger != evidenceDeadlineMissedTrigger ||
        failures.single.missionId != mission.id ||
        failures.single.occurredAt != effective ||
        failures.single.createdAt.isBefore(effective)) {
      throw const FormatException('材料超时事实不一致');
    }
    return MissionPhase.closed;
  }
  // 修正不倒写首次提交时间；结束前的正式材料也可以满足要求。
  final qualified = evidence.any(
    (e) =>
        e.supersedesEvidenceId == null &&
        (deadline == null || e.submittedAt.isBefore(deadline)),
  );
  return qualified ? MissionPhase.closed : MissionPhase.evidencePending;
}

// 唯一的时间线推演核心；名称前的 _ 表示仅本规则库内部使用。
// 返回 _ExecutionState 执行状态，供上面的查询入口按各自用途使用。
// 包含合法 END 的历史也能校验通过；是否支持完整阶段由查询入口单独说明。
_ExecutionState _replayExecutionHistory(
  Mission mission,
  List<ExecutionEvent> events,
) {
  if (mission.id.trim().isEmpty) {
    throw ArgumentError('任务编号不能为空');
  }
  if (mission.cancelledAt != null && events.isNotEmpty) {
    throw ArgumentError('已取消的任务不能存在执行事件');
  }

  // state 是检查过程中记住的执行状态；每次调用都从“未开始”重新推演。
  // 它不是数据库字段，也不是包含材料流程的完整任务阶段。
  var state = _ExecutionState.notStarted;
  var expectedSequence = 1; // expectedSequence：接下来应当出现的事件序号。
  DateTime? previousTime; // previousTime：上一条事件的发生时刻；第一条前为空。
  final eventIds = <String>{}; // eventIds：本次已见过的事件编号集合，用来发现重复。

  // for-in 按调用方提供的列表顺序，每次取出一条事件交给下面的检查。
  for (final event in events) {
    // 复用已有函数；单条字段检查失败时，异常直接向调用方传递。
    validateExecutionEvent(event, mission.verificationPolicy);
    if (event.missionId != mission.id) {
      throw ArgumentError('时间线中混入了其他任务的事件');
    }
    // Set.add 添加新编号时返回 true；编号已存在时返回 false。
    if (!eventIds.add(event.id)) {
      throw ArgumentError('时间线中的事件编号不能重复');
    }
    if (event.sequence != expectedSequence) {
      throw ArgumentError('事件序号必须连续，本条应为 $expectedSequence');
    }
    // isBefore 表示“早于”；允许相同时刻，由 sequence 区分顺序。
    if (previousTime != null && event.occurredAt.isBefore(previousTime)) {
      throw ArgumentError('事件发生时刻不能早于上一条，请检查系统时间');
    }

    // switch 根据本条动作选中一个分支；依据“动作发生前”的状态决定是否允许。
    switch (event.type) {
      case ExecutionEventType.start: // 开始：只能从未开始进入执行中。
        if (state != _ExecutionState.notStarted) {
          throw ArgumentError('只有未开始的任务才能开始');
        }
        state = _ExecutionState.running;
        break; // 当前动作检查完成，离开 switch，继续下面的公共处理。
      case ExecutionEventType.pause: // 暂停：只能从执行中进入暂停。
        if (state != _ExecutionState.running) {
          throw ArgumentError('只有执行中的任务才能暂停');
        }
        state = _ExecutionState.paused;
        break;
      case ExecutionEventType.resume: // 继续：只能从暂停恢复为执行中。
        if (state != _ExecutionState.paused) {
          throw ArgumentError('只有暂停的任务才能继续');
        }
        state = _ExecutionState.running;
        break;
      case ExecutionEventType.extend: // 延长：执行中、暂停均可，但不改变状态。
        if (state != _ExecutionState.running &&
            state != _ExecutionState.paused) {
          throw ArgumentError('只有执行中或暂停的任务才能延长');
        }
        break;
      case ExecutionEventType.stop:
        if (state != _ExecutionState.running &&
            state != _ExecutionState.paused) {
          throw ArgumentError('只有执行中或暂停的任务才能到点停止');
        }
        state = _ExecutionState.stopped;
        break;
      case ExecutionEventType.end: // 报告：到点停止后也可确认结果。
        if (!(event.isRetrospective && state == _ExecutionState.notStarted) &&
            state != _ExecutionState.running &&
            state != _ExecutionState.paused &&
            state != _ExecutionState.stopped) {
          throw ArgumentError('只有执行中、暂停或已到点停止的任务才能结束');
        }
        state = _ExecutionState.ended;
        break;
    }

    // 本条全部通过后才前进，供下一轮检查使用；不会修改 event 本身。
    expectedSequence += 1;
    previousTime = event.occurredAt;
  }
  return state; // 把推演结果交回调用方；不会保存成另一份可写状态。
}

// 名称前的 _ 表示仅当前 Dart 库内部使用；这里只服务于上面的推演过程。
enum _ExecutionState {
  notStarted, // 未开始。
  running, // 执行中。
  paused, // 已暂停。
  stopped, // 已停止计时，之后只能提交结束报告。
  ended, // 已有结束事件；不等于材料流程也已完成。
}

/// 由已校验的完整时间线计算毫秒统计；不存储，不使用 Timer 累加。
class ExecutionTimes {
  const ExecutionTimes({
    required this.focus,
    required this.paused,
    required this.elapsed,
    required this.extensionMinutes,
    required this.pauseCount,
    required this.clockBehind,
  });
  final Duration focus;
  final Duration paused;
  final Duration elapsed;
  final int extensionMinutes;
  final int pauseCount;
  final bool clockBehind;
}

/// 固定任务从计划起点累计，并在计划终点（含 EXTEND）封顶。
/// 旧版本迟到的 START 不改变计时锚点；未开始和纯历史补报不产生计时。
/// PAUSE 区间仍从专注中扣除，主动 END/STOP 冻结，其他任务沿用 START 时刻。
ExecutionTimes calculateExecutionTimes(
  List<ExecutionEvent> events,
  DateTime now, {
  MissionScheduleRevision? schedule,
}) {
  return executionTimeAt(events, schedule)(now);
}

/// 从不可变快照汇总已结束的暂停区间。时钟每秒只更新最后一段，
/// 重新加载事件后由新快照生成新的计时函数。
ExecutionTimes Function(DateTime) executionTimeAt(
  List<ExecutionEvent> events,
  MissionScheduleRevision? schedule,
) {
  if (events.isEmpty) {
    return (_) => const ExecutionTimes(
      focus: Duration.zero,
      paused: Duration.zero,
      elapsed: Duration.zero,
      extensionMinutes: 0,
      pauseCount: 0,
      clockBehind: false,
    );
  }
  final last = events.last.occurredAt;
  final stopped = events
      .where((event) => event.type == ExecutionEventType.stop)
      .firstOrNull;
  final frozen =
      stopped?.occurredAt ??
      (events.last.type == ExecutionEventType.end ? last : null);
  final fixed =
      schedule?.timePolicy == TimePolicy.fixed &&
      events.first.type == ExecutionEventType.start;
  final start = fixed ? schedule!.fixedStartAt! : events.first.occurredAt;
  final extra = extensionMinutesOf(events);
  final end = fixed
      ? fixedTimeSlotEnd(start, schedule!.plannedDurationMinutes, extra)
      : null;

  DateTime bounded(DateTime time) {
    if (end == null) return time;
    if (time.isBefore(start)) return start;
    return time.isAfter(end) ? end : time;
  }

  // 未结束时，系统时间回拨也不能早于最后一条已保存的事件。
  final through = bounded(frozen ?? last);
  var paused = Duration.zero;
  DateTime? pauseAt;
  var count = 0;
  for (final event in events) {
    if (event.occurredAt.isAfter(through)) break;
    switch (event.type) {
      case ExecutionEventType.pause:
        pauseAt = event.occurredAt;
        count++;
      case ExecutionEventType.resume ||
          ExecutionEventType.end ||
          ExecutionEventType.stop:
        if (pauseAt != null) paused += event.occurredAt.difference(pauseAt);
        pauseAt = null;
      case ExecutionEventType.start || ExecutionEventType.extend:
        break;
    }
  }
  final openPause = pauseAt;
  return (now) {
    final behind = frozen == null && now.isBefore(last);
    final bound = frozen == null && !behind ? bounded(now) : through;
    final elapsed = bound.difference(start);
    final totalPaused = openPause == null
        ? paused
        : paused + bound.difference(openPause);
    return ExecutionTimes(
      focus: elapsed - totalPaused,
      paused: totalPaused,
      elapsed: elapsed,
      extensionMinutes: extra,
      pauseCount: count,
      clockBehind: behind,
    );
  };
}

/// Current Budget（当前预算）= 原计划时长 + 已增加额度。
///
/// plannedDurationMinutes 是 START 所绑定排期的原计划分钟数；
/// times.extensionMinutes 是全部 EXTEND 事件累计的增加分钟数。
/// 执行页的额度提示、进度环分母和记录页的预算展示都用这里的结果，
/// 不在页面里各自手写“原计划 + 额度”的加法。
Duration currentBudget(ExecutionTimes times, int plannedDurationMinutes) =>
    Duration(minutes: plannedDurationMinutes + times.extensionMinutes);

/// Actual Overtime（实际超时）= max(Focus − 原计划时长, 0)。
///
/// 按领域口径超时不为负：没超时就是 Duration.zero，调用方按“大于零才显示”处理。
Duration actualOvertime(ExecutionTimes times, int plannedDurationMinutes) {
  final overtime = times.focus - Duration(minutes: plannedDurationMinutes);
  return overtime.isNegative ? Duration.zero : overtime;
}
