import '../../widgets/app_notice.dart';
import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../../application/errors/user_error_message.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../domain/entities/interaction_entities.dart';
import '../../../domain/entities/proactive_inbox.dart';
import '../../../domain/rules/interaction_rules.dart';
import '../../../application/assistant/assistant_planning_scope.dart';
import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/pending_request_service.dart';
import '../../../application/notifications/pending_request_notifications.dart';
import '../../../application/usage/app_usage_service.dart';
import '../../../application/assistant/assistant_speech.dart';
import '../../../application/assistant/assistant_voice_call.dart';
import '../../../application/assistant/assistant_chat_read_aloud.dart';
import '../../../application/assistant/assistant_tts_engine.dart';
import '../../../application/settings/device_capability_service.dart';
import '../../../application/goals/goal_service.dart';
import '../../../application/missions/mission_service.dart';
import '../../../application/backup/backup_service.dart';
import '../../../application/settings/device_settings_ports.dart';
import '../../goals/detail/goal_detail_page.dart';
import '../../missions/detail/mission_detail_page.dart';
import '../../widgets/detail_pane.dart';
import '../../widgets/app_sheets.dart';
import '../chat/assistant_page.dart';
import '../operations/assistant_operation_card.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/layout/app_layout.dart';

class AssistantScope extends InheritedWidget {
  const AssistantScope({
    super.key,
    required this.controller,
    required this.development,
    required this.voice,
    this.readAloud,
    this.voiceOutput,
    this.voiceCall,
    required this.missions,
    required this.goals,
    this.backup,
    this.device,
    this.deviceCapabilities,
    this.createVoiceTest,
    this.pendingRequests,
    this.requestDelivery,
    this.usage,
    this.onRequestOpen,
    this.onAssistantConversationVisibilityChanged,
    required super.child,
  });

  final AssistantController controller;

  final DevelopmentModeController development;
  final AssistantVoiceController voice;
  final AssistantChatReadAloud? readAloud;
  final ConfiguredAssistantVoiceOutput? voiceOutput;
  final AssistantVoiceCall? voiceCall;
  final MissionService missions;
  final GoalService goals;
  final BackupExporter? backup;
  final AppDevice? device;

  /// 全局系统能力状态与待处理能力同步服务。
  final DeviceCapabilityService? deviceCapabilities;
  final AssistantVoiceController Function()? createVoiceTest;

  /// 统一待处理请求服务；旧测试不装配时保持原有页面行为。
  final PendingRequestService? pendingRequests;
  final PendingRequestNotifier? requestDelivery;
  final AppUsageService? usage;
  final ValueChanged<String>? onRequestOpen;
  final ValueChanged<bool>? onAssistantConversationVisibilityChanged;

  static AssistantScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AssistantScope>();

  static AssistantScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AssistantScope>();
    if (scope == null) {
      throw StateError('当前页面未装配助手');
    }
    return scope;
  }

  @override
  bool updateShouldNotify(AssistantScope oldWidget) =>
      controller != oldWidget.controller ||
      development != oldWidget.development ||
      voice != oldWidget.voice ||
      readAloud != oldWidget.readAloud ||
      voiceOutput != oldWidget.voiceOutput ||
      voiceCall != oldWidget.voiceCall ||
      backup != oldWidget.backup ||
      device != oldWidget.device ||
      deviceCapabilities != oldWidget.deviceCapabilities ||
      createVoiceTest != oldWidget.createVoiceTest ||
      pendingRequests != oldWidget.pendingRequests ||
      requestDelivery != oldWidget.requestDelivery ||
      usage != oldWidget.usage ||
      onRequestOpen != oldWidget.onRequestOpen ||
      onAssistantConversationVisibilityChanged !=
          oldWidget.onAssistantConversationVisibilityChanged ||
      missions != oldWidget.missions ||
      goals != oldWidget.goals;
}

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
    if (!context.mounted) {
      return;
    }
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
      showAppNotice(context, refusal);
    }
    await showAssistantConversation(context);
  } catch (error) {
    if (context.mounted) {
      showAppNotice(context, userErrorMessage(error, fallback: '暂时无法打开助手，请重试'));
    }
  }
}

