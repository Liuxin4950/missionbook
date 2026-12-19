import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/interaction_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/entities/pending_request.dart';
import '../../domain/rules/interaction_rules.dart';
import '../../domain/rules/mission_misc_rules.dart';
import '../missions/mission_service.dart';
import '../notifications/proactive_notifications.dart';
import 'assistant_controller.dart';
import 'pending_request_service.dart';

typedef ScreenUse = ({String id, String appKey, String label, int seconds});

class AssistantSupervision extends ChangeNotifier
    implements PendingRequestAdapter {
  AssistantSupervision(
    this._assistant,
    this._missions, {
    required this.preferences,
    required Future<Map<String, Object?>> Function() loadState,
    required this.saveState,
    required this.executionStart,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    _ready = _restore(loadState);
    _missionChanges = _missions.changes.listen(
      (_) => unawaited(_recheckTask()),
    );
    _lastPersona = _assistant.persona;
    _assistant.addListener(_onAssistantChanged);
    _preferenceChanges = preferences.changes.listen((_) {
      invalidate(clear: true);
    });
  }

  late AssistantPersona _lastPersona;

  void _onAssistantChanged() {
    final current = _assistant.persona;
    if (!_lastPersona.sameBehavior(current)) {
      _lastPersona = current;
      invalidate(clear: true);
    }
  }

  static bool _requiresModelPersonaCheck(AssistantPersona persona) =>
      persona.customMode ||
      persona.customRole != null ||
      persona.role == AssistantRole.reviewer;

  final AssistantController _assistant;
  final MissionService _missions;
  final ProactivePreferencesStore preferences;
  final Future<void> Function(Map<String, Object?>) saveState;
  final Future<DateTime?> Function(String) executionStart;
  final DateTime Function() _now;

  late final Future<void> _ready;
  late final StreamSubscription<void> _missionChanges;
  late final StreamSubscription<void> _preferenceChanges;
  final _history = <String, int>{};
  Future<void> _saved = Future.value();
  CancellationToken? _checking;
  Timer? _expiry;
  _SupervisionQuestion? _question;
  ({String id, DateTime at})? _legacyStart;
  bool _closed = false;

  @override
  String get adapterId => 'app-supervision';

  @override
  Listenable get listenable => this;

  @override
  List<PendingRequest> read() => [
    if (_question case final question?) question.pendingRequest,
  ];

  void invalidate({bool clear = false}) {
    _checking?.cancel();
    if (clear) _setQuestion(null);
  }

  @override
  void dispose() {
    _closed = true;
    _checking?.cancel();
    _expiry?.cancel();
    unawaited(_missionChanges.cancel());
    unawaited(_preferenceChanges.cancel());
    _assistant.removeListener(_onAssistantChanged);
    super.dispose();
  }

  Future<void> _restore(Future<Map<String, Object?>> Function() load) async {
    try {
      final state = await load();
      for (final entry in state.entries) {
        if (entry.value case final int value) _history[entry.key] = value;
      }
    } catch (_) {
      debugPrint('无法读取本机监督记录');
    }
  }

  Future<void> _persist() {
    final cutoff = _now()
        .subtract(const Duration(days: 2))
        .millisecondsSinceEpoch;
    _history.removeWhere((_, value) => value < cutoff);
    final snapshot = Map<String, Object?>.of(_history);
    final write = _saved.then((_) => saveState(snapshot));
    _saved = write.then<void>(
      (_) {},
      onError: (Object e, StackTrace s) {
        debugPrint('无法保存本机监督记录');
      },
    );
    return _saved;
  }

  String _digest(List<Object?> parts) =>
      sha256.convert(utf8.encode(jsonEncode(parts))).toString();

  String _ignoredPrefix(String runId) => 'ignored:$runId:';

  int _ignoredStreak(String runId) {
    final prefix = _ignoredPrefix(runId);
    var streak = 0;
    for (final key in _history.keys) {
      if (!key.startsWith(prefix)) continue;
      final value = int.tryParse(key.substring(prefix.length)) ?? 0;
      if (value > streak) streak = value;
    }
    return streak;
  }

  Future<void> observe(
    ScreenUse sample, {
    required Future<bool> Function() isCurrent,
  }) async {
    final config = preferences.value;
    final now = _now();
    if (_closed ||
        _checking != null ||
        _question != null ||
        !config.supervisionEnabled ||
        config.isQuietAt(now) ||
        config.exemptApps.containsKey(sample.appKey) ||
        sample.seconds < config.supervisionThresholdSeconds) {
      return;
    }
    final token = _checking = CancellationToken();
    try {
      await _ready;
      await _assistant.initialize();
      final persona = _assistant.persona;
      final requireModel = _requiresModelPersonaCheck(persona);
      if (requireModel && !config.supervisionModelEnabled) return;
      final run = await _activeRun(now);
      if (run == null || token.isCancelled || _closed) return;
      final seconds = now
          .difference(run.from)
          .inSeconds
          .clamp(0, sample.seconds);
      if (seconds < config.supervisionThresholdSeconds) return;
      final stamp = now.millisecondsSinceEpoch;
      final app = _digest([run.startId, sample.appKey]);
      final segment = _digest([run.partId, sample.appKey, sample.id]);
      final seen = 'seen:$segment';
      final muted = _history.containsKey('mute:$app');
      final defer = _history['later:$app'];
      final attempt = defer != null && defer <= stamp;
      if (muted || (defer != null && !attempt)) return;
      if (_history.containsKey(seen) && !attempt) return;

      final hourAgo = stamp - const Duration(hours: 1).inMilliseconds;
      final alertPrefix = 'alert:${run.startId}:';
      final hourly = _history.entries
          .where((e) => e.key.startsWith(alertPrefix) && e.value > hourAgo)
          .length;
      if (hourly >= config.supervisionHourlyLimit) return;
      final last = _history['last:${run.startId}'];
      final ignoredStreak = _ignoredStreak(run.startId);
      final cooldownMinutes =
          config.supervisionCooldownMinutes * (1 + ignoredStreak.clamp(0, 3));
      if (!attempt &&
          last != null &&
          stamp - last < Duration(minutes: cooldownMinutes).inMilliseconds) {
        return;
      }

      Future<bool> valid() async {
        if (_closed ||
            token.isCancelled ||
            !persona.sameBehavior(_assistant.persona)) {
          return false;
        }
        final latest = preferences.value;
        if (!latest.supervisionEnabled ||
            latest.isQuietAt(_now()) ||
            latest.exemptApps.containsKey(sample.appKey)) {
          return false;
        }
        if (!await isCurrent() || _closed || token.isCancelled) return false;
        final active = await _activeRun(_now());
        return !_closed && !token.isCancelled && active?.partId == run.partId;
      }

      if (!await valid()) return;
      var question =
          '「${run.title}」正在执行。你已经使用 ${sample.label} 约 ${seconds ~/ 60} 分钟，需要帮忙吗？';
      if (config.supervisionModelEnabled &&
          preferences.value.supervisionModelEnabled &&
          !_assistant.isBusy) {
        final decision = await _assess(run.title, sample, seconds, token);
        if (!await valid()) return;
        if (requireModel &&
            (decision == null || !preferences.value.supervisionModelEnabled)) {
          return;
        }
        // 模型请求期间撤销智能监督授权：丢弃模型结果，回到本地规则。
        if (preferences.value.supervisionModelEnabled) {
          if (decision?.decision == 'silence' ||
              (decision?.decision == 'later' && attempt)) {
            _history[seen] = stamp;
            _history.remove('later:$app');
            await _persist();
            return;
          }
          if (decision?.decision == 'later') {
            _history['later:$app'] =
                stamp + const Duration(minutes: 5).inMilliseconds;
            await _persist();
            return;
          }
          question = decision?.question ?? question;
        }
      } else if (requireModel) {
        return;
      }

      final id = 'supervision:$segment';
      final version = _digest([id, question, stamp]);
      final expiry = now.add(const Duration(minutes: 10));
      final expiresAt = run.until != null && run.until!.isBefore(expiry)
          ? run.until!
          : expiry;
      if (!await valid()) return;
      _history[seen] = stamp;
      _history['alert:${run.startId}:$version'] = stamp;
      _history['last:${run.startId}'] = stamp;
      _history.remove('later:$app');
      _setQuestion(
        _SupervisionQuestion(
          id: id,
          version: version,
          missionId: run.missionId,
          runId: run.startId,
          partId: run.partId,
          appDigest: app,
          appKey: sample.appKey,
          label: sample.label,
          text: question,
          createdAt: now,
          expiresAt: expiresAt,
        ),
      );
      await _persist();
    } finally {
      if (identical(_checking, token)) _checking = null;
    }
  }

  Future<({String decision, String? question})?> _assess(
    String title,
    ScreenUse sample,
    int seconds,
    CancellationToken token,
  ) async {
    try {
      final raw = await _assistant.assessSupervision(
        title: title,
        app: sample.label,
        seconds: seconds,
        cancellation: token,
      );
      final start = raw.indexOf('{');
      final end = raw.lastIndexOf('}');
      final body = start >= 0 && end > start
          ? raw.substring(start, end + 1)
          : raw;
      final data = jsonDecode(body);
      if (data is! Map) return null;
      final decision = data['decision'];
      if (decision == 'silence' || decision == 'later') {
        return (decision: decision as String, question: null);
      }
      final question = data['question'];
      if ((decision == 'ask' || decision == 'help') &&
          question is String &&
          question.trim().isNotEmpty &&
          question.runes.length <= 180 &&
          !question.contains('://')) {
        return (decision: decision as String, question: question.trim());
      }
    } on Object {
      // 网络不可用或输出无效时保留本地问句。
    }
    return null;
  }

  Future<_ActiveExecution?> _activeRun(DateTime now) async {
    final active = await _missions.reader.findActive();
    final item = active
        .where((item) => item.phase == MissionPhase.running)
        .firstOrNull;
    if (item == null) return null;
    final start = item.events
        .where((event) => event.type == ExecutionEventType.start)
        .lastOrNull;
    if (start == null || start.isRetrospective) return null;
    final until = scheduledExecutionEnd(item.schedule, item.events);
    if (until != null && !now.isBefore(until)) return null;
    final segment = item.events
        .where(
          (event) =>
              event.type == ExecutionEventType.start ||
              event.type == ExecutionEventType.resume,
        )
        .last;
    var from = segment.occurredAt;
    if (segment == start && item.schedule.timePolicy == TimePolicy.fixed) {
      final actual = await executionStart(start.id);
      if (actual == null && _legacyStart?.id != start.id) {
        _legacyStart = (id: start.id, at: now);
      }
      from = actual ?? _legacyStart!.at;
    }
    return _ActiveExecution(
      item.mission.id,
      item.mission.title,
      start.id,
      segment.id,
      from,
      until,
    );
  }

  Future<void> _recheckTask() async {
    final current = _question;
    if (current == null || _closed) return;
    try {
      final run = await _activeRun(_now());
      if (!_closed &&
          identical(current, _question) &&
          current.partId != run?.partId) {
        _setQuestion(null);
      }
    } catch (_) {
      if (!_closed && identical(current, _question)) _setQuestion(null);
    }
  }

  void _setQuestion(_SupervisionQuestion? value) {
    if (_closed || identical(_question, value)) return;
    _expiry?.cancel();
    _question = value;
    if (value != null) {
      _expiry = Timer(
        value.expiresAt.difference(_now()),
        () => _setQuestion(null),
      );
    }
    notifyListeners();
  }

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    final question = _question;
    final now = _now();
    const stale = PendingRequestActionResult(
      PendingRequestActionResultStatus.stale,
    );
    if (question == null ||
        request.header.version != question.version ||
        !now.isBefore(question.expiresAt) ||
        question.partId != (await _activeRun(now))?.partId ||
        !identical(question, _question)) {
      return stale;
    }
    final at = now.millisecondsSinceEpoch;
    final option = input?['optionId'];
    if (action == PendingRequestAction.dismiss) {
      final prefix = _ignoredPrefix(question.runId);
      final streak = (_ignoredStreak(question.runId) + 1).clamp(1, 4);
      _history.removeWhere((key, _) => key.startsWith(prefix));
      _history['$prefix$streak'] = at;
    } else if (option == 'later') {
      _history['later:${question.appDigest}'] =
          at + const Duration(minutes: 5).inMilliseconds;
    } else if (option == 'related') {
      _history['mute:${question.appDigest}'] = at;
    } else if (option == 'exempt') {
      await preferences.save(
        preferences.value.copyWith(
          exemptApps: {
            ...preferences.value.exemptApps,
            question.appKey: question.label,
          },
        ),
      );
    } else {
      if (action != PendingRequestAction.answer) {
        return const PendingRequestActionResult(
          PendingRequestActionResultStatus.unsupported,
        );
      }
      if (_assistant.isBusy || _assistant.needsOutcomeResolution) {
        return const PendingRequestActionResult(
          PendingRequestActionResultStatus.retryable,
          message: '助手正在处理上一轮',
        );
      }
      final text = input?['text'];
      final interaction = question.interaction;
      final answer = InteractionAnswer(
        requestId: interaction.id,
        version: interaction.version,
        optionIds: option == 'help' ? const ['help'] : const [],
        input: text is String ? InteractionTextInput(text) : null,
      );
      final error = validateInteractionAnswer(interaction, answer);
      if (error != null) {
        return PendingRequestActionResult(
          PendingRequestActionResultStatus.retryable,
          message: error,
        );
      }
      await _assistant.openMissionReference(question.missionId);
      if (!identical(question, _question) ||
          question.partId != (await _activeRun(_now()))?.partId) {
        return stale;
      }
      final message = UserMessage(
        id: 'answer:${question.version}',
        text: encodeInteractionAnswer(interaction, answer),
      );
      if (!_assistant.transcript.any((item) => item.id == message.id)) {
        await _assistant.sendMessage(message);
      }
      if (!_assistant.transcript.any((item) => item.id == message.id)) {
        return PendingRequestActionResult(
          PendingRequestActionResultStatus.retryable,
          message: _assistant.errorMessage ?? '回答未发送',
        );
      }
      _history.removeWhere(
        (key, _) => key.startsWith(_ignoredPrefix(question.runId)),
      );
    }
    await _persist();
    if (identical(question, _question)) _setQuestion(null);
    return const PendingRequestActionResult(
      PendingRequestActionResultStatus.handled,
    );
  }
}

