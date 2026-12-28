#include "windows_usage_monitor.h"

#include <shlobj.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdio>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>
#include <string_view>

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;

constexpr auto kPreferenceKey = L"Software\\MissionBook";
constexpr auto kEnabledValue = L"AssistantUsage";
constexpr auto kPausedValue = L"AssistantUsagePaused";
constexpr auto kClearedValue = L"AssistantUsageClearedAt";

// 与 Android 采样节奏一致：3.5s 采样，30s 至少一次心跳。
// 未锁屏时放宽空闲阈值至 5 分钟，避免看视频/阅读时 60s 无键鼠输入被误判离屏；
// 真正的锁屏/解锁由 WTSRegisterSessionNotification 即时同步。
constexpr long long kSampleIntervalMs = 3500;
constexpr long long kHeartbeatMs = 30000;
constexpr long long kIdleThresholdMs = 300000;
constexpr long long kRetentionMs = 90LL * 24 * 60 * 60 * 1000;


long long NowMs() {
  return static_cast<long long>(std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::system_clock::now().time_since_epoch()).count());
}

bool ReadBool(const wchar_t* name) {
  DWORD value = 0;
  DWORD bytes = sizeof(value);
  return RegGetValueW(HKEY_CURRENT_USER, kPreferenceKey, name, RRF_RT_REG_DWORD,
                      nullptr, &value, &bytes) == ERROR_SUCCESS && value != 0;
}

bool WriteBoolChecked(const wchar_t* name, bool value) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kPreferenceKey, 0, nullptr, 0,
                     KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return false;
  }
  const DWORD data = value ? 1 : 0;
  const auto status = RegSetValueEx(key, name, 0, REG_DWORD,
                                    reinterpret_cast<const BYTE*>(&data),
                                    sizeof(data));
  RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

void WriteBool(const wchar_t* name, bool value) {
  WriteBoolChecked(name, value);
}

void WriteQword(const wchar_t* name, long long value) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kPreferenceKey, 0, nullptr, 0,
                     KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return;
  }
  RegSetValueEx(key, name, 0, REG_QWORD,
                reinterpret_cast<const BYTE*>(&value), sizeof(value));
  RegCloseKey(key);
}

std::string LowerAscii(std::string value) {
  for (char& c : value) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return value;
}

std::wstring Widen(const std::string& value) {
  return std::wstring(value.begin(), value.end());
}

// 目录可能包含非 ASCII 用户名，必须按 UTF-8 交给 Dart。
std::string Narrow(const std::wstring& value) {
  if (value.empty()) return {};
  const int size = WideCharToMultiByte(CP_UTF8, 0, value.c_str(),
                                       static_cast<int>(value.size()),
                                       nullptr, 0, nullptr, nullptr);
  if (size <= 0) return {};
  std::string result(static_cast<std::size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.c_str(), static_cast<int>(value.size()),
                      result.data(), size, nullptr, nullptr);
  return result;
}

std::string TruncateUtf8(const std::string& value, std::size_t limit) {
  if (value.size() <= limit) return value;
  std::size_t cut = limit;
  while (cut > 0 && (static_cast<unsigned char>(value[cut]) & 0xC0) == 0x80) {
    --cut;
  }
  return value.substr(0, cut);
}

std::string Escape(const std::string& value) {
  std::string result;
  result.reserve(value.size() + 8);
  char buffer[8];
  for (const char raw : value) {
    const unsigned char c = static_cast<unsigned char>(raw);
    if (c == '"' || c == '\\') {
      result.push_back('\\');
      result.push_back(static_cast<char>(c));
    } else if (c < 0x20) {
      std::snprintf(buffer, sizeof(buffer), "\\u%04x", c);
      result += buffer;
    } else {
      result.push_back(static_cast<char>(c));
    }
  }
  return result;
}

std::string DateKey(long long ms) {
  const std::time_t seconds = static_cast<std::time_t>(ms / 1000);
  std::tm local{};
  localtime_s(&local, &seconds);
  char buffer[16];
  std::snprintf(buffer, sizeof(buffer), "%04d-%02d-%02d", local.tm_year + 1900,
                local.tm_mon + 1, local.tm_mday);
  return buffer;
}

