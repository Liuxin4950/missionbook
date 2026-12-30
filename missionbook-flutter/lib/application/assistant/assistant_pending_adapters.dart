import 'package:flutter/foundation.dart';

import '../../domain/entities/interaction_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/entities/pending_request.dart';
import '../../domain/entities/proactive_inbox.dart';
import '../../domain/rules/interaction_rules.dart';
import 'assistant_controller.dart';
import 'assistant_schedule.dart';
import 'assistant_tool_router.dart';
import 'pending_request_service.dart';

/// 会话、悬浮窗与待处理中心共用同一组操作与可用性。
List<PendingRequestActionSpec> assistantOperationPendingActions(
  AssistantOperation operation,
) {
  final canonical =
      tryResolveToolCall(operation.toolName, operation.input)?.legacyName ??
      operation.toolName;
  final isPlan = canonical == 'planMissions';
  final canConfirm = operation.canConfirmPlan;
  return [
    PendingRequestActionSpec(
      action: PendingRequestAction.approve,
      label: isPlan ? '保存计划' : '允许执行',
      enabled: !isPlan || canConfirm,
      reason: !isPlan || canConfirm ? null : '计划检查未完成或有冲突',
      fromNotification: !isPlan && !operation.isWrite,
    ),
    const PendingRequestActionSpec(
      action: PendingRequestAction.reject,
      label: '拒绝',
      fromNotification: true,
    ),
    if (isPlan)
      const PendingRequestActionSpec(
        action: PendingRequestAction.edit,
        label: '调整内容',
        requiresUi: true,
      ),
    if (isPlan || operation.planConflicts.isNotEmpty)
      const PendingRequestActionSpec(
        action: PendingRequestAction.openReview,
        label: '查看完整提案',
        requiresUi: true,
      ),
    if (operation.status == AssistantOperationStatus.unknown)
      const PendingRequestActionSpec(
        action: PendingRequestAction.checkOutcome,
        label: '核对结果',
      ),
  ];
}

/// 把等待确认的工具提案（含规划提案）投影为待处理请求。
final class AssistantOperationPendingAdapter implements PendingRequestAdapter {
  AssistantOperationPendingAdapter(this.controller);

  final AssistantController controller;

  @override
  String get adapterId => 'assistant-operation';

  @override
  Listenable get listenable => controller;

  @override
  List<PendingRequest> read() {
    if (!controller.initialized) return const [];
    try {
      final sessionId = controller.currentSessionId;
      final createdAt = DateTime.now().millisecondsSinceEpoch;
      final result = <PendingRequest>[];
      for (final operation in controller.operations) {
        if (operation.status != AssistantOperationStatus.waitingConfirmation &&
            operation.status != AssistantOperationStatus.unknown) {
          continue;
        }
        final isPlan =
            (tryResolveToolCall(
                  operation.toolName,
                  operation.input,
                )?.legacyName ??
                operation.toolName) ==
            'planMissions';
        final itemCount = isPlan
            ? AssistantScheduleService.rows(operation.input).length
            : 0;
        final hasConflicts = operation.planConflicts.isNotEmpty;
        final canConfirm = operation.canConfirmPlan;
        final decisionId = operation.decisionOperationId;
        final inputTitle = operation.input['title'];
        result.add(
          PendingRequest(
            header: PendingRequestHeader(
              id: 'operation:${sessionId ?? ''}:${operation.callId}',
              version: pendingRequestDigest({
                'callId': operation.callId,
                'toolName': operation.toolName,
                'input': operation.input,
                'status': operation.status.name,
              }),
              kind: isPlan
                  ? PendingRequestKind.planReview
                  : PendingRequestKind.operationApproval,
              source: PendingRequestSource.chat,
              status: PendingRequestStatus.pending,
              summary:
                  operation.targetTitle ??
                  (inputTitle is String && inputTitle.trim().isNotEmpty
                      ? inputTitle.trim()
                      : assistantToolActionLabel(
                          operation.toolName,
                          operation.input,
                          isWrite: operation.isWrite,
                        )),
              createdAt: createdAt,
              blockingReason: isPlan && !canConfirm
                  ? (operation.planPreviewError ??
                        (hasConflicts
                            ? operation.planConflicts.first.message
                            : '计划检查尚未完成'))
                  : operation.permissionMessage,

              dedupeKey: isPlan
                  ? (decisionId is String && decisionId.trim().isNotEmpty
                        ? decisionId.trim()
                        : 'plan:${sessionId ?? ''}:${pendingRequestDigest(operation.input['items'])}')
                  : null,
              actions: assistantOperationPendingActions(operation),
              target: PendingRequestTarget(
                sessionId: sessionId,
                operationId: operation.callId,
              ),
            ),
            content: OperationPendingContent(
              operationId: operation.callId,
              toolName: operation.toolName,
              isWrite: operation.isWrite,
              isPlan: isPlan,
              itemCount: itemCount,
              hasConflicts: hasConflicts,
              canConfirm: canConfirm,
              preview: operation.output ?? '',
              permissionReason: operation.permissionMessage,
              sessionId: sessionId,
            ),
          ),
        );
      }
      return result;
    } catch (error) {
      debugPrint('待处理请求读取失败（工具提案）：$error');
      return const [];
    }
  }

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    final target = request.header.target;
    final content = request.content;
    final operationId =
        target?.operationId ??
        (content is OperationPendingContent ? content.operationId : null);
    if (operationId == null) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.unsupported,
      );
    }
    try {
      switch (action) {
        case PendingRequestAction.approve:
          final failure = controller.confirmProposal(operationId);
          return failure == null
              ? const PendingRequestActionResult(
                  PendingRequestActionResultStatus.submitted,
                )
              : PendingRequestActionResult(
                  PendingRequestActionResultStatus.retryable,
                  message: failure,
                );
        case PendingRequestAction.reject:
          controller.cancelProposal(operationId);
          return const PendingRequestActionResult(
            PendingRequestActionResultStatus.handled,
          );
        case PendingRequestAction.checkOutcome:
          await controller.resolveUnknownOutcome(operationId);
          return const PendingRequestActionResult(
            PendingRequestActionResultStatus.handled,
          );
        case PendingRequestAction.openReview:
        case PendingRequestAction.edit:
          return PendingRequestActionResult(
            PendingRequestActionResultStatus.opened,
            target: target ?? PendingRequestTarget(operationId: operationId),
          );
        default:
          return const PendingRequestActionResult(
            PendingRequestActionResultStatus.unsupported,
          );
      }
    } catch (error) {
      debugPrint('待处理请求提交失败（工具提案）：$error');
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: '提交失败，请重试',
      );
    }
  }
}

