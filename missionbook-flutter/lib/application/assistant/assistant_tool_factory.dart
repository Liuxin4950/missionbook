import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';

import '../../domain/repositories/repositories.dart';
import '../analysis/analysis_service.dart';
import '../goals/goal_service.dart';
import '../memory/memory_service.dart';
import '../missions/mission_service.dart';
import '../records/record_service.dart';
import '../usage/app_usage_service.dart';
import '../web/web_service.dart';
import 'assistant_planning_scope.dart';
import 'assistant_ports.dart';
import 'assistant_tools.dart';
import 'planning_library.dart';
import 'assistant_settings.dart';
import 'context_tools.dart';

/// 两个宿主共享业务依赖和工具定义。每次绑定都由宿主提供独立的提案、用户陈述和分析入口。
class AssistantToolFactory {
  const AssistantToolFactory({
    required this.unifiedReader,
    required this.missions,
    required this.goals,
    this.records,
    this.memory,
    this.usageRecorder,
    this.analysis,
    this.web,
    this.usage,
    this.clock,
  });
  final UnifiedReader unifiedReader;
  final MissionService missions;
  final GoalService goals;
  final RecordService? records;
  final MemoryRepository? memory;
  final MemoryUsageRecorder? usageRecorder;
  final AnalysisStore? analysis;
  final WebService? web;
  final AppUsageService? usage;
  final DateTime Function()? clock;

  bool get hasContextTools =>
      records != null && memory != null && analysis != null && web != null;

  AssistantTools bind({
    PlanningLibrary? library,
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
    MemoryReview? Function()? memoryReview,
    AssistantPlanningScope? Function()? resolvePlanningScope,
    void Function(String)? onGoalOutlineCreated,
    List<AgentTool> additionalTools = const [],
  }) => AssistantTools(
    unifiedReader: unifiedReader,
    missions: missions,
    goals: goals,
    memory: memory,
    clock: clock,
    resolveCall: resolveCall,
    userStatement: userStatement,
    resolvePlanningScope: resolvePlanningScope,
    onGoalOutlineCreated: onGoalOutlineCreated,
    library: library,
    planningVision: planningVision,
    planningVisionVersion: planningVisionVersion,
    planningDelegate: planningDelegate,
    persona: persona,
    requestPersona: requestPersona,
    readPersonaHistory: readPersonaHistory,
    savePersona: savePersona,
    extraTools: [
      if (hasContextTools)
        ...contextTools(
          records: records!,
          missions: missions,
          memory: memory!,
          usageRecorder: usageRecorder,
          analysis: analysis!,
          web: web!,
          appUsage: usage,
          analyze: analyze,
          snapshot: (id) => resolveCall(id).snapshot,
          userStatement: userStatement,
          userMessageId: userMessageId,
          memoryReview: memoryReview,
        ),
      ...additionalTools,
    ],
    missionExtras: hasContextTools
        ? missionContextHandlers(
            missions: missions,
            memory: memory!,
            snapshot: (id) => resolveCall(id).snapshot,
            userStatement: userStatement,
          )
        : {
            'getOperation': missionOperationLookup(
              missions: missions,
              memory: memory,
            ),
          },
  );
}
