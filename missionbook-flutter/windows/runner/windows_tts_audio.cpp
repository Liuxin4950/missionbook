#include "windows_tts_audio.h"

#include <mmsystem.h>
#include <objbase.h>
#include <sapi.h>

#include <algorithm>
#include <cmath>
#include <cwctype>

#include <flutter/event_stream_handler_functions.h>
#include <flutter/standard_method_codec.h>

namespace {

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  const int len = MultiByteToWideChar(
      CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return L"";
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      out.data(), len);
  return out;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return "";
  const int len = WideCharToMultiByte(
      CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), nullptr, 0,
      nullptr, nullptr);
  if (len <= 0) return "";
  std::string out(static_cast<size_t>(len), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                      out.data(), len, nullptr, nullptr);
  return out;
}

std::string LanguageIdToTag(const std::wstring& hex_lang) {
  if (hex_lang.empty()) return "";
  // SAPI Language 属性通常是十六进制 LCID（可能分号分隔多个，如 "804;409"）。
  std::wstring first = hex_lang;
  const size_t sep = first.find(L';');
  if (sep != std::wstring::npos) first = first.substr(0, sep);
  wchar_t* end_ptr = nullptr;
  const unsigned long lcid = wcstoul(first.c_str(), &end_ptr, 16);
  if (lcid == 0) return "";
  wchar_t name[LOCALE_NAME_MAX_LENGTH] = {};
  if (LCIDToLocaleName(static_cast<LCID>(lcid), name, LOCALE_NAME_MAX_LENGTH,
                       0) > 0) {
    return WideToUtf8(name);
  }
  return "";
}

std::wstring LowerExtension(const std::wstring& path) {
  const size_t dot = path.find_last_of(L'.');
  if (dot == std::wstring::npos) return L"";
  std::wstring ext = path.substr(dot + 1);
  std::transform(ext.begin(), ext.end(), ext.begin(), towlower);
  return ext;
}

bool SelectSapiVoiceByName(ISpVoice* voice, const std::wstring& wanted_name) {
  if (!voice) return false;
  ISpObjectTokenCategory* category = nullptr;
  HRESULT hr = CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr,
                                CLSCTX_ALL, IID_ISpObjectTokenCategory,
                                reinterpret_cast<void**>(&category));
  if (FAILED(hr) || !category) return false;

  hr = category->SetId(SPCAT_VOICES, FALSE);
  IEnumSpObjectTokens* enumerator = nullptr;
  if (SUCCEEDED(hr)) {
    hr = category->EnumTokens(nullptr, nullptr, &enumerator);
  }
  if (FAILED(hr) || !enumerator) {
    category->Release();
    return false;
  }

  bool matched = false;
  ULONG count = 0;
  enumerator->GetCount(&count);
  for (ULONG i = 0; i < count; ++i) {
    ISpObjectToken* token = nullptr;
    if (FAILED(enumerator->Item(i, &token)) || !token) continue;
    wchar_t* desc = nullptr;
    bool is_target = false;
    if (SUCCEEDED(token->GetStringValue(nullptr, &desc)) && desc) {
      if (wanted_name.empty()) {
        // 未指定音色时优先默认，或让 SAPI 保持系统默认。
        is_target = (i == 0);
      } else if (wanted_name == desc) {
        is_target = true;
      }
      CoTaskMemFree(desc);
    }
    if (is_target) {
      voice->SetVoice(token);
      matched = true;
      token->Release();
      break;
    }
    token->Release();
  }
  enumerator->Release();
  category->Release();
  return matched;
}

}  // namespace