/// 把主动待办队列中待确认的条目投影为待处理请求。
final class ProactivePendingAdapter implements PendingRequestAdapter {
  ProactivePendingAdapter(this.controller);

  final AssistantController controller;

  @override
  String get adapterId => 'assistant-proactive';

  @override
  Listenable get listenable => controller.proactiveInboxListenable;

  @override
  List<PendingRequest> read() {
    if (!controller.initialized) return const [];
    try {
      final createdAt = DateTime.now().millisecondsSinceEpoch;
      final result = <PendingRequest>[];
      for (final item in controller.proactiveInboxItems) {
        if (item.status != ProactiveInboxStatus.ready &&
            item.status != ProactiveInboxStatus.seen) {
          continue;
        }
        final request = proactiveInteractionRequest(item);
        final plan = item.plan;
        final hasDraft = item.hasPendingDraft;
        final rawItems = plan?['items'];
        final itemCount = rawItems is List ? rawItems.length : 0;
        final rawConflicts = plan?['conflicts'];
        final hasConflicts = rawConflicts is List && rawConflicts.isNotEmpty;
        result.add(
          PendingRequest(
            header: PendingRequestHeader(
              id: 'proactive:${item.id}',
              version: request.version,
              kind: request.kind == InteractionKind.scheduleProposal
                  ? PendingRequestKind.planReview
                  : PendingRequestKind.proactive,
              source: PendingRequestSource.proactive,
              status: PendingRequestStatus.pending,
              summary: request.question,
              createdAt: createdAt,
              expiresAt: item.expiresAt,
              dedupeKey: hasDraft
                  ? 'proactive:${item.id}:${request.version}'
                  : null,
              actions: [
                for (final option in request.options)
                  if (option.id == 'apply' || option.id == 'undo')
                    PendingRequestActionSpec(
                      action: PendingRequestAction.approve,
                      actionId: 'option:${option.id}',
                      optionId: option.id,
                      label: option.label,
                    )
                  else if (option.id != 'dismiss')
                    PendingRequestActionSpec(
                      action: PendingRequestAction.answer,
                      actionId: 'answer:${option.id}',
                      optionId: option.id,
                      label: option.label,
                      fromNotification: true,
                    ),
                if (request.allowFreeText)
                  const PendingRequestActionSpec(
                    action: PendingRequestAction.answer,
                    actionId: 'answer:text',
                    label: '补充情况',
                    takesText: true,
                    fromNotification: true,
                  ),
                const PendingRequestActionSpec(
                  action: PendingRequestAction.openReview,
                  label: '打开关联会话',
                  requiresUi: true,
                ),
                if (request.options.any((option) => option.id == 'dismiss'))
                  const PendingRequestActionSpec(
                    action: PendingRequestAction.dismiss,
                    label: '忽略本次',
                  ),
              ],
              target: PendingRequestTarget(
                inboxId: item.id,
                missionId: item.missionId,
                goalId: item.goalId,
                // 单选项待办的身份可随请求直达，多选项由动作携带。
                eventId: request.options.length == 1
                    ? 'option:${request.options.single.id}'
                    : null,
              ),
            ),
            content: ProactivePendingContent(
              item: item,
              request: request,
              hasDraft: hasDraft,
              itemCount: itemCount,
              hasConflicts: hasConflicts,
            ),
          ),
        );
      }
      return result;
    } catch (error) {
      debugPrint('待处理请求读取失败（主动待办）：$error');
      return const [];
    }
  }

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    final content = request.content;
    if (content is! ProactivePendingContent) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.unsupported,
      );
    }
    if (action != PendingRequestAction.answer &&
        action != PendingRequestAction.approve &&
        action != PendingRequestAction.dismiss) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.unsupported,
      );
    }
    final interaction = content.request;
    final optionIds = action == PendingRequestAction.dismiss
        ? const ['dismiss']
        : _proactiveOptionIds(
            interaction,
            input,
            eventOptionId: _eventOptionId(request),
          );
    final answerInput = action == PendingRequestAction.answer
        ? _interactionInputFrom(input)
        : null;
    if (optionIds.isEmpty && answerInput == null) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: '请选择选项或补充情况',
      );
    }
    try {
      final result = await controller.submitInteractionOption(
        interaction,
        optionIds: answerInput == null ? optionIds : const [],
        input: answerInput,
      );
      return _mapInteractionResult(result);
    } catch (error) {
      debugPrint('待处理请求提交失败（主动待办）：$error');
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: '提交失败，请重试',
      );
    }
  }

  /// 选项身份优先取调用方入参，其次推荐项，单选项请求可直接提交。
  List<String> _proactiveOptionIds(
    InteractionRequest request,
    Map<String, Object?>? input, {
    String? eventOptionId,
  }) {
    final single = input?['optionId'];
    if (single is String && single.trim().isNotEmpty) return [single.trim()];
    final many = input?['optionIds'];
    if (many is List) {
      final ids = [
        for (final value in many)
          if (value is String && value.trim().isNotEmpty) value.trim(),
      ];
      if (ids.isNotEmpty) return ids;
    }
    if (request.options.length == 1) {
      return [eventOptionId ?? request.options.single.id];
    }
    return const [];
  }
}

