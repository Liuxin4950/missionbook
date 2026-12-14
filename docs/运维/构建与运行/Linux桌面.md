# Linux 桌面运行

> Linux 端（Flutter Linux desktop）构建依赖、命令、本机 Mali/Zink GPU 启动方式与已知能力边界。

## 构建前提

在 Debian/Ubuntu 安装构建依赖（本机 Debian 13 arm64 已验证）：

```bash
sudo apt-get update
sudo apt-get install -y clang cmake ninja-build pkg-config \
  libgtk-3-dev liblzma-dev libsecret-1-dev libsqlite3-dev
```

- `libgtk-3-dev` 为 Flutter Linux 运行器必需；`libsecret-1-dev` 用于 `flutter_secure_storage_linux` 编译，运行期需可用的 Secret Service（如 gnome-keyring）保存助手凭据；`libsqlite3-dev` 供 sqlite3 依赖的构建/运行链接。
- 中文界面依赖系统 CJK 字体（如 `fonts-noto-cjk` 提供的 `Noto Sans CJK SC`）；Linux 主题会优先使用并回退到常见中文字体。
- Linux 文件选择使用官方 `file_selector_linux`（`pubspec.yaml` 已声明）。

## 构建与运行

在 `missionbook-flutter/` 目录执行：

```bash
flutter pub get
flutter build linux --debug     # 或 --release
./tool/run_linux.sh --debug     # 缺省读取 release；可传 bundle 目录
```

- 产物：`build/linux/<arch>/<debug|release>/bundle/mission_book`（arm64 目录为 `arm64`，x64 为 `x64`）。
- 直接运行：`build/linux/arm64/debug/bundle/mission_book`。
- `tool/run_linux.sh` 在本机存在 `/usr/local/bin/run-gpu` 时会自动走硬件渲染，否则直接启动二进制；也可手动指定 bundle 目录：`./tool/run_linux.sh --debug build/linux/arm64/debug/bundle`。

## 本机 Mali GPU（run-gpu）启动

本机桌面把 Mali-G925 经 `sysvk` + Mesa Zink 暴露给 Linux 桌面，但 X11/GLX 下只暴露 GL 3.2/GLES 2.0，Flutter Impeller（OpenGLESSDF）需要 GLES 3.0 以上。启动时让 GTK 使用 EGL/GLES 并覆盖 ES 版本即可在 GPU 上运行：

```bash
DISPLAY=:1 run-gpu gl env \
  GDK_GL=gles MESA_GLES_VERSION_OVERRIDE=3.2 \
  build/linux/arm64/debug/bundle/mission_book
```

- `run-gpu` 会重置图形环境；`GDK_GL` / `MESA_*` 必须放在 `run-gpu` 之后的 `env` 参数里，不能写在 `run-gpu` 之前（会被清理）。
- `[IMPORTANT:flutter/shell/platform/embedder/embedder_surface_gl_impeller.cc] Using the Impeller rendering backend (OpenGLESSDF)` 表示进入 Impeller；用 `run-gpu info <pid>` 可确认进程加载了 `libsysvk`、`/vendor/lib64/hw/vulkan.mali.so` 与 WSI 层。
- 若 `run-gpu gl` 下仍出现 GLSL 3.30/glBlitFramebuffer 报错，检查是否漏了 `GDK_GL=gles` 或 `MESA_GLES_VERSION_OVERRIDE=3.2`（两者被 `run-gpu` 清理是最常见原因）；`GDK_GL=gles` 缺失时会退回 llvmpipe，帧率明显下降。
- 没有 `run-gpu` 的常规 Linux 桌面直接运行二进制即可（GTK/GLX 或 Wayland 使用系统 Mesa/厂商驱动）；中文方框需安装 `fonts-noto-cjk`。

## 平台能力边界

- 桌面启动/退出复用 Windows 桌面路径：退出前等待工作区释放，避免会话写租约残留。
- Linux 暂未实现系统提醒调度，启动日志输出 `[notifications] 当前 Linux 版本暂不支持系统提醒` 并跳过初始化；设置页显示“当前平台无法配置提前提醒”。
- 应用使用统计（Android/Windows）、桌面小组件、悬浮助手、开发模式本机运行时、相机与离线语音仍按平台守卫在 Linux 不可用或走安全降级，待后续按 1.0 范围单独实现。
- 运行助手/备份等使用 `flutter_secure_storage_linux` 的功能需要 Secret Service（gnome-keyring 等）在会话中可用，否则相关页面会读取失败。