std::string BaseNameLower(DWORD pid) {
  const HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return {};
  wchar_t image[MAX_PATH * 4]{};
  DWORD length = static_cast<DWORD>(std::size(image));
  const bool ok = QueryFullProcessImageNameW(process, 0, image, &length);
  CloseHandle(process);
  if (!ok) return {};
  const std::wstring path(image, length);
  const auto slash = path.find_last_of(L"\\/");
  const std::wstring name = slash == std::wstring::npos ? path : path.substr(slash + 1);
  return LowerAscii(Narrow(name));
}

long long IdleMs() {
  LASTINPUTINFO info{};
  info.cbSize = sizeof(info);
  if (!GetLastInputInfo(&info)) return 0;
  return static_cast<long long>(GetTickCount() - info.dwTime);
}

std::string ForegroundPackage() {
  const HWND window = GetForegroundWindow();
  if (WindowsUsageMonitor::IsDesktopWindow(window)) return {};
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  return pid == 0 ? std::string() : BaseNameLower(pid);
}

std::wstring AppDataDirectory() {
  wchar_t buffer[MAX_PATH]{};
  if (SHGetFolderPathW(nullptr, CSIDL_APPDATA | CSIDL_FLAG_CREATE, nullptr,
                       SHGFP_TYPE_CURRENT, buffer) != S_OK) {
    return {};
  }
  std::filesystem::path base(buffer);
  return (base / L"MissionBook" / L"usage").wstring();
}

bool EnsureDirectory(const std::wstring& path) {
  std::error_code code;
  std::filesystem::create_directories(path, code);
  return std::filesystem::is_directory(path, code);
}

// 最小 JSON 读取：state.json 由本类自己写入，只需取字符串与整数。
std::string ReadJsonString(const std::string& text, const std::string& key) {
  const std::string token = "\"" + key + "\"";
  const auto at = text.find(token);
  if (at == std::string::npos) return {};
  auto cursor = text.find(':', at + token.size());
  if (cursor == std::string::npos) return {};
  ++cursor;
  while (cursor < text.size() && std::isspace(static_cast<unsigned char>(text[cursor]))) {
    ++cursor;
  }
  if (cursor >= text.size() || text[cursor] != '"') return {};
  ++cursor;
  std::string value;
  while (cursor < text.size() && text[cursor] != '"') {
    if (text[cursor] == '\\' && cursor + 1 < text.size()) {
      const char next = text[cursor + 1];
      if (next == 'u' && cursor + 5 < text.size()) {
        cursor += 6;  // 控制字符的转义，恢复段里不需要原始内容。
        continue;
      }
      value.push_back(next);
      cursor += 2;
      continue;
    }
    value.push_back(text[cursor]);
    ++cursor;
  }
  return value;
}

long long ReadJsonInt(const std::string& text, const std::string& key) {
  const std::string token = "\"" + key + "\"";
  const auto at = text.find(token);
  if (at == std::string::npos) return 0;
  auto cursor = text.find(':', at + token.size());
  if (cursor == std::string::npos) return 0;
  ++cursor;
  while (cursor < text.size() && std::isspace(static_cast<unsigned char>(text[cursor]))) {
    ++cursor;
  }
  bool negative = false;
  if (cursor < text.size() && text[cursor] == '-') {
    negative = true;
    ++cursor;
  }
  long long value = 0;
  while (cursor < text.size() && text[cursor] >= '0' && text[cursor] <= '9') {
    value = value * 10 + (text[cursor] - '0');
    ++cursor;
  }
  return negative ? -value : value;
}
}  // namespace

bool WindowsUsageMonitor::IsDesktopWindow(HWND window) {
  if (!window || window == GetDesktopWindow()) return true;
  wchar_t name[64]{};
  if (GetClassNameW(window, name, 64) <= 0) return false;
  const std::wstring cls(name);
  return cls == L"Progman" || cls == L"WorkerW" ||
         cls == L"Shell_TrayWnd" || cls == L"Shell_SecondaryTrayWnd";
}

std::string WindowsUsageMonitor::PackageFor(DWORD pid) { return BaseNameLower(pid); }

