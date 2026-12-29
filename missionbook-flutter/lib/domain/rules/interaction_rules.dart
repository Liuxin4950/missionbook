import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:timezone/timezone.dart' as tz;

import '../entities/interaction_entities.dart';
import '../entities/mission_entities.dart';
import '../entities/proactive_inbox.dart';
import 'mission_misc_rules.dart';

const interactionBlockInfo = 'missionbook-interaction';
const interactionAnswerPrefix = '[missionbook-answer]';
const interactionAnswerSuffix = '[/missionbook-answer]';
const _maxQuestionLength = 500;
const _maxOptions = 6;
const _maxOptionLabelLength = 80;
const _maxOptionDescriptionLength = 160;
const _maxTextAnswerLength = 2000;

const _kindCodes = <InteractionKind, String>{
  InteractionKind.singleChoice: 'single_choice',
  InteractionKind.quickReplies: 'quick_replies',
  InteractionKind.multiChoice: 'multi_choice',
  InteractionKind.dateTime: 'date_time',
  InteractionKind.duration: 'duration',
  InteractionKind.confirm: 'confirm',
  InteractionKind.scheduleProposal: 'schedule_proposal',
};

String interactionKindCode(InteractionKind kind) => _kindCodes[kind]!;

String _digest(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString().substring(0, 16);

String _requestVersion({
  required InteractionKind kind,
  required String question,
  required List<InteractionOption> options,
  required String? recommendedOptionId,
  required bool allowFreeText,
  required String timeZone,
  required int minMinutes,
  required int maxMinutes,
  required int? suggestedMinutes,
  required String? suggestedDate,
  required String? suggestedTime,
  required InteractionProposalRef? proposal,
  required InteractionScheduleLink? scheduleLink,
}) => _digest({
  'kind': interactionKindCode(kind),
  'question': question,
  'options': [for (final option in options) option.toJson()],
  'recommendedOptionId': recommendedOptionId,
  'allowFreeText': allowFreeText,
  'timeZone': timeZone,
  'minMinutes': minMinutes,
  'maxMinutes': maxMinutes,
  'suggestedMinutes': suggestedMinutes,
  'suggestedDate': suggestedDate,
  'suggestedTime': suggestedTime,
  'proposal': proposal?.toJson(),
  'scheduleLink': scheduleLink?.toJson(),
});

String _hostInteractionId(String sessionId, String messageId, int blockIndex) =>
    'chat:$sessionId:$messageId:$blockIndex';

/// 解析助手正文中的完整交互代码块；只有闭合且合法的块才产生可执行请求。
ParsedInteractionMessage parseAssistantInteractions({
  required String sessionId,
  required String messageId,
  required String text,
  required bool hostAuthored,
  bool inferSimpleQuestion = false,
}) {
  final lines = text.split('\n');
  final kept = <String>[];
  final requests = <InteractionRequest>[];
  String? fenceInfo;
  int? fenceStart;
  var blockIndex = 0;
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (fenceStart == null) {
      final open = RegExp(r'^```([A-Za-z0-9_-]*)\s*$').firstMatch(line);
      if (open != null) {
        fenceStart = index;
        fenceInfo = open.group(1);
      } else {
        kept.add(line);
      }
      continue;
    }
    if (RegExp(r'^```\s*$').hasMatch(line)) {
      final raw = lines.sublist(fenceStart, index + 1);
      if (fenceInfo == interactionBlockInfo) {
        final body = lines.sublist(fenceStart + 1, index).join('\n');
        final request = _tryParseBlock(
          body,
          hostAuthored: hostAuthored,
          requestId: _hostInteractionId(sessionId, messageId, blockIndex),
        );
        if (request != null) {
          requests.add(request);
          blockIndex++;
        } else {
          kept.addAll(raw);
        }
      } else {
        kept.addAll(raw);
      }
      fenceStart = null;
      fenceInfo = null;
    } else if (fenceInfo != interactionBlockInfo) {
      kept.add(line);
    }
  }
  if (fenceStart != null) {
    // 未闭合的流式片段或半包不能产生按钮，原文保留。
    kept.addAll(lines.sublist(fenceStart));
  }
  if (inferSimpleQuestion && !hostAuthored && requests.isEmpty) {
    final fallback = _simpleIdentityQuestion(
      text,
      requestId: _hostInteractionId(sessionId, messageId, 0),
    );
    if (fallback != null) requests.add(fallback);
  }
  return ParsedInteractionMessage(
    requests: List.unmodifiable(requests),
    displayText: kept.join('\n').trim(),
  );
}

