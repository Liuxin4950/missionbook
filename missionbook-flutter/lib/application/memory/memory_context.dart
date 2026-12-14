import 'dart:convert';

import '../missions/mission_service.dart';
import '../../domain/repositories/repositories.dart';

/// 本轮注入的记忆与原因；供后续用户控制面展示，不参与事实判断。
class MemoryContextResult {
  const MemoryContextResult(
    this.text,
    this.injected, {
    this.revision,
    this.warning,
  });
  final String text;
  final List<Map<String, Object?>> injected;
  final String? revision; // 更正、遗忘及到期版本，用于清理旧回答的模型投影。
  final String? warning; // 可呈现的降级原因，不包含数据库或文件异常正文。
  bool get isEmpty => text.isEmpty;
}

/// 五层数据装配成稳定、目标、话题与观察块：纯读、按 token 预算截断、失败返回空块。
class MemoryContextAssembler {
  MemoryContextAssembler({required this.memory, this.missions});
  final MemoryRepository memory;
  final MissionService? missions;

  static const tokenBudget = 800;
  static const stableTokenBudget = 230;
  static const goalTokenBudget = 150;
  static const topicTokenBudget = 150;
  static const episodeTokenBudget = 100;
  static const procedureTokenBudget = 150;
  static const goalBriefTokenBudget = 100;
  static const candidateLimit = 24;
  static const observationTokenBudget = 90;
  static const entryMaxRunes = 160;
  static const briefMissionLimit = 8;
  static const readWarning = '本轮记忆暂时无法读取，回答可能缺少已保存的个人信息。下次发送时会重试。';

  Future<MemoryContextResult> assemble({String? goalId, String? topic}) async {
    try {
      final revision = await memory.contextRevision();
      final keyword = topic?.trim() ?? '';
      final scope = goalId ?? '';
      final identities = await _candidates(
        layer: 'identity',
        certainty: 'stated',
        limit: 12,
      );
      final semantics = await _candidates(
        layer: 'semantic',
        certainty: 'stated',
      );
      final goalItems = goalId == null
          ? const <Map<String, Object?>>[]
          : await _candidates(goalId: goalId);
      final observationItems = await _candidates(
        goalId: scope,
        certainty: 'unverified',
      );
      // 交错供给，避免身份候选长期占满稳定预算、语义事实再次饿死。
      final items = <Map<String, Object?>>[
        for (
          var index = 0;
          index < identities.length || index < semantics.length;
          index++
        ) ...[
          if (index < identities.length) identities[index],
          if (index < semantics.length) semantics[index],
        ],
      ];
      final used = <String>{};
      final injected = <Map<String, Object?>>[];
      final blocks = <String, Object?>{};
      // 预留省略标记，按未取整权重累计，避免每次都编码整个上下文。
      var remaining = tokenBudget * 10 - _weight('{"omitted":true}');
      var omitted = false;
      bool reserve(String block, bool first, int weight) {
        final extra = weight + _weight(first ? ',"$block":[]' : ',');
        if (extra > remaining) return false;
        remaining -= extra;
        return true;
      }

      bool inScope(Map<String, Object?> item) =>
          item['goal_id'] == null ||
          (goalId != null && item['goal_id'] == goalId);

      void fill(
        Iterable<Map<String, Object?>> candidates,
        int budget,
        String block,
        String reason,
      ) {
        final out = <Map<String, Object?>>[];
        var spent = 0;
        for (final item in candidates) {
          if (!inScope(item) || used.contains(item['id'])) continue;
          final entry = _entry(item);
          final weight = _weight(jsonEncode(entry));
          final cost = (weight + 9) ~/ 10 + 1;
          if (spent + cost > budget || !reserve(block, out.isEmpty, weight)) {
            omitted = true;
            continue;
          }
          spent += cost;
          used.add(item['id'] as String);
          out.add(entry);
          blocks[block] = out;
          injected.add({
            'id': item['id'],
            'layer': item['layer'],
            'certainty': item['certainty'],
            'block': block,
            'reason': reason,
          });
        }
      }

      bool confirmed(Map<String, Object?> item) =>
          item['certainty'] == 'stated' && item['layer'] != 'observation';
      final episodes = await memory.memoryEpisodes(
        goalId: scope,
        search: keyword,
      );
      final procedures = await memory.memoryProcedures(
        goalId: scope,
        search: keyword,
      );
      final topicItems = keyword.isEmpty
          ? const <Map<String, Object?>>[]
          : await _candidates(goalId: scope, search: keyword);
      // 话题优先，补齐派生字段后再按编号去重。
      if (topicItems.isNotEmpty) {
        final derived = {
          for (final item in episodes.followedBy(procedures)) item['id']: item,
        };
        fill(
          topicItems
              .where(confirmed)
              .map((item) => derived[item['id']] ?? item),
          topicTokenBudget,
          'topic',
          'topic_match',
        );
      }
      fill(
        items.where(
          (item) =>
              item['goal_id'] == null &&
              confirmed(item) &&
              (item['layer'] == 'identity' || item['layer'] == 'semantic'),
        ),
        stableTokenBudget,
        'stable',
        'stable_core',
      );
      if (goalId != null) {
        fill(
          goalItems.where(
            (item) =>
                confirmed(item) &&
                item['goal_id'] == goalId &&
                item['layer'] != 'procedural' &&
                item['layer'] != 'episodic',
          ),
          goalTokenBudget,
          'goal',
          'goal_scope',
        );
      }
      fill(
        episodes.where(confirmed),
        episodeTokenBudget,
        'episode',
        'episode_summary',
      );
      fill(
        procedures.where(confirmed),
        procedureTokenBudget,
        'procedure',
        'procedure_steps',
      );
      fill(
        [
          ...observationItems,
          ...items,
          ...goalItems,
          ...topicItems,
          ...episodes,
          ...procedures,
        ].where(
          (item) =>
              item['certainty'] != 'stated' || item['layer'] == 'observation',
        ),
        observationTokenBudget,
        'unverified',
        'unverified_observation',
      );
      if (goalId != null) {
        final brief = <Map<String, Object?>>[];
        var available = goalBriefTokenBudget * 10 - _weight('[]');
        for (final entry in await _brief(goalId)) {
          if (brief.length >= briefMissionLimit) {
            omitted = true;
            break;
          }
          final weight = _weight(jsonEncode(entry));
          final cost = weight + (brief.isEmpty ? 0 : _weight(','));
          if (cost > available ||
              !reserve('goalBrief', brief.isEmpty, weight)) {
            omitted = true;
            continue;
          }
          available -= cost;
          brief.add(entry);
        }
        if (brief.isNotEmpty) blocks['goalBrief'] = brief;
      }
      if (revision != await memory.contextRevision()) {
        return const MemoryContextResult('', [], warning: readWarning);
      }
      if (blocks.isEmpty && !omitted) {
        return MemoryContextResult('', const [], revision: revision);
      }
      if (omitted) blocks['omitted'] = true;
      return MemoryContextResult(
        jsonEncode(blocks),
        injected,
        revision: revision,
      );
    } catch (_) {
      return const MemoryContextResult('', [], warning: readWarning);
    }
  }

