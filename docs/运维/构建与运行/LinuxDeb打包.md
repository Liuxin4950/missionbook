# Linux DEB 打包与安装

> 将 Flutter Linux release bundle 制作为可重复安装、可卸载的 Debian 系本地测试包；不等同于商店发布或签名发布。

## 一键打包

前置条件：Debian/Ubuntu ARM64 或 AMD64，已安装 Flutter Linux 构建依赖、`dpkg-deb`；依赖入口见[Linux桌面](Linux桌面.md)。在仓库任意目录执行：

```bash
missionbook-flutter/tool/package_linux_deb.sh
```

脚本从 `missionbook-flutter/pubspec.yaml` 读取版本，执行 `flutter build linux --release --no-pub`，把完整 bundle、启动命令、桌面入口和图标装入 DEB。产物固定在：

```text
missionbook-flutter/build/packages/missionbook_<pubspec版本>_<dpkg架构>.deb
```

脚本默认只构建，不安装。当前环境确认后可显式执行 `missionbook-flutter/tool/package_linux_deb.sh --install`；安装通过 dpkg 原位升级，不卸载旧包、不删除用户数据。检查包状态、文件完整性和桌面入口：

```bash
dpkg-query -W -f='${Package} ${Version} ${Architecture} ${Status}\n' missionbook
dpkg -V missionbook
desktop-file-validate /usr/share/applications/chat.liuxin.mission_book.desktop
```

运行 `missionbook` 或从桌面菜单启动“MissionBook / 书祺”。卸载命令为 `dpkg -r missionbook`；不要用 `dpkg -P`，它会额外清理包配置。DEB 不管理应用数据目录，卸载前仍应按需备份。

## Android APK

在 `missionbook-flutter/` 运行：

```bash
flutter build apk --release --target-platform android-arm64
sha256sum build/app/outputs/flutter-apk/app-release.apk
apksigner verify --verbose --print-certs build/app/outputs/flutter-apk/app-release.apk
adb devices -l
adb -s <设备序列号> install -r build/app/outputs/flutter-apk/app-release.apk
adb -s <设备序列号> shell dumpsys package chat.liuxin.mission_book | grep -E 'versionName=|versionCode='
```

产物为 `build/app/outputs/flutter-apk/app-release.apk`。工程 release 使用本机 debug 证书，仅供本地测试；跨主机或签名不一致可能无法覆盖安装。遇到 `INSTALL_FAILED_USER_RESTRICTED`，应在设备上完成 USB 安装授权后重试；不得卸载旧包来绕过签名限制，以免丢失应用数据。

## 验收边界

- 构建命令成功、产物存在、包元数据/签名校验及包管理器状态分别核对；哈希用于标识本次产物。
- DEB 已安装只证明 dpkg 接受并登记文件；桌面启动、登录密钥环、WebKit、通知及 GPU/输入体验仍须在目标桌面实测。
- APK 被 ADB 推送或安装成功不等于交互验收；记录设备型号、实际版本和使用结果。不要把 build 目录中的旧文件当成最新构建。
