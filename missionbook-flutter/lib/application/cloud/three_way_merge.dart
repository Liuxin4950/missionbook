import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'sync_catalog.dart';
import 'sync_preferences.dart';
import 'sync_snapshot.dart';

/// 冲突选择：保留本机或采用云端。
enum SyncChoiceSide { local, remote }

String wholeChoiceKey(String aggregateId) => jsonEncode(['whole', aggregateId]);

String fieldChoiceKey(
  String aggregateId,
  String table,
  String rowKey,
  String column,
) => jsonEncode(['field', aggregateId, table, rowKey, column]);

const _sessionForkNamespace = '7f1d2b3a-4c5e-4f60-8a9b-0c1d2e3f4a5b';
const _updatedAtColumns = {'updated_at'};
const _ignoredFieldsByTable = <String, Set<String>>{
  'assistant_sessions': {'writer_token', 'writer_lease_until'},
};

class AggregateRows {
  AggregateRows(this.kind, this.groupKey);

  final SyncAggregateKind kind;
  final String groupKey;
  final Map<String, Map<String, SyncRow>> tables = {};
}

typedef SyncRow = Map<String, Object?>;

class MergeFieldConflict {
  const MergeFieldConflict({
    required this.aggregateId,
    required this.kind,
    required this.table,
    required this.rowKey,
    required this.column,
    required this.baseValue,
    required this.localValue,
    required this.remoteValue,
  });

  final String aggregateId;
  final SyncAggregateKind kind;
  final String table;
  final String rowKey;
  final String column;
  final Object? baseValue;
  final Object? localValue;
  final Object? remoteValue;

  String get choiceKey => fieldChoiceKey(aggregateId, table, rowKey, column);
}

class AggregateConflict {
  const AggregateConflict({
    required this.aggregateId,
    required this.kind,
    required this.groupKey,
    required this.label,
    required this.wholeRequired,
    required this.wholeReason,
    required this.fieldConflicts,
    required this.localTables,
    required this.remoteTables,
    required this.baseTables,
  });

  final String aggregateId;
  final SyncAggregateKind kind;
  final String groupKey;
  final String label;

  /// 删改冲突、校验不成立或整体选择：只能整体保留本机或云端。
  final bool wholeRequired;
  final String? wholeReason;
  final List<MergeFieldConflict> fieldConflicts;
  final Map<String, Map<String, SyncRow>> localTables;
  final Map<String, Map<String, SyncRow>> remoteTables;
  final Map<String, Map<String, SyncRow>> baseTables;

  String get wholeChoiceKey => wholeChoiceKeyFor(aggregateId);

  static String wholeChoiceKeyFor(String id) => jsonEncode(['whole', id]);
}

class AggregateMergeOutcome {
  AggregateMergeOutcome({
    required this.kind,
    required this.groupKey,
    required this.aggregateId,
    required this.label,
    required this.baseTables,
    required this.localTables,
    required this.remoteTables,
    required this.mergedTables,
    required this.wholeRequired,
    required this.wholeReason,
    required this.fieldConflicts,
    this.inScope = true,
    this.synthetic = false,
    this.originAggregateId,
  });

  final SyncAggregateKind kind;
  final String groupKey;
  final String aggregateId;
  final String label;
  final Map<String, Map<String, SyncRow>> baseTables;
  final Map<String, Map<String, SyncRow>> localTables;
  final Map<String, Map<String, SyncRow>> remoteTables;
  final Map<String, Map<String, SyncRow>> mergedTables;
  final bool wholeRequired;
  final String? wholeReason;
  final List<MergeFieldConflict> fieldConflicts;

  /// 是否处于本次细分同步范围内；范围外聚合本机保原样、云端保原样且永不产生冲突。
  final bool inScope;
  final bool synthetic;

  /// 自动另存会话所属的原会话聚合，用于校验失败时回退为整个会话冲突。
  final String? originAggregateId;

  bool get hasConflict => wholeRequired || fieldConflicts.isNotEmpty;

  AggregateConflict toConflict() => AggregateConflict(
    aggregateId: aggregateId,
    kind: kind,
    groupKey: groupKey,
    label: label,
    wholeRequired: wholeRequired,
    wholeReason: wholeReason,
    fieldConflicts: List.unmodifiable(fieldConflicts),
    localTables: _copyTables(localTables),
    remoteTables: _copyTables(remoteTables),
    baseTables: _copyTables(baseTables),
  );
}

class MergeResult {
  MergeResult({
    required this.catalog,
    required this.base,
    required this.local,
    required this.remote,
    required this.aggregates,
    this.scope = SyncScope.all,
  }) : conflicts = [
         for (final outcome in aggregates)
           if (outcome.inScope && outcome.hasConflict) outcome.toConflict(),
       ],
       mergedTables = _combineLocal(aggregates, catalog);

  final SyncCatalog catalog;
  final SyncDataset base;
  final SyncDataset local;
  final SyncDataset remote;
  final List<AggregateMergeOutcome> aggregates;
  final SyncScope scope;
  final List<AggregateConflict> conflicts;

  /// 本机目标数据集（`M_en ∪ L_dis`）：范围内取合并结果，范围外保持本机原样。
  final Map<String, Map<String, SyncRow>> mergedTables;

  bool get hasConflicts => conflicts.isNotEmpty;

  int get addedCount {
    final baseGroups = groupAggregates(catalog, base);
    var count = 0;
    for (final outcome in aggregates) {
      if (!outcome.inScope || outcome.synthetic || outcome.hasConflict) continue;
      if (aggregateDigestFromTables(outcome.mergedTables).isEmpty) continue;
      if (!baseGroups.containsKey(outcome.aggregateId)) count++;
    }
    return count;
  }

  int get updatedCount {
    final baseGroups = groupAggregates(catalog, base);
    var count = 0;
    for (final outcome in aggregates) {
      if (!outcome.inScope || outcome.synthetic || outcome.hasConflict) continue;
      final baseGroup = baseGroups[outcome.aggregateId];
      if (baseGroup == null) continue;
      final mergedDigest = aggregateDigestFromTables(outcome.mergedTables);
      if (mergedDigest.isEmpty) continue;
      if (aggregateDigest(baseGroup) != mergedDigest) count++;
    }
    return count;
  }

  SyncDataset get merged => SyncDataset(mergedTables);

  /// 提取单个同步域的合并结果数据集（仅包含该域所属表与聚合行）。
  SyncDataset mergedForDomain(SyncScopeCategory domain) =>
      extractDomainDataset(catalog, merged, domain);

