# Windows 安装程序

MissionBook 使用 Inno Setup 将 Flutter Windows Release 打包成单个 EXE，面向 Windows 10 2004（19041）及以上的 x64 系统。主要验证平台为 Windows 11 x64；ARM64 兼容运行尚待目标机验收，Windows N/KN 需要 Media Feature Pack。

## 一条命令生成安装包

在仓库根目录运行（需 Flutter Windows 开发环境和 Visual Studio C++ 工具链）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tool/windows/build_windows_installer.ps1 -BootstrapCompiler
```

首次加上 `-BootstrapCompiler`，明确允许下载固定 Inno Setup 6.7.4 官方安装程序，核对硬编码 SHA-256 后以便携模式放入项目 `.cache`，不登记系统级工具。后续使用相同参数会检查下载包和编译器缓存完整性。固定版本用于重复构建，并不表示最新版本。

已装 Inno Setup 6/7 时，可以省略该参数；脚本查找 PATH 和标准安装目录，也可以传 `-CompilerPath 'C:\工具\Inno Setup 6\ISCC.exe'`。已有完整 Release 可使用 `-SkipBuild`，但会严格核对 EXE 数值版本、产品版本和关键资源/插件/CRT 文件，避免把旧二进制标成新版。修改资源后建议完整构建。

为发布构建启用远端服务时，给脚本传入 `-ApiBaseUrl` 和实际 HTTPS 后端地址。参数 `-ReleaseChannel` 默认为 `stable`。服务地址和渠道在 Flutter 构建时写入，变更后应重新构建。详见[客户端远端服务](../../docs/架构/前端/远端服务/README.md)。

默认输出至 `build/deliverables/`，当前版本为 `0.2.31+2033`：

- `MissionBook-Setup-0.2.31+2033-Windows-x64.exe`：独立安装程序，发布时只需分发此文件。
- 同名 `.exe.sha256.txt`：安装程序 SHA-256。
- 同名 `.manifest.json`：安装载荷的相对路径、大小和 SHA-256，不含开发机绝对路径。
- 同名 `.README.txt`：可随发布页提供的用户说明，安装向导内及安装目录也包含说明。

脚本保留历史交付物，遇同名文件拒绝覆盖。更新 `pubspec.yaml` 的版本（含 build 号）后再发布；试构建可传 `-OutputDirectory 'E:\临时发布'`。如果自行签名，须在签名后重算 EXE 校验值并更新 manifest 的安装器哈希和签名状态。

## 安装、更新与卸载

向导提供简体中文和英文，默认当前用户安装到 `%LOCALAPPDATA%\Programs\MissionBook`，支持自选目录、开始菜单入口、可选桌面快捷方式和安装完成启动。无需管理员权限，但自选目录必须允许当前用户写入。Release 会携带匹配工具链的 app-local Visual C++ CRT；不要求用户安装 Flutter 或 Visual Studio。打包前只收集 EXE、所有 DLL 与完整 data，另附发布说明；不收集开发日志、PDB 和根目录的本机构建清单。

程序运行时显示系统托盘图标（可能在隐藏图标区）；单击恢复主窗口，右键可选“打开主窗口”或“退出 MissionBook”。最小化继续运行，标题栏关闭仍正常退出。更新前通过托盘菜单退出，或关闭主窗口；旧版没有托盘入口时用 Alt+Tab 切回后 Alt+F4 关闭。

固定 Inno AppId 用于识别已有安装；退出应用后运行新版可覆盖更新。不要把旧包覆盖到新版上。卸载通过 Windows 设置的应用列表执行，移除已安装程序文件和快捷方式；用户 AppData 不在安装/卸载文件表中，因此卸载程序确认卸载后会额外询问是否同时删除本机历史数据：默认保留（静默卸载同样默认保留），选择删除会清理 `%APPDATA%\chat.liuxin\Mission Book`、`%APPDATA%\MissionBook`、`%LOCALAPPDATA%\MissionBook` 与 `HKCU\Software\MissionBook`，不触碰同级的其他目录（例如用户手工备份）。静默卸载可传 `/DELETEDATA=1` 删除、`/DELETEDATA=0` 强制保留。

**数据升级限制：** 真实数据位于 `%APPDATA%\chat.liuxin\Mission Book`，不随安装目录变化。本轮保留现有 Runner 产品身份和数据路径。当前 `lib/data/local/app_database.dart` 的 `onUpgrade` 在 schema 升级时会删表重建，这是现有开发阶段策略；“卸载保留目录”不代表“新版应用保留旧 schema 数据”。退出程序并备份整个数据目录后再升级，重要数据用户应等迁移方案完善。本轮没有更改数据库行为。

安装器不改变功能开关。Windows 系统通知在当前源码中暂时停用；不能把安装成功当作通知恢复。

## 安装器回归

在完成打包、保留 staging 的情况下执行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tool/windows/test_windows_installer.ps1 -CompilerPath '.cache/inno-setup-6.7.4/compiler/ISCC.exe'
```

