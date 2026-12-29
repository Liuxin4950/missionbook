/// 严格匿名的运行期计数快照：仅包含数值统计，结构上杜绝记录任何用户正文、标题或敏感信息。
final class ProactiveDiagnosticsSnapshot {
  const ProactiveDiagnosticsSnapshot({
    this.reportAnalysisCalls = 0,
    this.proactiveModelCalls = 0,
    this.proactiveSkillReloadCalls = 0,
    this.totalProactivePromptChars = 0,
    this.decisionsNone = 0,
    this.decisionsMicroQuestion = 0,
    this.decisionsDirectPlan = 0,
    this.suppressedStaleDecisions = 0,
    this.suppressedSecondaryDevice = 0,
    this.suppressedUnconfirmedSync = 0,
    this.suppressedContactDisabled = 0,
    this.autoLearningWrites = 0,
    this.autoLearningBlocked = 0,
    this.skillApplicationsRecorded = 0,
    this.skillOutcomesRecorded = 0,
    this.autoRescheduleApplied = 0,
    this.autoRescheduleBlocked = 0,
    this.checkInsScheduled = 0,
    this.checkInsCancelled = 0,
  });

  final int reportAnalysisCalls;
  final int proactiveModelCalls;
  final int proactiveSkillReloadCalls;
  final int totalProactivePromptChars;
  final int decisionsNone;
  final int decisionsMicroQuestion;
  final int decisionsDirectPlan;
  final int suppressedStaleDecisions;
  final int suppressedSecondaryDevice;
  final int suppressedUnconfirmedSync;
  final int suppressedContactDisabled;
  final int autoLearningWrites;
  final int autoLearningBlocked;
  final int skillApplicationsRecorded;
  final int skillOutcomesRecorded;
  final int autoRescheduleApplied;
  final int autoRescheduleBlocked;
  final int checkInsScheduled;
  final int checkInsCancelled;

  Map<String, int> toAnonymousJson() => {
    'reportAnalysisCalls': reportAnalysisCalls,
    'proactiveModelCalls': proactiveModelCalls,
    'proactiveSkillReloadCalls': proactiveSkillReloadCalls,
    'totalProactivePromptChars': totalProactivePromptChars,
    'decisionsNone': decisionsNone,
    'decisionsMicroQuestion': decisionsMicroQuestion,
    'decisionsDirectPlan': decisionsDirectPlan,
    'suppressedStaleDecisions': suppressedStaleDecisions,
    'suppressedSecondaryDevice': suppressedSecondaryDevice,
    'suppressedUnconfirmedSync': suppressedUnconfirmedSync,
    'suppressedContactDisabled': suppressedContactDisabled,
    'autoLearningWrites': autoLearningWrites,
    'autoLearningBlocked': autoLearningBlocked,
    'skillApplicationsRecorded': skillApplicationsRecorded,
    'skillOutcomesRecorded': skillOutcomesRecorded,
    'autoRescheduleApplied': autoRescheduleApplied,
    'autoRescheduleBlocked': autoRescheduleBlocked,
    'checkInsScheduled': checkInsScheduled,
    'checkInsCancelled': checkInsCancelled,
  };
}

/// 进程内匿名计数器；不落盘私人正文，仅用于验收调用次数、上下文体量、拦截率与学习效果指标。
class ProactiveDiagnostics {
  int _reportAnalysisCalls = 0;
  int _proactiveModelCalls = 0;
  int _proactiveSkillReloadCalls = 0;
  int _totalProactivePromptChars = 0;
  int _decisionsNone = 0;
  int _decisionsMicroQuestion = 0;
  int _decisionsDirectPlan = 0;
  int _suppressedStaleDecisions = 0;
  int _suppressedSecondaryDevice = 0;
  int _suppressedUnconfirmedSync = 0;
  int _suppressedContactDisabled = 0;
  int _autoLearningWrites = 0;
  int _autoLearningBlocked = 0;
  int _skillApplicationsRecorded = 0;
  int _skillOutcomesRecorded = 0;
  int _autoRescheduleApplied = 0;
  int _autoRescheduleBlocked = 0;
  int _checkInsScheduled = 0;
  int _checkInsCancelled = 0;