/// 只为单个直接身份提问补充“是/不是”，不从代码、引用或多个问题推测答案。
InteractionRequest? _simpleIdentityQuestion(
  String text, {
  required String requestId,
}) {
  if (text.contains('`') || RegExp(r'[？?]').allMatches(text).length != 1) {
    return null;
  }
  final pattern = RegExp(
    r'(^|[：:，,。！!\s*])((?:你|您)是([\u4e00-\u9fffA-Za-z0-9]{1,20})吗[？?])',
  );
  final candidates = <String>[];
  for (final line in text.split('\n')) {
    if (line.trimLeft().startsWith('>')) continue;
    for (final match in pattern.allMatches(line)) {
      final subject = match.group(3)!;
      if (subject.startsWith('不') || subject.startsWith('没')) continue;
      final prefix = line.substring(0, match.start + match.group(1)!.length);
      if ('“'.allMatches(prefix).length != '”'.allMatches(prefix).length ||
          '「'.allMatches(prefix).length != '」'.allMatches(prefix).length ||
          '"'.allMatches(prefix).length.isOdd) {
        continue;
      }
      candidates.add(match.group(2)!);
    }
  }
  if (candidates.length != 1) return null;
  return _parseRequest(
    {
      'kind': 'quick_replies',
      'question': candidates.single,
      'options': [
        {'label': '是'},
        {'label': '不是'},
      ],
      'allowFreeText': true,
    },
    hostAuthored: false,
    requestId: requestId,
  );
}

InteractionRequest? _tryParseBlock(
  String body, {
  required bool hostAuthored,
  required String requestId,
}) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    return _parseRequest(
      Map<String, Object?>.from(decoded),
      hostAuthored: hostAuthored,
      requestId: requestId,
    );
  } on Object {
    return null;
  }
}

