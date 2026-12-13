import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_compatibility.dart';

void main() {
  group('DSH 版本兼容分类', () {
    test('已验证范围包含 0.2.x 与 0.3.x 及其预发布版本', () {
      expect(
        classifyDshVersion('0.2.0'),
        DevelopmentCompatibilityState.verified,
      );
      expect(
        classifyDshVersion('0.2.2-rc.1'),
        DevelopmentCompatibilityState.verified,
      );
      expect(
        classifyDshVersion('v0.2.5'),
        DevelopmentCompatibilityState.verified,
      );
      expect(
        classifyDshVersion('0.2.5+build.7'),
        DevelopmentCompatibilityState.verified,
      );
      expect(
        classifyDshVersion('0.3.0-rc.1'),
        DevelopmentCompatibilityState.verified,
      );
      expect(
        classifyDshVersion('0.3.0'),
        DevelopmentCompatibilityState.verified,
      );
      expect(
        classifyDshVersion('0.3.5'),
        DevelopmentCompatibilityState.verified,
      );
    });

    test('低于 0.2.0 视为较旧，0.2.x 预发布仍属已验证', () {
      expect(classifyDshVersion('0.1.9'), DevelopmentCompatibilityState.older);
      expect(
        classifyDshVersion('0.1.0-rc.2'),
        DevelopmentCompatibilityState.older,
      );
      expect(
        classifyDshVersion('0.2.0-rc.1'),
        DevelopmentCompatibilityState.verified,
      );
    });

    test('达到或高于 0.4.0 视为较新', () {
      expect(classifyDshVersion('0.4.0'), DevelopmentCompatibilityState.newer);
      expect(
        classifyDshVersion('0.4.0-rc.1'),
        DevelopmentCompatibilityState.newer,
      );
      expect(classifyDshVersion('1.0.0'), DevelopmentCompatibilityState.newer);
    });

    test('空值和非法文本视为未知', () {
      expect(classifyDshVersion(null), DevelopmentCompatibilityState.unknown);
      expect(classifyDshVersion(''), DevelopmentCompatibilityState.unknown);
      expect(classifyDshVersion('   '), DevelopmentCompatibilityState.unknown);
      expect(
        classifyDshVersion('latest'),
        DevelopmentCompatibilityState.unknown,
      );
      expect(classifyDshVersion('0.2'), DevelopmentCompatibilityState.unknown);
      expect(
        classifyDshVersion('0.2.1..2'),
        DevelopmentCompatibilityState.unknown,
      );
    });
  });

  group('功能能力探测', () {
    test('端点齐全时所有能力可用', () {
      final support = DevelopmentFeatureSupport.fromProbe(
        (_) => true,
        canReadFileBytes: true,
        canReadRuntimeCapabilities: true,
        canReachBridge: true,
      );

      expect(support.canReadPluginBundles, isTrue);
      expect(support.canReadPluginEntries, isTrue);
      expect(support.canTogglePluginBundles, isTrue);
      expect(support.canTogglePluginEntries, isTrue);
      expect(support.canReadSkills, isTrue);
      expect(support.canReadSkillFiles, isTrue);
      expect(support.canReadRuntimeCapabilities, isTrue);
      expect(support.canReachNativeUi, isTrue);
    });

    test('缺失端点时对应能力关闭', () {
      final endpoints = <String>{
        'pluginManager/listBundles',
        'skills/list',
        'workspaceFiles/stat',
      };
      final support = DevelopmentFeatureSupport.fromProbe(
        endpoints.contains,
        canReadFileBytes: false,
        canReadRuntimeCapabilities: false,
        canReachBridge: false,
      );

      expect(support.canReadPluginBundles, isTrue);
      expect(support.canReadPluginEntries, isFalse);
      expect(support.canTogglePluginBundles, isFalse);
      expect(support.canTogglePluginEntries, isFalse);
      expect(support.canReadSkills, isTrue);
      // 能 stat 但不能读字节时，技能文件仍不可预览。
      expect(support.canReadSkillFiles, isFalse);
      expect(support.canReadRuntimeCapabilities, isFalse);
      expect(support.canReachNativeUi, isFalse);
    });
  });

  group('诊断脱敏', () {
    test('带 token 的启动 URL 整段替换', () {
      final redacted = redactDevelopmentDiagnostics(
        'connect http://127.0.0.1:3080/?token=secret-token failed',
      );

      expect(redacted, isNot(contains('secret-token')));
      expect(redacted, contains('http://127.0.0.1/***'));
    });

    test('token、sk 与 Bearer 凭据被替换但错误码保留', () {
      final redacted = redactDevelopmentDiagnostics(
        'token=abc123 code=root_denied key=sk-proj-123 Bearer abc.def',
      );

      expect(redacted, isNot(contains('abc123')));
      expect(redacted, isNot(contains('sk-proj-123')));
      expect(redacted, isNot(contains('abc.def')));
      expect(redacted, contains('token=***'));
      expect(redacted, contains('sk-***'));
      expect(redacted, contains('Bearer ***'));
      expect(redacted, contains('code=root_denied'));
    });

    test('环境变量 Key 被替换', () {
      final redacted = redactDevelopmentDiagnostics(
        'DEEPSEEK_API_KEY=sk-live-secret',
      );

      expect(redacted, isNot(contains('sk-live-secret')));
      expect(redacted, contains('DEEPSEEK_API_KEY=***'));
    });
  });
}
