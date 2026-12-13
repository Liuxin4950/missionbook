import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

import 'development_compatibility.dart';

/// 技能来源：由技能文件路径判定，用于分组与稳定排序。
enum DevelopmentSkillSource { project, user, builtIn }

extension DevelopmentSkillSourceLabel on DevelopmentSkillSource {
  String get label => switch (this) {
    DevelopmentSkillSource.project => '项目技能',
    DevelopmentSkillSource.user => '用户技能',
    DevelopmentSkillSource.builtIn => '内置技能',
  };
}

/// 一条技能及其来源；来源只由路径推导，不写入 DSH 数据。
class DevelopmentSkillRecord {
  const DevelopmentSkillRecord({required this.info, required this.source});

  final SkillInfo info;
  final DevelopmentSkillSource source;
}

/// 工作台一次读取的完整快照；`sessionId` 为空表示当前没有开发会话。
class DevelopmentWorkbenchSnapshot {
  const DevelopmentWorkbenchSnapshot({
    required this.sessionId,
    this.bundles = const [],
    this.plugins = const [],
    this.skills = const [],
    this.features = const DevelopmentFeatureSupport(),
    this.bundleError,
    this.pluginError,
    this.skillError,
  });

  final String sessionId;
  final List<PluginBundle> bundles;
  final List<PluginEntry> plugins;
  final List<DevelopmentSkillRecord> skills;
  final DevelopmentFeatureSupport features;
  final Object? bundleError;
  final Object? pluginError;
  final Object? skillError;
}

/// 插件 bundle 分组：DSH 官方与第三方。
class DevelopmentBundleGroup {
  const DevelopmentBundleGroup({required this.official, required this.bundles});

  final bool official;
  final List<PluginBundle> bundles;

  String get title => official ? 'DSH 官方' : '第三方';
}

/// 技能分组：项目、用户、内置。
class DevelopmentSkillGroup {
  const DevelopmentSkillGroup({required this.source, required this.skills});

  final DevelopmentSkillSource source;
  final List<DevelopmentSkillRecord> skills;

  String get title => source.label;
}

/// 判断技能文件属于项目、用户还是内置。
///
/// 用户技能位于 `/root` 或 `~` 下的 `.dsh/skills`、`.agents/skills`；项目技能
/// 位于当前工作区的同名目录。工作区为 `/root` 时用户根优先，避免把 DSH 用户级
/// 技能误判为项目技能；其余（含没有路径）视为内置。
DevelopmentSkillSource skillSourceOf(String? path, String workspacePath) {
  final normalized = _normalizePath(path);
  if (normalized == null) return DevelopmentSkillSource.builtIn;
  for (final root in const [
    '/root/.dsh/skills',
    '/root/.agents/skills',
    '~/.dsh/skills',
    '~/.agents/skills',
  ]) {
    if (_isUnder(normalized, root)) return DevelopmentSkillSource.user;
  }
  final workspace = _normalizePath(workspacePath);
  if (workspace != null) {
    for (final folder in const ['.dsh/skills', '.agents/skills']) {
      if (_isUnder(normalized, _join(workspace, folder))) {
        return DevelopmentSkillSource.project;
      }
    }
  }
  return DevelopmentSkillSource.builtIn;
}

/// 按来源分组并按名称稳定排序，同时支持名称、说明、场景和路径搜索。
List<DevelopmentSkillGroup> groupSkills(
  List<DevelopmentSkillRecord> skills, {
  String query = '',
}) => DevelopmentSkillIndex(skills).groups(query: query);

/// 技能分组索引：构造时预排序并缓存全量分组，搜索按需构造小写检索文本。
class DevelopmentSkillIndex {
  DevelopmentSkillIndex(List<DevelopmentSkillRecord> skills) {
    final sorted = <_IndexedSkill>[
      for (final record in skills) _IndexedSkill(record),
    ]..sort((left, right) {
      final bySource = left.record.source.index.compareTo(
        right.record.source.index,
      );
      if (bySource != 0) return bySource;
      final byName = left.nameLower.compareTo(right.nameLower);
      if (byName != 0) return byName;
      return left.path.compareTo(right.path);
    });
    _entries = sorted;
    _allGroups = _group(_entries);
  }

  late final List<_IndexedSkill> _entries;
  late final List<DevelopmentSkillGroup> _allGroups;

  List<DevelopmentSkillGroup> groups({String query = ''}) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return _allGroups;
    return _group(
      _entries.where((entry) => entry.searchText.contains(normalized)),
    );
  }

  /// entries 已按来源排序，顺序切段即可，避免多次扫描。
  static List<DevelopmentSkillGroup> _group(Iterable<_IndexedSkill> entries) {
    final groups = <DevelopmentSkillGroup>[];
    DevelopmentSkillSource? currentSource;
    List<DevelopmentSkillRecord>? current;
    for (final entry in entries) {
      if (entry.record.source != currentSource) {
        if (current != null) {
          groups.add(
            DevelopmentSkillGroup(source: currentSource!, skills: current),
          );
        }
        currentSource = entry.record.source;
        current = <DevelopmentSkillRecord>[];
      }
      current!.add(entry.record);
    }
    if (current != null && current.isNotEmpty) {
      groups.add(DevelopmentSkillGroup(source: currentSource!, skills: current));
    }
    return groups;
  }
}

