import 'dart:typed_data';

import '../../application/assistant/assistant_voice_call.dart';
import 'assistant_voice_ticket.dart';

/// Adapts the configured transcription route to individual call utterances.
/// Each preflight owns its prepared route for one request; credentials and
/// network clients remain in the existing speech implementation.
class ConfiguredAssistantCallTranscriber implements AssistantCallTranscriber {
  ConfiguredAssistantCallTranscriber(this._speech);

  final AssistantVoiceSpeech _speech;
  PreparedAssistantVoice? _active;
  Object? _busyOwner;
  int _generation = 0;

  @override
  Future<String> transcribe(Uint8List pcm) async {
    if (_busyOwner != null) {
      throw const AssistantCallRecognitionException(
        AssistantCallRecognitionFailure.busy,
      );
    }
    if (!isValidVoicePcm(pcm)) {
      throw const AssistantCallRecognitionException(
        AssistantCallRecognitionFailure.unavailable,
      );
    }
    final owner = Object();
    _busyOwner = owner;
    final generation = _generation;
    PreparedAssistantVoice? prepared;
    try {
      final result = await _speech.preflight();
      prepared = result.prepared;
      if (generation != _generation) {
        await prepared?.cancel();
        throw const AssistantVoiceFailure(
          'cancelled',
          AssistantVoiceMessages.cancelled,
        );
      }
      if (!result.ready || prepared == null) {
        throw result.failure ??
            const AssistantVoiceFailure(
              'failed',
              AssistantVoiceMessages.failed,
            );
      }
      _active = prepared;
      final text = await prepared.transcribe(pcm);
      if (generation != _generation) {
        throw const AssistantVoiceFailure(
          'cancelled',
          AssistantVoiceMessages.cancelled,
        );
      }
      return text;
    } on AssistantVoiceFailure catch (failure) {
      throw _safeFailure(failure);
    } catch (_) {
      throw const AssistantCallRecognitionException(
        AssistantCallRecognitionFailure.unavailable,
      );
    } finally {
      if (identical(_active, prepared)) _active = null;
      if (identical(_busyOwner, owner)) _busyOwner = null;
    }
  }

  /// Cancels an active request and invalidates a preflight still in progress.
  @override
  Future<void> cancel() async {
    ++_generation;
    _busyOwner = null;
    final active = _active;
    _active = null;
    try {
      await active?.cancel();
    } catch (_) {
      // Cleanup must not leak backend details or prevent ending the call.
    }
  }

  static AssistantCallRecognitionException _safeFailure(
    AssistantVoiceFailure failure,
  ) {
    final reason = switch (failure.code) {
      'busy' => AssistantCallRecognitionFailure.busy,
      'offlineModelMissing' || 'offlineModelInvalid' =>
        AssistantCallRecognitionFailure.offlineModelMissing,
      'remoteConfigMissing' || 'remoteConfigInvalid' =>
        AssistantCallRecognitionFailure.remoteNotConfigured,
      'noSpeech' => AssistantCallRecognitionFailure.noSpeech,
      'transcribeTimeout' => AssistantCallRecognitionFailure.timeout,
      'remoteAuthFailed' => AssistantCallRecognitionFailure.authFailed,
      _ => AssistantCallRecognitionFailure.unavailable,
    };
    return AssistantCallRecognitionException(reason);
  }
}
