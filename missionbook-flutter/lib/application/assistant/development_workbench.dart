import 'dart:convert';
import 'package:dsh_client/dsh_client.dart';
import 'development_compatibility.dart';

enum DevelopmentSkillSource { project, user, builtIn }

extension DevelopmentSkillSourceLabel on DevelopmentSkillSource {
  String get label => switch (this) {
    DevelopmentSkillSource.project => '项目技能',
    DevelopmentSkillSource.user => '用户技能',
    DevelopmentSkillSource.builtIn => '内置技能',
  };
}

class DevelopmentSkillRecord {
  const DevelopmentSkillRecord({required this.info, required this.source});
  final SkillInfo info;
  final DevelopmentSkillSource source;
}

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

class DevelopmentBundleGroup {
  const DevelopmentBundleGroup({required this.official, required this.bundles});
  final bool official;
  final List<PluginBundle> bundles;
  String get title => official ? 'DSH 官方' : '第三方';
}

class DevelopmentSkillGroup {
  const DevelopmentSkillGroup({required this.source, required this.skills});
  final DevelopmentSkillSource source;
  final List<DevelopmentSkillRecord> skills;
  String get title => source.label;
}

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

List<DevelopmentSkillGroup> groupSkills(
  List<DevelopmentSkillRecord> skills, {
  String query = '',
}) => DevelopmentSkillIndex(skills).groups(query: query);
typedef _SkillEntry = ({
  DevelopmentSkillRecord record,
  String name,
  String path,
  String search,
});

class DevelopmentSkillIndex {
  DevelopmentSkillIndex(List<DevelopmentSkillRecord> skills) {
    final entries =
        <_SkillEntry>[
          for (final record in skills)
            (
              record: record,
              name: record.info.name.toLowerCase(),
              path: record.info.path ?? '',
              search: _buildSearchText([
                record.info.name,
                record.info.description,
                record.info.whenToUse,
                record.info.path,
                record.source.label,
              ]),
            ),
        ]..sort((left, right) {
          final bySource = left.record.source.index.compareTo(
            right.record.source.index,
          );
          if (bySource != 0) return bySource;
          final byName = left.name.compareTo(right.name);
          return byName != 0 ? byName : left.path.compareTo(right.path);
        });
    _entries = entries;
    _all = _group(entries);
  }
  late final List<_SkillEntry> _entries;
  late final List<DevelopmentSkillGroup> _all;
  List<DevelopmentSkillGroup> groups({String query = ''}) {
    final normalized = query.trim().toLowerCase();
    return normalized.isEmpty
        ? _all
        : _group(_entries.where((entry) => entry.search.contains(normalized)));
  }

  static List<DevelopmentSkillGroup> _group(Iterable<_SkillEntry> entries) {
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
      groups.add(
        DevelopmentSkillGroup(source: currentSource!, skills: current),
      );
    }
    return groups;
  }
}

bool isOfficialPluginBundle(PluginBundle bundle) =>
    bundle.official || bundle.name.startsWith('@deepseek-ai/');
String pluginBundleDisplayTitle(PluginBundle bundle, [String locale = 'zh']) =>
    bundle.meta?.title?.resolve(locale) ?? bundle.name;
String pluginEntryDisplayTitle(PluginEntry entry, [String locale = 'zh']) =>
    entry.meta?.title?.resolve(locale) ??
    (entry.moduleName.isEmpty ? entry.entryId : entry.moduleName);
String? pluginEntrySummary(PluginEntry entry, [String locale = 'zh']) =>
    entry.meta?.description?.resolve(locale);
bool pluginEntryMatchesSearch(PluginEntry entry, String query) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return true;
  final summary = pluginEntrySummary(entry);
  if (!normalized.contains(' ')) {
    return pluginEntryDisplayTitle(entry).toLowerCase().contains(normalized) ||
        entry.moduleName.toLowerCase().contains(normalized) ||
        entry.entryId.toLowerCase().contains(normalized) ||
        (summary?.toLowerCase().contains(normalized) ?? false);
  }
  return _buildSearchText([
    pluginEntryDisplayTitle(entry),
    entry.moduleName,
    entry.entryId,
    summary,
  ]).contains(normalized);
}

List<DevelopmentBundleGroup> groupBundles(
  List<PluginBundle> bundles, {
  String query = '',
}) => DevelopmentBundleIndex(bundles).groups(query: query);
typedef _BundleEntry = ({
  PluginBundle bundle,
  String title,
  bool official,
  String search,
});

class DevelopmentBundleIndex {
  DevelopmentBundleIndex(List<PluginBundle> bundles) {
    final entries =
        <_BundleEntry>[
          for (final bundle in bundles)
            (
              bundle: bundle,
              title: pluginBundleDisplayTitle(bundle).toLowerCase(),
              official: isOfficialPluginBundle(bundle),
              search: _buildSearchText([
                pluginBundleDisplayTitle(bundle),
                bundle.name,
                bundle.version,
                bundle.summary(),
              ]),
            ),
        ]..sort((left, right) {
          final byTitle = left.title.compareTo(right.title);
          return byTitle != 0
              ? byTitle
              : left.bundle.name.compareTo(right.bundle.name);
        });
    _entries = entries;
    _all = _group(entries);
  }
  late final List<_BundleEntry> _entries;
  late final List<DevelopmentBundleGroup> _all;
  List<DevelopmentBundleGroup> groups({String query = ''}) {
    final normalized = query.trim().toLowerCase();
    return normalized.isEmpty
        ? _all
        : _group(_entries.where((entry) => entry.search.contains(normalized)));
  }

  static List<DevelopmentBundleGroup> _group(Iterable<_BundleEntry> entries) {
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

String _buildSearchText(List<String?> parts) => parts
    .where((part) => part != null && part.isNotEmpty)
    .join(' ')
    .toLowerCase();
String? projectSkillCreationRestriction(String workspacePath) {
  final workspace = _normalizePath(workspacePath);
  if (workspace == null) return '当前会话的工作目录未知。';
  final root = _join(workspace, '.dsh/skills');
  return skillSourceOf(root, workspace) == DevelopmentSkillSource.user
      ? '当前会话位于用户主目录，请在项目目录打开会话后创建项目技能。'
      : null;
}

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
    return utf8.decode(
      await _client.readFileBytes(sessionId, path, maxBytes: 256 * 1024),
      allowMalformed: true,
    );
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