  // 空目标只取全局候选，装配阶段不加载来源正文。
  Future<List<Map<String, Object?>>> _candidates({
    String goalId = '',
    String? layer,
    String? certainty,
    String? search,
    int limit = candidateLimit,
  }) async {
    final page = await memory.queryMemory(
      goalId: goalId,
      layer: layer,
      certainty: certainty,
      search: search,
      limit: limit,
      candidateLimit: limit,
      includeSourceText: false,
    );
    return (page['items'] as List).cast<Map<String, Object?>>();
  }

  /// 目标 brief 只读任务事实；findForGoal 不触发材料截止补算或其他写入。
  Future<List<Map<String, Object?>>> _brief(String goalId) async {
    final service = missions;
    if (service == null) return const [];
    try {
      final details = await service.reader.findForGoal(goalId);
      return [
        for (final detail in details)
          {
            'id': detail.mission.id,
            'title': detail.mission.title,
            'phase': detail.phase.name,
            'scheduledDate': detail.schedule.scheduledDate,
            'plannedMinutes': detail.schedule.plannedDurationMinutes,
          },
      ];
    } catch (_) {
      return const [];
    }
  }

  static Map<String, Object?> _entry(Map<String, Object?> item) {
    final content = item['content'] as String;
    final runes = content.runes.take(entryMaxRunes + 1).toList();
    final truncated = runes.length > entryMaxRunes;
    return {
      'id': item['id'],
      'layer': item['layer'],
      'topic': item['topic_name'],
      'content': truncated
          ? '${String.fromCharCodes(runes.take(entryMaxRunes))}…'
          : content,
      'certainty': item['certainty'],
      if (item['steps_json'] != null)
        'steps': jsonDecode(item['steps_json'] as String),
      if (item['trigger_context'] != null) 'trigger': item['trigger_context'],
      if (item['importance'] != 50) 'importance': item['importance'],
      if (item['goal_id'] != null) 'goalId': item['goal_id'],
      if (item['expires_at'] != null) 'expiresAt': item['expires_at'],
      if (item['user_edited'] == 1) 'userEdited': true,
      if (truncated) 'truncated': true,
    };
  }

  /// 与装配预算一致的加权估算，包含 JSON 结构、中文及非 BMP 字符。
  static int estimateTokens(String value) => (_weight(value) + 9) ~/ 10;

  static int _weight(String value) {
    var weight = 0;
    for (final rune in value.runes) {
      weight += rune < 128
          ? 4
          : rune >= 0x3400 && rune <= 0x9fff
          ? 8
          : rune > 0xffff
          ? 30
          : 15;
    }
    return weight;
  }
}
