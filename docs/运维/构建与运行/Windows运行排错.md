# Windows 运行排错

> Windows 桌面构建前提、`flutter run/build windows` 命令，以及以本工程配置为依据的常见错误排查。

## 构建前提

- **Visual Studio C++ 工具链**：需安装带“使用 C++ 的桌面开发”工作负载的 Visual Studio（含 MSVC 与 Windows SDK）。`windows/CMakeLists.txt` 使用 `cxx_std_17`、`/W4 /WX`，BINARY_NAME 为 `mission_book`，CMake 最低 `3.14`。
- **NuGet CLI**：`flutter_inappwebview_windows`（WebView2）构建需要 NuGet。`windows/CMakeLists.txt` 在找不到 `nuget` 时会自动下载到 `build/tools/nuget.exe`，因此首次构建需要网络。
- **Visual C++ 运行库**：Release 通过 `InstallRequiredSystemLibraries` 把 CRT 随包部署；找不到运行库时 CMake 直接 `FATAL_ERROR`，需修复 C++ build tools 安装。
- 可选：开启 Windows 开发者模式，便于插件符号链接（若构建报符号链接权限错误）。

## 命令

在 `missionbook-flutter/` 目录执行：

```bash
flutter pub get
flutter run -d windows
flutter build windows --release
```

- 运行产物：`build/windows/x64/runner/Release/mission_book.exe`（Debug 在 `.../runner/Debug/`）。
- 打包为单 EXE 安装程序：`powershell -NoProfile -ExecutionPolicy Bypass -File tool/windows/build_windows_installer.ps1 -BootstrapCompiler`，输出到 `build/deliverables/`。

## 常见错误与排查

### 1. 工程目录被打了 Low 完整性标签（真实遇到）

现象：`flutter run -d windows` 能编译启动但随后失败，典型日志：

```text
Finished with error: _createDevFS: (-32603) Internal error
PathAccessException: Creation of temporary directory failed,
  path = 'C:\Users\<用户>\AppData\Local\Temp' (OS Error: 拒绝访问。, errno = 5)
```

应用内还表现为：`SqliteException(8): attempt to write a readonly database` / `unable to open database file`、`flutter_secure_storage` 建文件被拒绝（`errno = 5`），以及任何等数据库的点击“无响应”。

根因：工程目录带 `Low Mandatory Level`（SID `S-1-16-4096`），构建出的 exe 继承 Low，进程受“禁止向上写”约束，无法写按 Medium 处理的 `%TEMP%` 与 `%APPDATA%`；`createTempDirCallback` 运行在应用进程内，所以 `_createDevFS` 报的是应用进程的权限错误。

诊断与修复（PowerShell）：

```powershell
# 命中问题：目录出现 Low Mandatory Level
icacls.exe 'E:\working\missionbook'

# 整树改为 Medium，后续构建产物不再继承 Low
icacls.exe 'E:\working\missionbook' /setintegritylevel (OI)(CI)M /T

# 复核 exe 应为 Medium Mandatory Level
icacls.exe 'E:\working\missionbook\missionbook-flutter\build\windows\x64\runner\Debug\mission_book.exe'
```

在 Git Bash 执行时 MSYS 会把 `(OI)(CI)M` 当路径转换，改用 PowerShell 或加 `MSYS_NO_PATHCONV=1`。

### 2. NuGet / WebView2 构建失败

CMake 自动下载 `nuget.exe` 失败时报 `Failed to download nuget.exe`。检查网络/代理后重试，或预装 NuGet CLI 加入 PATH。

### 3. Visual C++ 运行库缺失

CMake 报 `Visual C++ runtime not found; repair the C++ build tools installation.`，重装/修复 Visual Studio 的 C++ 工具链。

### 4. MSVC 14.51+ 协程弃用告警（STL1011）

Visual Studio 2026（MSVC 14.51+）对 `flutter_inappwebview_windows` 的 WIL 头使用的 `<experimental/coroutine>` 报 `STL1011`。`windows/CMakeLists.txt` 已针对该插件目标定义 `_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS`；其他目标出现同类告警需同样处理。