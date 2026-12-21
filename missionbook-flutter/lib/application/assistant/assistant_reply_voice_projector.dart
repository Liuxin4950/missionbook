import 'package:agent_core/agent_core.dart';

/// Projects the live, cumulative assistant response and completed transcript
/// messages to a speech sink. Create a new projector for each voice call.
class AssistantReplyVoiceProjector {
  AssistantReplyVoiceProjector({
    required String? sessionId,
    required List<AgentMessage> existingTranscript,
    required this.onReply,
    required this.onSessionChanged,
  }) : _sessionId = sessionId,
       _seen = existingTranscript.map((message) => message.id).toSet();

  String? _sessionId;
  final void Function(Object id, String text, {bool complete}) onReply;
  final void Function() onSessionChanged;
  final Set<String> _seen;
  final List<({Object id, String text})> _completedStreams = [];
  Object? _activeId;
  String? _activeTurn;
  int? _activeSerial;
  String _activeText = '';
  bool _activeRunning = false;
  bool _activeRecorded = false;
  bool _closed = false;

  void update({
    required String? sessionId,
    required SessionActivity activity,
    required List<AgentMessage> transcript,
  }) {
    if (_closed) return;
    if (_sessionId == null && sessionId != null) {
      _sessionId = sessionId;
    } else if (sessionId != _sessionId) {
      _closed = true;
      onSessionChanged();
      return;
    }

    final sameRequest =
        _activeRunning &&
        _activeTurn == activity.turnUserMessageId &&
        _activeSerial == activity.requestSerial;
    if (sameRequest && activity.text.startsWith(_activeText)) {
      _activeText = activity.text;
    }
    if (_activeRunning && (!sameRequest || !activity.modelRequestRunning)) {
      _completeActive();
    }
    if (activity.modelRequestRunning) {
      if (!sameRequest) {
        _activeId = (
          _sessionId,
          activity.turnUserMessageId,
          activity.requestSerial,
        );
        _activeTurn = activity.turnUserMessageId;
        _activeSerial = activity.requestSerial;
        _activeText = '';
        _activeRunning = true;
        _activeRecorded = false;
      }
      if (_activeText != activity.text || sameRequest) {
        _activeText = activity.text;
        onReply(_activeId!, _speechText(_activeText));
      }
    }

    for (final message in transcript) {
      if (!_seen.add(message.id) || message is! AssistantMessage) continue;
      final text = message.text;
      if (text.isEmpty) continue;
      // The transcript and the final live snapshot may arrive in either order.
      // Match a complete stream to the corresponding persisted message once.
      final index = _completedStreams.indexWhere(
        (entry) => entry.text.isNotEmpty && text.startsWith(entry.text),
      );
      if (index >= 0) {
        final entry = _completedStreams.removeAt(index);
        onReply(entry.id, _speechText(text), complete: true);
      } else if (_activeRunning &&
          text.startsWith(_activeText) &&
          _activeText.isNotEmpty) {
        _activeText = text;
        _activeRecorded = true;
        onReply(_activeId!, _speechText(text), complete: true);
      } else {
        onReply(
          ('message', sessionId, message.id),
          _speechText(text),
          complete: true,
        );
      }
    }
  }

  void _completeActive() {
    final id = _activeId;
    if (id != null && _activeText.isNotEmpty && !_activeRecorded) {
      onReply(id, _speechText(_activeText), complete: true);
      _completedStreams.add((id: id, text: _activeText));
      if (_completedStreams.length > 16) _completedStreams.removeAt(0);
    }
    _activeRunning = false;
  }

  void dispose() {
    _closed = true;
    _completedStreams.clear();
  }
}

/// Do not speak fenced code, including interaction payloads. Hold incomplete
/// fence markers so a subsequent chunk cannot expose a control block.
String _speechText(String text) {
  final out = StringBuffer();
  var i = 0;
  var fenced = false;
  while (i < text.length) {
    if (text.codeUnitAt(i) != 0x60) {
      if (!fenced) out.writeCharCode(text.codeUnitAt(i));
      i++;
      continue;
    }
    var end = i;
    while (end < text.length && text.codeUnitAt(end) == 0x60) {
      end++;
    }
    final count = end - i;
    if (count >= 3) {
      fenced = !fenced;
    } else if (end == text.length) {
      break;
    } else if (!fenced) {
      out.write(text.substring(i, end));
    }
    i = end;
  }
  return out.toString();
}