InteractionRequest _parseRequest(
  Map<String, Object?> data, {
  required bool hostAuthored,
  required String requestId,
}) {
  const allowed = {
    'kind',
    'question',
    'options',
    'allowFreeText',
    'timeZone',
    'minMinutes',
    'maxMinutes',
    'suggestedMinutes',
    'suggestedDate',
    'suggestedTime',
    'proposal',
    'scheduleLink',
  };
  if (data.keys.any((key) => !allowed.contains(key))) {
    throw const FormatException('交互请求包含不允许的字段');
  }
  final kindCode = data['kind'];
  final kind = _kindCodes.entries
      .where((entry) => entry.value == kindCode)
      .firstOrNull
      ?.key;
  if (kind == null) throw const FormatException('未知交互类型');
  if (!hostAuthored &&
      (kind == InteractionKind.confirm ||
          kind == InteractionKind.scheduleProposal)) {
    throw const FormatException('确认与排期提案只能由宿主发起');
  }
  final rawQuestion = data['question'];
  if (rawQuestion is! String) throw const FormatException('缺少问题');
  final question = rawQuestion.trim();
  if (question.isEmpty || question.runes.length > _maxQuestionLength) {
    throw const FormatException('问题长度不合法');
  }
  if (RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(question)) {
    throw const FormatException('问题包含控制字符');
  }
  final allowFreeText = data['allowFreeText'] == null
      ? false
      : data['allowFreeText'] is bool
      ? data['allowFreeText'] as bool
      : throw const FormatException('allowFreeText 必须是布尔值');

  final rawOptions = data['options'];
  final options = <InteractionOption>[];
  if (rawOptions != null) {
    if (rawOptions is! List) throw const FormatException('options 必须是列表');
    if (rawOptions.length > _maxOptions) {
      throw const FormatException('选项过多');
    }
    final labels = <String>{};
    final ids = <String>{};
    var recommendedCount = 0;
    for (var index = 0; index < rawOptions.length; index++) {
      final raw = rawOptions[index];
      if (raw is! Map) throw const FormatException('选项格式无效');
      final item = Map<String, Object?>.from(raw);
      final optionAllowed = hostAuthored
          ? const {'id', 'label', 'description', 'recommended'}
          : const {'label', 'description', 'recommended'};
      if (item.keys.any((key) => !optionAllowed.contains(key))) {
        throw const FormatException('选项包含不允许的字段');
      }
      final rawLabel = item['label'];
      if (rawLabel is! String) throw const FormatException('选项缺少文字');
      final label = rawLabel.trim();
      if (label.isEmpty || label.runes.length > _maxOptionLabelLength) {
        throw const FormatException('选项文字长度不合法');
      }
      if (!labels.add(label)) throw const FormatException('选项文字重复');
      final rawDescription = item['description'];
      String? description;
      if (rawDescription != null) {
        if (rawDescription is! String ||
            rawDescription.trim().runes.length > _maxOptionDescriptionLength) {
          throw const FormatException('选项说明不合法');
        }
        final trimmed = rawDescription.trim();
        if (trimmed.isNotEmpty) description = trimmed;
      }
      final rawRecommended = item['recommended'];
      if (rawRecommended != null && rawRecommended is! bool) {
        throw const FormatException('推荐标记必须是布尔值');
      }
      final recommended = rawRecommended == true;
      if (recommended && ++recommendedCount > 1) {
        throw const FormatException('最多只能推荐一个选项');
      }
      final id = hostAuthored && item['id'] != null
          ? item['id']
          : 'opt-${index + 1}';
      if (id is! String ||
          !RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,31}$').hasMatch(id) ||
          !ids.add(id)) {
        throw const FormatException('选项身份无效');
      }
      options.add(
        InteractionOption(
          id: id,
          label: label,
          description: description,
          recommended: recommended,
        ),
      );
    }
  }
  String? recommendedOptionId;
  for (final option in options) {
    if (option.recommended) recommendedOptionId = option.id;
  }

  InteractionProposalRef? proposal;
  if (data['proposal'] != null) {
    if (!hostAuthored) throw const FormatException('模型不能提供排期提案引用');
    final raw = data['proposal'];
    if (raw is! Map) throw const FormatException('提案引用格式无效');
    final map = Map<String, Object?>.from(raw);
    const proposalKeys = {
      'operationId',
      'fingerprint',
      'missionId',
      'scheduleRevisionId',
      'previewBasis',
      'summary',
      'sourceId',
    };
    if (map.keys.any((key) => !proposalKeys.contains(key))) {
      throw const FormatException('提案引用包含不允许字段');
    }
    String requiredString(String key) {
      final value = map[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('提案引用缺少 $key');
      }
      return value.trim();
    }

    String? optionalString(String key) {
      final value = map[key];
      if (value == null) return null;
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('提案引用 $key 无效');
      }
      return value.trim();
    }

    proposal = InteractionProposalRef(
      operationId: requiredString('operationId'),
      fingerprint: requiredString('fingerprint'),
      missionId: optionalString('missionId'),
      scheduleRevisionId: optionalString('scheduleRevisionId'),
      previewBasis: optionalString('previewBasis'),
      summary: optionalString('summary'),
      sourceId: optionalString('sourceId'),
    );
  }
  InteractionScheduleLink? scheduleLink;
  if (data['scheduleLink'] != null) {
    if (!hostAuthored) throw const FormatException('模型不能提供排期关联');
    final raw = data['scheduleLink'];
    if (raw is! Map) throw const FormatException('排期关联格式无效');
    final map = Map<String, Object?>.from(raw);
    const linkKeys = {'missionId', 'scheduleRevisionId', 'previewBasis'};
    if (map.keys.any((key) => !linkKeys.contains(key))) {
      throw const FormatException('排期关联包含不允许字段');
    }
    String? optionalString(String key) {
      final value = map[key];
      if (value == null) return null;
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('排期关联 $key 无效');
      }
      return value.trim();
    }

    final missionId = map['missionId'];
    if (missionId is! String || missionId.trim().isEmpty) {
      throw const FormatException('排期关联缺少任务编号');
    }
    scheduleLink = InteractionScheduleLink(
      missionId: missionId.trim(),
      scheduleRevisionId: optionalString('scheduleRevisionId'),
      previewBasis: optionalString('previewBasis'),
    );
  }

  var timeZone = defaultScheduleTimeZone;
  if (data['timeZone'] != null) {
    final raw = data['timeZone'];
    if (raw is! String || raw.trim().isEmpty) {
      throw const FormatException('时区无效');
    }
    try {
      tz.getLocation(raw);
    } on tz.LocationNotFoundException {
      throw const FormatException('时区无效');
    }
    timeZone = raw;
  }

  var minMinutes = 1;
  var maxMinutes = maxPlannedDurationMinutes;
  int? suggestedMinutes;
  String? suggestedDate;
  String? suggestedTime;
  if (kind == InteractionKind.duration) {
    for (final pair in [
      ('minMinutes', minMinutes),
      ('maxMinutes', maxMinutes),
    ]) {
      final raw = data[pair.$1];
      if (raw != null) {
        if (raw is! int) throw const FormatException('时长范围必须是整数');
        if (pair.$1 == 'minMinutes') minMinutes = raw;
        if (pair.$1 == 'maxMinutes') maxMinutes = raw;
      }
    }
    if (minMinutes < 1 ||
        maxMinutes > maxPlannedDurationMinutes ||
        minMinutes > maxMinutes) {
      throw const FormatException('时长范围不合法');
    }
    final rawSuggested = data['suggestedMinutes'];
    if (rawSuggested != null) {
      if (rawSuggested is! int ||
          rawSuggested < minMinutes ||
          rawSuggested > maxMinutes) {
        throw const FormatException('建议时长不在范围内');
      }
      suggestedMinutes = rawSuggested;
    }
  } else if (data['minMinutes'] != null ||
      data['maxMinutes'] != null ||
      data['suggestedMinutes'] != null) {
    throw const FormatException('当前交互不适用时长配置');
  }

  if (kind == InteractionKind.dateTime) {
    final rawDate = data['suggestedDate'];
    if (rawDate != null) {
      if (rawDate is! String) throw const FormatException('建议日期无效');
      validateScheduledDate(rawDate);
      suggestedDate = rawDate;
    }
    final rawTime = data['suggestedTime'];
    if (rawTime != null) {
      if (rawTime is! String ||
          !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(rawTime)) {
        throw const FormatException('建议时间无效');
      }
      suggestedTime = rawTime;
    }
    if (suggestedDate != null && suggestedTime != null) {
      missionInstant(
        timeZone,
        validateScheduledDate(suggestedDate),
        (
          hour: suggestedTime.substring(0, 2),
          minute: suggestedTime.substring(3),
        ),
        null,
        '建议时间',
      );
    }
  } else if (data['suggestedDate'] != null || data['suggestedTime'] != null) {
    throw const FormatException('当前交互不适用日期时间建议');
  }

  if (kind == InteractionKind.singleChoice ||
      kind == InteractionKind.multiChoice) {
    if (options.length < 2) throw const FormatException('选择题至少需要两个选项');
  } else if (kind == InteractionKind.confirm ||
      kind == InteractionKind.scheduleProposal) {
    if (proposal == null) throw const FormatException('确认请求缺少已准备提案');
    if (kind == InteractionKind.confirm && options.isEmpty) {
      throw const FormatException('确认请求缺少选项');
    }
  } else if (kind == InteractionKind.quickReplies) {
    if (options.isEmpty) throw const FormatException('快捷回答缺少选项');
  } else if (options.isNotEmpty) {
    throw const FormatException('当前交互不接受选项');
  }

  final version = _requestVersion(
    kind: kind,
    question: question,
    options: List.unmodifiable(options),
    recommendedOptionId: recommendedOptionId,
    allowFreeText: allowFreeText,
    timeZone: timeZone,
    minMinutes: minMinutes,
    maxMinutes: maxMinutes,
    suggestedMinutes: suggestedMinutes,
    suggestedDate: suggestedDate,
    suggestedTime: suggestedTime,
    proposal: proposal,
    scheduleLink: scheduleLink,
  );
  return InteractionRequest(
    id: requestId,
    version: version,
    kind: kind,
    question: question,
    options: List.unmodifiable(options),
    recommendedOptionId: recommendedOptionId,
    allowFreeText: allowFreeText,
    timeZone: timeZone,
    minMinutes: minMinutes,
    maxMinutes: maxMinutes,
    suggestedMinutes: suggestedMinutes,
    suggestedDate: suggestedDate,
    suggestedTime: suggestedTime,
    proposal: proposal,
    scheduleLink: scheduleLink,
  );
}