  /// 应用用户选择后重新合并；仍缺少选择或校验未通过时保留冲突。
  MergeResult resolve(Map<String, SyncChoiceSide> choices) {
    final baseGroups = groupAggregates(catalog, base);
    final localGroups = groupAggregates(catalog, local);
    final remoteGroups = groupAggregates(catalog, remote);
    final initialById = {
      for (final outcome in aggregates)
        if (!outcome.synthetic) outcome.aggregateId: outcome,
    };
    final keys = <String>{
      ...baseGroups.keys,
      ...localGroups.keys,
      ...remoteGroups.keys,
      ...initialById.keys,
    }.toList()..sort();
    final outcomes = <AggregateMergeOutcome>[];
    for (final aggregateId in keys) {
      final sample =
          localGroups[aggregateId] ??
          remoteGroups[aggregateId] ??
          baseGroups[aggregateId];
      if (sample == null) continue;
      if (!scope.contains(catalog.categoryOfKind(sample.kind))) {
        outcomes.add(
          _outOfScopeOutcome(
            kind: sample.kind,
            groupKey: sample.groupKey,
            aggregateId: aggregateId,
            b: baseGroups[aggregateId],
            l: localGroups[aggregateId],
            r: remoteGroups[aggregateId],
          ),
        );
        continue;
      }
      final initial = initialById[aggregateId];
      final validationConflict =
          initial != null &&
          initial.wholeRequired &&
          initial.wholeReason == 'validation';
      if (validationConflict) {
        final key = wholeChoiceKey(aggregateId);
        final choice = choices[key];
        if (choice == null) {
          final merged = _mergeAggregate(
            catalog: catalog,
            kind: sample.kind,
            groupKey: sample.groupKey,
            b: baseGroups[aggregateId],
            l: localGroups[aggregateId],
            r: remoteGroups[aggregateId],
            choices: choices,
          );
          for (final outcome in merged) {
            outcomes.add(
              outcome.synthetic
                  ? outcome
                  : _outcomeWithWholeConflict(outcome, 'validation'),
            );
          }
          continue;
        }
        final chosen = choice == SyncChoiceSide.local
            ? localGroups[aggregateId]
            : remoteGroups[aggregateId];
        outcomes.add(
          _outcomeFromChosen(
            kind: sample.kind,
            groupKey: sample.groupKey,
            aggregateId: aggregateId,
            b: baseGroups[aggregateId],
            l: localGroups[aggregateId],
            r: remoteGroups[aggregateId],
            chosen: chosen,
          ),
        );
        continue;
      }
      outcomes.addAll(
        _mergeAggregate(
          catalog: catalog,
          kind: sample.kind,
          groupKey: sample.groupKey,
          b: baseGroups[aggregateId],
          l: localGroups[aggregateId],
          r: remoteGroups[aggregateId],
          choices: choices,
        ),
      );
    }
    return MergeResult(
      catalog: catalog,
      base: base,
      local: local,
      remote: remote,
      aggregates: _dedupeOutcomes(outcomes),
      scope: scope,
    );
  }

  /// 隔离校验不通过的聚合降级为整体冲突，由用户选择本机或云端。
  MergeResult markAggregateConflict(String aggregateId, {String reason = 'validation'}) {
    final replaced = <AggregateMergeOutcome>[];
    for (final outcome in aggregates) {
      // 原会话整体冲突时，不再保留自动另存的合成会话聚合。
      if (outcome.synthetic && outcome.originAggregateId == aggregateId) {
        continue;
      }
      if (!outcome.inScope ||
          outcome.aggregateId != aggregateId ||
          outcome.synthetic) {
        replaced.add(outcome);
        continue;
      }
      replaced.add(_outcomeWithWholeConflict(outcome, reason));
    }
    return MergeResult(
      catalog: catalog,
      base: base,
      local: local,
      remote: remote,
      aggregates: replaced,
      scope: scope,
    );
  }
}

AggregateMergeOutcome _outOfScopeOutcome({
  required SyncAggregateKind kind,
  required String groupKey,
  required String aggregateId,
  required AggregateRows? b,
  required AggregateRows? l,
  required AggregateRows? r,
}) => AggregateMergeOutcome(
  kind: kind,
  groupKey: groupKey,
  aggregateId: aggregateId,
  label: _aggregateLabel(kind, groupKey, [b, l, r]),
  baseTables: _copyTables(b?.tables ?? const {}),
  localTables: _copyTables(l?.tables ?? const {}),
  remoteTables: _copyTables(r?.tables ?? const {}),
  mergedTables: _copyTables(l?.tables ?? const {}),
  wholeRequired: false,
  wholeReason: null,
  fieldConflicts: const [],
  inScope: false,
);

AggregateMergeOutcome _outcomeWithWholeConflict(
  AggregateMergeOutcome outcome,
  String reason,
) => AggregateMergeOutcome(
  kind: outcome.kind,
  groupKey: outcome.groupKey,
  aggregateId: outcome.aggregateId,
  label: outcome.label,
  baseTables: _copyTables(outcome.baseTables),
  localTables: _copyTables(outcome.localTables),
  remoteTables: _copyTables(outcome.remoteTables),
  mergedTables: _copyTables(outcome.localTables),
  wholeRequired: true,
  wholeReason: reason,
  fieldConflicts: const [],
  synthetic: outcome.synthetic,
  originAggregateId: outcome.originAggregateId,
);

AggregateMergeOutcome _outcomeFromChosen({
  required SyncAggregateKind kind,
  required String groupKey,
  required String aggregateId,
  required AggregateRows? b,
  required AggregateRows? l,
  required AggregateRows? r,
  required AggregateRows? chosen,
}) => AggregateMergeOutcome(
  kind: kind,
  groupKey: groupKey,
  aggregateId: aggregateId,
  label: _aggregateLabel(kind, groupKey, [b, l, r]),
  baseTables: _copyTables(b?.tables ?? const {}),
  localTables: _copyTables(l?.tables ?? const {}),
  remoteTables: _copyTables(r?.tables ?? const {}),
  mergedTables: _copyTables(chosen?.tables ?? const {}),
  wholeRequired: false,
  wholeReason: null,
  fieldConflicts: const [],
);

Map<String, Map<String, SyncRow>> _copyTables(
  Map<String, Map<String, SyncRow>> tables,
) => {
  for (final entry in tables.entries)
    entry.key: {
      for (final row in entry.value.entries)
        row.key: Map<String, Object?>.of(row.value),
    },
};

Map<String, Map<String, SyncRow>> _combineLocal(
  List<AggregateMergeOutcome> outcomes,
  SyncCatalog catalog,
) => _combineTables(
  outcomes,
  catalog,
  (outcome) => outcome.mergedTables,
);

Map<String, Map<String, SyncRow>> _combineTables(
  Iterable<AggregateMergeOutcome> outcomes,
  SyncCatalog catalog,
  Map<String, Map<String, SyncRow>> Function(AggregateMergeOutcome) selector,
) {
  final merged = <String, Map<String, SyncRow>>{
    for (final table in catalog.tables.keys) table: <String, SyncRow>{},
  };
  for (final outcome in outcomes) {
    for (final entry in selector(outcome).entries) {
      final table = merged.putIfAbsent(entry.key, () => {});
      for (final row in entry.value.entries) {
        table[row.key] = Map<String, Object?>.of(row.value);
      }
    }
  }
  return merged;
}