WindowsUsageMonitor::WindowsUsageMonitor() {
  directory_ = AppDataDirectory();
  if (directory_.empty() || !EnsureDirectory(directory_)) {
    directory_error_ = "无法创建使用记录目录";
  }
  self_package_ = BaseNameLower(GetCurrentProcessId());
  enabled_ = ReadBool(kEnabledValue);
  paused_ = ReadBool(kPausedValue);
  running_ = enabled_ && !paused_;

  if (!directory_.empty()) {
    std::lock_guard<std::mutex> lock(mutex_);
    Prune(NowMs());
    Recover();
  }
  thread_ = std::thread(&WindowsUsageMonitor::Run, this);
}

WindowsUsageMonitor::~WindowsUsageMonitor() {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    stop_ = true;
  }
  wake_.notify_all();
  if (thread_.joinable()) thread_.join();

  std::lock_guard<std::mutex> lock(mutex_);
  const long long now = NowMs();
  CloseApp(now);
  CloseScreen(now);
  heartbeat_ = now;
  running_ = false;
  if (!directory_.empty()) WriteState();
}

void WindowsUsageMonitor::Run() {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    thread_started_ = true;
  }
  while (true) {
    bool stop = false;
    {
      std::unique_lock<std::mutex> lock(mutex_);
      wake_.wait_for(lock, std::chrono::milliseconds(kSampleIntervalMs),
                     [this]() { return stop_ || wake_requested_; });
      stop = stop_;
      wake_requested_ = false;
    }
    if (stop) break;
    std::lock_guard<std::mutex> lock(mutex_);
    Tick();
  }
}

void WindowsUsageMonitor::Tick() {
  const long long now = NowMs();
  enabled_ = ReadBool(kEnabledValue);
  paused_ = ReadBool(kPausedValue);
  const bool active = enabled_ && !paused_;
  const bool interactive = !session_locked_ && IdleMs() < kIdleThresholdMs;
  running_ = active;

  if (directory_.empty()) {
    running_ = false;
    return;
  }
  if (!active) {
    const bool had_open = !app_pkg_.empty() || screen_start_ > 0;
    CloseApp(now);
    CloseScreen(now);
    heartbeat_ = now;
    // 关闭/暂停后不周期写空 state，避免每次采样都触盘。
    if (had_open) {
      last_written_ = now;
      WriteState();
    }
    return;
  }
  last_sample_at_ = now;

  if (!interactive) {
    // Windows 无亮屏 API：空闲即视为无前台交互，不把空闲时段计为使用。
    const bool had_open = !app_pkg_.empty() || screen_start_ > 0;
    CloseApp(now);
    CloseScreen(now);
    heartbeat_ = now;
    if (had_open || now - last_written_ >= kHeartbeatMs) {
      last_written_ = now;
      WriteState();
    }
    return;
  }

  const bool screen_began = screen_start_ == 0;
  if (screen_began) screen_start_ = now;

  const std::string pkg = ForegroundPackage();
  const bool changed = pkg != app_pkg_;
  if (changed) {
    CloseApp(now);
    if (!pkg.empty()) {
      app_pkg_ = pkg;
      app_label_ = LabelFor(pkg);
      app_start_ = now;
    }
  }
  heartbeat_ = now;
  if (changed || screen_began || now - last_written_ >= kHeartbeatMs) {
    last_written_ = now;
    WriteState();
  }
}

void WindowsUsageMonitor::SetSessionLocked(bool locked) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (session_locked_ == locked) return;
  session_locked_ = locked;
  wake_requested_ = true;
  wake_.notify_all();
}

void WindowsUsageMonitor::Configure(const flutter::EncodableMap* arguments) {
  if (!arguments) return;
  const auto read = [arguments](const char* key, bool* found) {
    const auto it = arguments->find(Value(key));
    if (it == arguments->end()) return false;
    const bool* flag = std::get_if<bool>(&it->second);
    *found = flag != nullptr;
    return flag != nullptr && *flag;
  };
  bool has_enabled = false;
  bool has_paused = false;
  const bool enabled = read("enabled", &has_enabled);
  const bool paused = read("paused", &has_paused);

  std::lock_guard<std::mutex> lock(mutex_);
  if (has_enabled) {
    WriteBool(kEnabledValue, enabled);
    enabled_ = enabled;
  }
  if (has_paused) {
    WriteBool(kPausedValue, paused);
    paused_ = paused;
  }
  running_ = enabled_ && !paused_;
  wake_requested_ = true;
  wake_.notify_all();
}