WindowsTtsAudio::WindowsTtsAudio(HWND host_hwnd,
                                 flutter::BinaryMessenger* messenger)
    : host_hwnd_(host_hwnd) {
  event_channel_ =
      std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
          messenger, "mission_book/voice_call_audio/events",
          &flutter::StandardMethodCodec::GetInstance());
  auto stream_handler = std::make_unique<
      flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
      [this](const flutter::EncodableValue*,
             std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&&
                 sink) {
        event_sink_ = std::move(sink);
        return nullptr;
      },
      [this](const flutter::EncodableValue*) {
        event_sink_.reset();
        return nullptr;
      });
  event_channel_->SetStreamHandler(std::move(stream_handler));

  method_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "mission_book/voice_call_audio",
          &flutter::StandardMethodCodec::GetInstance());
  method_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* args = call.arguments()
                           ? std::get_if<flutter::EncodableMap>(call.arguments())
                           : nullptr;
    const auto& method = call.method_name();
    if (method == "setSpeechRate") {
      double rate = 1.0;
      if (args) {
        auto it = args->find(flutter::EncodableValue("rate"));
        if (it != args->end()) {
          if (const auto* d = std::get_if<double>(&it->second)) {
            rate = *d;
          } else if (const auto* i = std::get_if<int32_t>(&it->second)) {
            rate = static_cast<double>(*i);
          }
        }
      }
      {
        std::lock_guard<std::mutex> lock(queue_mutex_);
        speech_rate_ = std::clamp(rate, 0.5, 2.0);
      }
      result->Success();
    } else if (method == "setVoice") {
      std::string name;
      if (args) {
        auto it = args->find(flutter::EncodableValue("name"));
        if (it != args->end()) {
          if (const auto* s = std::get_if<std::string>(&it->second)) {
            name = *s;
          }
        }
      }
      {
        std::lock_guard<std::mutex> lock(queue_mutex_);
        selected_voice_name_ = Utf8ToWide(name);
      }
      result->Success();
    } else if (method == "listVoices") {
      result->Success(flutter::EncodableValue(CollectSapiVoices()));
    } else if (method == "speak") {
      std::string text;
      std::string id;
      if (args) {
        if (auto it = args->find(flutter::EncodableValue("text"));
            it != args->end()) {
          if (const auto* s = std::get_if<std::string>(&it->second)) text = *s;
        }
        if (auto it = args->find(flutter::EncodableValue("utteranceId"));
            it != args->end()) {
          if (const auto* s = std::get_if<std::string>(&it->second)) id = *s;
        }
      }
      if (text.empty() || id.empty()) {
        result->Error("invalid_argument", "文字和语音段标识不能为空");
        return;
      }
      {
        std::lock_guard<std::mutex> lock(queue_mutex_);
        jobs_.push_back(SpeechJob{
            SpeechJob::Kind::kSpeak,
            Utf8ToWide(text),
            id,
            generation_.load(),
            speech_rate_,
            selected_voice_name_,
        });
      }
      queue_cv_.notify_one();
      result->Success();
    } else if (method == "playAudioFile") {
      std::string path;
      std::string id;
      if (args) {
        if (auto it = args->find(flutter::EncodableValue("path"));
            it != args->end()) {
          if (const auto* s = std::get_if<std::string>(&it->second)) path = *s;
        }
        if (auto it = args->find(flutter::EncodableValue("utteranceId"));
            it != args->end()) {
          if (const auto* s = std::get_if<std::string>(&it->second)) id = *s;
        }
      }
      if (path.empty() || id.empty()) {
        result->Error("invalid_argument", "音频路径和语音段标识不能为空");
        return;
      }
      {
        std::lock_guard<std::mutex> lock(queue_mutex_);
        jobs_.push_back(SpeechJob{
            SpeechJob::Kind::kPlayFile,
            Utf8ToWide(path),
            id,
            generation_.load(),
            speech_rate_,
            L"",
        });
      }
      queue_cv_.notify_one();
      result->Success();
    } else if (method == "stopSpeaking" || method == "dispose") {
      StopCurrentPlayback();
      result->Success();
    } else if (method == "setSpeaker" || method == "setMuted" ||
               method == "stopCapture") {
      result->Success();
    } else {
      result->NotImplemented();
    }
  });

  worker_ = std::thread(&WindowsTtsAudio::WorkerLoop, this);
}

WindowsTtsAudio::~WindowsTtsAudio() {
  if (method_channel_) {
    method_channel_->SetMethodCallHandler(nullptr);
    method_channel_.reset();
  }
  event_sink_.reset();
  if (event_channel_) {
    event_channel_->SetStreamHandler(nullptr);
    event_channel_.reset();
  }
  {
    std::lock_guard<std::mutex> lock(queue_mutex_);
    stopping_ = true;
    jobs_.clear();
    generation_.fetch_add(1);
  }
  queue_cv_.notify_all();
  if (worker_.joinable()) {
    worker_.join();
  }
}