/// 按聚合分组；会话文件夹键归入对应会话聚合。
Map<String, AggregateRows> groupAggregates(
  SyncCatalog catalog,
  SyncDataset dataset,
) {
  final grouped = <String, AggregateRows>{};
  for (final spec in catalog.tables.values) {
    final rows = dataset.tables[spec.table] ?? const {};
    for (final entry in rows.entries) {
      final row = _normalizedRow(spec.table, entry.value);
      var kind = spec.kind;
      var groupKey = spec.groupKey(row);
      if (spec.table == 'app_settings') {
        final classification = catalog.classifySettingKey(row['key']);
        if (classification == SettingKeyClassification.excluded) continue;
        if (classification == SettingKeyClassification.sessionFolder) {
          kind = SyncAggregateKind.session;
          final key = row['key'] as String;
          groupKey = jsonEncode([
            key.substring(sessionFolderSettingPrefix.length),
          ]);
        }
      }
      final aggregateId = syncAggregateId(kind, groupKey);
      final aggregate = grouped.putIfAbsent(
        aggregateId,
        () => AggregateRows(kind, groupKey),
      );
      (aggregate.tables[spec.table] ??= {})[entry.key] = row;
    }
  }
  return grouped;
}

SyncRow _normalizedRow(String table, SyncRow row) {
  final ignored = _ignoredFieldsByTable[table];
  if (ignored == null) return Map<String, Object?>.of(row);
  final copy = Map<String, Object?>.of(row);
  for (final field in ignored) {
    if (copy.containsKey(field)) copy[field] = null;
  }
  return copy;
}

String aggregateDigest(AggregateRows? aggregate) {
  if (aggregate == null) return '';
  return aggregateDigestFromTables(aggregate.tables);
}

String aggregateDigestFromTables(Map<String, Map<String, SyncRow>> tables) {
  if (tables.isEmpty) return '';
  final encoded = <String, Object?>{};
  for (final table in tables.keys.toList()..sort()) {
    final rows = tables[table]!;
    if (rows.isEmpty) continue;
    encoded[table] = [
      for (final key in rows.keys.toList()..sort())
        _sortedRow(rows[key]!),
    ];
  }
  if (encoded.isEmpty) return '';
  return sha256String(canonicalJson(encoded));
}

Map<String, Object?> _sortedRow(SyncRow row) => {
  for (final key in row.keys.toList()..sort()) key: row[key],
};

/// 提取单个业务域的数据集（仅保留该域的表键与归属该域的聚合行）。
SyncDataset extractDomainDataset(
  SyncCatalog catalog,
  SyncDataset dataset,
  SyncScopeCategory domain,
) {
  final domainTables = catalog.tablesForCategory(domain);
  final groups = groupAggregates(catalog, dataset.retainCatalog(catalog));
  final tables = <String, Map<String, SyncRow>>{
    for (final table in domainTables) table: <String, SyncRow>{},
  };
  for (final group in groups.values) {
    if (catalog.categoryOfKind(group.kind) != domain) continue;
    for (final entry in group.tables.entries) {
      final map = tables[entry.key];
      if (map == null) continue;
      for (final row in entry.value.entries) {
        map[row.key] = Map<String, Object?>.of(row.value);
      }
    }
  }
  return SyncDataset(tables);
}

/// 仅保留指定同步范围内的聚合行（用于过滤历史基线与按范围增量对比）。
SyncDataset filterDatasetByScope(
  SyncCatalog catalog,
  SyncDataset dataset,
  SyncScope scope,
) {
  if (scope.isAll) return dataset.retainCatalog(catalog);
  final groups = groupAggregates(catalog, dataset.retainCatalog(catalog));
  final tables = <String, Map<String, SyncRow>>{
    for (final table in catalog.tables.keys) table: <String, SyncRow>{},
  };
  for (final group in groups.values) {
    if (!scope.contains(catalog.categoryOfKind(group.kind))) continue;
    for (final entry in group.tables.entries) {
      final map = tables[entry.key]!;
      for (final row in entry.value.entries) {
        map[row.key] = Map<String, Object?>.of(row.value);
      }
    }
  }
  return SyncDataset(tables);
}

/// 单个同步域内聚合的稳定摘要值（不触发跨域依赖归一化）。
String domainAggregateDigest(
  SyncCatalog catalog,
  SyncDataset dataset,
  SyncScopeCategory domain,
) {
  final groups = groupAggregates(catalog, dataset.retainCatalog(catalog));
  final digests = <String, String>{
    for (final entry in groups.entries)
      if (catalog.categoryOfKind(entry.value.kind) == domain)
        entry.key: aggregateDigest(entry.value),
  };
  return sha256String(canonicalJson(digests));
}

/// 整个数据集聚合摘要的稳定摘要值，用于快速判断指定同步范围内本机是否有改动。
String datasetAggregateDigest(
  SyncCatalog catalog,
  SyncDataset dataset, {
  SyncScope scope = SyncScope.all,
}) {
  final groups = groupAggregates(catalog, dataset.retainCatalog(catalog));
  final digests = <String, String>{
    for (final entry in groups.entries)
      if (scope.contains(catalog.categoryOfKind(entry.value.kind)))
        entry.key: aggregateDigest(entry.value),
  };
  return sha256String(canonicalJson(digests));
}

/// 纯 Dart 三方合并：以聚合为单位校验、以行与字段为单位合并；
/// 不在 [scope] 内的类别在本机保留原样、在云端保留原样且不产生冲突。
MergeResult threeWayMerge({
  required SyncCatalog catalog,
  required SyncDataset base,
  required SyncDataset local,
  required SyncDataset remote,
  SyncScope scope = SyncScope.all,
  Map<String, SyncChoiceSide> choices = const {},
}) {
  final baseGroups = groupAggregates(catalog, base);
  final localGroups = groupAggregates(catalog, local);
  final remoteGroups = groupAggregates(catalog, remote);
  final keys = <String>{
    ...baseGroups.keys,
    ...localGroups.keys,
    ...remoteGroups.keys,
  }.toList()..sort();
  final outcomes = <AggregateMergeOutcome>[];
  for (final aggregateId in keys) {
    final sample =
        localGroups[aggregateId] ??
        remoteGroups[aggregateId] ??
        baseGroups[aggregateId];
    if (sample == null) continue;
    if (!scope.contains(catalog.categoryOfKind(sample.kind))) {
      outcomes.add(
        _outOfScopeOutcome(
          kind: sample.kind,
          groupKey: sample.groupKey,
          aggregateId: aggregateId,
          b: baseGroups[aggregateId],
          l: localGroups[aggregateId],
          r: remoteGroups[aggregateId],
        ),
      );
      continue;
    }
    outcomes.addAll(
      _mergeAggregate(
        catalog: catalog,
        kind: sample.kind,
        groupKey: sample.groupKey,
        b: baseGroups[aggregateId],
        l: localGroups[aggregateId],
        r: remoteGroups[aggregateId],
        choices: choices,
      ),
    );
  }
  return MergeResult(
    catalog: catalog,
    base: base,
    local: local,
    remote: remote,
    aggregates: _dedupeOutcomes(outcomes),
    scope: scope,
  );
}

