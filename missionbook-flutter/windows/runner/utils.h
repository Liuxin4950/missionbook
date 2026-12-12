#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <windows.h>

#include <string>
#include <vector>

// Creates a console for the process, and redirects stdout and stderr to
// it for both the runner and the Flutter library.
void CreateAndAttachConsole();

// Takes a null-terminated wchar_t* encoded in UTF-16 and returns a std::string
// encoded in UTF-8. Returns an empty std::string on failure.
std::string Utf8FromUtf16(const wchar_t* utf16_string);

// Gets the command line arguments passed in as a std::vector<std::string>,
// encoded in UTF-8. Returns an empty std::vector<std::string> on failure.
std::vector<std::string> GetCommandLineArguments();

// Temporary diagnostics: appends a UTF-8 line to the user's temp folder.
void AppendDebugLog(const std::string& message);

// 判断是否需要拦截未开启系统屏幕阅读器时的 UIA WM_GETOBJECT 探测，
// 规避 Flutter 3.47.7 Windows 引擎在快速点击触发 accHitTest / HitTestSync 时的空指针崩溃。
bool ShouldSuppressUnrequestedUia(UINT message, LPARAM lparam);

// 为 FLUTTERVIEW 子窗口安装 WM_GETOBJECT 保护子类；屏幕阅读器开启时自动放行。
void InstallFlutterViewUiaGuard(HWND flutter_view_hwnd);

#endif  // RUNNER_UTILS_H_