class _IndexedSkill {
  _IndexedSkill(this.record)
    : nameLower = record.info.name.toLowerCase(),
      path = record.info.path ?? '';

  final DevelopmentSkillRecord record;
  final String nameLower;
  final String path;

  String? _searchText;

  String get searchText => _searchText ??= _buildSearchText([
    record.info.name,
    record.info.description,
    record.info.whenToUse,
    record.info.path,
    record.source.label,
  ]);
}

/// bundle 是否属于 DSH 官方：显式标记，或包名位于 `@deepseek-ai/` 作用域。
bool isOfficialPluginBundle(PluginBundle bundle) =>
    bundle.official || bundle.name.startsWith('@deepseek-ai/');

/// bundle 展示标题优先使用本地化标题，缺失时回退包名。
String pluginBundleDisplayTitle(PluginBundle bundle, [String locale = 'zh']) =>
    bundle.meta?.title?.resolve(locale) ?? bundle.name;

/// Loader 条目展示标题优先使用本地化标题，缺失时回退模块名。
String pluginEntryDisplayTitle(PluginEntry entry, [String locale = 'zh']) =>
    entry.meta?.title?.resolve(locale) ??
    (entry.moduleName.isEmpty ? entry.entryId : entry.moduleName);

String? pluginEntrySummary(PluginEntry entry, [String locale = 'zh']) =>
    entry.meta?.description?.resolve(locale);

/// Loader 条目搜索：标题、模块名、entryId 与说明。
bool pluginEntryMatchesSearch(PluginEntry entry, String query) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return true;
  final title = pluginEntryDisplayTitle(entry);
  final summary = pluginEntrySummary(entry);
  if (!normalized.contains(' ')) {
    return title.toLowerCase().contains(normalized) ||
        entry.moduleName.toLowerCase().contains(normalized) ||
        entry.entryId.toLowerCase().contains(normalized) ||
        (summary != null && summary.toLowerCase().contains(normalized));
  }
  return _buildSearchText([
    title,
    entry.moduleName,
    entry.entryId,
    summary,
  ]).contains(normalized);
}

/// 按 DSH 官方/第三方分组并按标题稳定排序，同时支持搜索。
List<DevelopmentBundleGroup> groupBundles(
  List<PluginBundle> bundles, {
  String query = '',
}) => DevelopmentBundleIndex(bundles).groups(query: query);

/// bundle 分组索引：构造时预排序并缓存全量分组，搜索按需构造小写检索文本。
class DevelopmentBundleIndex {
  DevelopmentBundleIndex(List<PluginBundle> bundles) {
    final sorted = <_IndexedBundle>[
      for (final bundle in bundles) _IndexedBundle(bundle),
    ]..sort((left, right) {
      final byTitle = left.titleLower.compareTo(right.titleLower);
      if (byTitle != 0) return byTitle;
      return left.bundle.name.compareTo(right.bundle.name);
    });
    _entries = sorted;
    _allGroups = _group(_entries);
  }

  late final List<_IndexedBundle> _entries;
  late final List<DevelopmentBundleGroup> _allGroups;

  List<DevelopmentBundleGroup> groups({String query = ''}) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return _allGroups;
    return _group(
      _entries.where((entry) => entry.searchText.contains(normalized)),
    );
  }

  static List<DevelopmentBundleGroup> _group(Iterable<_IndexedBundle> entries) {
    final official = <PluginBundle>[];
    final thirdParty = <PluginBundle>[];
    for (final entry in entries) {
      (entry.official ? official : thirdParty).add(entry.bundle);
    }
    return [
      if (official.isNotEmpty)
        DevelopmentBundleGroup(official: true, bundles: official),
      if (thirdParty.isNotEmpty)
        DevelopmentBundleGroup(official: false, bundles: thirdParty),
    ];
  }
}

class _IndexedBundle {
  _IndexedBundle(this.bundle)
    : titleLower = pluginBundleDisplayTitle(bundle).toLowerCase(),
      official = isOfficialPluginBundle(bundle);

  final PluginBundle bundle;
  final String titleLower;
  final bool official;

  String? _searchText;

  String get searchText => _searchText ??= _buildSearchText([
    pluginBundleDisplayTitle(bundle),
    bundle.name,
    bundle.version,
    bundle.summary(),
  ]);
}

String _buildSearchText(List<String?> parts) {
  final buffer = StringBuffer();
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    if (part == null || part.isEmpty) continue;
    if (buffer.isNotEmpty) buffer.write(' ');
    buffer.write(part);
  }
  return buffer.toString().toLowerCase();
}

