import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_session_features.dart';

void main() {
  test('slash command 解析、中文化合并与过滤解析', () {
    final host = parseDevelopmentCommandList([
      {
        'name': 'compact',
        'description': 'Compact session',
        'definitionId': '@deepseek-ai/dsh-command-compact',
      },
      {
        'name': 'plan',
        'description': 'Plan mode',
        'definitionId': '@deepseek-ai/dsh-plan-mode',
        'input': {'hint': 'Plan prompt'},
      },
      {'name': 'export', 'description': 'Browser export'},
      {'name': 'custom-tool', 'description': 'Custom host command'},
    ]);

    expect(host.map((c) => c.name), ['compact', 'plan', 'custom-tool']);
    expect(host.first.label, '压缩');

    final merged = mergeDevelopmentSlashCommands(
      host,
      skills: const [
        SkillInfo(
          name: 'flutter-test',
          description: 'Run flutter tests',
        ),
        SkillInfo(
          name: 'plan',
          description: 'Duplicate name skipped',
        ),
      ],
    );

    expect(
      merged.map((c) => c.name),
      containsAllInOrder([
        'compact',
        'plan',
        'model',
        'export',
        'new',
        'workbench',
        'custom-tool',
        'flutter-test',
      ]),
    );
    expect(
      merged.where((c) => c.name == 'plan').single.kind,
      DevelopmentSlashCommandKind.host,
    );

    expect(parseDevelopmentSlashInput('plain'), isNull);
    final parsed = parseDevelopmentSlashInput('  /plan  check tests');
    expect(parsed?.token, 'plan');
    expect(parsed?.hasArgs, isTrue);
    expect(parsed?.rest?.trim(), 'check tests');

    final filtered = filterDevelopmentSlashCommands(merged, '计划');
    expect(filtered.first.name, 'plan');
    expect(resolveDevelopmentSlashCommand(merged, '模型')?.name, 'model');
  });

  test('@ 引用检测与替换保持文本和光标正确', () {
    const value = TextEditingValue(
      text: '检查 @lib/app',
      selection: TextSelection.collapsed(offset: 11),
    );
    final trigger = detectDevelopmentMention(value);
    expect(trigger, isNotNull);
    expect(trigger!.query, 'lib/app');
    expect(trigger.quoted, isFalse);

    final updated = applyDevelopmentMention(value, trigger, '@lib/app/main.dart');
    expect(updated.text, '检查 @lib/app/main.dart ');
    expect(updated.selection.baseOffset, updated.text.length);

    const midEmail = TextEditingValue(
      text: 'user@example.com',
      selection: TextSelection.collapsed(offset: 16),
    );
    expect(detectDevelopmentMention(midEmail), isNull);

    const quoted = TextEditingValue(
      text: '打开 @"my file',
      selection: TextSelection.collapsed(offset: 12),
    );
    final quotedTrigger = detectDevelopmentMention(quoted);
    expect(quotedTrigger?.quoted, isTrue);
    expect(quotedTrigger?.query, 'my file');
  });

  test('DevelopmentSessionUsage 正确计算上下文压力与缓存命中率', () {
    final usage = DevelopmentSessionUsage.fromProjections({
      'tokenUsage': {
        'uncachedInputTokens': 500,
        'outputTokens': 200,
        'cacheReadTokens': 1500,
        'cacheWriteTokens': 0,
      },
      'contextPressure': {
        'pressureTokens': 12000,
        'projectedTokens': 16000,
        'contextWindow': 64000,
      },
      'sessionStats': {'turns': 4},
    });

    expect(usage.input, 2000);
    expect(usage.output, 200);
    expect(usage.cacheHitRate, 0.75);
    expect(usage.contextTokens, 16000);
    expect(usage.contextFraction, 0.25);
    expect(usage.turns, 4);
    expect(usage.hasData, isTrue);
  });
}