/// 同一聚合编号只保留一条结果：远端已包含新一轮合并生成的另存会话时，
/// 用真实的远端聚合覆盖合成聚合，避免应用阶段重复插入同一主键。
List<AggregateMergeOutcome> _dedupeOutcomes(
  List<AggregateMergeOutcome> outcomes,
) {
  final order = <String>[];
  final byId = <String, AggregateMergeOutcome>{};
  for (final outcome in outcomes) {
    final existing = byId[outcome.aggregateId];
    if (existing == null) {
      byId[outcome.aggregateId] = outcome;
      order.add(outcome.aggregateId);
      continue;
    }
    final sameContent =
        aggregateDigestFromTables(existing.mergedTables) ==
        aggregateDigestFromTables(outcome.mergedTables);
    if (sameContent) {
      if (existing.synthetic && !outcome.synthetic) {
        byId[outcome.aggregateId] = outcome;
      }
      continue;
    }
    final real = existing.synthetic && !outcome.synthetic
        ? outcome
        : existing.synthetic
        ? null
        : existing;
    if (real == null) {
      byId[outcome.aggregateId] = _outcomeWithWholeConflict(
        existing,
        'mergeInvalid',
      );
    } else {
      byId[outcome.aggregateId] = _outcomeWithWholeConflict(
        real,
        'mergeInvalid',
      );
    }
  }
  return [for (final id in order) byId[id]!];
}

List<AggregateMergeOutcome> _mergeAggregate({
  required SyncCatalog catalog,
  required SyncAggregateKind kind,
  required String groupKey,
  required AggregateRows? b,
  required AggregateRows? l,
  required AggregateRows? r,
  required Map<String, SyncChoiceSide> choices,
}) {
  final aggregateId = syncAggregateId(kind, groupKey);
  final label = _aggregateLabel(kind, groupKey, [b, l, r]);
  final bDigest = aggregateDigest(b);
  final lDigest = aggregateDigest(l);
  final rDigest = aggregateDigest(r);

  AggregateMergeOutcome outcomeFor(AggregateRows? merged, {bool synthetic = false}) =>
      AggregateMergeOutcome(
        kind: kind,
        groupKey: groupKey,
        aggregateId: aggregateId,
        label: label,
        baseTables: _copyTables(b?.tables ?? const {}),
        localTables: _copyTables(l?.tables ?? const {}),
        remoteTables: _copyTables(r?.tables ?? const {}),
        mergedTables: _copyTables(merged?.tables ?? const {}),
        wholeRequired: false,
        wholeReason: null,
        fieldConflicts: const [],
        synthetic: synthetic,
      );

  // 快速跳过：任何两侧结果一致的聚合直接采用，不逐行比较。
  if (lDigest == rDigest) return [outcomeFor(l)];
  if (bDigest == lDigest) return [outcomeFor(r)];
  if (bDigest == rDigest) return [outcomeFor(l)];

  switch (kind) {
    case SyncAggregateKind.analysis:
      return [_mergeAnalysis(catalog, kind, groupKey, label, b, l, r)];
    case SyncAggregateKind.receipt:
      return [_mergeReceipts(catalog, kind, groupKey, label, b, l, r)];
    case SyncAggregateKind.session:
      return _mergeSession(
        catalog: catalog,
        groupKey: groupKey,
        label: label,
        b: b,
        l: l,
        r: r,
        choices: choices,
      );
    case SyncAggregateKind.assistantNote:
      return [
        _mergeAssistantNote(
          catalog: catalog,
          groupKey: groupKey,
          label: label,
          b: b,
          l: l,
          r: r,
          choices: choices,
        ),
      ];
    case SyncAggregateKind.assistantSkill:
      return [
        _mergeAssistantSkill(
          catalog: catalog,
          groupKey: groupKey,
          label: label,
          b: b,
          l: l,
          r: r,
          choices: choices,
        ),
      ];
    case SyncAggregateKind.mission:
    case SyncAggregateKind.goal:
    case SyncAggregateKind.record:
    case SyncAggregateKind.setting:
      return [
        _mergeGeneral(
          catalog: catalog,
          kind: kind,
          groupKey: groupKey,
          label: label,
          b: b,
          l: l,
          r: r,
          choices: choices,
        ),
      ];
  }
}

/// 笔记合并规则：
/// 1. 忘记/删除优先于过期自动观察写入；
/// 2. 用户明确更正/手工维护优先于 AI 观察；
/// 3. 两端均人工修改则保留冲突供用户处理。
AggregateMergeOutcome _mergeAssistantNote({
  required SyncCatalog catalog,
  required String groupKey,
  required String label,
  required AggregateRows? b,
  required AggregateRows? l,
  required AggregateRows? r,
  required Map<String, SyncChoiceSide> choices,
}) {
  const kind = SyncAggregateKind.assistantNote;
  final aggregateId = syncAggregateId(kind, groupKey);
  final lRow = l?.tables['assistant_notes']?.values.firstOrNull;
  final rRow = r?.tables['assistant_notes']?.values.firstOrNull;
  bool isUserAuth(SyncRow? row) =>
      row != null &&
      (row['origin'] == 'user_stated' || row['origin'] == 'user_manual');
  bool isForgotten(SyncRow? row) => row != null && row['forgotten'] == 1;

  AggregateRows? winner;
  if (lRow != null && rRow != null) {
    final lForgotten = isForgotten(lRow);
    final rForgotten = isForgotten(rRow);
    if (lForgotten && rForgotten) {
      final lRev = (lRow['revision'] as num?)?.toInt() ?? 0;
      final rRev = (rRow['revision'] as num?)?.toInt() ?? 0;
      winner = lRev >= rRev ? l : r;
    } else if (lForgotten && !isUserAuth(rRow)) {
      winner = l;
    } else if (rForgotten && !isUserAuth(lRow)) {
      winner = r;
    } else if (!lForgotten && !rForgotten) {
      if (isUserAuth(lRow) && !isUserAuth(rRow)) {
        winner = l;
      } else if (isUserAuth(rRow) && !isUserAuth(lRow)) {
        winner = r;
      }
    }
  } else if (lRow == null && rRow != null && !isUserAuth(rRow)) {
    winner = l;
  } else if (rRow == null && lRow != null && !isUserAuth(lRow)) {
    winner = r;
  }

  if (winner != null || (lRow == null && rRow != null && !isUserAuth(rRow)) ||
      (rRow == null && lRow != null && !isUserAuth(lRow))) {
    return _outcomeFromChosen(
      kind: kind,
      groupKey: groupKey,
      aggregateId: aggregateId,
      b: b,
      l: l,
      r: r,
      chosen: winner,
    );
  }
  return _mergeGeneral(
    catalog: catalog,
    kind: kind,
    groupKey: groupKey,
    label: label,
    b: b,
    l: l,
    r: r,
    choices: choices,
  );
}