bool WindowsUsageMonitor::active() {
  std::lock_guard<std::mutex> lock(mutex_);
  return enabled_ && !paused_;
}

bool WindowsUsageMonitor::SetEnabled(bool enabled) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (!WriteBoolChecked(kEnabledValue, enabled)) return false;
  enabled_ = enabled;
  if (enabled) {
    WriteBoolChecked(kPausedValue, false);
    paused_ = false;
  }
  running_ = enabled_ && !paused_;
  wake_requested_ = true;
  wake_.notify_all();
  return true;
}

flutter::EncodableMap WindowsUsageMonitor::Status() {
  std::lock_guard<std::mutex> lock(mutex_);
  const long long now = NowMs();
  const bool sample = running_ && !app_pkg_.empty();
  Map value;
  value[Value("enabled")] = Value(enabled_);
  value[Value("paused")] = Value(paused_);
  value[Value("granted")] = Value(true);
  value[Value("running")] = Value(running_);
  value[Value("starting")] = Value(running_ && !thread_started_);
  value[Value("error")] = error_.empty() ? Value() : Value(error_);
  value[Value("lastSampleAt")] = Value(static_cast<int64_t>(last_sample_at_));
  value[Value("app")] = sample ? Value(app_label_) : Value();
  value[Value("pkg")] = sample ? Value(app_pkg_) : Value();
  value[Value("seconds")] = Value(
      sample ? static_cast<int32_t>(std::max<long long>(0, now - app_start_) / 1000) : 0);
  value[Value("self")] = Value(sample && app_pkg_ == self_package_);
  value[Value("selfPackage")] = Value(self_package_);
  return value;
}

bool WindowsUsageMonitor::DirectoryPath(std::string* path, std::string* error) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (directory_.empty() || !EnsureDirectory(directory_)) {
    if (error) *error = directory_error_.empty() ? "无法创建使用记录目录" : directory_error_;
    return false;
  }
  if (path) *path = Narrow(directory_);
  return true;
}

void WindowsUsageMonitor::Clear() {
  std::lock_guard<std::mutex> lock(mutex_);
  const long long now = NowMs();
  CloseApp(now);
  CloseScreen(now);
  app_pkg_.clear();
  app_label_.clear();
  app_start_ = 0;
  screen_start_ = 0;
  heartbeat_ = now;
  last_written_ = now;
  if (!directory_.empty()) {
    std::error_code code;
    std::filesystem::remove_all(directory_, code);
    EnsureDirectory(directory_);
    WriteState();
  }
  WriteQword(kClearedValue, now);
}

void WindowsUsageMonitor::CloseApp(long long now) {
  if (!app_pkg_.empty() && app_start_ > 0 && now > app_start_) {
    AppendApp(app_pkg_, app_label_, app_start_, now);
  }
  app_pkg_.clear();
  app_label_.clear();
  app_start_ = 0;
}

void WindowsUsageMonitor::CloseScreen(long long now) {
  if (screen_start_ > 0 && now > screen_start_) AppendScreen(screen_start_, now);
  screen_start_ = 0;
}

void WindowsUsageMonitor::AppendApp(const std::string& pkg, const std::string& label,
                                    long long start, long long end) {
  if (end <= start || pkg.empty()) return;
  std::string line = "{\"v\":1,\"kind\":\"app\",\"pkg\":\"";
  line += Escape(pkg);
  line += "\",\"label\":\"";
  line += Escape(TruncateUtf8(label.empty() ? pkg : label, 80));
  line += "\",\"start\":";
  line += std::to_string(start);
  line += ",\"end\":";
  line += std::to_string(end);
  line += "}";
  const std::filesystem::path file =
      std::filesystem::path(directory_) /
      Widen("segments-" + DateKey(start) + ".jsonl");
  std::ofstream out(file, std::ios::binary | std::ios::app);
  if (!out) return;
  out << line << "\n";
}

