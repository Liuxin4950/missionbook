#ifndef RUNNER_WINDOWS_SYSTEM_TRAY_H_
#define RUNNER_WINDOWS_SYSTEM_TRAY_H_

#include <windows.h>
#include <shellapi.h>
#include <string>

// 主窗口拥有托盘；退出仍交给主窗口的 WM_CLOSE 和 Flutter 生命周期处理。
class WindowsSystemTray {
 public:
  static constexpr UINT kCallbackMessage = WM_APP + 73;
  static constexpr UINT kTrayExitMessage = WM_APP + 74;
  static constexpr UINT kIconId = 1;

  WindowsSystemTray(HWND window, UINT activate_message);
  ~WindowsSystemTray();
  WindowsSystemTray(const WindowsSystemTray&) = delete;
  WindowsSystemTray& operator=(const WindowsSystemTray&) = delete;

  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);
  bool exit_requested() const { return exit_requested_; }
  void ClearExitRequest() { exit_requested_ = false; }
  bool ShowBalloon(const std::wstring& title, const std::wstring& body);

 private:
  void AddIcon();
  void ShowMenu(POINT position);
  NOTIFYICONDATAW IconData() const;

  HWND window_;
  UINT activate_message_;
  UINT taskbar_created_message_;
  UINT_PTR retry_timer_ = 0;
  bool added_ = false;
  bool version4_ = false;
  bool exit_requested_ = false;
};

#endif  // RUNNER_WINDOWS_SYSTEM_TRAY_H_