void WindowsTtsAudio::StopCurrentPlayback() {
  {
    std::lock_guard<std::mutex> lock(queue_mutex_);
    generation_.fetch_add(1);
    jobs_.clear();
  }
  queue_cv_.notify_one();
}

void WindowsTtsAudio::EnqueueEvent(const std::string& type,
                                   const std::string& utterance_id,
                                   const std::string& message) {
  {
    std::lock_guard<std::mutex> lock(event_mutex_);
    pending_events_.push_back(QueuedEvent{type, utterance_id, message});
  }
  if (host_hwnd_) {
    PostMessage(host_hwnd_, kMissionBookTtsEventMessage, 0, 0);
  }
}

bool WindowsTtsAudio::HandleWindowMessage(UINT message) {
  if (message != kMissionBookTtsEventMessage) return false;
  std::deque<QueuedEvent> batch;
  {
    std::lock_guard<std::mutex> lock(event_mutex_);
    batch.swap(pending_events_);
  }
  if (!event_sink_) return true;
  for (const auto& item : batch) {
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("type")] =
        flutter::EncodableValue(item.type);
    payload[flutter::EncodableValue("utteranceId")] =
        flutter::EncodableValue(item.utterance_id);
    if (!item.message.empty()) {
      payload[flutter::EncodableValue("message")] =
          flutter::EncodableValue(item.message);
    }
    event_sink_->Success(flutter::EncodableValue(payload));
  }
  return true;
}

flutter::EncodableList WindowsTtsAudio::CollectSapiVoices() {
  flutter::EncodableList list;
  const HRESULT init_hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const bool need_uninit = SUCCEEDED(init_hr);
  ISpObjectTokenCategory* category = nullptr;
  if (SUCCEEDED(CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr,
                                 CLSCTX_ALL, IID_ISpObjectTokenCategory,
                                 reinterpret_cast<void**>(&category))) &&
      category) {
    if (SUCCEEDED(category->SetId(SPCAT_VOICES, FALSE))) {
      IEnumSpObjectTokens* enumerator = nullptr;
      if (SUCCEEDED(category->EnumTokens(nullptr, nullptr, &enumerator)) &&
          enumerator) {
        ULONG count = 0;
        enumerator->GetCount(&count);
        for (ULONG i = 0; i < count; ++i) {
          ISpObjectToken* token = nullptr;
          if (FAILED(enumerator->Item(i, &token)) || !token) continue;
          wchar_t* desc = nullptr;
          if (SUCCEEDED(token->GetStringValue(nullptr, &desc)) && desc) {
            std::string locale_tag;
            ISpDataKey* attrs = nullptr;
            if (SUCCEEDED(token->OpenKey(L"Attributes", &attrs)) && attrs) {
              wchar_t* lang = nullptr;
              if (SUCCEEDED(attrs->GetStringValue(L"Language", &lang)) &&
                  lang) {
                locale_tag = LanguageIdToTag(lang);
                CoTaskMemFree(lang);
              }
              attrs->Release();
            }
            flutter::EncodableMap row;
            row[flutter::EncodableValue("name")] =
                flutter::EncodableValue(WideToUtf8(desc));
            row[flutter::EncodableValue("locale")] =
                flutter::EncodableValue(locale_tag);
            row[flutter::EncodableValue("networkRequired")] =
                flutter::EncodableValue(false);
            list.push_back(flutter::EncodableValue(row));
            CoTaskMemFree(desc);
          }
          token->Release();
        }
        enumerator->Release();
      }
    }
    category->Release();
  }
  if (need_uninit) CoUninitialize();
  return list;
}