  void recordReportAnalysisCall() => _reportAnalysisCalls++;

  void recordProactiveModelCall({
    required int promptChars,
    bool isSkillReload = false,
  }) {
    _proactiveModelCalls++;
    if (isSkillReload) _proactiveSkillReloadCalls++;
    if (promptChars > 0) _totalProactivePromptChars += promptChars;
  }

  void recordDecision(String kind) {
    switch (kind) {
      case 'none':
        _decisionsNone++;
      case 'micro_question':
        _decisionsMicroQuestion++;
      case 'direct_plan':
        _decisionsDirectPlan++;
    }
  }

  void recordSuppressedStaleDecision() => _suppressedStaleDecisions++;
  void recordSuppressedSecondaryDevice() => _suppressedSecondaryDevice++;
  void recordSuppressedUnconfirmedSync() => _suppressedUnconfirmedSync++;
  void recordSuppressedContactDisabled() => _suppressedContactDisabled++;
  void recordAutoLearningWrite() => _autoLearningWrites++;
  void recordAutoLearningBlocked() => _autoLearningBlocked++;
  void recordSkillApplicationRecorded() => _skillApplicationsRecorded++;
  void recordSkillOutcomeRecorded() => _skillOutcomesRecorded++;
  void recordAutoRescheduleApplied() => _autoRescheduleApplied++;
  void recordAutoRescheduleBlocked() => _autoRescheduleBlocked++;
  void recordCheckInScheduled() => _checkInsScheduled++;
  void recordCheckInCancelled() => _checkInsCancelled++;

  ProactiveDiagnosticsSnapshot snapshot() => ProactiveDiagnosticsSnapshot(
    reportAnalysisCalls: _reportAnalysisCalls,
    proactiveModelCalls: _proactiveModelCalls,
    proactiveSkillReloadCalls: _proactiveSkillReloadCalls,
    totalProactivePromptChars: _totalProactivePromptChars,
    decisionsNone: _decisionsNone,
    decisionsMicroQuestion: _decisionsMicroQuestion,
    decisionsDirectPlan: _decisionsDirectPlan,
    suppressedStaleDecisions: _suppressedStaleDecisions,
    suppressedSecondaryDevice: _suppressedSecondaryDevice,
    suppressedUnconfirmedSync: _suppressedUnconfirmedSync,
    suppressedContactDisabled: _suppressedContactDisabled,
    autoLearningWrites: _autoLearningWrites,
    autoLearningBlocked: _autoLearningBlocked,
    skillApplicationsRecorded: _skillApplicationsRecorded,
    skillOutcomesRecorded: _skillOutcomesRecorded,
    autoRescheduleApplied: _autoRescheduleApplied,
    autoRescheduleBlocked: _autoRescheduleBlocked,
    checkInsScheduled: _checkInsScheduled,
    checkInsCancelled: _checkInsCancelled,
  );

  void reset() {
    _reportAnalysisCalls = 0;
    _proactiveModelCalls = 0;
    _proactiveSkillReloadCalls = 0;
    _totalProactivePromptChars = 0;
    _decisionsNone = 0;
    _decisionsMicroQuestion = 0;
    _decisionsDirectPlan = 0;
    _suppressedStaleDecisions = 0;
    _suppressedSecondaryDevice = 0;
    _suppressedUnconfirmedSync = 0;
    _suppressedContactDisabled = 0;
    _autoLearningWrites = 0;
    _autoLearningBlocked = 0;
    _skillApplicationsRecorded = 0;
    _skillOutcomesRecorded = 0;
    _autoRescheduleApplied = 0;
    _autoRescheduleBlocked = 0;
    _checkInsScheduled = 0;
    _checkInsCancelled = 0;
  }
}
