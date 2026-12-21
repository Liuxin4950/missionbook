import 'package:agent_core/agent_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_reply_voice_projector.dart';

SessionActivity activity(String text, {bool running = true, int serial = 1}) =>
    SessionActivity(
      isRunning: running,
      text: text,
      thinking: 'secret thinking',
      attempt: 1,
      requestSerial: serial,
      modelRequestRunning: running,
      turnUserMessageId: 'turn',
    );

AssistantMessage message(String text, String id) => AssistantMessage(
  id: id,
  provider: 'test',
  model: 'test',
  content: [TextBlock(text: text)],
);

void main() {
  test(
    'streams once, holds unfinished control fences and flushes the final snapshot',
    () {
      final output = <({Object id, String text, bool complete})>[];
      final projector = AssistantReplyVoiceProjector(
        sessionId: 's',
        existingTranscript: [],
        onSessionChanged: () {},
        onReply: (id, text, {complete = false}) =>
            output.add((id: id, text: text, complete: complete)),
      );
      void update(
        String text,
        bool running, [
        List<AgentMessage> transcript = const [],
      ]) => projector.update(
        sessionId: 's',
        activity: activity(text, running: running),
        transcript: transcript,
      );
      update('你好。``', true);
      expect(output.last.text, '你好。');
      update('你好。```missionbook-interaction\n{"secret":1}', true);
      expect(output.last.text, '你好。');
      const text = '你好。```missionbook-interaction\n{"secret":1}\n```结束。';
      update(text, false, [message(text, 'm')]);
      expect(output.last.text, '你好。结束。');
      expect(output.last.complete, isTrue);
      expect(output.map((x) => x.id).toSet().length, 1);
      final count = output.length;
      update(text, false, [message(text, 'm')]);
      expect(output.length, count);
    },
  );

  test('nonstreaming completion uses transcript and ignores old history', () {
    final output = <String>[];
    final old = message('旧记录', 'old');
    final projector = AssistantReplyVoiceProjector(
      sessionId: 's',
      existingTranscript: [old],
      onSessionChanged: () {},
      onReply: (id, text, {complete = false}) => output.add(text),
    );
    final transcript = [old, message('新回复', 'new')];
    projector.update(
      sessionId: 's',
      activity: activity('', running: false),
      transcript: transcript,
    );
    projector.update(
      sessionId: 's',
      activity: activity('', running: false),
      transcript: transcript,
    );
    expect(output, ['新回复']);
  });

  test('binds an initially unsaved session and stops on a later switch', () {
    var changes = 0;
    final output = <String>[];
    final projector = AssistantReplyVoiceProjector(
      sessionId: null,
      existingTranscript: [],
      onSessionChanged: () => changes++,
      onReply: (id, text, {complete = false}) => output.add(text),
    );
    projector.update(
      sessionId: 'created',
      activity: activity('第一句。'),
      transcript: [],
    );
    projector.update(
      sessionId: 'other',
      activity: activity('不能朗读。'),
      transcript: [],
    );
    projector.update(
      sessionId: 'created',
      activity: activity('也不能朗读。'),
      transcript: [],
    );
    expect(changes, 1);
    expect(output, ['第一句。']);
  });
}