/// 宿主写出交互代码块；模型提示中也复用同一结构说明。
String encodeInteractionBlock(InteractionRequest request, {bool host = true}) {
  final payload = <String, Object?>{
    'kind': interactionKindCode(request.kind),
    'question': request.question,
    if (request.options.isNotEmpty)
      'options': [
        for (var index = 0; index < request.options.length; index++)
          {
            if (host || request.options[index].id != 'opt-${index + 1}')
              'id': request.options[index].id,
            'label': request.options[index].label,
            if (request.options[index].description != null)
              'description': request.options[index].description,
            if (request.options[index].recommended) 'recommended': true,
          },
      ],
    if (request.allowFreeText) 'allowFreeText': true,
    if (request.kind == InteractionKind.dateTime) ...{
      'timeZone': request.timeZone,
      if (request.suggestedDate != null) 'suggestedDate': request.suggestedDate,
      if (request.suggestedTime != null) 'suggestedTime': request.suggestedTime,
    },
    if (request.kind == InteractionKind.duration) ...{
      'minMinutes': request.minMinutes,
      'maxMinutes': request.maxMinutes,
      if (request.suggestedMinutes != null)
        'suggestedMinutes': request.suggestedMinutes,
    },
    if (request.proposal != null) 'proposal': request.proposal!.toJson(),
    if (request.scheduleLink != null)
      'scheduleLink': request.scheduleLink!.toJson(),
  };
  return '```$interactionBlockInfo\n${jsonEncode(payload)}\n```';
}

