#ifndef RUNNER_WINDOWS_USAGE_MONITOR_H_
#define RUNNER_WINDOWS_USAGE_MONITOR_H_

#include <flutter/encodable_value.h>

#include <windows.h>
#include <condition_variable>
#include <mutex>
#include <string>
#include <thread>

// 本机前台应用使用采集：轮询前台窗口进程与空闲时长，写入与 Android
// 同构的 segments-YYYY-MM-DD.jsonl + state.json，供 Dart 只读聚合。
class WindowsUsageMonitor {
 public:
  static bool IsDesktopWindow(HWND window);
  static std::string PackageFor(DWORD pid);
  WindowsUsageMonitor();
  ~WindowsUsageMonitor();

  WindowsUsageMonitor(const WindowsUsageMonitor&) = delete;
  WindowsUsageMonitor& operator=(const WindowsUsageMonitor&) = delete;

  // 只读状态，不启动/停止采样。
  flutter::EncodableMap Status();

  // 当前是否处于已开启且未暂停状态（单一事实来源）。
  bool active();

  // 切换总开关；开启时同步解除暂停并唤醒采样线程。
  bool SetEnabled(bool enabled);

  // 写偏好并唤醒采样线程；无参数的键保持不变（幂等）。
  void Configure(const flutter::EncodableMap* arguments);

  // 创建并返回目录；失败时写入 error 并返回 false。
  bool DirectoryPath(std::string* path, std::string* error);

  // 更新会话锁屏状态（由 WTSRegisterSessionNotification 驱动）。
  void SetSessionLocked(bool locked);

  // 关闭当前段、清空明细与 state，并记录清除时刻。
  void Clear();

 private:
  void Run();
  void Tick();

  // 下列方法要求已持有 mutex_。
  void CloseApp(long long now);
  void CloseScreen(long long now);
  void WriteState();
  void Recover();
  void Prune(long long now);
  void AppendApp(const std::string& pkg, const std::string& label,
                 long long start, long long end);
  void AppendScreen(long long start, long long end);
  std::string LabelFor(const std::string& pkg) const;

  std::mutex mutex_;
  std::condition_variable wake_;
  std::thread thread_;
  bool stop_ = false;
  bool wake_requested_ = false;
  bool thread_started_ = false;

  std::wstring directory_;
  std::string directory_error_;
  std::string self_package_;

  bool enabled_ = false;
  bool paused_ = false;
  bool running_ = false;
  bool session_locked_ = false;
  std::string error_;
  std::string app_pkg_;
  std::string app_label_;
  long long app_start_ = 0;
  long long screen_start_ = 0;
  long long heartbeat_ = 0;
  long long last_written_ = 0;
  long long last_sample_at_ = 0;
};

#endif  // RUNNER_WINDOWS_USAGE_MONITOR_H_