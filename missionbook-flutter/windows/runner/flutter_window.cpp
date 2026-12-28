#include "flutter_window.h"

#include <optional>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  AppendDebugLog("OnCreate begin");
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  AppendDebugLog("plugins registered");
  RegisterPlugins(flutter_controller_->engine());
  AppendDebugLog("usage monitor ctor begin");
  usage_monitor_ = std::make_unique<WindowsUsageMonitor>();
  AppendDebugLog("overlay ctor begin");
  assistant_overlay_ = std::make_unique<WindowsAssistantOverlay>(
      GetHandle(), flutter_controller_->engine()->messenger(), project_,
      usage_monitor_.get());
  AppendDebugLog("overlay ctor done");
  flutter::MethodChannel<flutter::EncodableValue> device_channel(
      flutter_controller_->engine()->messenger(), "mission_book/device",
      &flutter::StandardMethodCodec::GetInstance());
  device_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "capabilities") {
      flutter::EncodableMap values;
      values[flutter::EncodableValue("version")] = flutter::EncodableValue(FLUTTER_VERSION);
      values[flutter::EncodableValue("buildNumber")] = flutter::EncodableValue(FLUTTER_VERSION_BUILD);
      result->Success(flutter::EncodableValue(values));
    } else if (call.method_name() == "syncAssistantOverlayPersona" ||
               call.method_name() == "syncAssistantOverlayMotion") {
      if (call.arguments()) {
        assistant_overlay_->SetAppearance(
            call.method_name() == "syncAssistantOverlayPersona" ? "persona" : "motion",
            *call.arguments());
      }
      result->Success();
    } else if (call.method_name() == "assistantOverlayEnabled") {
      result->Success(flutter::EncodableValue(assistant_overlay_->enabled()));
    } else if (call.method_name() == "toggleAssistantOverlay") {
      const bool enabled = !assistant_overlay_->enabled();
      if (assistant_overlay_->SetEnabled(enabled)) {
        result->Success(flutter::EncodableValue(enabled));
      } else {
        result->Error("overlay_preference", "无法切换桌面悬浮球，请重试");
      }
    } else if (call.method_name() == "observationStatus") {
      result->Success(flutter::EncodableValue(usage_monitor_->Status()));
    } else if (call.method_name() == "configureObservation") {
      const auto* arguments = call.arguments()
                                  ? std::get_if<flutter::EncodableMap>(call.arguments())
                                  : nullptr;
      usage_monitor_->Configure(arguments);
      result->Success(flutter::EncodableValue(usage_monitor_->Status()));
    } else if (call.method_name() == "usageLogDirectory") {
      std::string path;
      std::string error;
      if (usage_monitor_->DirectoryPath(&path, &error)) {
        result->Success(flutter::EncodableValue(path));
      } else {
        result->Error("usage_directory", error);
      }
    } else if (call.method_name() == "clearUsageLogs") {
      usage_monitor_->Clear();
      result->Success();
    } else if (call.method_name() == "requestUsageAccess") {
      // Windows 无使用情况运行时权限；观察状态恒为已授权。
      result->Success();
    } else if (call.method_name() == "availableDiskSpace") {
      std::string target_path = ".";
      if (const auto* arguments = call.arguments()
                                      ? std::get_if<flutter::EncodableMap>(call.arguments())
                                      : nullptr) {
        auto it = arguments->find(flutter::EncodableValue("path"));
        if (it != arguments->end()) {
          if (const auto* p = std::get_if<std::string>(&it->second);
              p && !p->empty()) {
            target_path = *p;
          }
        }
      }
      int wide_len = MultiByteToWideChar(
          CP_UTF8, 0, target_path.c_str(), -1, nullptr, 0);
      std::wstring wide_path(wide_len > 0 ? wide_len : 1, L'\0');
      if (wide_len > 0) {
        MultiByteToWideChar(
            CP_UTF8, 0, target_path.c_str(), -1, wide_path.data(), wide_len);
      }
      ULARGE_INTEGER free_bytes{};
      if (GetDiskFreeSpaceExW(wide_path.c_str(), &free_bytes, nullptr, nullptr)) {
        result->Success(
            flutter::EncodableValue(static_cast<int64_t>(free_bytes.QuadPart)));
      } else {
        result->Error("disk_space_failed", "无法读取可用磁盘空间");
      }
    } else if (call.method_name() == "hideToTray") {
      if (!system_tray_ || system_tray_->exit_requested()) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      std::string title_utf8 = "MissionBook 仍在后台运行";
      std::string body_utf8 = "持续目标、开发任务或定时任务运行中，可从系统托盘重新打开主窗口。";
      if (const auto* arguments = call.arguments()
                                      ? std::get_if<flutter::EncodableMap>(call.arguments())
                                      : nullptr) {
        auto it_title = arguments->find(flutter::EncodableValue("title"));
        if (it_title != arguments->end()) {
          if (const auto* v = std::get_if<std::string>(&it_title->second);
              v && !v->empty()) {
            title_utf8 = *v;
          }
        }
        auto it_body = arguments->find(flutter::EncodableValue("body"));
        if (it_body != arguments->end()) {
          if (const auto* v = std::get_if<std::string>(&it_body->second);
              v && !v->empty()) {
            body_utf8 = *v;
          }
        }
      }
      auto to_wide = [](const std::string& utf8) -> std::wstring {
        const int len = MultiByteToWideChar(
            CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
        if (len <= 1) return L"";
        std::wstring out(static_cast<size_t>(len - 1), L'\0');
        MultiByteToWideChar(
            CP_UTF8, 0, utf8.c_str(), -1, out.data(), len);
        return out;
      };
      ShowWindow(GetHandle(), SW_HIDE);
      system_tray_->ShowBalloon(to_wide(title_utf8), to_wide(body_utf8));
      result->Success(flutter::EncodableValue(true));
    } else {
      result->NotImplemented();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  InstallFlutterViewUiaGuard(flutter_controller_->view()->GetNativeWindow());
  desktop_input_ = std::make_unique<WindowsDesktopInput>(
      flutter_controller_->view()->GetNativeWindow(), GetHandle(),
      flutter_controller_->engine()->messenger());
  system_tray_ = std::make_unique<WindowsSystemTray>(
      GetHandle(), kMissionBookActivateMessage);
  tts_audio_ = std::make_unique<WindowsTtsAudio>(
      GetHandle(), flutter_controller_->engine()->messenger());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  tts_audio_.reset();
  assistant_overlay_.reset();
  usage_monitor_.reset();
  system_tray_.reset();
  desktop_input_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (system_tray_ && system_tray_->HandleMessage(message, wparam, lparam)) {
    return 0;
  }
  if (tts_audio_ && tts_audio_->HandleWindowMessage(message)) {
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (ShouldSuppressUnrequestedUia(message, lparam)) {
    return 0;
  }
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case kMissionBookActivateMessage:
      if (system_tray_) system_tray_->ClearExitRequest();
      if (IsIconic(hwnd)) {
        ShowWindow(hwnd, SW_RESTORE);
      } else {
        ShowWindow(hwnd, SW_SHOW);
      }
      SetForegroundWindow(hwnd);
      return 0;
    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT window_dpi = GetDpiForWindow(hwnd);
      const int dpi = window_dpi ? static_cast<int>(window_dpi) : 96;
      RECT client{0, 0, MulDiv(350, dpi, 96), MulDiv(340, dpi, 96)};
      AdjustWindowRectExForDpi(&client, WS_OVERLAPPEDWINDOW, FALSE, 0, dpi);
      info->ptMinTrackSize = {client.right - client.left, client.bottom - client.top};
      return 0;
    }
    case WM_FONTCHANGE:
      if (flutter_controller_) flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
