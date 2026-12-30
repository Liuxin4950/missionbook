import 'assistant_settings.dart';
import 'assistant_tool_router.dart';

/// 工具发起入口，仅用于说明与路由，不参与权限强度判定。
enum AssistantToolEntryPoint { chat, overlay, notification }

/// 结构化权限判定结果，替代各入口分散的硬编码确认规则。
enum AssistantPermissionOutcome {
  allow,
  confirm,
  requireInformation,
  missingCapability,
  reject,
}

final class AssistantPermissionDecision {
  const AssistantPermissionDecision(
    this.outcome, {
    this.reasonCode,
    this.message,
  });

  final AssistantPermissionOutcome outcome;
  final String? reasonCode;
  final String? message;
}

/// 统一写资源集合（兼容历史旧写工具名），未识别工具按保守的 unknown_tool 处理。
const _knownWriteTools = <String>{
  ...unifiedWriteResources,
  ...legacyWriteTools,
  ...routedPlanningToolNames,
  'runDevTask',
  'reworkDevTask',
  'createPlanningSchedule',
  'updatePlanningSchedule',
  'deletePlanningSchedule',
};

/// 将外部项目目录路径规范化用于授权范围比对；拒绝相对路径、盘符/文件系统根目录和含 `..` 的路径。
String? normalizeAuthorizedProjectPath(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final slash = trimmed.replaceAll('\\', '/');
  final isUnc = slash.startsWith('//');
  final isWindowsDrive = RegExp(r'^[A-Za-z]:/').hasMatch(slash);
  final isPosixAbs = !isUnc && slash.startsWith('/');
  if (!isUnc && !isWindowsDrive && !isPosixAbs) return null;

  final body = isUnc
      ? slash.substring(2)
      : isWindowsDrive
      ? slash.substring(3)
      : slash.substring(1);
  final segments = <String>[];
  for (final part in body.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') return null;
    segments.add(part);
  }
  if (isUnc) {
    if (segments.length < 2) return null;
    return '//${segments.map((s) => s.toLowerCase()).join('/')}';
  }
  if (isWindowsDrive) {
    if (segments.isEmpty) return null;
    final drive = slash.substring(0, 2).toLowerCase();
    return '$drive/${segments.map((s) => s.toLowerCase()).join('/')}';
  }
  if (segments.isEmpty) return null;
  return '/${segments.join('/')}';
}

/// 核对目标外部目录是否位于用户已明确授权的目录范围内（严格按路径段边界匹配）。
bool isAuthorizedExternalProjectPath(
  String rawPath,
  Iterable<String> authorizedDirs,
) {
  final target = normalizeAuthorizedProjectPath(rawPath);
  if (target == null) return false;
  for (final dir in authorizedDirs) {
    final allowed = normalizeAuthorizedProjectPath(dir);
    if (allowed == null) continue;
    if (target == allowed || target.startsWith('$allowed/')) {
      return true;
    }
  }
  return false;
}