/// 主动待办到类型化请求的投影；同一条目内容变化时版本随之变化。
InteractionRequest proactiveInteractionRequest(
  ProactiveInboxItem item, {
  String? draftPlanJsonOverride,
}) {
  final replies = item.quickReplies;
  final draftJson = draftPlanJsonOverride ?? item.draftPlanJson ?? '';
  final autoApplied = item.plan?['autoApplied'] == true;
  final hasDraft = draftJson.trim().isNotEmpty && !autoApplied;
  final kind = autoApplied
      ? InteractionKind.quickReplies
      : hasDraft
      ? InteractionKind.scheduleProposal
      : InteractionKind.quickReplies;
  final options = <InteractionOption>[];
  if (autoApplied) {
    options.add(
      InteractionOption(
        id: 'undo',
        label: replies.isNotEmpty ? replies.first : '撤销本次调整',
      ),
    );
  } else {
    for (var index = 0; index < replies.length; index++) {
      options.add(
        InteractionOption(id: 'opt-${index + 1}', label: replies[index]),
      );
    }
    if (hasDraft) {
      options.add(const InteractionOption(id: 'apply', label: '一键应用'));
    }
    options.add(const InteractionOption(id: 'dismiss', label: '忽略本次'));
  }
  final question = (item.question?.trim().isNotEmpty ?? false)
      ? item.question!.trim()
      : switch (item.kind) {
          ProactiveInboxKind.review => '任务复盘已完成，查看复盘与下一步建议',
          ProactiveInboxKind.recover => '上次记录信息不足，查看如何补全',
          ProactiveInboxKind.plan => '有新的计划建议，查看并确认',
          ProactiveInboxKind.checkIn => '目标需要跟进，查看下一步建议',
        };
  final version = _digest({
    'kind': interactionKindCode(kind),
    'question': question,
    'options': [for (final option in options) option.toJson()],
    'missionId': item.missionId,
    'goalId': item.goalId,
    'kindName': item.kind.name,
    'analysisVersion': item.analysisVersion,
    'quickReplies': replies,
    'draftPlanJson': draftJson,
  });
  final proposal = hasDraft && !autoApplied
      ? InteractionProposalRef(
          operationId: 'proactive:${item.id}:$version',
          fingerprint: version,
          missionId: (item.missionId == null || item.missionId!.isEmpty)
              ? null
              : item.missionId,
          previewBasis: version,
          sourceId: item.id,
        )
      : null;
  return InteractionRequest(
    id: 'proactive:${item.id}',
    version: version,
    kind: kind,
    question: question,
    options: List.unmodifiable(options),
    allowFreeText: !autoApplied,
    proposal: proposal,
    scheduleLink: (item.missionId?.trim().isEmpty ?? true)
        ? null
        : InteractionScheduleLink(missionId: item.missionId!),
  );
}