/// 气泡占用该问题时，页面不再绘制一套相同选项。收起后仍能在相关位置处理。
class PageFollowUps extends StatelessWidget {
  const PageFollowUps({super.key, required this.builder});

  final Widget Function(BuildContext, List<ProactiveInboxItem>) builder;

  @override
  Widget build(BuildContext context) {
    final scope = AssistantScope.of(context);
    final items = scope.controller.proactiveInboxListenable;
    final bubble = scope.requestDelivery?.bubble;
    return ListenableBuilder(
      listenable: Listenable.merge([items, bubble]),
      builder: (context, _) {
        final shown = bubble?.value?.target?.inboxId;
        return builder(context, [
          for (final item in items.value)
            if (item.id != shown) item,
        ]);
      },
    );
  }
}

Future<void> openProactiveInboxUi(
  BuildContext context,
  String inboxId, {
  String? quickReply,
}) async {
  final scope = AssistantScope.maybeOf(context);
  if (scope == null) {
    return;
  }
  if (quickReply != null) {
    final item = scope.controller.proactiveInboxItems
        .where((item) => item.id == inboxId)
        .firstOrNull;
    final request = item == null ? null : proactiveInteractionRequest(item);
    final option = request?.options
        .where((option) => option.label == quickReply.trim())
        .firstOrNull;
    if (request != null && option != null) {
      final answerResult = await scope.controller.submitInteractionOption(
        request,
        optionIds: [option.id],
      );
      if (!context.mounted) return;
      if (answerResult.message != null) {
        showAppNotice(context, answerResult.message!);
      }
      if (answerResult.isSuccess) {
        if (option.id != 'undo' && option.id != 'dismiss') {
          await showAssistantConversation(context);
        }
        return;
      }
      if (answerResult.status == InteractionResultStatus.retryable) return;
    }
  }
  final ProactiveOpenResult result;
  try {
    result = await scope.controller.openProactiveInbox(inboxId);
  } catch (error) {
    if (!context.mounted) {
      return;
    }
    showAppNotice(context, userErrorMessage(error, fallback: '无法打开主动建议，请稍后重试'));
    return;
  }
  if (!context.mounted) {
    return;
  }
  final message = result.message;
  if (message != null) {
    showAppNotice(context, message);
  }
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

/// 在当前窗口直接审查操作，复用会话中的计划检查、编辑和确认入口。
Future<void> showAssistantOperationReview(
  BuildContext context,
  AssistantController controller,
  String callId,
) async {
  if (controller.operationFor(callId) == null) {
    showAppNotice(context, '这份提案已失效，请重新提出');
    return;
  }
  await showAdaptiveSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * .8,
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppMetrics.spaceLg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '完整提案',
                      style: Theme.of(sheetContext).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: AppMetrics.iconMd,
                    ),
                  ),
                ],
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: ListenableBuilder(
                    listenable: controller,
                    builder: (_, _) {
                      final operation = controller.operationFor(callId);
                      if (operation == null) return const Text('这份提案已失效，请重新提出');
                      return AssistantOperationCard(
                        key: ValueKey('review-$callId'),
                        controller: controller,
                        operation: operation,
                        initiallyExpanded: true,
                        onOpenReference: (type, id) {
                          if (type == 'goal') {
                            unawaited(openAssistantGoal(context, id));
                          } else {
                            unawaited(openAssistantMission(context, id));
                          }
                        },
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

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

  final navigator = Navigator.of(context, rootNavigator: true);
  final existing = _conversationRoutes[navigator];
  if (existing != null && existing.route.isActive) {
    var protectedEditor = false;
    navigator.popUntil((route) {
      if (identical(route, existing.route)) {
        return true;
      }
      if (route.popDisposition == RoutePopDisposition.doNotPop) {
        protectedEditor = true;
        return true;
      }
      return false;
    });
    if (protectedEditor) {
      showAppNotice(context, '内容已保留在聊天草稿，完成当前编辑后可返回聊天');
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
    // 与列表打开的任务工作区同宽，执行/报告/记录子页面继承。
    maxWidth: AppLayout.formMaxWidth,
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
