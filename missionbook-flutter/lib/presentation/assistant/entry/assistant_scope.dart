import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../../application/errors/user_error_message.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_planning_scope.dart';
import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/assistant_speech.dart';
import '../../../application/goals/goal_service.dart';
import '../../../application/missions/mission_service.dart';
import '../../../application/backup/backup_service.dart';
import '../../../application/settings/device_settings_ports.dart';
import '../../goals/detail/goal_detail_page.dart';
import '../../missions/detail/mission_detail_page.dart';
import '../../widgets/detail_pane.dart';
import '../chat/assistant_page.dart';
import '../../../core/layout/app_layout.dart';

class AssistantScope extends InheritedWidget {
  const AssistantScope({
    super.key,
    required this.controller,
    required this.development,
    required this.voice,
    required this.missions,
    required this.goals,
    this.backup,
    this.device,
    this.createVoiceTest,
    required super.child,
  });

  final AssistantController controller;

  /// 应用级唯一的开发模式状态所有者；聊天页、设置页共享同一个实例。
  final DevelopmentModeController development;
  final AssistantVoiceController voice;
  final MissionService missions;
  final GoalService goals;
  final BackupExporter? backup;
  final AppDevice? device;
  final AssistantVoiceController Function()? createVoiceTest;

  static AssistantScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AssistantScope>();

  static AssistantScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AssistantScope>();
    if (scope == null) throw StateError('当前页面未装配助手');
    return scope;
  }

  @override
  bool updateShouldNotify(AssistantScope oldWidget) =>
      controller != oldWidget.controller ||
      development != oldWidget.development ||
      voice != oldWidget.voice ||
      backup != oldWidget.backup ||
      device != oldWidget.device ||
      createVoiceTest != oldWidget.createVoiceTest ||
      missions != oldWidget.missions ||
      goals != oldWidget.goals;
}

/// 明确意图的自动发送去重键；同一提示重复点击只发送一次。
final _autoSendInFlight = <String>{};

Future<void> openAssistant(
  BuildContext context, {
  String? missionId,
  String? goalId,
  String? nodeId,
  String? prompt,
  AssistantPlanningMode? planningMode,
  bool autoSend = false,
}) async {
  final scope = AssistantScope.of(context);
  try {
    await scope.controller.initialize();
    if (nodeId != null) {
      await scope.controller.openNodeReference(nodeId);
    } else if (missionId != null) {
      await scope.controller.openMissionReference(missionId);
    } else if (goalId != null && planningMode != null) {
      await scope.controller.beginGoalPlanning(goalId, mode: planningMode);
    } else if (goalId != null) {
      await scope.controller.openGoalReference(goalId);
    } else {
      await scope.controller.openGlobalConversation();
    }
    if (!context.mounted) return;
    final controller = scope.controller;
    if (prompt != null && controller.draft.trim().isEmpty) {
      controller.draft = prompt;
    }
    String? refusal;
    if (autoSend && prompt != null) {
      if (controller.isRunning) {
        refusal = '助手仍在处理上一轮，已保留草稿，请稍后发送';
      } else if (controller.needsOutcomeResolution) {
        refusal = '聊天有未核对的操作，已保留草稿，请先核对';
      } else if (!controller.hasCredential) {
        refusal = '请先在助手设置中配置模型与 Key';
      } else if (controller.draft.trim() != prompt.trim()) {
        refusal = '已有未发送草稿，已保留，请手动发送';
      }
      if (refusal == null) {
        controller.draft = '';
        final key = '${missionId ?? goalId ?? nodeId ?? ''}:${prompt.hashCode}';
        if (_autoSendInFlight.add(key)) {
          unawaited(
            controller
                .sendMessage(UserMessage(text: prompt), confirmWrites: false)
                .then<void>((_) {})
                .whenComplete(() => _autoSendInFlight.remove(key)),
          );
        }
      }
    }
    if (refusal != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(refusal)));
    }
    await showAssistantConversation(context);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(userErrorMessage(error, fallback: '暂时无法打开助手，请重试')),
        ),
      );
    }
  }
}

/// 系统通知/冷启动进入主动待办：打开引用会话，失效或占用只给温和提示。
Future<void> openProactiveInboxUi(
  BuildContext context,
  String inboxId, {
  String? quickReply,
}) async {
  final scope = AssistantScope.maybeOf(context);
  if (scope == null) return;
  final ProactiveOpenResult result;
  try {
    result = await scope.controller.openProactiveInbox(
      inboxId,
      quickReply: quickReply,
    );
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          userErrorMessage(error, fallback: '无法打开主动建议，请稍后重试'),
        ),
      ),
    );
    return;
  }
  if (!context.mounted) return;
  final message = result.message;
  if (message != null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
  if (quickReply?.trim() == '撤销本次调整') return;
  if (result.status == ProactiveOpenStatus.opened) {
    await showAssistantConversation(context);
  }
}

