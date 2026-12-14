#!/usr/bin/env bash
# 启动 Linux 桌面构建产物；本机 Mali/Zink 桌面优先通过 run-gpu 走硬件渲染。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mode="release"
case "${1:-}" in
  --debug) mode="debug"; shift ;;
  --release) mode="release"; shift ;;
esac
case "$(uname -m)" in
  aarch64 | arm64) arch="arm64" ;;
  x86_64 | amd64) arch="x64" ;;
  *)
    echo "不支持的处理器架构：$(uname -m)" >&2
    exit 1
    ;;
esac
if [[ $# -gt 0 && -d "$1" ]]; then
  bundle="$1"
  shift
else
  bundle="$root/build/linux/$arch/$mode/bundle"
fi
binary="$bundle/mission_book"
if [[ ! -x "$binary" ]]; then
  echo "未找到构建产物：$binary" >&2
  echo "请先执行：cd \"$root\" && flutter build linux --$mode" >&2
  exit 1
fi

# 本机 Zink 在 X11/GLX 下只暴露 GL 3.2；GTK 切到 EGL/GLES 3.2 后 Impeller 才能在 Mali GPU 上运行。
if [[ -x /usr/local/bin/run-gpu && -d /opt/pad7spro-gpu-r36-argb1 ]]; then
  exec /usr/local/bin/run-gpu gl env \
    GDK_GL=gles MESA_GLES_VERSION_OVERRIDE=3.2 "$binary" "$@"
fi
exec "$binary" "$@"