/// 在用户主目录创建相对的 `.dsh/skills` 会得到用户级技能。
String? projectSkillCreationRestriction(String workspacePath) {
  final workspace = _normalizePath(workspacePath);
  if (workspace == null) return '当前会话的工作目录未知。';
  final root = _join(workspace, '.dsh/skills');
  if (skillSourceOf(root, workspace) == DevelopmentSkillSource.user) {
    return '当前会话位于用户主目录，请在项目目录打开会话后创建项目技能。';
  }
  return null;
}

/// 「新建项目技能」填入输入框的结构化提示；App 不直接写技能文件。
String buildDevelopmentSkillTemplate(String name) {
  final value = name.trim();
  return '''请在本机开发环境创建项目技能，目标文件是 `.dsh/skills/$value/SKILL.md`（相对当前工作区）。

要求：
1. frontmatter 使用以下字段：
---
name: $value
description: 说明这个技能做什么、何时使用
---
2. 正文写明适用场景、触发条件和具体步骤，命令需注明工作目录。
3. 标出需要用户确认的危险操作，以及失败后的恢复方式。
4. 创建后确认文件路径和内容，不要修改其他技能或 DSH 安装目录。

请先读取现有项目结构，再创建文件。''';
}

/// 工作台读取与开关的窄接口；测试可注入不访问 DSH 的实现。
abstract interface class DevelopmentWorkbenchLoader {
  Future<DevelopmentWorkbenchSnapshot> load({
    required String sessionId,
    required String workspacePath,
    required DevelopmentFeatureSupport features,
  });

  Future<PluginOperationResult> setBundleEnabled(String name, bool enabled);

  Future<PluginOperationResult> setPluginEnabled(String entryId, bool enabled);

  Future<String> readSkillDocument(String sessionId, String path);
}

/// 生产加载器：只调用当前能力快照允许的 DSH 官方端点。
class DshDevelopmentWorkbenchLoader implements DevelopmentWorkbenchLoader {
  DshDevelopmentWorkbenchLoader(this._client);

  final DshClient _client;

  @override
  Future<DevelopmentWorkbenchSnapshot> load({
    required String sessionId,
    required String workspacePath,
    required DevelopmentFeatureSupport features,
  }) async {
    Future<({List<T> items, Object? error})> read<T>(
      bool supported,
      Future<List<T>> Function() request,
    ) async {
      if (!supported) return (items: <T>[], error: null);
      try {
        return (items: await request(), error: null);
      } catch (error) {
        return (items: <T>[], error: error);
      }
    }

    final (bundles, plugins, skills) = await (
      read(features.canReadPluginBundles, _client.listBundles),
      read(features.canReadPluginEntries, _client.listPlugins),
      read(
        features.canReadSkills && sessionId.isNotEmpty,
        () => _client.listSkills(sessionId),
      ),
    ).wait;
    return DevelopmentWorkbenchSnapshot(
      sessionId: sessionId,
      bundles: bundles.items,
      plugins: plugins.items,
      bundleError: bundles.error,
      pluginError: plugins.error,
      skillError: skills.error,
      skills: [
        for (final skill in skills.items)
          DevelopmentSkillRecord(
            info: skill,
            source: skillSourceOf(skill.path, workspacePath),
          ),
      ],
      features: features,
    );
  }

  @override
  Future<PluginOperationResult> setBundleEnabled(String name, bool enabled) {
    if (!_client.supportsEndpoint('pluginManager/setBundleEnabled')) {
      throw const DshRemoteException(
        'pluginManager/unsupported',
        '当前连接不支持切换插件 bundle。',
      );
    }
    return _client.setBundleEnabled(name, enabled);
  }

  @override
  Future<PluginOperationResult> setPluginEnabled(String entryId, bool enabled) {
    if (!_client.supportsEndpoint('pluginManager/setPluginEnabled')) {
      throw const DshRemoteException(
        'pluginManager/unsupported',
        '当前连接不支持切换 Loader 条目。',
      );
    }
    return _client.setPluginEnabled(entryId, enabled);
  }

  @override
  Future<String> readSkillDocument(String sessionId, String path) async {
    if (!DevelopmentFeatureSupport.fromClient(_client).canReadSkillFiles) {
      throw const DshRemoteException(
        'workspace-file/unsupported',
        '当前连接不支持读取技能文件。',
      );
    }
    final bytes = await _client.readFileBytes(
      sessionId,
      path,
      maxBytes: 256 * 1024,
    );
    return utf8.decode(bytes, allowMalformed: true);
  }
}

typedef DevelopmentWorkbenchLoaderFactory =
    DevelopmentWorkbenchLoader Function(DshClient client);

String? _normalizePath(String? value) {
  if (value == null) return null;
  var text = value.trim().replaceAll(r'\', '/');
  if (text.isEmpty) return null;
  while (text.length > 1 && text.endsWith('/')) {
    text = text.substring(0, text.length - 1);
  }
  return text;
}

String _join(String root, String relative) =>
    root == '/' ? '/$relative' : '$root/$relative';

bool _isUnder(String path, String root) =>
    path == root || path.startsWith('$root/');