class _ConversationRoute {
  _ConversationRoute(this.route, this.focusOperation);
  final Route<void> route;
  final ValueNotifier<String?> focusOperation;
}

final _conversationRoutes = Expando<_ConversationRoute>();

bool assistantConversationIsOpen(BuildContext context) {
  final detailPane = DetailPaneScope.maybeOf(context);
  if (detailPane != null) {
    return detailPane
            .findByIdentity(assistantConversationPaneIdentity)
            ?.route
            ?.isActive ??
        false;
  }
  return _conversationRoutes[Navigator.of(context, rootNavigator: true)] !=
      null;
}

/// 在统一右栏中打开助手；没有工作区外壳时回退到独立路由，便于页面预览。
Future<void> showAssistantConversation(
  BuildContext context, {
  String? initialText,
  String? initialOperationCallId,
}) {
  final scope = AssistantScope.of(context);
  final detailPane = DetailPaneScope.maybeOf(context);
  if (detailPane != null) {
    final existing = detailPane.findByIdentity(
      assistantConversationPaneIdentity,
    );
    if (existing?.route?.isActive ?? false) {
      return detailPane.reveal(assistantConversationPaneIdentity).then((_) {});
    }
    // 保留任务/目标详情作为返回目标，同时仍经统一的右栏入口打开。
    return openDetailPane<void>(
      context,
      label: '助手会话',
      identity: assistantConversationPaneIdentity,
      maxWidth: AppLayout.assistantPaneMaxWidth,
      preserveExistingEntries: true,
      builder: (_) => AssistantPage(
        controller: scope.controller,
        development: scope.development,
        showBack: true,
        initialText: initialText,
        initialOperationCallId: initialOperationCallId,
      ),
    ).then((_) {});
  }

  // 没有 AppShell 的独立预览仍使用根 Navigator，保持原有测试和预览入口。
  final navigator = Navigator.of(context, rootNavigator: true);
  final existing = _conversationRoutes[navigator];
  if (existing != null && existing.route.isActive) {
    // 截图返回时聊天可能被设置、预览或详情覆盖；恢复原路由及原草稿。
    var protectedEditor = false;
    navigator.popUntil((route) {
      if (identical(route, existing.route)) return true;
      if (route.popDisposition == RoutePopDisposition.doNotPop) {
        protectedEditor = true;
        return true;
      }
      return false;
    });
    if (protectedEditor) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('内容已保留在聊天草稿，完成当前编辑后可返回聊天')));
    }
    if (initialOperationCallId != null) {
      existing.focusOperation.value = initialOperationCallId;
    }
    return Future.value();
  }
  final focusOperation = ValueNotifier(initialOperationCallId);
  final page = MaterialPageRoute<void>(
    settings: const RouteSettings(name: '/assistant/conversation'),
    builder: (_) => ValueListenableBuilder<String?>(
      valueListenable: focusOperation,
      builder: (_, operation, _) => AssistantPage(
        controller: scope.controller,
        development: scope.development,
        showBack: true,
        initialText: initialText,
        initialOperationCallId: operation,
      ),
    ),
  );
  final completed = navigator.push<void>(page).then<void>((_) {});
  final entry = _ConversationRoute(page, focusOperation);
  _conversationRoutes[navigator] = entry;
  return completed.whenComplete(() {
    focusOperation.dispose();
    if (identical(_conversationRoutes[navigator], entry)) {
      _conversationRoutes[navigator] = null;
    }
  });
}

Future<void> openAssistantMission(
  BuildContext context,
  String missionId,
) async {
  final scope = AssistantScope.of(context);
  await openDetailPane(
    context,
    label: '任务详情',
    maxWidth: AppLayout.detailPaneMaxWidth,
    builder: (_) =>
        MissionDetailPage(missionId: missionId, missionService: scope.missions),
  );
}

Future<void> openAssistantGoal(BuildContext context, String goalId) async {
  final scope = AssistantScope.of(context);
  await openDetailPane(
    context,
    label: '目标详情',
    maxWidth: AppLayout.detailPaneMaxWidth,
    builder: (_) => GoalDetailPage(
      service: scope.goals,
      goalId: goalId,
      missionService: scope.missions,
    ),
  );
}