class _ActiveExecution {
  const _ActiveExecution(
    this.missionId,
    this.title,
    this.startId,
    this.partId,
    this.from,
    this.until,
  );

  final String missionId, title, startId, partId;
  final DateTime from;
  final DateTime? until;
}

class _SupervisionQuestion {
  const _SupervisionQuestion({
    required this.id,
    required this.version,
    required this.missionId,
    required this.runId,
    required this.partId,
    required this.appDigest,
    required this.appKey,
    required this.label,
    required this.text,
    required this.createdAt,
    required this.expiresAt,
  });

  final String id,
      version,
      missionId,
      runId,
      partId,
      appDigest,
      appKey,
      label,
      text;
  final DateTime createdAt, expiresAt;

  InteractionRequest get interaction => InteractionRequest(
    id: id,
    version: version,
    kind: InteractionKind.quickReplies,
    question: text,
    allowFreeText: true,
    options: const [InteractionOption(id: 'help', label: '遇到困难')],
  );

  PendingRequest get pendingRequest => PendingRequest(
    header: PendingRequestHeader(
      id: id,
      version: version,
      kind: PendingRequestKind.proactive,
      source: PendingRequestSource.supervision,
      status: PendingRequestStatus.pending,
      summary: text,
      createdAt: createdAt.millisecondsSinceEpoch,
      expiresAt: expiresAt.millisecondsSinceEpoch,
      target: PendingRequestTarget(missionId: missionId),
      actions: const [
        PendingRequestActionSpec(
          action: PendingRequestAction.answer,
          optionId: 'related',
          label: '与任务有关',
          fromNotification: true,
        ),
        PendingRequestActionSpec(
          action: PendingRequestAction.answer,
          optionId: 'help',
          label: '遇到困难',
          fromNotification: true,
        ),
        PendingRequestActionSpec(
          action: PendingRequestAction.answer,
          actionId: 'answer:text',
          label: '补充情况',
          takesText: true,
          fromNotification: true,
        ),
        PendingRequestActionSpec(
          action: PendingRequestAction.answer,
          optionId: 'later',
          label: '稍后提醒',
        ),
        PendingRequestActionSpec(
          action: PendingRequestAction.answer,
          optionId: 'exempt',
          label: '始终免提醒',
        ),
        PendingRequestActionSpec(
          action: PendingRequestAction.openReview,
          label: '回到任务',
          requiresUi: true,
        ),
        PendingRequestActionSpec(
          action: PendingRequestAction.dismiss,
          label: '忽略本次',
        ),
      ],
    ),
    content: QuestionPendingContent(request: interaction),
  );
}