/// 独立技能合并规则：
/// 1. 删除优先于过期 AI 自动写入；
/// 2. 用户编写/锁定/停用优先于 AI 自动修订；
/// 3. 两端均人工修改则保留冲突供用户处理。
AggregateMergeOutcome _mergeAssistantSkill({
  required SyncCatalog catalog,
  required String groupKey,
  required String label,
  required AggregateRows? b,
  required AggregateRows? l,
  required AggregateRows? r,
  required Map<String, SyncChoiceSide> choices,
}) {
  const kind = SyncAggregateKind.assistantSkill;
  final aggregateId = syncAggregateId(kind, groupKey);
  final bRow = b?.tables['assistant_skills']?.values.firstOrNull;
  final lRow = l?.tables['assistant_skills']?.values.firstOrNull;
  final rRow = r?.tables['assistant_skills']?.values.firstOrNull;
  bool isUserProtected(SyncRow? row) =>
      row != null && (row['ownership'] == 'user' || row['locked'] == 1);
  bool isDeleted(SyncRow? row) => row != null && row['status'] == 'deleted';
  bool isNewlyDisabled(SyncRow? row) =>
      row != null &&
      row['status'] == 'disabled' &&
      bRow?['status'] != 'disabled';

  AggregateRows? winner;
  var resolved = false;
  if (lRow != null && rRow != null) {
    if (isDeleted(lRow) && isDeleted(rRow)) {
      final lRev = (lRow['revision'] as num?)?.toInt() ?? 0;
      final rRev = (rRow['revision'] as num?)?.toInt() ?? 0;
      winner = lRev >= rRev ? l : r;
      resolved = true;
    } else if (isDeleted(lRow) && !isUserProtected(rRow)) {
      winner = l;
      resolved = true;
    } else if (isDeleted(rRow) && !isUserProtected(lRow)) {
      winner = r;
      resolved = true;
    } else if (isNewlyDisabled(lRow) && !isUserProtected(rRow) && !isNewlyDisabled(rRow)) {
      winner = l;
      resolved = true;
    } else if (isNewlyDisabled(rRow) && !isUserProtected(lRow) && !isNewlyDisabled(lRow)) {
      winner = r;
      resolved = true;
    } else if (isUserProtected(lRow) && !isUserProtected(rRow)) {
      winner = l;
      resolved = true;
    } else if (isUserProtected(rRow) && !isUserProtected(lRow)) {
      winner = r;
      resolved = true;
    }
  } else if (lRow == null && rRow != null && !isUserProtected(rRow)) {
    winner = l;
    resolved = true;
  } else if (rRow == null && lRow != null && !isUserProtected(lRow)) {
    winner = r;
    resolved = true;
  }

  if (resolved) {
    return _outcomeFromChosen(
      kind: kind,
      groupKey: groupKey,
      aggregateId: aggregateId,
      b: b,
      l: l,
      r: r,
      chosen: winner,
    );
  }
  return _mergeGeneral(
    catalog: catalog,
    kind: kind,
    groupKey: groupKey,
    label: label,
    b: b,
    l: l,
    r: r,
    choices: choices,
  );
}

AggregateMergeOutcome _mergeGeneral({
  required SyncCatalog catalog,
  required SyncAggregateKind kind,
  required String groupKey,
  required String label,
  required AggregateRows? b,
  required AggregateRows? l,
  required AggregateRows? r,
  required Map<String, SyncChoiceSide> choices,
}) {
  final aggregateId = syncAggregateId(kind, groupKey);
  final tables = catalog
      .tablesOf(kind)
      .map((spec) => spec.table)
      .toSet();
  final mergedTables = <String, Map<String, SyncRow>>{};
  final conflicts = <MergeFieldConflict>[];
  for (final table in tables) {
    final base = b?.tables[table] ?? const {};
    final local = l?.tables[table] ?? const {};
    final remote = r?.tables[table] ?? const {};
    final keys = <String>{
      ...base.keys,
      ...local.keys,
      ...remote.keys,
    }.toList()..sort();
    final tableMerged = <String, SyncRow>{};
    for (final rowKey in keys) {
      final bRow = base[rowKey];
      final lRow = local[rowKey];
      final rRow = remote[rowKey];
      if (jsonValuesEqual(lRow, rRow)) {
        if (lRow != null) tableMerged[rowKey] = Map.of(lRow);
        continue;
      }
      if (jsonValuesEqual(bRow, lRow)) {
        if (rRow != null) tableMerged[rowKey] = Map.of(rRow);
        continue;
      }
      if (jsonValuesEqual(bRow, rRow)) {
        if (lRow != null) tableMerged[rowKey] = Map.of(lRow);
        continue;
      }
      if (lRow == null || rRow == null) {
        if (lRow == null && rRow == null) continue;
        // 删改冲突不默认删除胜出：整体选择本机或云端。
        final choice = choices[wholeChoiceKey(aggregateId)];
        final chosen = choice == SyncChoiceSide.remote ? r : (choice == null ? null : l);
        if (choice != null) {
          return AggregateMergeOutcome(
            kind: kind,
            groupKey: groupKey,
            aggregateId: aggregateId,
            label: label,
            baseTables: _copyTables(b?.tables ?? const {}),
            localTables: _copyTables(l?.tables ?? const {}),
            remoteTables: _copyTables(r?.tables ?? const {}),
            mergedTables: _copyTables(chosen?.tables ?? const {}),
            wholeRequired: false,
            wholeReason: null,
            fieldConflicts: const [],
          );
        }
        return AggregateMergeOutcome(
          kind: kind,
          groupKey: groupKey,
          aggregateId: aggregateId,
          label: label,
          baseTables: _copyTables(b?.tables ?? const {}),
          localTables: _copyTables(l?.tables ?? const {}),
          remoteTables: _copyTables(r?.tables ?? const {}),
          mergedTables: _copyTables(l?.tables ?? const {}),
          wholeRequired: true,
          wholeReason: 'deletionModification',
          fieldConflicts: const [],
        );
      }
      final merged = _mergeRowFields(
        aggregateId: aggregateId,
        kind: kind,
        table: table,
        rowKey: rowKey,
        base: bRow,
        local: lRow,
        remote: rRow,
        choices: choices,
        conflicts: conflicts,
      );
      tableMerged[rowKey] = merged;
    }
    if (tableMerged.isNotEmpty) mergedTables[table] = tableMerged;
  }
  final hasConflicts = conflicts.isNotEmpty;
  if (!hasConflicts && !_validStructure(kind, mergedTables)) {
    final choice = choices[wholeChoiceKey(aggregateId)];
    if (choice != null) {
      return _outcomeFromChosen(
        kind: kind,
        groupKey: groupKey,
        aggregateId: aggregateId,
        b: b,
        l: l,
        r: r,
        chosen: choice == SyncChoiceSide.remote ? r : l,
      );
    }
    return AggregateMergeOutcome(
      kind: kind,
      groupKey: groupKey,
      aggregateId: aggregateId,
      label: label,
      baseTables: _copyTables(b?.tables ?? const {}),
      localTables: _copyTables(l?.tables ?? const {}),
      remoteTables: _copyTables(r?.tables ?? const {}),
      mergedTables: _copyTables(l?.tables ?? const {}),
      wholeRequired: true,
      wholeReason: 'mergeInvalid',
      fieldConflicts: const [],
    );
  }
  return AggregateMergeOutcome(
    kind: kind,
    groupKey: groupKey,
    aggregateId: aggregateId,
    label: label,
    baseTables: _copyTables(b?.tables ?? const {}),
    localTables: _copyTables(l?.tables ?? const {}),
    remoteTables: _copyTables(r?.tables ?? const {}),
    mergedTables: hasConflicts
        ? _copyTables(l?.tables ?? const {})
        : mergedTables,
    wholeRequired: false,
    wholeReason: null,
    fieldConflicts: conflicts,
  );
}

