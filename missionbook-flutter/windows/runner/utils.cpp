#include "utils.h"

#include <commctrl.h>
#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>
#include <string>

namespace {
constexpr UINT_PTR kFlutterViewUiaGuardSubclassId = 0x4D425549;  // 'MBUI'
constexpr LONG kUiaRootObjectId = -25;

LRESULT CALLBACK FlutterViewUiaGuardProc(HWND hwnd,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR subclass_id,
                                         DWORD_PTR /* ref_data */) {
  if (ShouldSuppressUnrequestedUia(message, lparam)) {
    return 0;
  }
  if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(hwnd, FlutterViewUiaGuardProc, subclass_id);
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}
}  // namespace

bool ShouldSuppressUnrequestedUia(UINT message, LPARAM lparam) {
  if (message != WM_GETOBJECT) {
    return false;
  }
  const LONG object_id = static_cast<LONG>(lparam);
  if (object_id != static_cast<LONG>(OBJID_CLIENT) &&
      object_id != kUiaRootObjectId) {
    return false;
  }
  BOOL screen_reader = FALSE;
  if (!SystemParametersInfoW(SPI_GETSCREENREADER, 0, &screen_reader, 0)) {
    return true;
  }
  return !screen_reader;
}

void InstallFlutterViewUiaGuard(HWND flutter_view_hwnd) {
  if (!flutter_view_hwnd || !IsWindow(flutter_view_hwnd)) {
    return;
  }
  SetWindowSubclass(flutter_view_hwnd, FlutterViewUiaGuardProc,
                    kFlutterViewUiaGuardSubclassId, 0);
}

void AppendDebugLog(const std::string& message) {
  wchar_t directory[MAX_PATH]{};
  const DWORD length = GetModuleFileNameW(nullptr, directory, MAX_PATH);
  if (length == 0) return;
  std::wstring path(directory, length);
  const auto slash = path.find_last_of(L"\\/");
  path.resize(slash == std::wstring::npos ? 0 : slash + 1);
  path += L"missionbook-run.log";
  const HANDLE file = CreateFileW(path.c_str(), FILE_APPEND_DATA,
      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS,
      FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  const std::string line = message + "\r\n";
  DWORD written = 0;
  WriteFile(file, line.data(), static_cast<DWORD>(line.size()), &written,
            nullptr);
  CloseHandle(file);
}

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::vector<std::string> GetCommandLineArguments() {
  // Convert the UTF-16 command line arguments to UTF-8 for the Engine to use.
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;

  // Skip the first argument as it's the binary name.
  for (int i = 1; i < argc; i++) {
    command_line_arguments.push_back(Utf8FromUtf16(argv[i]));
  }

  ::LocalFree(argv);

  return command_line_arguments;
}

std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) {
    return std::string();
  }
  unsigned int target_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      -1, nullptr, 0, nullptr, nullptr)
    -1; // remove the trailing null character
  int input_length = (int)wcslen(utf16_string);
  std::string utf8_string;
  if (target_length == 0 || target_length > utf8_string.max_size()) {
    return utf8_string;
  }
  utf8_string.resize(target_length);
  int converted_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, utf8_string.data(), target_length, nullptr, nullptr);
  if (converted_length == 0) {
    return std::string();
  }
  return utf8_string;
}