String encodeInteractionAnswer(
  InteractionRequest request,
  InteractionAnswer answer,
) {
  final normalized = _normalizeAnswer(request, answer);
  final label = formatInteractionAnswerValue(request, normalized);
  final enriched = InteractionAnswer(
    requestId: normalized.requestId,
    version: normalized.version,
    optionIds: normalized.optionIds,
    input: normalized.input,
    selectedLabel: label,
    questionContext: request.question,
  );
  // Base64url prevents user text from forging the closing marker. JSON alone
  // does not escape a literal `[/missionbook-answer]` inside a string.
  final envelope = base64Url.encode(
    utf8.encode(jsonEncode(enriched.toJson())),
  );
  // 可见用户消息只保留用户的真实选择或补充输入，不再把 AI 原问题假设拼入用户陈述。
  return '$interactionAnswerPrefix$envelope$interactionAnswerSuffix\n$label';
}

InteractionAnswer _normalizeAnswer(
  InteractionRequest request,
  InteractionAnswer answer,
) {
  if (request.kind == InteractionKind.multiChoice) {
    final order = {
      for (var index = 0; index < request.options.length; index++)
        request.options[index].id: index,
    };
    final ids = [...answer.optionIds]
      ..sort((a, b) => (order[a] ?? 1 << 30).compareTo(order[b] ?? 1 << 30));
    return InteractionAnswer(
      requestId: answer.requestId,
      version: answer.version,
      optionIds: List.unmodifiable(ids),
      input: answer.input,
    );
  }
  return answer;
}

String formatInteractionAnswerValue(
  InteractionRequest request,
  InteractionAnswer answer,
) {
  if (answer.input != null) {
    return switch (answer.input!) {
      InteractionDateInput(:final date, :final time, :final timeZone) =>
        '$date $time（$timeZone）',
      InteractionDurationInput(:final minutes) => '$minutes 分钟',
      InteractionTextInput(:final text) => text,
    };
  }
  final labels = <String>[];
  for (final id in answer.optionIds) {
    final option = request.optionById(id);
    if (option != null) labels.add(option.label);
  }
  return labels.join('、');
}