/// 纯结构检查：跨行不变量（执行序号连续唯一、START/END 唯一、会话序号连续）。
bool _validStructure(
  SyncAggregateKind kind,
  Map<String, Map<String, SyncRow>> tables,
) {
  if (kind == SyncAggregateKind.mission) {
    final events = tables['execution_events']?.values ?? const <SyncRow>[];
    final sequences = <int>{};
    var starts = 0;
    var ends = 0;
    for (final row in events) {
      final sequence = row['sequence'];
      if (sequence is! num || sequence <= 0) return false;
      if (!sequences.add(sequence.toInt())) return false;
      if (row['type'] == 'START') {
        starts++;
        if (starts > 1) return false;
      } else if (row['type'] == 'END') {
        ends++;
        if (ends > 1) return false;
      }
    }
    return true;
  }
  if (kind == SyncAggregateKind.session) {
    final records =
        tables['assistant_session_records']?.values ?? const <SyncRow>[];
    final bySession = <String, List<int>>{};
    for (final row in records) {
      final sessionId = row['session_id'];
      final sequence = row['sequence'];
      if (sessionId is! String || sequence is! num) return false;
      (bySession[sessionId] ??= []).add(sequence.toInt());
    }
    for (final sequences in bySession.values) {
      sequences.sort();
      for (var index = 0; index < sequences.length; index++) {
        if (sequences[index] != index) return false;
      }
    }
    final hasSession =
        tables['assistant_sessions']?.isNotEmpty ?? false;
    if (!hasSession && records.isNotEmpty) return false;
    return true;
  }
  return true;
}

SyncRow _mergeRowFields({
  required String aggregateId,
  required SyncAggregateKind kind,
  required String table,
  required String rowKey,
  required SyncRow? base,
  required SyncRow local,
  required SyncRow remote,
  required Map<String, SyncChoiceSide> choices,
  required List<MergeFieldConflict> conflicts,
}) {
  final ignored = _ignoredFieldsByTable[table] ?? const <String>{};
  final keys = <String>{
    ...local.keys,
    ...remote.keys,
    if (base != null) ...base.keys,
  }.toList()..sort();
  final merged = <String, Object?>{};
  for (final column in keys) {
    if (ignored.contains(column)) {
      merged[column] = null;
      continue;
    }
    final lv = local[column];
    final rv = remote[column];
    final bv = base?[column];
    if (_updatedAtColumns.contains(column)) {
      merged[column] = _maxValue(lv, rv);
      continue;
    }
    if (jsonValuesEqual(lv, rv)) {
      merged[column] = lv;
      continue;
    }
    if (base != null && jsonValuesEqual(lv, bv)) {
      merged[column] = rv;
      continue;
    }
    if (base != null && jsonValuesEqual(rv, bv)) {
      merged[column] = lv;
      continue;
    }
    final key = fieldChoiceKey(aggregateId, table, rowKey, column);
    final choice = choices[key];
    if (choice == SyncChoiceSide.local) {
      merged[column] = lv;
    } else if (choice == SyncChoiceSide.remote) {
      merged[column] = rv;
    } else {
      conflicts.add(
        MergeFieldConflict(
          aggregateId: aggregateId,
          kind: kind,
          table: table,
          rowKey: rowKey,
          column: column,
          baseValue: bv,
          localValue: lv,
          remoteValue: rv,
        ),
      );
      merged[column] = lv;
    }
  }
  return merged;
}

Object? _maxValue(Object? a, Object? b) {
  if (a == null) return b;
  if (b == null) return a;
  if (a is num && b is num) return a >= b ? a : b;
  return a;
}

AggregateMergeOutcome _mergeAnalysis(
  SyncCatalog catalog,
  SyncAggregateKind kind,
  String groupKey,
  String label,
  AggregateRows? b,
  AggregateRows? l,
  AggregateRows? r,
) {
  final aggregateId = syncAggregateId(kind, groupKey);
  AggregateRows? chosen;
  List<SyncRow> rowsOf(AggregateRows? aggregate) =>
      (aggregate?.tables['analysis_versions']?.values ?? const <SyncRow>[])
          .toList();
  if (l == null || l.tables['analysis_versions']?.isEmpty != false) {
    chosen = r;
  } else if (r == null || r.tables['analysis_versions']?.isEmpty != false) {
    chosen = l;
  } else {
    int latest(AggregateRows aggregate) => rowsOf(aggregate)
        .map((row) => (row['created_at'] as num?)?.toInt() ?? -1)
        .fold<int>(-1, (a, b) => a > b ? a : b);
    final lLatest = latest(l);
    final rLatest = latest(r);
    if (lLatest != rLatest) {
      chosen = lLatest > rLatest ? l : r;
    } else {
      final lDigest = aggregateDigest(l);
      final rDigest = aggregateDigest(r);
      chosen = lDigest.compareTo(rDigest) >= 0 ? l : r;
    }
  }
  return AggregateMergeOutcome(
    kind: kind,
    groupKey: groupKey,
    aggregateId: aggregateId,
    label: label,
    baseTables: _copyTables(b?.tables ?? const {}),
    localTables: _copyTables(l?.tables ?? const {}),
    remoteTables: _copyTables(r?.tables ?? const {}),
    mergedTables: _copyTables(chosen?.tables ?? const {}),
    wholeRequired: false,
    wholeReason: null,
    fieldConflicts: const [],
  );
}