脚本以独立测试 AppId、安装目录、快捷方式名、卸载名和隔离的测试数据目录构造两份安装器元数据，验证全新安装、覆盖升级、载荷哈希、快捷方式、静默卸载默认保留历史数据与未登记文件，以及重新安装后通过 `/DELETEDATA=1` 删除隔离的历史数据和注册表项；同时确认真实用户数据目录状态未被改动。测试关闭自动关程序与安装后启动，不打开真实应用或数据库，不注册生产通知身份；模拟前版使用同一份当前载荷，仅验证安装器更新流程，不代表历史应用数据库迁移通过。日志与结果放在 `build/windows-installer/smoke/`。

Windows 11 开发机验证不能代替无开发环境的目标机测试。正式外发前还需在干净 Windows 10/11 x64 设备体验首次启动、导入/导出、截图和录音等功能。

## 托盘原生回归

无需启动 Flutter 或用户数据库，在 Visual Studio C++ 开发环境下运行：

```powershell
cmake -S tool/windows/tray_test -B build/windows-tray-test -A x64
cmake --build build/windows-tray-test --config Release --clean-first
ctest --test-dir build/windows-tray-test -C Release --output-on-failure
```

回归直接编译生产托盘类，仅替换 Win32 副作用边界，覆盖 v4/旧回调、菜单打开/退出/取消、键盘坐标、登记失败重试、Explorer 重建与菜单期间销毁。手动运行 `build/windows-tray-test/Release/windows_system_tray_smoke.exe` 可在隔离窗口核对真实 Shell；它会短暂显示窗口和弹出菜单，不启动应用或数据库。

本机 Explorer 以 High 运行，普通 Medium 烟测登记托盘图标被拒绝（错误 5），真实桌面烟测未通过。安装器与应用仍按普通权限发布；不要求管理员运行，不改系统权限。正常桌面的图标可见性、点击与退出仍需实际体验；既有 WM_CLOSE 路径尚无等待 Dart 异步清理的握手，不能把原生窗口退出测试视为数据库清理完成。相关托盘验收记录原存于已删除的 `docs/教学/验收记录/` 目录。

## 签名与来源

当前安装包没有代码签名，可能出现未知发布者或 SmartScreen 提示。正式对外发布时使用自己的 Authenticode 证书，勿要求用户关闭系统防护。固定下载来源为 Inno Setup 官方 GitHub Release，中文翻译文件保留原作者信息：

- [Inno Setup 固定版本](https://github.com/jrsoftware/issrc/releases/tag/is-6_7_4)
- [简体中文翻译来源](https://github.com/jrsoftware/issrc/blob/is-6_7_4/Files/Languages/Unofficial/ChineseSimplified.isl)

安装定义见 [MissionBook.iss](../../tool/windows/installer/MissionBook.iss)，命令入口见 [build_windows_installer.ps1](../../tool/windows/build_windows_installer.ps1)。