InteractionAnswer? parseInteractionAnswer(String text) {
  final start = text.indexOf(interactionAnswerPrefix);
  if (start < 0) return null;
  final bodyStart = start + interactionAnswerPrefix.length;
  final end = text.indexOf(interactionAnswerSuffix, bodyStart);
  if (end < 0 || end - bodyStart > 16000) return null;
  try {
    final envelope = text.substring(bodyStart, end);
    Object? decoded;
    try {
      // Continue to read the initial JSON envelope format from sessions made
      // during development, while all newly written answers use base64url.
      decoded = jsonDecode(envelope);
    } on FormatException {
      decoded = jsonDecode(utf8.decode(base64Url.decode(envelope)));
    }
    if (decoded is! Map) return null;
    final map = Map<String, Object?>.from(decoded);
    final requestId = map['requestId'];
    final version = map['version'];
    if (requestId is! String ||
        requestId.trim().isEmpty ||
        requestId.length > 256 ||
        version is! String ||
        version.trim().isEmpty ||
        version.length > 128 ||
        map.keys.any(
          (key) => !const {
            'requestId',
            'version',
            'optionIds',
            'input',
            'selectedLabel',
            'questionContext',
          }.contains(key),
        )) {
      return null;
    }
    final rawIds = map['optionIds'];
    final optionIds = <String>[];
    if (rawIds != null) {
      if (rawIds is! List) return null;
      if (rawIds.length > _maxOptions) return null;
      for (final value in rawIds) {
        if (value is! String || value.trim().isEmpty || value.length > 32) {
          return null;
        }
        optionIds.add(value);
      }
    }
    InteractionInput? input;
    final rawInput = map['input'];
    if (rawInput != null) {
      if (rawInput is! Map) return null;
      final data = Map<String, Object?>.from(rawInput);
      input = switch (data['type']) {
        'dateTime'
            when data['date'] is String &&
                data['time'] is String &&
                data['timeZone'] is String &&
                data.keys.toSet().difference(const {
                  'type',
                  'date',
                  'time',
                  'timeZone',
                }).isEmpty =>
          InteractionDateInput(
            date: data['date'] as String,
            time: data['time'] as String,
            timeZone: data['timeZone'] as String,
          ),
        'duration'
            when data['minutes'] is int &&
                data.keys.toSet().difference(const {
                  'type',
                  'minutes',
                }).isEmpty =>
          InteractionDurationInput(data['minutes'] as int),
        'text'
            when data['text'] is String &&
                data.keys.toSet().difference(const {'type', 'text'}).isEmpty =>
          InteractionTextInput(data['text'] as String),
        _ => null,
      };
      if (input == null) return null;
    }
    final rawSelectedLabel = map['selectedLabel'];
    if (rawSelectedLabel != null &&
        (rawSelectedLabel is! String ||
            rawSelectedLabel.length > _maxTextAnswerLength)) {
      return null;
    }
    final rawQuestionContext = map['questionContext'];
    if (rawQuestionContext != null &&
        (rawQuestionContext is! String ||
            rawQuestionContext.length > _maxQuestionLength)) {
      return null;
    }
    return InteractionAnswer(
      requestId: requestId,
      version: version,
      optionIds: List.unmodifiable(optionIds),
      input: input,
      selectedLabel: rawSelectedLabel as String?,
      questionContext: rawQuestionContext as String?,
    );
  } on Object {
    return null;
  }
}

/// 正文展示前去掉完整合法的交互代码块；残缺或坏块保留为普通文字。
String stripInteractionBlocks(String text, {required bool hostAuthored}) {
  if (!text.contains('```$interactionBlockInfo')) return text;
  return parseAssistantInteractions(
    sessionId: '',
    messageId: '',
    text: text,
    hostAuthored: hostAuthored,
  ).displayText;
}

String stripInteractionAnswerEnvelope(String text) {
  final start = text.indexOf(interactionAnswerPrefix);
  if (start < 0) return text;
  final bodyStart = start + interactionAnswerPrefix.length;
  final end = text.indexOf(interactionAnswerSuffix, bodyStart);
  if (end < 0) return text;
  final rest = text.substring(end + interactionAnswerSuffix.length);
  return rest.startsWith('\n') ? rest.substring(1) : rest.trim();
}