/// 按权限模式、规划意图与入口统一决定工具是否可以自动执行、需要确认或拒绝。
///
/// 该函数是纯决策：不修改任何状态、不抛异常。业务有效性仍由控制器与工具层负责。
AssistantPermissionDecision decideAssistantToolPermission({
  required String toolName,
  required bool isWrite,
  required Map<String, Object?> input,
  required AssistantPermissionMode permissionMode,
  required AssistantPlanningStrategy planningStrategy,
  required AssistantPlanningAuthorization? planningAuthorization,
  required AssistantToolEntryPoint entryPoint,
  String? userMessageText,
  Iterable<String> authorizedProjectDirs = const [],
  String? externalProjectPath,
  DateTime? now,
}) {
  final resolved = tryResolveToolCall(toolName, input);
  final canonicalName = resolved?.legacyName ?? toolName;
  final canonicalInput = resolved?.input ?? input;

  if (canonicalName == 'inspectPlanningPage' ||
      canonicalName == 'delegatePlanningFile') {
    final basis = canonicalInput['executionBasis'];
    if (basis is! String ||
        basis.trim().isEmpty ||
        !(userMessageText ?? '').contains(basis)) {
      return const AssistantPermissionDecision(
        AssistantPermissionOutcome.reject,
        reasonCode: 'missing_user_consent',
        message: '发送资料需要当前用户明确委托，请提供用户原话并限定发送范围。',
      );
    }
  }
  if (canonicalName == 'runDevTask' || canonicalName == 'reworkDevTask') {
    final projectPath = externalProjectPath ?? canonicalInput['projectPath'];
    if (projectPath is String && projectPath.trim().isNotEmpty) {
      if (!isAuthorizedExternalProjectPath(
        projectPath,
        authorizedProjectDirs,
      )) {
        return const AssistantPermissionDecision(
          AssistantPermissionOutcome.confirm,
          reasonCode: 'external_project_write',
          message: '直接修改外部项目目录超出已授权目录范围，请确认后再执行。',
        );
      }
    }
  }
  if (canonicalName == 'forgetNote' &&
      permissionMode != AssistantPermissionMode.full) {
    return const AssistantPermissionDecision(
      AssistantPermissionOutcome.confirm,
      reasonCode: 'confirm_forget_note',
      message: '忘记后将清除这条笔记的正文，请确认范围和标题。',
    );
  }
  if (canonicalName == 'planMissions') {
    if (canonicalInput['intent'] == 'EXECUTE') {
      if (planningStrategy == AssistantPlanningStrategy.suggest) {
        return const AssistantPermissionDecision(
          AssistantPermissionOutcome.confirm,
          reasonCode: 'planning_strategy_suggest',
          message: '当前规划策略为「只建议」，不会自动写入任务，请确认后再保存。',
        );
      }
      final basis = canonicalInput['executionBasis'];
      if (basis is! String ||
          basis.trim().isEmpty ||
          !(userMessageText ?? '').contains(basis)) {
        return const AssistantPermissionDecision(
          AssistantPermissionOutcome.reject,
          reasonCode: 'invalid_execution_basis',
          message: '执行依据必须逐字来自当前用户消息；没有明确写入委托时改用 PLAN 展示提案。',
        );
      }
      if (permissionMode.requiresConfirmation(isWrite: true)) {
        return const AssistantPermissionDecision(
          AssistantPermissionOutcome.confirm,
          reasonCode: 'permission_write',
          message: '这会修改你的计划，保存前需要你确认。',
        );
      }
      return const AssistantPermissionDecision(
        AssistantPermissionOutcome.allow,
        reasonCode: 'full_delegation',
        message: '完全授权模式下自动执行你明确委托的计划操作。',
      );
    }
    // PLAN（含缺失意图）始终作为待审查提案，不能自动保存。
    return const AssistantPermissionDecision(
      AssistantPermissionOutcome.confirm,
      reasonCode: 'plan_review',
      message: '这是规划提案，需要核对后保存。',
    );
  }

  if (canonicalName == 'markPlanningFile' ||
      canonicalName == 'startPlanningGoal' ||
      canonicalName == 'updatePlanningGoal' ||
      canonicalName == 'verifyPlanningGoal' ||
      canonicalName == 'blockPlanningGoal') {
    if (permissionMode == AssistantPermissionMode.standard ||
        (planningStrategy == AssistantPlanningStrategy.suggest &&
            canonicalName == 'markPlanningFile')) {
      return const AssistantPermissionDecision(
        AssistantPermissionOutcome.confirm,
        reasonCode: 'permission_standard_write',
        message: '当前设置下更新进度或书签需要确认。',
      );
    }
    return const AssistantPermissionDecision(
      AssistantPermissionOutcome.allow,
      reasonCode: 'bookmark_low_risk',
      message: '进度与验收状态更新不修改个人日程或文件正文，自动执行。',
    );
  }
  if (isWrite) {
    if (!_knownWriteTools.contains(toolName) &&
        !_knownWriteTools.contains(canonicalName)) {
      return const AssistantPermissionDecision(
        AssistantPermissionOutcome.confirm,
        reasonCode: 'unknown_tool',
        message: '未识别的工具按写操作处理，执行前需要你确认。',
      );
    }
    if (planningStrategy == AssistantPlanningStrategy.suggest) {
      return const AssistantPermissionDecision(
        AssistantPermissionOutcome.confirm,
        reasonCode: 'planning_strategy_suggest',
        message: '当前规划策略为「只建议」，修改操作需要你确认后执行。',
      );
    }
    return switch (permissionMode) {
      AssistantPermissionMode.standard => const AssistantPermissionDecision(
        AssistantPermissionOutcome.confirm,
        reasonCode: 'permission_standard_write',
        message: '标准权限下修改操作需要确认。',
      ),
      AssistantPermissionMode.relaxed => const AssistantPermissionDecision(
        AssistantPermissionOutcome.confirm,
        reasonCode: 'permission_relaxed_write',
        message: '自动权限下写操作仍需确认。',
      ),
      AssistantPermissionMode.full => const AssistantPermissionDecision(
        AssistantPermissionOutcome.allow,
        reasonCode: 'full_delegation',
        message: '完全授权模式下自动执行写操作。',
      ),
    };
  }

  if (permissionMode == AssistantPermissionMode.standard) {
    return const AssistantPermissionDecision(
      AssistantPermissionOutcome.confirm,
      reasonCode: 'permission_standard_read',
      message: '标准权限下查询也需要确认。',
    );
  }
  return const AssistantPermissionDecision(
    AssistantPermissionOutcome.allow,
    reasonCode: 'permission_read_auto',
    message: '查询操作自动执行。',
  );
}
