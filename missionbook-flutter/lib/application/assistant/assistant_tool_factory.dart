import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';

import '../analysis/analysis_service.dart';
import '../goals/goal_service.dart';
import '../memory/assistant_knowledge_service.dart';
import '../missions/mission_service.dart';
import '../records/record_service.dart';
import '../usage/app_usage_service.dart';
import '../web/web_service.dart';
import 'assistant_planning_scope.dart';
import 'assistant_ports.dart';
import 'assistant_settings.dart';
import 'assistant_tools.dart';
import 'context_tools.dart';
import 'planning_library.dart';

/// 两个宿主共享业务依赖和工具定义。
/// 记录、分析、联网能力彼此独立；私人笔记与独立技能默认只向主规划助手开放，
/// 开发模式桥接传入 `exposePrivateKnowledge: false` 时不暴露私人目录。
class AssistantToolFactory {
  const AssistantToolFactory({
    required this.unifiedReader,
    required this.missions,
    required this.goals,
    this.records,
    this.knowledge,
    this.analysis,
    this.web,
    this.usage,
    this.clock,
  });

  final UnifiedReader unifiedReader;
  final MissionService missions;
  final GoalService goals;
  final RecordService? records;
  final AssistantKnowledgeService? knowledge;
  final AnalysisStore? analysis;
  final WebService? web;
  final AppUsageService? usage;
  final DateTime Function()? clock;

  bool get hasRecordTools => records != null && analysis != null;
  bool get hasKnowledgeTools => knowledge != null;
  bool get hasContextTools => hasRecordTools || web != null;

  AssistantTools bind({
    PlanningLibrary? library,
    SkillCatalog? builtinSkills,
    bool exposePrivateKnowledge = true,
    Future<String> Function(Uint8List jpeg, String text, String question)?
    planningVision,
    String Function()? planningVisionVersion,
    PlanningDelegate? planningDelegate,
    AssistantPersona Function()? persona,
    AssistantPersona Function()? requestPersona,
    Future<List<AssistantPersonaRevision>> Function()? readPersonaHistory,
    Future<void> Function(AssistantPersona, {String source})? savePersona,
    required AssistantCallResolver resolveCall,
    required String Function() userStatement,
    required String? Function() userMessageId,
    required AnalysisModel analyze,
    String? Function()? defaultGoalId,
    AssistantPlanningScope? Function()? resolvePlanningScope,
    void Function(String)? onGoalOutlineCreated,
    void Function()? onSkillApplicationRecorded,
    List<AgentTool> additionalTools = const [],
  }) {
    final loadedSkillsBySession = <String, Map<String, int>>{};
    void recordSkillRead(String? sessionId, String skillId, int revision) {
      final key = sessionId ?? '';
      final map = loadedSkillsBySession.remove(key) ?? <String, int>{};
      map[skillId] = revision;
      loadedSkillsBySession[key] = map;
      while (loadedSkillsBySession.length > 16) {
        loadedSkillsBySession.remove(loadedSkillsBySession.keys.first);
      }
    }

    void clearMutatedSkill(String skillId) {
      for (final map in loadedSkillsBySession.values) {
        map.remove(skillId);
      }
    }

    return AssistantTools(
      unifiedReader: unifiedReader,
      missions: missions,
      goals: goals,
      knowledge: exposePrivateKnowledge ? knowledge : null,
      defaultGoalId: defaultGoalId,
      clock: clock,
      resolveCall: resolveCall,
      userStatement: userStatement,
      resolvePlanningScope: resolvePlanningScope,
      onGoalOutlineCreated: onGoalOutlineCreated,
      loadedSkillRevision: (sessionId, skillId) =>
          loadedSkillsBySession[sessionId ?? '']?[skillId],
      onSkillApplicationRecorded: onSkillApplicationRecorded,
      library: library,
      planningVision: planningVision,
      planningVisionVersion: planningVisionVersion,
      planningDelegate: planningDelegate,
      persona: persona,
      requestPersona: requestPersona,
      readPersonaHistory: readPersonaHistory,
      savePersona: savePersona,
      extraTools: [
        ...contextTools(
          records: records,
          goals: goals.reader,
          missions: missions,
          knowledge: knowledge,
          builtinSkills: builtinSkills,
          exposePrivateKnowledge: exposePrivateKnowledge,
          analysis: analysis,
          web: web,
          appUsage: usage,
          analyze: analyze,
          userStatement: userStatement,
          defaultGoalId: defaultGoalId,
          proposalSnapshot: (id) => resolveCall(id).snapshot,
          onSkillBodyRead: recordSkillRead,
          onSkillMutated: clearMutatedSkill,
        ),
        ...additionalTools,
      ],
      missionExtras: hasRecordTools
          ? missionContextHandlers(
              missions: missions,
              snapshot: (id) => resolveCall(id).snapshot,
              userStatement: userStatement,
            )
          : {'getOperation': missionOperationLookup(missions: missions)},
    );
  }
}
