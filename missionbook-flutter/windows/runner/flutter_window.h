#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "windows_assistant_overlay.h"
#include "windows_desktop_input.h"
#include "windows_system_tray.h"
#include "windows_tts_audio.h"
#include "windows_usage_monitor.h"
#include "win32_window.h"

inline constexpr UINT kMissionBookActivateMessage = WM_APP + 72;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<WindowsAssistantOverlay> assistant_overlay_;
  std::unique_ptr<WindowsDesktopInput> desktop_input_;
  std::unique_ptr<WindowsSystemTray> system_tray_;
  std::unique_ptr<WindowsTtsAudio> tts_audio_;
  std::unique_ptr<WindowsUsageMonitor> usage_monitor_;
  bool wts_registered_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
