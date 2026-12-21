import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_call_words.dart';

void main() {
  test('backchannel and filler words do not take the turn', () {
    for (final text in ['嗯', '嗯嗯', '对对对', '好的好的', 'OK!', 'ok ok', '。。。']) {
      expect(
        classifyCallOverWords(text),
        AssistantCallOverWords.backchannel,
        reason: text,
      );
    }
  });

  test('stop words end playback without a new message', () {
    for (final text in ['停', '等一下', '先停一下', '别说了', '好了好了', 'stop', 'Wait!']) {
      expect(
        classifyCallOverWords(text),
        AssistantCallOverWords.stop,
        reason: text,
      );
    }
  });

  test('new content over playback takes the turn', () {
    for (final text in [
      '帮我明天早上安排跑步',
      '好的，帮我把任务推迟到明天',
      '等一下帮我看看今天任务',
      '停一下，先记一下这件事',
    ]) {
      expect(
        classifyCallOverWords(text),
        AssistantCallOverWords.speech,
        reason: text,
      );
    }
  });
}
