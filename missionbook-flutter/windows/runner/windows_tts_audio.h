#ifndef RUNNER_WINDOWS_TTS_AUDIO_H_
#define RUNNER_WINDOWS_TTS_AUDIO_H_

#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/method_channel.h>

inline constexpr UINT kMissionBookTtsEventMessage = WM_APP + 73;

/// Windows 原生语音输出桥接：
/// 复用与 Android 一致的 `mission_book/voice_call_audio` 通道，提供：
/// - Windows SAPI (`ISpVoice`) 系统离线朗读、音色枚举与语速调节；
/// - WinMM MCI (`mciSendStringW`) 外部合成 WAV/MP3 音频文件播放与瞬时打断。
class WindowsTtsAudio {
 public:
  WindowsTtsAudio(HWND host_hwnd, flutter::BinaryMessenger* messenger);
  ~WindowsTtsAudio();

  /// 由 FlutterWindow::MessageHandler 在主 UI 线程调用，安全分发跨线程语音事件。
  bool HandleWindowMessage(UINT message);

 private:
  struct SpeechJob {
    enum class Kind { kSpeak, kPlayFile };
    Kind kind;
    std::wstring payload;
    std::string utterance_id;
    uint64_t generation;
    double rate;
    std::wstring voice_name;
  };

  struct QueuedEvent {
    std::string type;
    std::string utterance_id;
    std::string message;
  };

  void WorkerLoop();
  void EnqueueEvent(const std::string& type, const std::string& utterance_id,
                    const std::string& message = "");
  void StopCurrentPlayback();
  flutter::EncodableList CollectSapiVoices();

  HWND host_hwnd_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      method_channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>>
      event_channel_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> event_sink_;

  std::mutex queue_mutex_;
  std::condition_variable queue_cv_;
  std::deque<SpeechJob> jobs_;
  bool stopping_ = false;
  std::atomic<uint64_t> generation_{0};
  double speech_rate_ = 1.0;
  std::wstring selected_voice_name_;

  std::mutex event_mutex_;
  std::deque<QueuedEvent> pending_events_;

  std::thread worker_;
};

#endif  // RUNNER_WINDOWS_TTS_AUDIO_H_