/// 抽取用户的真实陈述文本：若消息为结构化交互回答，只采信用户选中的选项文案或自由输入，
/// 绝不把 AI 原问题中的假设文本当作用户陈述。
String extractUserStatementText(String text) {
  final answer = parseInteractionAnswer(text);
  if (answer != null) {
    final input = answer.input;
    if (input is InteractionTextInput) return input.text.trim();
    if (input is InteractionDateInput) {
      return '${input.date} ${input.time}（${input.timeZone}）';
    }
    if (input is InteractionDurationInput) return '${input.minutes} 分钟';
    if (answer.selectedLabel != null &&
        answer.selectedLabel!.trim().isNotEmpty) {
      return answer.selectedLabel!.trim();
    }
    final stripped = stripInteractionAnswerEnvelope(text).trim();
    final legacyMatch = RegExp(r'^回答「[^」]*」：(.*)$', dotAll: true)
        .firstMatch(stripped);
    return (legacyMatch?.group(1) ?? stripped).trim();
  }
  return text.trim();
}

/// 校验回答是否属于当前请求及版本，取值、数量与类型是否合法。
String? validateInteractionAnswer(
  InteractionRequest request,
  InteractionAnswer answer,
) {
  if (answer.requestId != request.id) return '回答不属于当前问题';
  if (answer.version != request.version) return '问题内容已更新，请重新打开';
  final input = answer.input;
  if (input is InteractionTextInput) {
    if (!request.allowFreeText) return '当前问题不接受自由输入';
    final text = input.text.trim();
    if (text.isEmpty || text.runes.length > _maxTextAnswerLength) {
      return '自由输入内容不能为空且不超过 $_maxTextAnswerLength 字';
    }
    if (answer.optionIds.isNotEmpty) return '自由输入不能同时附选项';
    return null;
  }
  switch (request.kind) {
    case InteractionKind.singleChoice:
    case InteractionKind.quickReplies:
    case InteractionKind.multiChoice:
    case InteractionKind.confirm:
    case InteractionKind.scheduleProposal:
      if (input != null) return '当前问题需要选择选项';
      final ids = answer.optionIds;
      if (ids.isEmpty) return '请选择一个选项';
      if (request.kind != InteractionKind.multiChoice && ids.length != 1) {
        return '只能选择一个选项';
      }
      if (ids.toSet().length != ids.length) return '选项不能重复';
      for (final id in ids) {
        if (request.optionById(id) == null) return '选项已失效，请重新选择';
      }
      if (request.kind == InteractionKind.confirm && request.proposal == null) {
        return '确认操作缺少已准备的提案';
      }
      return null;
    case InteractionKind.dateTime:
      if (answer.optionIds.isNotEmpty) return '日期时间问题不接受选项';
      if (input is! InteractionDateInput) return '请提供日期与时间';
      try {
        validateScheduledDate(input.date);
      } on ArgumentError {
        return '日期无效';
      }
      if (!RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(input.time)) {
        return '时间请使用 HH:mm';
      }
      if (input.timeZone != request.timeZone) return '时区与问题不一致';
      try {
        missionInstant(
          request.timeZone,
          validateScheduledDate(input.date),
          (hour: input.time.substring(0, 2), minute: input.time.substring(3)),
          null,
          '时间',
        );
      } on ArgumentError catch (error) {
        return error.message.toString();
      }
      return null;
    case InteractionKind.duration:
      if (answer.optionIds.isNotEmpty) return '时长问题不接受选项';
      if (input is! InteractionDurationInput) return '请填写时长';
      if (input.minutes < request.minMinutes ||
          input.minutes > request.maxMinutes) {
        return '时长需在 ${request.minMinutes}–${request.maxMinutes} 分钟之间';
      }
      return null;
  }
}