AggregateMergeOutcome _mergeReceipts(
  SyncCatalog catalog,
  SyncAggregateKind kind,
  String groupKey,
  String label,
  AggregateRows? b,
  AggregateRows? l,
  AggregateRows? r,
) {
  final aggregateId = syncAggregateId(kind, groupKey);
  final spec = catalog.tables['operation_receipts']!;
  final base = b?.tables['operation_receipts'] ?? const <String, SyncRow>{};
  final local = l?.tables['operation_receipts'] ?? const <String, SyncRow>{};
  final remote = r?.tables['operation_receipts'] ?? const <String, SyncRow>{};
  final keys = <String>{...base.keys, ...local.keys, ...remote.keys}.toList()
    ..sort();
  final merged = <String, SyncRow>{};
  for (final key in keys) {
    final bRow = base[key];
    final lRow = local[key];
    final rRow = remote[key];
    SyncRow? chosen;
    if (jsonValuesEqual(lRow, rRow)) {
      chosen = lRow;
    } else if (jsonValuesEqual(bRow, lRow)) {
      chosen = rRow;
    } else if (jsonValuesEqual(bRow, rRow)) {
      chosen = lRow;
    } else if (lRow == null) {
      chosen = rRow;
    } else if (rRow == null) {
      chosen = lRow;
    } else {
      // 同 id 回执内容不同时按确定性顺序取较新，保证两端收敛到同一结果。
      final lCreated = (lRow['created_at'] as num?)?.toInt() ?? -1;
      final rCreated = (rRow['created_at'] as num?)?.toInt() ?? -1;
      if (lCreated != rCreated) {
        chosen = lCreated > rCreated ? lRow : rRow;
      } else {
        chosen = canonicalJson(_sortedRow(lRow)).compareTo(
                  canonicalJson(_sortedRow(rRow)),
                ) >=
                0
            ? lRow
            : rRow;
      }
    }
    if (chosen != null) merged[key] = Map.of(chosen);
  }
  final tableKey = spec.table;
  return AggregateMergeOutcome(
    kind: kind,
    groupKey: groupKey,
    aggregateId: aggregateId,
    label: label,
    baseTables: _copyTables(b?.tables ?? const {}),
    localTables: _copyTables(l?.tables ?? const {}),
    remoteTables: _copyTables(r?.tables ?? const {}),
    mergedTables: merged.isEmpty ? const {} : {tableKey: merged},
    wholeRequired: false,
    wholeReason: null,
    fieldConflicts: const [],
  );
}

List<AggregateMergeOutcome> _mergeSession({
  required SyncCatalog catalog,
  required String groupKey,
  required String label,
  required AggregateRows? b,
  required AggregateRows? l,
  required AggregateRows? r,
  required Map<String, SyncChoiceSide> choices,
}) {
  final kind = SyncAggregateKind.session;
  final aggregateId = syncAggregateId(kind, groupKey);
  final conflicts = <MergeFieldConflict>[];
  final mergedTables = <String, Map<String, SyncRow>>{};

  // 非记录表（会话元数据与会话文件夹设置）按普通字段规则合并；会话行删除不覆盖仍存在的一侧。
  final metadataTables = <String>{
    ...?b?.tables.keys,
    ...?l?.tables.keys,
    ...?r?.tables.keys,
  }..remove('assistant_session_records');
  for (final table in metadataTables.toList()..sort()) {
    final base = b?.tables[table] ?? const <String, SyncRow>{};
    final local = l?.tables[table] ?? const <String, SyncRow>{};
    final remote = r?.tables[table] ?? const <String, SyncRow>{};
    final keys = <String>{...base.keys, ...local.keys, ...remote.keys}.toList()
      ..sort();
    final tableMerged = <String, SyncRow>{};
    for (final rowKey in keys) {
      final bRow = base[rowKey];
      final lRow = local[rowKey];
      final rRow = remote[rowKey];
      if (jsonValuesEqual(lRow, rRow)) {
        if (lRow != null) tableMerged[rowKey] = Map.of(lRow);
        continue;
      }
      if (jsonValuesEqual(bRow, lRow)) {
        if (rRow != null) tableMerged[rowKey] = Map.of(rRow);
        continue;
      }
      if (jsonValuesEqual(bRow, rRow)) {
        if (lRow != null) tableMerged[rowKey] = Map.of(lRow);
        continue;
      }
      if (lRow == null || rRow == null) {
        // 会话不丢数据：一端删除而另一端仍存在时保留存在的一侧。
        final kept = lRow ?? rRow;
        if (kept != null) tableMerged[rowKey] = Map.of(kept);
        continue;
      }
      final merged = _mergeRowFields(
        aggregateId: aggregateId,
        kind: kind,
        table: table,
        rowKey: rowKey,
        base: bRow,
        local: lRow,
        remote: rRow,
        choices: choices,
        conflicts: conflicts,
      );
      tableMerged[rowKey] = merged;
    }
    if (tableMerged.isNotEmpty) mergedTables[table] = tableMerged;
  }

  final metadataBySide = [
    for (final side in [b, l, r])
      side?.tables['assistant_sessions']?.values.firstOrNull,
  ];
  final localSessionRow = metadataBySide[1];
  final remoteSessionRow = metadataBySide[2];
  final mergedSessionRow = mergedTables['assistant_sessions']?.values.firstOrNull;

  List<SyncRow> recordsOf(AggregateRows? side) {
    final rows =
        (side?.tables['assistant_session_records']?.values ?? const <SyncRow>[])
            .map((row) => Map<String, Object?>.of(row))
            .toList();
    rows.sort(
      (a, b) => ((a['sequence'] as num?) ?? 0).compareTo(
        (b['sequence'] as num?) ?? 0,
      ),
    );
    return rows;
  }

  final baseRecords = recordsOf(b);
  final localRecords = recordsOf(l);
  final remoteRecords = recordsOf(r);
  var mergedRecords = localRecords;
  _SessionFork? fork;
  if (_recordsEqual(localRecords, remoteRecords)) {
    mergedRecords = localRecords;
  } else if (_recordsEqual(baseRecords, localRecords)) {
    mergedRecords = remoteRecords;
  } else if (_recordsEqual(baseRecords, remoteRecords)) {
    mergedRecords = localRecords;
  } else if (_isPrefix(localRecords, remoteRecords)) {
    mergedRecords = remoteRecords;
  } else if (_isPrefix(remoteRecords, localRecords)) {
    mergedRecords = localRecords;
  } else {
    // 两端在基线之后都续聊过：保留最近更新的一端，另一端连同共同前缀另存。
    final prefixLength = _commonPrefixLength(localRecords, remoteRecords);
    final sessionId = _groupFirstValue(groupKey);
    bool localOriginal;
    final localUpdated = (localSessionRow?['updated_at'] as num?)?.toInt() ?? -1;
    final remoteUpdated =
        (remoteSessionRow?['updated_at'] as num?)?.toInt() ?? -1;
    if (localUpdated != remoteUpdated) {
      localOriginal = localUpdated > remoteUpdated;
    } else {
      final localLast = _lastTimestamp(localRecords);
      final remoteLast = _lastTimestamp(remoteRecords);
      if (localLast != remoteLast) {
        localOriginal = localLast > remoteLast;
      } else {
        localOriginal = _recordsDigest(localRecords).compareTo(
              _recordsDigest(remoteRecords),
            ) >=
            0;
      }
    }
    final original = localOriginal ? localRecords : remoteRecords;
    final other = localOriginal ? remoteRecords : localRecords;
    mergedRecords = original;
    final otherTail = other.skip(prefixLength).toList();
    final forkRows = [
      for (final row in original.take(prefixLength)) Map.of(row),
      for (final row in otherTail) Map.of(row),
    ];
    final forkHash = sha256String(
      canonicalJson([
        for (final row in _stripSessionId(otherTail)) _sortedRow(row),
      ]),
    );
    final forkId = const Uuid().v5(
      _sessionForkNamespace,
      'session-fork:$sessionId:$forkHash',
    );
    fork = _SessionFork(
      id: forkId,
      records: forkRows,
      metadata: mergedSessionRow ?? localSessionRow ?? remoteSessionRow,
      updatedAt:
          (localOriginal ? remoteSessionRow : localSessionRow)?['updated_at'] ??
          mergedSessionRow?['updated_at'],
    );
  }

  if (mergedRecords.isNotEmpty) {
    final recordSpec = catalog.tables['assistant_session_records']!;
    final rows = <String, SyncRow>{};
    for (final row in mergedRecords) {
      rows[recordSpec.rowKey(row)] = Map.of(row);
    }
    mergedTables['assistant_session_records'] = rows;
  }

  final hasConflicts = conflicts.isNotEmpty;
  final structurallyInvalid =
      !hasConflicts && !_validStructure(kind, mergedTables);
  if (structurallyInvalid) {
    final choice = choices[wholeChoiceKey(aggregateId)];
    if (choice != null) {
      return [
        _outcomeFromChosen(
          kind: kind,
          groupKey: groupKey,
          aggregateId: aggregateId,
          b: b,
          l: l,
          r: r,
          chosen: choice == SyncChoiceSide.remote ? r : l,
        ),
      ];
    }
  }
  final main = AggregateMergeOutcome(
    kind: kind,
    groupKey: groupKey,
    aggregateId: aggregateId,
    label: label,
    baseTables: _copyTables(b?.tables ?? const {}),
    localTables: _copyTables(l?.tables ?? const {}),
    remoteTables: _copyTables(r?.tables ?? const {}),
    mergedTables: (hasConflicts || structurallyInvalid)
        ? _copyTables(l?.tables ?? const {})
        : mergedTables,
    wholeRequired: structurallyInvalid,
    wholeReason: structurallyInvalid ? 'mergeInvalid' : null,
    fieldConflicts: structurallyInvalid ? const [] : conflicts,
  );
  if (structurallyInvalid) return [main];
  if (fork == null || hasConflicts) return [main];
  final forkMeta = fork.metadata;
  if (forkMeta == null) return [main];
  final forkId = fork.id;
  final forkGroupKey = jsonEncode([forkId]);
  final forkAggregateId = syncAggregateId(kind, forkGroupKey);
  final forkTitle = forkMeta['title'] is String
      ? '${forkMeta['title']}（另一设备）'
      : '会话（另一设备）';
  final forkSession = <String, Object?>{
    ...forkMeta,
    'id': forkId,
    'title': forkTitle,
    'updated_at': fork.updatedAt ?? forkMeta['updated_at'],
    'writer_token': null,
    'writer_lease_until': null,
  };
  final sessionSpec = catalog.tables['assistant_sessions']!;
  final recordSpec = catalog.tables['assistant_session_records']!;
  final forkRecordRows = <String, SyncRow>{};
  for (final row in fork.records) {
    final copy = <String, Object?>{...row, 'session_id': forkId};
    forkRecordRows[recordSpec.rowKey(copy)] = copy;
  }
  final forkTables = <String, Map<String, SyncRow>>{
    'assistant_sessions': {sessionSpec.rowKey(forkSession): forkSession},
    if (forkRecordRows.isNotEmpty)
      'assistant_session_records': forkRecordRows,
  };
  return [
    main,
    AggregateMergeOutcome(
      kind: kind,
      groupKey: forkGroupKey,
      aggregateId: forkAggregateId,
      label: forkTitle,
      baseTables: const {},
      localTables: const {},
      remoteTables: const {},
      mergedTables: forkTables,
      wholeRequired: false,
      wholeReason: null,
      fieldConflicts: const [],
      synthetic: true,
      originAggregateId: aggregateId,
    ),
  ];
}

