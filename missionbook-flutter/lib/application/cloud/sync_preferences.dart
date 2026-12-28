/// 云端快照同步可细分的业务数据类别。
///
/// 任务、独立记录与 AI 记忆在 SQLite 层存在指向 `goals` / `goal_nodes` 的外键，
/// 因此开启它们时会自动包含「目标与大纲」；AI 会话与分析总结完全独立，可自由单独开关。
enum SyncScopeCategory {
  goals(
    label: '目标与大纲',
    shortLabel: '目标',
    description: '目标、大纲节点、导入回执与相关业务设置',
    dependsOnGoals: false,
  ),
  tasks(
    label: '任务与执行',
    shortLabel: '任务',
    description: '任务、排期、执行记录、材料、复盘报告与操作回执',
    dependsOnGoals: true,
  ),
  records(
    label: '独立记录',
    shortLabel: '记录',
    description: '随手记录与附件材料',
    dependsOnGoals: true,
  ),
  sessions(
    label: 'AI 会话',
    shortLabel: 'AI 会话',
    description: 'AI 规划对话、消息、附件与会话文件夹（不含 DSH）',
    dependsOnGoals: false,
  ),
  memory(
    label: 'AI 记忆',
    shortLabel: 'AI 记忆',
    description: 'AI 日记本长期记忆、主题与历史版本',
    dependsOnGoals: true,
  ),
  analysis(
    label: '分析与总结',
    shortLabel: '分析总结',
    description: '已生成的目标、节点与任务分析总结',
    dependsOnGoals: false,
  );

  const SyncScopeCategory({
    required this.label,
    required this.shortLabel,
    required this.description,
    required this.dependsOnGoals,
  });

  final String label;
  final String shortLabel;
  final String description;

  /// 是否因数据库外键约束而依赖 [SyncScopeCategory.goals]。
  final bool dependsOnGoals;

  static SyncScopeCategory? tryParse(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return null;
  }
}

/// 本设备的云端业务同步范围（与模型配置同步独立）。
class SyncScope {
  factory SyncScope(Iterable<SyncScopeCategory> categories) {
    final normalized = _normalize(categories);
    return SyncScope._(Set.unmodifiable(normalized));
  }

  const SyncScope._(this.categories);

  /// 全部业务类别（默认与历史行为一致）。
  static const all = SyncScope._({
    SyncScopeCategory.goals,
    SyncScopeCategory.tasks,
    SyncScopeCategory.records,
    SyncScopeCategory.sessions,
    SyncScopeCategory.memory,
    SyncScopeCategory.analysis,
  });

  /// 仅同步目标与任务执行（不同步 AI 会话/记忆/总结）。
  static const tasksAndGoals = SyncScope._({
    SyncScopeCategory.goals,
    SyncScopeCategory.tasks,
  });

  /// 仅同步 AI 会话（不同步任务与目标）。
  static const sessionsOnly = SyncScope._({SyncScopeCategory.sessions});

  /// 暂停全部业务数据同步（不影响独立开关的模型配置同步）。
  static const none = SyncScope._({});

  final Set<SyncScopeCategory> categories;

  bool get isAll => categories.length == SyncScopeCategory.values.length;
  bool get isEmpty => categories.isEmpty;
  bool get isNotEmpty => categories.isNotEmpty;

  bool contains(SyncScopeCategory category) => categories.contains(category);

  /// 切换单个类别，自动维护 `goals` 外键依赖闭合。
  SyncScope withCategory(SyncScopeCategory category, bool enabled) {
    final next = Set<SyncScopeCategory>.of(categories);
    if (enabled) {
      next.add(category);
      if (category.dependsOnGoals) next.add(SyncScopeCategory.goals);
    } else {
      next.remove(category);
      if (category == SyncScopeCategory.goals) {
        next.removeWhere((item) => item.dependsOnGoals);
      }
    }
    return SyncScope(next);
  }

  String get summaryLabel {
    if (isAll) return '全部业务数据';
    if (isEmpty) return '已暂停业务数据同步';
    final ordered = [
      for (final category in SyncScopeCategory.values)
        if (categories.contains(category)) category.shortLabel,
    ];
    return ordered.join(' · ');
  }

  List<String> toJson() => [
    for (final category in SyncScopeCategory.values)
      if (categories.contains(category)) category.name,
  ];

  /// 缺失或损坏时回退到 [SyncScope.all]；显式空数组解析为 [SyncScope.none]。
  static SyncScope fromJson(Object? raw) {
    if (raw is! List) return SyncScope.all;
    final parsed = <SyncScopeCategory>{};
    for (final item in raw) {
      final category = SyncScopeCategory.tryParse(item);
      if (category != null) parsed.add(category);
    }
    if (parsed.isEmpty && raw.isNotEmpty) return SyncScope.all;
    return SyncScope(parsed);
  }

  static Set<SyncScopeCategory> _normalize(
    Iterable<SyncScopeCategory> raw,
  ) {
    final next = Set<SyncScopeCategory>.of(raw);
    if (next.any((item) => item.dependsOnGoals)) {
      next.add(SyncScopeCategory.goals);
    }
    return next;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncScope &&
          categories.length == other.categories.length &&
          categories.containsAll(other.categories);

  @override
  int get hashCode => Object.hashAllUnordered(categories);

  @override
  String toString() => 'SyncScope(${toJson().join(', ')})';
}

/// 仅控制本设备的同步自动化与业务同步范围；偏好属于设备状态，不进入同步快照或本地备份。
class SyncPreferences {
  const SyncPreferences({this.automatic = true, this.scope = SyncScope.all});

  final bool automatic;
  final SyncScope scope;

  SyncPreferences copyWith({bool? automatic, SyncScope? scope}) =>
      SyncPreferences(
        automatic: automatic ?? this.automatic,
        scope: scope ?? this.scope,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncPreferences &&
          automatic == other.automatic &&
          scope == other.scope;

  @override
  int get hashCode => Object.hash(automatic, scope);
}

/// 偏好属于设备状态，不包含在同步快照或本地备份中。
abstract interface class SyncPreferencesStore {
  Future<SyncPreferences> readSyncPreferences();
  Future<void> writeSyncPreferences(SyncPreferences preferences);
}
