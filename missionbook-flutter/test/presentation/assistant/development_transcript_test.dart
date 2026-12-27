import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/presentation/assistant/chat/development_transcript.dart';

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
  String arguments = '{}',
  ToolStatus status = ToolStatus.succeeded,
}) => ToolChatItem(
  callId: callId,
  name: name,
  arguments: arguments,
  status: status,
);

NoticeChatItem notice(int seq, String kind, String text) =>
    NoticeChatItem(seq: seq, kind: kind, text: text);

void main() {
  test('流式更新复用完整轮，修改历史会重新解析，末轮仍可改判为过程', () {
    final cache = DevelopmentRowCache();
    final past = [user(1, '问题'), assistant(id: 'a', text: '回答')];
    final prompt = user(2, '继续');
    final partial = assistant(id: 'draft', text: '先看一下');
    final a = cache.resolve([...past, prompt, partial]);
    final b = cache.resolve([
      ...past,
      prompt,
      partial,
      assistant(id: 'final', text: '完成', isFinalAnswer: true),
    ]);
    expect(b[1], same(a[1]));
    expect(b[3], isA<DevelopmentProcessRow>());
    expect(b[4], isA<DevelopmentFinalAnswerRow>());
    final edited = cache.resolve([
      past.first,
      assistant(id: 'a', text: '更正'),
      prompt,
    ]);
    expect((edited[1] as DevelopmentFinalAnswerRow).item.text, '更正');
    expect(cache.resolve([]), isEmpty);
  });

  group('开发消息分组', () {
    test('思考和工具进入过程，标记的最终回复裸排', () {
      final rows = groupDevelopmentChatItems([
        user(1, '帮我改一下'),
        assistant(id: 'a1', reasoning: '先看看目录'),
        tool(callId: 't1', name: 'bash', arguments: '{"command":"ls"}'),
        assistant(id: 'a2', text: '已经改好', isFinalAnswer: true),
      ]);

      expect(rows, hasLength(3));
      expect(rows[0], isA<DevelopmentUserRow>());
      expect(rows[1], isA<DevelopmentProcessRow>());
      expect(rows[2], isA<DevelopmentFinalAnswerRow>());

      final process = rows[1] as DevelopmentProcessRow;
      expect(
        process.entries.whereType<DevelopmentThoughtEntry>(),
        hasLength(1),
      );
      expect(process.entries.whereType<DevelopmentToolEntry>(), hasLength(1));
      expect(
        process.entries.whereType<DevelopmentNoteEntry>(),
        isEmpty,
        reason: '最终回复不能重复出现在过程区',
      );
      expect((rows[2] as DevelopmentFinalAnswerRow).item.text, '已经改好');
      expect(developmentProcessLabel(process), '执行 1 条命令');
    });

    test('没有 isFinalAnswer 时，一轮最后一个 assistant 文本作为最终回复', () {
      final rows = groupDevelopmentChatItems([
        user(1, '开始'),
        assistant(id: 'a1', text: '中间说明'),
        assistant(id: 'a2', text: '最终回答'),
      ]);

      expect(rows, hasLength(3));
      final process = rows[1] as DevelopmentProcessRow;
      expect(process.entries.single, isA<DevelopmentNoteEntry>());
      expect((process.entries.single as DevelopmentNoteEntry).item.id, 'a1');
      expect((rows[2] as DevelopmentFinalAnswerRow).item.id, 'a2');
    });

    test('isFinalAnswer 优先于后面的普通 assistant 文本', () {
      final rows = groupDevelopmentChatItems([
        user(1, '开始'),
        assistant(id: 'a1', text: '标记回答', isFinalAnswer: true),
        assistant(id: 'a2', text: '后续说明'),
      ]);

      final finals = rows.whereType<DevelopmentFinalAnswerRow>().toList();
      expect(finals, hasLength(1));
      expect(finals.single.item.id, 'a1');
      final notes = rows
          .whereType<DevelopmentProcessRow>()
          .expand((row) => row.entries)
          .whereType<DevelopmentNoteEntry>();
      expect(notes.single.item.id, 'a2');
    });

    test('最终回复自带的思考留在过程区，正文不重复', () {
      final rows = groupDevelopmentChatItems([
        user(1, '开始'),
        assistant(
          id: 'a1',
          reasoning: '先分析需求',
          text: '答案正文',
          isFinalAnswer: true,
        ),
      ]);

      expect(rows, hasLength(3));
      final process = rows[1] as DevelopmentProcessRow;
      expect(process.entries.single, isA<DevelopmentThoughtEntry>());
      final finalRow = rows[2] as DevelopmentFinalAnswerRow;
      expect(finalRow.item.text, '答案正文');
      expect(finalRow.item.reasoning, '先分析需求');
    });

    test('连续工具合并为一段，摘要统计命令、文件、搜索、其他与失败', () {
      final rows = groupDevelopmentChatItems([
        user(1, '执行任务'),
        tool(callId: 't1', name: 'bash', arguments: '{"command":"ls"}'),
        tool(callId: 't2', name: 'read', arguments: '{"path":"a.dart"}'),
        tool(callId: 't3', name: 'write', arguments: '{"path":"b.dart"}'),
        tool(callId: 't4', name: 'grep', arguments: '{"pattern":"todo"}'),
        tool(callId: 't5', name: 'mcp__custom', status: ToolStatus.failed),
      ]);

      final process = rows[1] as DevelopmentProcessRow;
      final blocks = groupDevelopmentProcess(process.entries);
      expect(blocks, hasLength(1));
      expect(blocks.single, isA<DevelopmentToolRunBlock>());
      expect((blocks.single as DevelopmentToolRunBlock).tools, hasLength(5));

      final summary = summarizeDevelopmentTools([
        for (final entry in process.entries)
          if (entry is DevelopmentToolEntry) entry.item,
      ]);
      expect(summary.commands, 1);
      expect(summary.readFiles, 1);
      expect(summary.editedFiles, 1);
      expect(summary.searches, 1);
      expect(summary.other, 1);
      expect(summary.failed, 1);
      expect(developmentToolSummaryLabel(summary), contains('1 个失败'));
    });

    test('通知保持独立行，不与过程或最终回复合并', () {
      final rows = groupDevelopmentChatItems([
        user(1, '开始'),
        notice(2, 'aborted', 'Stopped'),
        assistant(id: 'a1', text: '继续', isFinalAnswer: true),
      ]);

      expect(rows, hasLength(3));
      expect(rows[1], isA<DevelopmentNoticeRow>());
      expect((rows[1] as DevelopmentNoticeRow).item.kind, 'aborted');
      expect(rows[2], isA<DevelopmentFinalAnswerRow>());
    });

    test('空内容不产生空白行', () {
      expect(groupDevelopmentChatItems(const []), isEmpty);
      expect(
        groupDevelopmentChatItems([user(1, '   '), assistant(id: 'a1')]),
        isEmpty,
      );
    });

    test('流式中断保留状态并作为最终回复显示', () {
      final rows = groupDevelopmentChatItems([
        user(1, '开始'),
        assistant(id: 'a1', text: '已经输出一半', interrupted: true),
      ]);
      final finalRow = rows.last as DevelopmentFinalAnswerRow;
      expect(finalRow.item.interrupted, isTrue);
      expect(finalRow.item.streaming, isFalse);
    });

    test('str_replace_editor 的 view 计入读取', () {
      final summary = summarizeDevelopmentTools([
        tool(
          callId: 't1',
          name: 'str_replace_editor',
          arguments: '{"command":"view","path":"a.dart"}',
        ),
        tool(
          callId: 't2',
          name: 'str_replace_editor',
          arguments: '{"command":"str_replace","path":"a.dart"}',
        ),
      ]);
      expect(summary.readFiles, 1);
      expect(summary.editedFiles, 1);
    });
  });
}