String? _eventOptionId(PendingRequest request) {
  final eventId = request.header.target?.eventId;
  if (eventId == null || !eventId.startsWith('option:')) return null;
  final id = eventId.substring('option:'.length).trim();
  return id.isEmpty ? null : id;
}

PendingRequestActionResult _mapInteractionResult(InteractionResult result) =>
    switch (result.status) {
      InteractionResultStatus.answered ||
      InteractionResultStatus.submitted ||
      InteractionResultStatus.handled => PendingRequestActionResult(
        PendingRequestActionResultStatus.submitted,
        message: result.message,
      ),
      InteractionResultStatus.stale => PendingRequestActionResult(
        PendingRequestActionResultStatus.stale,
        message: result.message,
      ),
      InteractionResultStatus.pendingVerification ||
      InteractionResultStatus.retryable => PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: result.message,
      ),
    };

/// 把适配器入参还原成类型化回答输入；缺省字段保持为自由文本/选项回答。
InteractionInput? _interactionInputFrom(Map<String, Object?>? input) {
  if (input == null) return null;
  final kind = input['type'];
  if (kind == 'dateTime' || input['date'] != null) {
    final date = input['date'];
    final time = input['time'];
    if (date is! String || time is! String) return null;
    return InteractionDateInput(
      date: date,
      time: time,
      timeZone: input['timeZone'] as String? ?? defaultScheduleTimeZone,
    );
  }
  if (kind == 'duration' || input['minutes'] != null) {
    final minutes = input['minutes'];
    if (minutes is! int) return null;
    return InteractionDurationInput(minutes);
  }
  final text = input['text'];
  if (text is String && text.isNotEmpty) return InteractionTextInput(text);
  return null;
}
