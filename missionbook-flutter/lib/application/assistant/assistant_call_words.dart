/// 播报期间开口说的话按词表归类：附和与语气词不发送消息，停令只停止朗读，
/// 其余内容由用户接管并作为下一条语音消息发送。
enum AssistantCallOverWords { backchannel, stop, speech }

const _backchannel = [
  '嗯哼',
  '嗯',
  '哦',
  '噢',
  '喔',
  '啊',
  '呃',
  '对',
  '是的',
  '是',
  '好的',
  '好',
  '行',
  '明白',
  '了解',
  '可以',
  '没错', //
  'mhm',
  'mmhmm',
  'uhhuh',
  'okay',
  'ok',
  'yeah',
  'yes',
  'yep',
  'right',
  'sure',
  'got it',
  'gotit',
  'i see',
  'isee',
];

const _stop = [
  '停',
  '停下',
  '停一下',
  '先停',
  '先停一下',
  '等一下',
  '等等',
  '等会',
  '等会儿',
  '别说了',
  '不用说了',
  '打住',
  '好了好了', //
  'stop', 'wait', 'hold on', 'holdon',
];

final _noise = RegExp(r'[^\p{L}\p{N} ]', unicode: true);

/// [text]（已识别的插话）归类为附词、停令或接管。
AssistantCallOverWords classifyCallOverWords(String text) {
  final plain = text.toLowerCase().replaceAll(_noise, '').trim();
  if (plain.isEmpty) return AssistantCallOverWords.backchannel;
  final tight = plain.replaceAll(' ', '');
  if (_stop.contains(tight) || _stop.contains(plain)) {
    return AssistantCallOverWords.stop;
  }
  // 仅由附词连缀而成（嗯嗯、对对对、好的好的、ok ok）。
  var rest = tight;
  while (rest.isNotEmpty) {
    String? word;
    for (final candidate in _backchannel) {
      final normalized = candidate.replaceAll(' ', '');
      if (rest.startsWith(normalized)) {
        word = normalized;
        break;
      }
    }
    if (word == null) return AssistantCallOverWords.speech;
    rest = rest.substring(word.length);
  }
  return AssistantCallOverWords.backchannel;
}
