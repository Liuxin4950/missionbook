import 'mission_entities.dart';

/// 交互请求类型；模型只提供问题、候选与推荐，类型和身份由宿主校验生成。
enum InteractionKind {
  singleChoice,
  quickReplies,
  multiChoice,
  dateTime,
  duration,
  confirm,
  scheduleProposal,
}

class InteractionOption {
  const InteractionOption({
    required this.id,
    required this.label,
    this.description,
    this.recommended = false,
  });

  final String id;
  final String label;
  final String? description;
  final bool recommended;

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    if (description != null) 'description': description,
    if (recommended) 'recommended': true,
  };
}

/// 宿主准备的具体排期提案引用；确认写入只能引用它，不能用泛化“同意”授权。
class InteractionProposalRef {
  const InteractionProposalRef({
    required this.operationId,
    required this.fingerprint,
    this.missionId,
    this.scheduleRevisionId,
    this.previewBasis,
    this.summary,
    this.sourceId,
  });

  final String operationId;
  final String fingerprint;
  final String? missionId;
  final String? scheduleRevisionId;
  final String? previewBasis;
  final String? summary;
  final String? sourceId;

  Map<String, Object?> toJson() => {
    'operationId': operationId,
    'fingerprint': fingerprint,
    if (missionId != null) 'missionId': missionId,
    if (scheduleRevisionId != null) 'scheduleRevisionId': scheduleRevisionId,
    if (previewBasis != null) 'previewBasis': previewBasis,
    if (summary != null) 'summary': summary,
    if (sourceId != null) 'sourceId': sourceId,
  };
}

class InteractionScheduleLink {
  const InteractionScheduleLink({
    required this.missionId,
    this.scheduleRevisionId,
    this.previewBasis,
  });

  final String missionId;
  final String? scheduleRevisionId;
  final String? previewBasis;

  Map<String, Object?> toJson() => {
    'missionId': missionId,
    if (scheduleRevisionId != null) 'scheduleRevisionId': scheduleRevisionId,
    if (previewBasis != null) 'previewBasis': previewBasis,
  };
}

class InteractionRequest {
  const InteractionRequest({
    required this.id,
    required this.version,
    required this.kind,
    required this.question,
    this.options = const [],
    this.recommendedOptionId,
    this.allowFreeText = false,
    this.timeZone = defaultScheduleTimeZone,
    this.minMinutes = 1,
    this.maxMinutes = maxPlannedDurationMinutes,
    this.suggestedMinutes,
    this.suggestedDate,
    this.suggestedTime,
    this.proposal,
    this.scheduleLink,
  });

  final String id;
  final String version;
  final InteractionKind kind;
  final String question;
  final List<InteractionOption> options;
  final String? recommendedOptionId;
  final bool allowFreeText;
  final String timeZone;
  final int minMinutes;
  final int maxMinutes;
  final int? suggestedMinutes;
  final String? suggestedDate;
  final String? suggestedTime;
  final InteractionProposalRef? proposal;
  final InteractionScheduleLink? scheduleLink;

  bool get isChoice =>
      kind == InteractionKind.singleChoice ||
      kind == InteractionKind.quickReplies ||
      kind == InteractionKind.multiChoice;
  bool get isConfirm => kind == InteractionKind.confirm;
  bool get isScheduleProposal => kind == InteractionKind.scheduleProposal;
  InteractionOption? optionById(String id) {
    for (final option in options) {
      if (option.id == id) return option;
    }
    return null;
  }
}

sealed class InteractionSource {
  const InteractionSource();
}

final class ChatInteractionSource extends InteractionSource {
  const ChatInteractionSource({
    required this.sessionId,
    required this.messageId,
    required this.blockIndex,
  });

  final String sessionId;
  final String messageId;
  final int blockIndex;
}

final class ProactiveInteractionSource extends InteractionSource {
  const ProactiveInteractionSource(this.inboxId);
  final String inboxId;
}

/// 类型化回答输入；选择类只用 optionIds，其余使用对应输入类型。
sealed class InteractionInput {
  const InteractionInput();
  Map<String, Object?> toJson();
}

final class InteractionDateInput extends InteractionInput {
  const InteractionDateInput({
    required this.date,
    required this.time,
    required this.timeZone,
  });

  final String date;
  final String time;
  final String timeZone;

  @override
  Map<String, Object?> toJson() => {
    'type': 'dateTime',
    'date': date,
    'time': time,
    'timeZone': timeZone,
  };
}

final class InteractionDurationInput extends InteractionInput {
  const InteractionDurationInput(this.minutes);
  final int minutes;

  @override
  Map<String, Object?> toJson() => {'type': 'duration', 'minutes': minutes};
}

final class InteractionTextInput extends InteractionInput {
  const InteractionTextInput(this.text);
  final String text;

  @override
  Map<String, Object?> toJson() => {'type': 'text', 'text': text};
}

class InteractionAnswer {
  const InteractionAnswer({
    required this.requestId,
    required this.version,
    this.optionIds = const [],
    this.input,
    this.selectedLabel,
    this.questionContext,
  });

  final String requestId;
  final String version;
  final List<String> optionIds;
  final InteractionInput? input;

  /// 用户实际选中的选项文案或输入摘要（仅代表用户真实表达，不含 AI 提问假设）。
  final String? selectedLabel;

  /// 原问题上下文，仅供理解回答语境，绝不当作用户陈述。
  final String? questionContext;

  Map<String, Object?> toJson() => {
    'requestId': requestId,
    'version': version,
    if (optionIds.isNotEmpty) 'optionIds': List<String>.from(optionIds),
    if (input != null) 'input': input!.toJson(),
    if (selectedLabel != null && selectedLabel!.trim().isNotEmpty)
      'selectedLabel': selectedLabel!.trim(),
    if (questionContext != null && questionContext!.trim().isNotEmpty)
      'questionContext': questionContext!.trim(),
  };
}

enum InteractionResultStatus {
  answered,
  submitted,
  handled,
  stale,
  pendingVerification,
  retryable,
}

class InteractionResult {
  const InteractionResult(
    this.status, {
    this.requestId,
    this.version,
    this.message,
    this.operationId,
  });

  final InteractionResultStatus status;
  final String? requestId;
  final String? version;
  final String? message;
  final String? operationId;

  bool get isSuccess =>
      status == InteractionResultStatus.answered ||
      status == InteractionResultStatus.submitted ||
      status == InteractionResultStatus.handled;

  InteractionResult copyWith({InteractionResultStatus? status, String? message}) =>
      InteractionResult(
        status ?? this.status,
        requestId: requestId,
        version: version,
        message: message ?? this.message,
        operationId: operationId,
      );
}

enum InteractionState { open, answered, stale }

class AssistantInteractionView {
  const AssistantInteractionView({
    required this.request,
    required this.state,
    required this.source,
    this.answer,
    this.displayText = '',
    this.resultMessage,
  });

  final InteractionRequest request;
  final InteractionState state;
  final InteractionSource source;
  final InteractionAnswer? answer;
  final String displayText;
  final String? resultMessage;
}

class ParsedInteractionMessage {
  const ParsedInteractionMessage({
    required this.requests,
    required this.displayText,
  });

  final List<InteractionRequest> requests;
  final String displayText;
}
