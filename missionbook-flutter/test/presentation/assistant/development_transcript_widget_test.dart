import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/core/layout/app_layout.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_mode_view.dart';
import 'package:mission_book/presentation/assistant/chat/development_transcript.dart';
import 'package:mission_book/presentation/widgets/app_sheets.dart';

UserChatItem user(int seq, String text) => UserChatItem(
  seq: seq,
  time: DateTime(2026, 12, 7),
  text: text,
  images: const [],
  files: const [],
);

AssistantChatItem assistant({
  required String id,
  String text = '',
  String reasoning = '',
  bool streaming = false,
  bool interrupted = false,
  bool isFinalAnswer = false,
}) => AssistantChatItem(
  id: id,
  text: text,
  reasoning: reasoning,
  streaming: streaming,
  interrupted: interrupted,
  isFinalAnswer: isFinalAnswer,
);

ToolChatItem tool({
  required String callId,
  required String name,
  String arguments = '{"command":"ls"}',
  ToolStatus status = ToolStatus.succeeded,
}) => ToolChatItem(
  callId: callId,
  name: name,
  arguments: arguments,
  status: status,
);

Future<void> pumpTranscript(
  WidgetTester tester, {
  required Size size,
  required List<ChatItem> items,
  double textScale = 1,
  bool running = false,
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SelectionArea(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: DevelopmentTranscript(items: items, running: running),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  testWidgets('长会话只挂载视口附近的历史行，滚动到末尾仍可阅读最终回复', (tester) async {
    await pumpTranscript(
      tester,
      size: const Size(390, 780),
      items: [
        for (var i = 0; i < 200; i++) ...[
          user(i, '问题$i'),
          assistant(id: 'a$i', text: '回答$i'),
        ],
      ],
    );
    expect(find.byType(DevelopmentUserBubble).evaluate().length, lessThan(30));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('development-final-answer-a199')),
      540,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 150,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('development-final-answer-a199')),
      findsOneWidget,
    );
    expect(find.byType(DevelopmentUserBubble).evaluate().length, lessThan(30));
  });

  testWidgets('回复栏按单条消息显示时间、总量与缓存命中率', (tester) async {
    Future<void> show(TokenUsage? usage, {DateTime? time}) => pumpTranscript(
      tester,
      size: const Size(320, 640),
      textScale: 1.3,
      items: [
        AssistantChatItem(
          id: 'a1',
          text: '回复',
          reasoning: '',
          isFinalAnswer: true,
          time: time,
          usage: usage,
        ),
      ],
    );
    await show(
      const TokenUsage(
        inputTokens: 20,
        outputTokens: 5,
        cacheReadTokens: 70,
        cacheWriteTokens: 10,
      ),
      time: DateTime(2026, 12, 15, 9, 4),
    );
    expect(find.text('12月15日 09:04'), findsOneWidget);
    expect(find.text('用量 105 tok'), findsOneWidget);
    expect(find.text('缓存命中率 70.0%'), findsOneWidget);
    expect(find.byTooltip('分享回复'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await show(
      const TokenUsage(
        inputTokens: 20,
        outputTokens: 5,
        totalTokens: 12345,
        cacheReadTokens: 0,
      ),
    );
    expect(find.text('用量 12345 tok'), findsOneWidget);
    expect(find.text('缓存命中率 0.0%'), findsOneWidget);
    await show(null);
    for (final label in ['时间 —', '用量 —', '缓存命中率 —']) {
      expect(find.text(label), findsOneWidget);
    }
  });
  for (final size in const [
    Size(320, 568),
    Size(390, 844),
    Size(600, 960),
    Size(840, 1280),
    Size(1024, 1366),
    Size(1440, 900),
    Size(915, 412),
  ]) {
    testWidgets('开发消息在 ${size.width.toInt()}×${size.height.toInt()} 无溢出', (
      tester,
    ) async {
      await pumpTranscript(
        tester,
        size: size,
        items: [
          user(1, '请把这段很长的用户消息也保持在右对齐气泡里，不要铺满整个宽屏窗口。'),
          assistant(id: 'a1', reasoning: '先读取目录，再决定改哪里。'),
          tool(callId: 't1', name: 'bash'),
          tool(callId: 't2', name: 'read', arguments: '{"path":"a.dart"}'),
          assistant(id: 'a2', text: '已经完成修改。', isFinalAnswer: true),
        ],
      );

      expect(find.text('已经完成修改。'), findsOneWidget);
      expect(find.byKey(const Key('development-copy-answer')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('宽屏最终回复居中限宽，窄屏大字号仍可复制和选择全文', (tester) async {
    const reply = '整理完成。\n\n请核对清单。';
    final items = [assistant(id: 'answer', text: reply, isFinalAnswer: true)];
    await pumpTranscript(tester, size: const Size(1440, 900), items: items);
    final answer = find.byType(DevelopmentFinalAnswer);
    expect(tester.getSize(answer).width, AppLayout.assistantReadingMaxWidth);
    expect(tester.getCenter(answer).dx, 720);

    await pumpTranscript(
      tester,
      size: const Size(320, 700),
      items: items,
      textScale: 2,
    );
    Finder action(String tooltip) => find.ancestor(
      of: find.byTooltip(tooltip),
      matching: find.byType(IconButton),
    );
    final copy = action('复制回复');
    final select = action('选择文字');
    for (final button in [copy, select]) {
      expect(
        tester.getSize(button),
        const Size.square(AppMetrics.touchTargetMin),
      );
      expect(button.hitTestable(), findsOneWidget);
    }
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.tapAt(
      tester.getTopLeft(copy) + const Offset(2, AppMetrics.touchTargetMin / 2),
    );
    await tester.pumpAndSettle();
    expect(copied, reply);
    await tester.tapAt(
      tester.getTopLeft(select) +
          const Offset(2, AppMetrics.touchTargetMin / 2),
    );
    await tester.pumpAndSettle();
    final selected = find.descendant(
      of: find.byType(AppDialog),
      matching: find.byType(SelectableText),
    );
    expect(tester.widget<SelectableText>(selected).data, reply);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长回复在窄屏和宽屏都可滚动且无横向溢出', (tester) async {
    final longText = [
      for (var i = 0; i < 80; i++) '第 $i 段：这是一段用于检查阅读列换行、滚动和复制按钮位置的较长回复内容。',
    ].join('\n\n');

    for (final size in const [Size(320, 568), Size(1440, 900)]) {
      await pumpTranscript(
        tester,
        size: size,
        items: [
          user(1, '给我一段长回复'),
          assistant(id: 'a1', text: longText, isFinalAnswer: true),
        ],
      );
      expect(find.textContaining('第 0 段'), findsOneWidget);
      expect(find.byKey(const Key('development-copy-answer')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('2.0 字号下过程与最终回复不横向溢出', (tester) async {
    await pumpTranscript(
      tester,
      size: const Size(390, 844),
      textScale: 2.0,
      items: [
        user(1, '把命令输出整理一下'),
        assistant(id: 'a1', reasoning: '先执行一条比较长的命令看看结果。'),
        tool(
          callId: 't1',
          name: 'bash',
          arguments: '{"command":"flutter test test/presentation/assistant"}',
        ),
        assistant(id: 'a2', text: '整理完成。', isFinalAnswer: true),
      ],
    );
    expect(find.text('整理完成。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('思考默认收起，过程展开后才能看到工具', (tester) async {
    await pumpTranscript(
      tester,
      size: const Size(390, 844),
      items: [
        user(1, '开始'),
        assistant(id: 'a1', reasoning: '先检查目录结构'),
        tool(callId: 't1', name: 'bash'),
        assistant(id: 'a2', text: '完成', isFinalAnswer: true),
      ],
    );

    expect(find.text('执行 1 条命令'), findsOneWidget);
    expect(find.text('bash'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('development-process-thought-a1')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('development-tools-tool-tt1')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('development-tools-tool-tt1')));
    await tester.pumpAndSettle();
    expect(find.text('bash'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
  });

  testWidgets('失败工具默认展开并显示失败状态', (tester) async {
    await pumpTranscript(
      tester,
      size: const Size(390, 844),
      items: [
        user(1, '执行'),
        tool(callId: 't1', name: 'bash', status: ToolStatus.failed),
      ],
    );

    expect(find.byKey(const ValueKey('development-tool-tt1')), findsOneWidget);
    expect(find.textContaining('失败'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('等待审批的工具默认展开', (tester) async {
    await pumpTranscript(
      tester,
      size: const Size(390, 844),
      items: [
        user(1, '执行'),
        tool(callId: 't1', name: 'bash', status: ToolStatus.awaitingApproval),
      ],
    );

    expect(find.byKey(const ValueKey('development-tool-tt1')), findsOneWidget);
    expect(find.textContaining('等待确认'), findsWidgets);
  });

  testWidgets('流式与中断状态在最终回复区域可见', (tester) async {
    await pumpTranscript(
      tester,
      size: const Size(390, 844),
      items: [
        user(1, '开始'),
        assistant(id: 'a1', text: '已经输出一半', streaming: true),
      ],
      running: true,
      settle: false,
    );
    expect(find.text('正在输出…'), findsOneWidget);

    await pumpTranscript(
      tester,
      size: const Size(390, 844),
      items: [
        user(1, '开始'),
        assistant(id: 'a1', text: '已经输出一半', interrupted: true),
      ],
    );
    expect(find.text('本次输出已中断'), findsOneWidget);
  });

  testWidgets('空内容不渲染用户气泡', (tester) async {
    await pumpTranscript(
      tester,
      size: const Size(320, 568),
      items: [
        user(1, '   '),
        assistant(id: 'a1'),
      ],
    );
    expect(find.byType(DevelopmentUserBubble), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('审批卡允许只提交一次并在提交中禁用', (tester) async {
    final decisions = <ApprovalDecision>[];
    const request = ApprovalRequest(
      eventId: 'e1',
      sessionId: 's1',
      toolName: 'bash',
      reason: 'Run ls',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => DevelopmentApprovalCard(
              request: request,
              answering: decisions.isNotEmpty,
              onDecision: (decision) => setState(() => decisions.add(decision)),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('development-approval-allow')));
    await tester.pumpAndSettle();
    expect(decisions, [ApprovalDecision.allowOnce]);
    final allow = tester.widget<FilledButton>(
      find.byKey(const Key('development-approval-allow')),
    );
    expect(allow.onPressed, isNull);

    await tester.tap(
      find.byKey(const Key('development-approval-allow')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(decisions, hasLength(1));
  });

  testWidgets('开发侧栏抽屉在窄屏展开并复用 DevelopmentSidebar', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = DevelopmentModeController(supported: true);
    addTearDown(controller.dispose);
    final search = TextEditingController();
    addTearDown(search.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          drawer: DevelopmentSidebarDrawer(
            controller: controller,
            search: search,
            onNewSession: () {},
            onOpenSession: (_) {},
          ),
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => Scaffold.of(context).openDrawer(),
                child: const Text('打开开发侧栏'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开开发侧栏'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('development-sidebar-drawer')), findsOneWidget);
    expect(find.byType(DevelopmentSidebar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('读文件工具卡展示摘要条与路径预览入口，编辑工具卡展示改动卡与 Diff 页', (tester) async {
    final items = <ChatItem>[
      const ToolChatItem(
        callId: 'read-1',
        name: 'read_file',
        arguments: '{"file_path":"lib/demo.dart"}',
        resultParts: [TextPart('void main() {}\n// second line')],
        status: ToolStatus.succeeded,
      ),
      const ToolChatItem(
        callId: 'edit-1',
        name: 'edit_file',
        arguments:
            '{"file_path":"lib/demo.dart","old_string":"old","new_string":"new"}',
        resultParts: [TextPart('ok')],
        status: ToolStatus.succeeded,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              DevelopmentTranscript(
                items: items,
                running: false,
                onRetry: () {},
                onOpenSettings: () {},
              ),
            ],
          ),
        ),
      ),
    );

    // 展开过程行即直接展示工具卡，不再出现重复的工具分组标题。
    await tester.tap(find.byType(DevelopmentProcessView));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('development-tool-summary-read-1')),
      findsOneWidget,
    );
    expect(find.text('2 行'), findsOneWidget);

    // 点预览打开文件内容弹层，标题为真实文件路径。
    await tester.tap(find.byKey(const Key('development-preview-read-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('development-file-preview')), findsOneWidget);
    expect(find.text('lib/demo.dart'), findsAtLeastNWidgets(1));
    Navigator.of(
      tester.element(find.byKey(const Key('development-file-preview'))),
    ).pop();
    await tester.pumpAndSettle();

    // 展开编辑工具卡，点文件行进入 Diff 页。
    await tester.tap(find.text('edit_file'));
    await tester.pumpAndSettle();
    expect(find.text('改动了 1 个文件 +1 −1'), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('development-change-file-lib/demo.dart')),
    );
    await tester.pumpAndSettle();
    expect(find.text('文件改动'), findsOneWidget);
    expect(find.text('+new'), findsOneWidget);
    expect(find.text('-old'), findsOneWidget);
  });
}