class _SessionFork {
  _SessionFork({
    required this.id,
    required this.records,
    required this.metadata,
    required this.updatedAt,
  });

  final String id;
  final List<SyncRow> records;
  final SyncRow? metadata;
  final Object? updatedAt;
}

List<SyncRow> _stripSessionId(Iterable<SyncRow> rows) => [
  for (final row in rows)
    {...row}..remove('session_id'),
];

bool _recordsEqual(List<SyncRow> a, List<SyncRow> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (!jsonValuesEqual(a[index], b[index])) return false;
  }
  return true;
}

bool _isPrefix(List<SyncRow> prefix, List<SyncRow> longer) {
  if (prefix.length > longer.length) return false;
  for (var index = 0; index < prefix.length; index++) {
    if (!jsonValuesEqual(prefix[index], longer[index])) return false;
  }
  return true;
}

int _commonPrefixLength(List<SyncRow> a, List<SyncRow> b) {
  final limit = a.length < b.length ? a.length : b.length;
  var length = 0;
  while (length < limit && jsonValuesEqual(a[length], b[length])) {
    length++;
  }
  return length;
}

int _lastTimestamp(List<SyncRow> rows) => rows.isEmpty
    ? -1
    : ((rows.last['timestamp'] as num?)?.toInt() ?? -1);

String _recordsDigest(List<SyncRow> rows) => sha256String(
  canonicalJson([for (final row in rows) _sortedRow(row)]),
);

String _aggregateLabel(
  SyncAggregateKind kind,
  String groupKey,
  List<AggregateRows?> sources,
) {
  SyncRow? firstRow(String table) {
    for (final source in sources) {
      final rows = source?.tables[table]?.values;
      if (rows != null && rows.isNotEmpty) return rows.first;
    }
    return null;
  }

  final fallback = _groupFirstValue(groupKey);
  String text(Object? value, String fallbackText) {
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return fallbackText;
    return raw.length > 60 ? '${raw.substring(0, 60)}…' : raw;
  }

  switch (kind) {
    case SyncAggregateKind.mission:
      return text(firstRow('missions')?['title'], fallback);
    case SyncAggregateKind.goal:
      return text(firstRow('goals')?['title'], fallback);
    case SyncAggregateKind.record:
      final row = firstRow('records');
      return text(
        row?['content'] ?? row?['attachment_file_name'] ?? row?['type'],
        fallback,
      );
    case SyncAggregateKind.session:
      return text(firstRow('assistant_sessions')?['title'], fallback);
    case SyncAggregateKind.assistantNote:
      return text(firstRow('assistant_notes')?['title'], fallback);
    case SyncAggregateKind.assistantSkill:
      return text(firstRow('assistant_skills')?['name'], fallback);
    case SyncAggregateKind.analysis:
      return '分析结果 $fallback';
    case SyncAggregateKind.receipt:
      return '操作回执 $fallback';
    case SyncAggregateKind.setting:
      return '业务设置 $fallback';
  }
}

String _groupFirstValue(String groupKey) {
  try {
    final decoded = jsonDecode(groupKey);
    if (decoded is List && decoded.isNotEmpty) {
      return decoded.first?.toString() ?? '';
    }
  } catch (_) {
    // 非法分组键退回原文。
  }
  return groupKey;
}