void WindowsUsageMonitor::AppendScreen(long long start, long long end) {
  if (end <= start) return;
  std::string line = "{\"v\":1,\"kind\":\"screen\",\"start\":";
  line += std::to_string(start);
  line += ",\"end\":";
  line += std::to_string(end);
  line += "}";
  const std::filesystem::path file =
      std::filesystem::path(directory_) /
      Widen("segments-" + DateKey(start) + ".jsonl");
  std::ofstream out(file, std::ios::binary | std::ios::app);
  if (!out) return;
  out << line << "\n";
}

void WindowsUsageMonitor::WriteState() {
  if (directory_.empty()) return;
  std::string line = "{\"v\":1,\"appPackage\":\"";
  line += Escape(app_pkg_);
  line += "\",\"appLabel\":\"";
  line += Escape(app_label_);
  line += "\",\"appStart\":";
  line += std::to_string(app_start_);
  line += ",\"screenStart\":";
  line += std::to_string(screen_start_);
  line += ",\"heartbeat\":";
  line += std::to_string(heartbeat_);
  line += ",\"selfPackage\":\"";
  line += Escape(self_package_);
  line += "\"}";
  const std::filesystem::path target =
      std::filesystem::path(directory_) / L"state.json";
  const std::filesystem::path temporary =
      std::filesystem::path(directory_) / L"state.json.tmp";
  {
    std::ofstream out(temporary, std::ios::binary | std::ios::trunc);
    if (!out) return;
    out << line;
  }
  MoveFileExW(temporary.c_str(), target.c_str(), MOVEFILE_REPLACE_EXISTING);
}

void WindowsUsageMonitor::Recover() {
  const std::filesystem::path file =
      std::filesystem::path(directory_) / L"state.json";
  std::ifstream input(file, std::ios::binary);
  if (!input) return;
  const std::string text((std::istreambuf_iterator<char>(input)),
                         std::istreambuf_iterator<char>());
  input.close();

  const long long heartbeat = ReadJsonInt(text, "heartbeat");
  const std::string pkg = ReadJsonString(text, "appPackage");
  const std::string label = ReadJsonString(text, "appLabel");
  const long long app_start = ReadJsonInt(text, "appStart");
  const long long screen_start = ReadJsonInt(text, "screenStart");

  // 进程异常退出时按 state 的 heartbeat 接续未闭合区间，只补记录过的时段。
  if (!pkg.empty() && app_start > 0 && heartbeat > app_start) {
    AppendApp(pkg, label.empty() ? LabelFor(pkg) : label, app_start, heartbeat);
  }
  if (screen_start > 0 && heartbeat > screen_start) {
    AppendScreen(screen_start, heartbeat);
  }
  app_pkg_.clear();
  app_label_.clear();
  app_start_ = 0;
  screen_start_ = 0;
  heartbeat_ = NowMs();
  last_written_ = heartbeat_;
  WriteState();
}

void WindowsUsageMonitor::Prune(long long now) {
  const std::string cutoff = DateKey(now - kRetentionMs);
  std::error_code code;
  for (const auto& entry : std::filesystem::directory_iterator(directory_, code)) {
    if (code) break;
    if (!entry.is_regular_file()) continue;
    const std::string name = Narrow(entry.path().filename().wstring());
    constexpr std::string_view prefix = "segments-";
    constexpr std::string_view suffix = ".jsonl";
    if (name.size() != prefix.size() + 10 + suffix.size()) continue;
    if (name.compare(0, prefix.size(), prefix) != 0) continue;
    if (name.compare(name.size() - suffix.size(), suffix.size(), suffix) != 0) continue;
    const std::string date = name.substr(prefix.size(), 10);
    if (date < cutoff) {
      std::error_code remove_code;
      std::filesystem::remove(entry.path(), remove_code);
    }
  }
}

std::string WindowsUsageMonitor::LabelFor(const std::string& pkg) const {
  std::string label = pkg;
  if (label.size() > 4 && LowerAscii(label.substr(label.size() - 4)) == ".exe") {
    label.resize(label.size() - 4);
  }
  if (label.empty()) label = pkg;
  return TruncateUtf8(label, 80);
}