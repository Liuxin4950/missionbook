import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_compatibility.dart';
import 'package:mission_book/application/assistant/development_workbench.dart';

class _CountingCarrier extends DshCarrier {
  _CountingCarrier({
    this.allowed = true,
    this.results = const {},
    this.denied = const {},
  });

  final bool allowed;
  final Map<String, RpcResult> results;
  final Set<String> denied;
  final arguments = <String, Map<String, Object?>>{};
  final List<String> calls = [];

  @override
  String get kind => 'fake';

  @override
  DshTracer? get tracer => null;

  @override
  bool allowsEndpoint(String endpoint) => allowed && !denied.contains(endpoint);

  @override
  Future<RpcResult> call(
    String endpoint,
    Map<String, Object?> args, {
    Duration? timeout,
  }) async {
    calls.add(endpoint);
    arguments[endpoint] = args;
    return results[endpoint] ?? const RpcOk(null);
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async =>
      throw StateError('fake carrier cannot open a link');

  @override
  Future<void> close() async {}
}

PluginBundle _bundle(
  String name, {
  bool official = false,
  String? version,
  Map<String, String>? title,
}) => PluginBundle(
  name: name,
  official: official,
  version: version,
  meta: title == null ? null : PluginDisplayMeta(title: LocalizedText(title)),
);

DevelopmentSkillRecord _skill(
  String name, {
  String? path,
  String description = '',
  String? whenToUse,
  bool modelInvocable = true,
}) => DevelopmentSkillRecord(
  info: SkillInfo(
    name: name,
    description: description,
    whenToUse: whenToUse,
    path: path,
    modelInvocable: modelInvocable,
  ),
  source: skillSourceOf(path, '/root/ws'),
);

void main() {
  group('skillSourceOf', () {
    test('项目技能只属于当前工作区的技能目录', () {
      expect(
        skillSourceOf('/root/ws/.dsh/skills/demo/SKILL.md', '/root/ws'),
        DevelopmentSkillSource.project,
      );
      expect(
        skillSourceOf('/root/ws/.agents/skills/demo/SKILL.md', '/root/ws'),
        DevelopmentSkillSource.project,
      );
      expect(
        skillSourceOf('/root/ws/.dsh/skills/demo/SKILL.md', '/root/ws/'),
        DevelopmentSkillSource.project,
      );
    });

    test('用户技能来自 /root 或 ~ 下的同名目录', () {
      expect(
        skillSourceOf('/root/.dsh/skills/demo/SKILL.md', '/root/ws'),
        DevelopmentSkillSource.user,
      );
      expect(
        skillSourceOf('/root/.agents/skills/demo/SKILL.md', '/root/ws'),
        DevelopmentSkillSource.user,
      );
      expect(
        skillSourceOf('~/.dsh/skills/demo/SKILL.md', ''),
        DevelopmentSkillSource.user,
      );
      expect(
        skillSourceOf('~/.agents/skills/demo/SKILL.md', '/root/ws'),
        DevelopmentSkillSource.user,
      );
    });

    test('工作区为 /root 时用户技能根优先，真正的项目技能仍归项目', () {
      // DSH 用户级技能位于 /root/.dsh/skills，即使当前工作区就是 /root。
      expect(
        skillSourceOf('/root/.dsh/skills/missionbook-test/SKILL.md', '/root'),
        DevelopmentSkillSource.user,
      );
      // 工作区子目录下的 .dsh/skills 才是项目技能。
      expect(
        skillSourceOf(
          '/root/ws/.dsh/skills/missionbook-test/SKILL.md',
          '/root/ws',
        ),
        DevelopmentSkillSource.project,
      );
    });

    test('其余路径与空路径视为内置技能', () {
      expect(
        skillSourceOf('/opt/dsh/skills/demo/SKILL.md', '/root/ws'),
        DevelopmentSkillSource.builtIn,
      );
      expect(skillSourceOf(null, '/root/ws'), DevelopmentSkillSource.builtIn);
      expect(skillSourceOf('  ', '/root/ws'), DevelopmentSkillSource.builtIn);
      // 相似前缀不能被误判为项目目录。
      expect(
        skillSourceOf('/root/ws-other/.dsh/skills/demo/SKILL.md', '/root/ws'),
        DevelopmentSkillSource.builtIn,
      );
    });
  });

  group('groupSkills', () {
    test('按项目、用户、内置稳定排序', () {
      final groups = groupSkills([
        _skill('zeta', path: '/opt/dsh/skills/zeta/SKILL.md'),
        _skill('beta', path: '/root/ws/.dsh/skills/beta/SKILL.md'),
        _skill('gamma', path: '/root/.agents/skills/gamma/SKILL.md'),
        _skill('alpha', path: '/root/ws/.dsh/skills/alpha/SKILL.md'),
      ]);

      expect(groups.map((group) => group.source), [
        DevelopmentSkillSource.project,
        DevelopmentSkillSource.user,
        DevelopmentSkillSource.builtIn,
      ]);
      expect(groups.first.skills.map((item) => item.info.name), [
        'alpha',
        'beta',
      ]);
      expect(groups[1].skills.single.info.name, 'gamma');
      expect(groups.last.skills.single.info.name, 'zeta');
      expect(groups.map((group) => group.title), ['项目技能', '用户技能', '内置技能']);
    });

    test('搜索匹配名称、说明、场景与路径，并省略空分组', () {
      final records = [
        _skill(
          'alpha',
          path: '/root/ws/.dsh/skills/alpha/SKILL.md',
          description: '整理发布说明',
          whenToUse: '发布前检查',
        ),
        _skill('beta', path: '/root/.dsh/skills/beta/SKILL.md'),
      ];
      expect(
        groupSkills(records, query: 'alpha').single.skills.single.info.name,
        'alpha',
      );
      expect(
        groupSkills(records, query: '发布前').single.source,
        DevelopmentSkillSource.project,
      );
      expect(
        groupSkills(records, query: '/root/.dsh').single.source,
        DevelopmentSkillSource.user,
      );
      expect(groupSkills(records, query: 'missing'), isEmpty);
      expect(groupSkills(records, query: '  '), hasLength(2));
    });
  });

  group('groupBundles 与标题', () {
    test('官方与第三方分组，本地化标题优先中文', () {
      final groups = groupBundles([
        _bundle(
          '@deepseek-ai/dsh-demo',
          version: '1.2.0',
          title: const {'zh': '官方甲', 'en': 'Official A'},
        ),
        _bundle('third-party', version: '0.1.0', title: const {'zh': '第三方乙'}),
        _bundle('official-flag', official: true),
      ]);

      expect(groups, hasLength(2));
      expect(groups.first.official, isTrue);
      expect(groups.first.title, 'DSH 官方');
      final officialNames = {
        for (final bundle in groups.first.bundles) bundle.name,
      };
      expect(officialNames, {'@deepseek-ai/dsh-demo', 'official-flag'});
      final demo = groups.first.bundles.firstWhere(
        (bundle) => bundle.name == '@deepseek-ai/dsh-demo',
      );
      expect(pluginBundleDisplayTitle(demo), '官方甲');
      expect(
        pluginBundleDisplayTitle(
          groups.first.bundles.firstWhere(
            (bundle) => bundle.name == 'official-flag',
          ),
        ),
        'official-flag',
      );
      expect(groups.last.official, isFalse);
      expect(groups.last.title, '第三方');
      expect(groups.last.bundles.single.name, 'third-party');
    });

    test('搜索按标题、包名与版本匹配', () {
      final bundles = [
        _bundle('@deepseek-ai/dsh-demo', title: const {'zh': '演示插件'}),
        _bundle('third-party', version: '9.9.9'),
      ];
      final official = groupBundles(bundles, query: '演示');
      expect(official.single.official, isTrue);
      final third = groupBundles(bundles, query: '9.9.9');
      expect(third.single.official, isFalse);
      expect(groupBundles(bundles, query: 'none'), isEmpty);
    });

    test('Loader 条目搜索与标题回退', () {
      const entry = PluginEntry(
        entryId: 'entry-1',
        moduleName: '@scope/module',
        meta: PluginDisplayMeta(
          title: LocalizedText({'zh': '条目甲', 'en': 'Entry A'}),
        ),
      );
      expect(pluginEntryDisplayTitle(entry), '条目甲');
      expect(pluginEntryMatchesSearch(entry, '条目'), isTrue);
      expect(pluginEntryMatchesSearch(entry, 'scope'), isTrue);
      expect(pluginEntryMatchesSearch(entry, 'other'), isFalse);
    });
  });

  test('用户主目录和未知目录不能创建项目范围技能', () {
    for (final path in ['/root', '/root/', '~/', '']) {
      expect(projectSkillCreationRestriction(path), isNotNull);
    }
    expect(projectSkillCreationRestriction('/root/project'), isNull);
  });

  test('新建技能模板包含目标路径与 frontmatter', () {
    final template = buildDevelopmentSkillTemplate('整理发布说明');
    expect(template, contains('.dsh/skills/整理发布说明/SKILL.md'));
    expect(template, contains('name: 整理发布说明'));
    expect(template, contains('frontmatter'));
  });

  group('DshDevelopmentWorkbenchLoader', () {
    test('能力全部缺失时不发送任何请求', () async {
      final carrier = _CountingCarrier(allowed: false);
      final loader = DshDevelopmentWorkbenchLoader(
        DshClient.withCarrier(carrier),
      );

      final snapshot = await loader.load(
        sessionId: 's1',
        workspacePath: '/root/ws',
        features: const DevelopmentFeatureSupport(),
      );

      expect(carrier.calls, isEmpty);
      expect(snapshot.sessionId, 's1');
      expect(snapshot.bundles, isEmpty);
      expect(snapshot.plugins, isEmpty);
      expect(snapshot.skills, isEmpty);
      expect(
        () => loader.setBundleEnabled('demo', true),
        throwsA(isA<DshRemoteException>()),
      );
      expect(
        () => loader.setPluginEnabled('entry', true),
        throwsA(isA<DshRemoteException>()),
      );
      await expectLater(
        loader.readSkillDocument('s1', '/root/ws/SKILL.md'),
        throwsA(isA<DshRemoteException>()),
      );
      expect(carrier.calls, isEmpty);
    });

    test('能力可用时只调用对应端点', () async {
      final carrier = _CountingCarrier();
      final loader = DshDevelopmentWorkbenchLoader(
        DshClient.withCarrier(carrier),
      );

      await loader.load(
        sessionId: 's1',
        workspacePath: '/root/ws',
        features: const DevelopmentFeatureSupport(
          canReadPluginBundles: true,
          canReadPluginEntries: true,
          canReadSkills: true,
        ),
      );

      expect(carrier.calls, [
        'pluginManager/listBundles',
        'pluginManager/listPlugins',
        'skills/list',
      ]);
    });

    const responses = <String, RpcResult>{
      'pluginManager/listBundles': RpcOk([
        {'name': 'bundle'},
      ]),
      'pluginManager/listPlugins': RpcOk([
        {'entryId': 'loader'},
      ]),
      'skills/list': RpcOk({
        'skills': [
          {'name': 'review'},
        ],
      }),
    };
    for (final endpoint in responses.keys) {
      test('$endpoint 读取失败只影响该列表', () async {
        const failure = DshRemoteException('METHOD_NOT_ALLOWED', 'denied');
        final carrier = _CountingCarrier(
          results: {...responses, endpoint: const RpcError(failure)},
        );
        final client = DshClient.withCarrier(carrier);
        final snapshot = await DshDevelopmentWorkbenchLoader(client).load(
          sessionId: 's1',
          workspacePath: '/root/ws',
          features: DevelopmentFeatureSupport.fromClient(client),
        );
        expect(
          snapshot.bundleError,
          endpoint == 'pluginManager/listBundles' ? failure : null,
        );
        expect(
          snapshot.pluginError,
          endpoint == 'pluginManager/listPlugins' ? failure : null,
        );
        expect(snapshot.skillError, endpoint == 'skills/list' ? failure : null);
        expect(
          snapshot.bundles.length,
          endpoint == 'pluginManager/listBundles' ? 0 : 1,
        );
        expect(
          snapshot.plugins.length,
          endpoint == 'pluginManager/listPlugins' ? 0 : 1,
        );
        expect(snapshot.skills.length, endpoint == 'skills/list' ? 0 : 1);
        expect(carrier.arguments['skills/list'], {
          'request': {'sessionId': 's1'},
        });
      });
    }

    for (final missing in ['workspaceFiles/stat', 'workspaceFiles/readBytes']) {
      test('缺少 $missing 时不开始文件读取，技能列表独立可用', () async {
        final carrier = _CountingCarrier(
          denied: {
            missing,
            'pluginManager/listBundles',
            'pluginManager/listPlugins',
          },
          results: responses,
        );
        final client = DshClient.withCarrier(carrier);
        final loader = DshDevelopmentWorkbenchLoader(client);
        final features = DevelopmentFeatureSupport.fromClient(client);
        expect(
          DevelopmentFeatureSupport.fromProbe(
            client.supportsEndpoint,
            canReadFileBytes: true,
            canReadRuntimeCapabilities: false,
            canReachBridge: false,
          ).canReadSkillFiles,
          isFalse,
        );
        final snapshot = await loader.load(
          sessionId: 's1',
          workspacePath: '/',
          features: features,
        );
        expect(snapshot.skills.single.info.name, 'review');
        await expectLater(
          loader.readSkillDocument('s1', '/SKILL.md'),
          throwsA(isA<DshRemoteException>()),
        );
        expect(carrier.calls, ['skills/list']);
      });
    }

    test('DevelopmentSkillIndex 与 DevelopmentBundleIndex 重复查询结果稳定一致', () {
      final skills = [
        const DevelopmentSkillRecord(
          info: SkillInfo(
            name: 'zebra',
            description: 'check style',
            path: '/root/ws/.dsh/skills/zebra/SKILL.md',
          ),
          source: DevelopmentSkillSource.project,
        ),
        const DevelopmentSkillRecord(
          info: SkillInfo(
            name: 'alpha',
            description: 'deploy helper',
            path: '/root/.dsh/skills/alpha/SKILL.md',
          ),
          source: DevelopmentSkillSource.user,
        ),
      ];
      final skillIndex = DevelopmentSkillIndex(skills);
      expect(skillIndex.groups().length, 2);
      expect(skillIndex.groups(query: 'deploy').single.skills.single.info.name, 'alpha');
      expect(skillIndex.groups(query: '  '), same(skillIndex.groups()));

      const bundles = [
        PluginBundle(
          name: '@deepseek-ai/team',
          official: true,
          enabled: true,
          meta: PluginDisplayMeta(title: LocalizedText({'zh': '团队'})),
        ),
        PluginBundle(
          name: 'community-helper',
          official: false,
          enabled: true,
        ),
      ];
      final bundleIndex = DevelopmentBundleIndex(bundles);
      expect(bundleIndex.groups().length, 2);
      expect(bundleIndex.groups(query: '团队').single.bundles.single.name, '@deepseek-ai/team');
      expect(bundleIndex.groups(query: ''), same(bundleIndex.groups()));

      const entry = PluginEntry(
        entryId: 'entry-1',
        moduleName: 'custom-mod',
        enabled: true,
        meta: PluginDisplayMeta(
          title: LocalizedText({'zh': '调试工具'}),
          description: LocalizedText({'zh': '检查日志'}),
        ),
      );
      expect(pluginEntryMatchesSearch(entry, 'custom'), isTrue);
      expect(pluginEntryMatchesSearch(entry, '调试工具 custom-mod'), isTrue);
      expect(pluginEntryMatchesSearch(entry, '不存在'), isFalse);
    });

    test('没有会话时即使支持技能也不读取技能列表', () async {
      final carrier = _CountingCarrier();
      final loader = DshDevelopmentWorkbenchLoader(
        DshClient.withCarrier(carrier),
      );

      await loader.load(
        sessionId: '',
        workspacePath: '/root/ws',
        features: const DevelopmentFeatureSupport(canReadSkills: true),
      );

      expect(carrier.calls, isEmpty);
    });
  });
}