void WindowsTtsAudio::WorkerLoop() {
  const HRESULT com_hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  ISpVoice* voice = nullptr;
  std::wstring applied_voice;

  auto ensure_voice = [&]() -> ISpVoice* {
    if (voice) return voice;
    if (SUCCEEDED(CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_ALL,
                                   IID_ISpVoice,
                                   reinterpret_cast<void**>(&voice)))) {
      return voice;
    }
    voice = nullptr;
    return nullptr;
  };

  while (true) {
    SpeechJob job;
    {
      std::unique_lock<std::mutex> lock(queue_mutex_);
      queue_cv_.wait(lock, [this] { return stopping_ || !jobs_.empty(); });
      if (stopping_) break;
      job = std::move(jobs_.front());
      jobs_.pop_front();
    }

    if (job.generation != generation_.load()) {
      EnqueueEvent("ttsDone", job.utterance_id);
      continue;
    }

    if (job.kind == SpeechJob::Kind::kSpeak) {
      ISpVoice* sp = ensure_voice();
      if (!sp) {
        EnqueueEvent("ttsError", job.utterance_id, "无法初始化 Windows 系统语音引擎");
        continue;
      }
      if (job.voice_name != applied_voice) {
        applied_voice = job.voice_name;
        if (!applied_voice.empty()) {
          SelectSapiVoiceByName(sp, applied_voice);
        } else {
          sp->SetVoice(nullptr);
        }
      }
      const long sapi_rate = std::clamp(
          static_cast<long>(std::lround((job.rate - 1.0) * 6.0)), -10L, 10L);
      sp->SetRate(sapi_rate);

      EnqueueEvent("ttsStart", job.utterance_id);
      const HRESULT speak_hr =
          sp->Speak(job.payload.c_str(),
                    SPF_ASYNC | SPF_PURGEBEFORESPEAK | SPF_IS_NOT_XML, nullptr);
      if (FAILED(speak_hr)) {
        EnqueueEvent("ttsError", job.utterance_id, "Windows 系统语音朗读失败");
        continue;
      }

      while (true) {
        if (stopping_ || job.generation != generation_.load()) {
          sp->Speak(L"", SPF_ASYNC | SPF_PURGEBEFORESPEAK, nullptr);
          break;
        }
        const HRESULT wait_hr = sp->WaitUntilDone(40);
        if (wait_hr == S_OK) break;
        if (wait_hr != S_FALSE) break;
      }
      EnqueueEvent("ttsDone", job.utterance_id);
    } else {
      const std::wstring alias =
          L"mb_tts_" + std::to_wstring(job.generation);
      const std::wstring ext = LowerExtension(job.payload);
      const std::wstring device_type =
          (ext == L"wav") ? L"waveaudio" : L"mpegvideo";
      const std::wstring open_cmd = L"open \"" + job.payload + L"\" type " +
                                    device_type + L" alias " + alias;
      if (mciSendStringW(open_cmd.c_str(), nullptr, 0, nullptr) != 0) {
        // 部分 WAV/容器在 waveaudio 下不兼容时退回 mpegvideo 重试一次。
        const std::wstring fallback_cmd =
            L"open \"" + job.payload + L"\" type mpegvideo alias " + alias;
        if (mciSendStringW(fallback_cmd.c_str(), nullptr, 0, nullptr) != 0) {
          EnqueueEvent("ttsError", job.utterance_id,
                       "Windows 无法解码该格式音频，建议切换 WAV/MP3 输出");
          continue;
        }
      }

      EnqueueEvent("ttsStart", job.utterance_id);
      const std::wstring play_cmd = L"play " + alias;
      if (mciSendStringW(play_cmd.c_str(), nullptr, 0, nullptr) != 0) {
        mciSendStringW((L"close " + alias).c_str(), nullptr, 0, nullptr);
        EnqueueEvent("ttsError", job.utterance_id, "Windows 音频播放失败");
        continue;
      }

      const std::wstring status_cmd = L"status " + alias + L" mode";
      wchar_t mode_buf[64] = {};
      while (!stopping_ && job.generation == generation_.load()) {
        Sleep(35);
        mode_buf[0] = L'\0';
        if (mciSendStringW(status_cmd.c_str(), mode_buf, 64, nullptr) != 0) {
          break;
        }
        if (wcscmp(mode_buf, L"playing") != 0) {
          break;
        }
      }
      mciSendStringW((L"stop " + alias).c_str(), nullptr, 0, nullptr);
      mciSendStringW((L"close " + alias).c_str(), nullptr, 0, nullptr);
      EnqueueEvent("ttsDone", job.utterance_id);
    }
  }

  if (voice) {
    voice->Speak(L"", SPF_ASYNC | SPF_PURGEBEFORESPEAK, nullptr);
    voice->Release();
  }
  if (SUCCEEDED(com_hr)) {
    CoUninitialize();
  }
}
