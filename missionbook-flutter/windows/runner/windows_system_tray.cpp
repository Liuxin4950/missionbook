#include "windows_system_tray.h"

#include <windowsx.h>

#include "resource.h"

namespace {
constexpr UINT_PTR kRetryTimer = 0x4D425452;
constexpr UINT kOpenCommand = 1;
constexpr UINT kExitCommand = 2;
}  // namespace

WindowsSystemTray::WindowsSystemTray(HWND window, UINT activate_message)
    : window_(window),
      activate_message_(activate_message),
      taskbar_created_message_(RegisterWindowMessageW(L"TaskbarCreated")) {
  AddIcon();
}

WindowsSystemTray::~WindowsSystemTray() {
  if (retry_timer_) KillTimer(window_, retry_timer_);
  if (added_) {
    auto data = IconData();
    Shell_NotifyIconW(NIM_DELETE, &data);
  }
}

NOTIFYICONDATAW WindowsSystemTray::IconData() const {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kIconId;
  return data;
}

void WindowsSystemTray::AddIcon() {
  auto data = IconData();
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kCallbackMessage;
  // LoadIcon 返回共享资源，无需 DestroyIcon；复用应用图标。
  data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  if (!data.hIcon) data.hIcon = LoadIconW(nullptr, IDI_APPLICATION);
  wcscpy_s(data.szTip, L"MissionBook");
  added_ = Shell_NotifyIconW(NIM_ADD, &data) != FALSE;
  version4_ = false;
  if (added_) {
    data.uVersion = NOTIFYICON_VERSION_4;
    version4_ = Shell_NotifyIconW(NIM_SETVERSION, &data) != FALSE;
    if (retry_timer_) KillTimer(window_, retry_timer_);
    retry_timer_ = 0;
  } else if (!retry_timer_) {
    // Explorer 尚未就绪时稍后重试，不隐藏主窗口或阻止应用启动。
    retry_timer_ = SetTimer(window_, kRetryTimer, 5000, nullptr);
    OutputDebugStringW(L"MissionBook: tray icon unavailable; will retry.\n");
  }
}

void WindowsSystemTray::ShowMenu(POINT position) {
  // 菜单使用嵌套消息循环；窗口可能在跟踪期间被关闭，返回后不再访问 this。
  const HWND window = window_;
  const UINT activate_message = activate_message_;
  const HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kOpenCommand, L"打开主窗口(&O)");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kExitCommand, L"退出 MissionBook(&X)");
  SetMenuDefaultItem(menu, kOpenCommand, FALSE);
  // 前台窗口作为菜单拥有者，保证点击外部或按 Esc 能关闭菜单。
  SetForegroundWindow(window);
  const UINT command = static_cast<UINT>(TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
      position.x, position.y, 0, window, nullptr));
  DestroyMenu(menu);
  if (!IsWindow(window)) return;
  PostMessageW(window, WM_NULL, 0, 0);
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kIconId;
  Shell_NotifyIconW(NIM_SETFOCUS, &data);
  if (command == kOpenCommand) {
    PostMessageW(window, activate_message, 0, 0);
  } else if (command == kExitCommand) {
    // 经专用托盘退出消息标记后再发 WM_CLOSE，避免被“最小化到托盘”拦截。
    PostMessageW(window, kTrayExitMessage, 0, 0);
  }
}

bool WindowsSystemTray::ShowBalloon(const std::wstring& title,
                                    const std::wstring& body) {
  if (!added_) AddIcon();
  if (!added_) return false;
  auto data = IconData();
  data.uFlags = NIF_INFO;
  data.dwInfoFlags = NIIF_INFO;
  wcsncpy_s(data.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(data.szInfo, body.c_str(), _TRUNCATE);
  return Shell_NotifyIconW(NIM_MODIFY, &data) != FALSE;
}

bool WindowsSystemTray::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == kTrayExitMessage) {
    exit_requested_ = true;
    PostMessageW(window_, WM_CLOSE, 0, 0);
    return true;
  }
  if (taskbar_created_message_ && message == taskbar_created_message_) {
    // Explorer 重启会丢失图标；重新添加并再次协商版本。
    added_ = false;
    AddIcon();
    return true;
  }
  if (message == WM_TIMER && retry_timer_ && wparam == retry_timer_) {
    AddIcon();
    return true;
  }
  if (message != kCallbackMessage) return false;
  const UINT icon_id = version4_ ? HIWORD(lparam) : static_cast<UINT>(wparam);
  if (icon_id != kIconId) return false;
  const UINT event = version4_ ? LOWORD(lparam) : static_cast<UINT>(lparam);
  if (event == NIN_SELECT || event == NIN_KEYSELECT ||
      (!version4_ && event == WM_LBUTTONUP)) {
    PostMessageW(window_, activate_message_, 0, 0);
  } else if (event == WM_CONTEXTMENU || (!version4_ && event == WM_RBUTTONUP)) {
    POINT position{};
    if (version4_) {
      position = {GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam)};
    } else {
      GetCursorPos(&position);
    }
    if (position.x == -1 && position.y == -1) {
      NOTIFYICONIDENTIFIER identifier{};
      identifier.cbSize = sizeof(identifier);
      identifier.hWnd = window_;
      identifier.uID = kIconId;
      RECT bounds{};
      if (SUCCEEDED(Shell_NotifyIconGetRect(&identifier, &bounds))) {
        position = {bounds.left, bounds.bottom};
      } else {
        GetCursorPos(&position);
      }
    }
    ShowMenu(position);
  }
  return true;
}
