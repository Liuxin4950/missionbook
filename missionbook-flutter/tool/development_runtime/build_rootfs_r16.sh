#!/usr/bin/env bash
# Builds MissionBook's Android development rootfs (r16: DSH 0.3.0-rc.1 + Node 24.22.3 + Python 3.12.15 + Git + CLI essentials)
# from upstream ccch1mneyyy/dsh-Go (tag v1.9.0-run.1) and repackages into Android toybox-compatible .tar.gz archives.
#
# Usage (WSL2 Ubuntu or x86_64 Linux host):
#   bash tool/development_runtime/build_rootfs_r16.sh               # builds both x86_64 and arm64-v8a
#   bash tool/development_runtime/build_rootfs_r16.sh arm64-v8a     # builds arm64-v8a only
set -euo pipefail

SCRIPT_DIR="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(CDPATH= cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="${MISSIONBOOK_RUNTIME_OUT:-$REPO_ROOT/build/development-runtime-release}"
UPSTREAM_REF="${DSH_GO_REF:-v1.9.0-run.1}"
WORK_ROOT="${TMPDIR:-/tmp}/missionbook-rootfs-r16"

export RUNTIME_REVISION="${RUNTIME_REVISION:-r16}"
export DSH_VERSION="${DSH_VERSION:-0.3.0-rc.1}"
export NODE_VERSION="${NODE_VERSION:-24.22.3}"
export PYTHON_VERSION="${PYTHON_VERSION:-3.12.15}"
export PNPM_VERSION="${PNPM_VERSION:-11.28.5}"
export COMPRESS="gz"
export UPDATE_DEB_LOCK="${UPDATE_DEB_LOCK:-1}"
export UBUNTU_EXTRA="${UBUNTU_EXTRA:-tzdata ca-certificates git curl openssh-client unzip zip jq patch file less}"

echo "[missionbook-r16] Downloading upstream runtime recipe ($UPSTREAM_REF)..."
mkdir -p "$WORK_ROOT" "$OUT_DIR"
SRC_DIR="$WORK_ROOT/dsh-go-$UPSTREAM_REF"
if [ ! -f "$SRC_DIR/runtime/build-runtime.sh" ]; then
  TARBALL="$WORK_ROOT/dsh-go.tar.gz"
  curl -fsSL "https://codeload.github.com/ccch1mneyyy/dsh-Go/tar.gz/$UPSTREAM_REF" -o "$TARBALL"
  rm -rf "$SRC_DIR"
  mkdir -p "$SRC_DIR"
  tar -xzf "$TARBALL" -C "$SRC_DIR" --strip-components=1
fi

# Ensure @vscode/ripgrep binary is installed onto /usr/local/bin/rg inside rtbuild.py if not present.
python3 - "$SRC_DIR/runtime/lib/rtbuild.py" <<'PYEOF'
import os, pathlib, shutil, sys
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding='utf-8')
marker = '# missionbook-rg-symlink'
if marker not in src and 'usr/local/bin/dsh' in src:
    hook = '''
    # missionbook-rg-symlink
    for arch_dir in ("ripgrep-linux-arm64", "ripgrep-linux-x64"):
        rg_bin = root / "opt/dsh/node_modules/@vscode" / arch_dir / "bin/rg"
        if rg_bin.exists():
            link = root / "usr/local/bin/rg"
            link.parent.mkdir(parents=True, exist_ok=True)
            if not link.exists() and not link.is_symlink():
                # 直接复制二进制，避免 rootfs 解压器对绝对/上跳符号链接的目标规则差异。
                shutil.copy2(rg_bin, link)
            break
'''
    # Append safely right before assemble prints/writes tar if hook pattern found
    idx = src.find('def _make_symlinks')
    if idx != -1:
        end = src.find('\n\ndef ', idx)
        if end != -1:
            src = src[:end] + '\n    ' + hook.strip() + src[end:]
            p.write_text(src, encoding='utf-8')
PYEOF

ABIS=("$@")
if [ ${#ABIS[@]} -eq 0 ]; then
  ABIS=(x86_64 arm64-v8a)
fi

export RUNTIME_OUT="$WORK_ROOT/out"
bash "$SRC_DIR/runtime/build-runtime.sh" "${ABIS[@]}"

for abi in "${ABIS[@]}"; do
  upstream_archive="$RUNTIME_OUT/$abi/assets/runtime/rootfs-$abi.tar.gz"
  manifest_src="$RUNTIME_OUT/$abi/assets/runtime/manifest.json"
  [ -f "$upstream_archive" ] || { echo "error: missing $upstream_archive" >&2; exit 1; }

  # 重打包，保证首个有效条目为 ./（toybox tar --restrict 契约）；上游归档可能缺少该条目。
  final_archive="$OUT_DIR/rootfs-$abi.tar.gz"
  repack_dir="$WORK_ROOT/repack-$abi"
  rm -rf "$repack_dir"
  mkdir -p "$repack_dir"
  tar -xzf "$upstream_archive" -C "$repack_dir"
  tar -czf "$final_archive" -C "$repack_dir" .
  # 先完整写出列表文件，避免 tar 写入 head 提前关闭的管道而收到 SIGPIPE=141。
  entry_list="$WORK_ROOT/entries-$abi.txt"
  tar -tzf "$final_archive" > "$entry_list"
  first_entry="$(head -n 1 "$entry_list")"
  rm -f "$entry_list"
  if [ "$first_entry" != "./" ]; then
    echo "error: $final_archive 首个条目为 '$first_entry'，应为 ./" >&2
    exit 1
  fi
  rm -rf "$repack_dir"

  # Emit MissionBook schema-1 manifest alongside upstream metadata, based on the final archive.
  python3 - "$final_archive" "$manifest_src" "$SCRIPT_DIR/launch-argv.json" "$OUT_DIR/manifest-$abi.json" "$abi" <<'PYEOF'
import hashlib, json, pathlib, sys
archive = pathlib.Path(sys.argv[1])
up = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding='utf-8'))
argv = json.loads(pathlib.Path(sys.argv[3]).read_text(encoding='utf-8'))
out_path = pathlib.Path(sys.argv[4])
abi = sys.argv[5]
sha256 = hashlib.sha256(archive.read_bytes()).hexdigest()
manifest = {
    "schema": 1,
    "abi": abi,
    "runtimeVersion": up.get("runtimeVersion", ""),
    "rootfs": archive.name,
    "rootfsBytes": archive.stat().st_size,
    "rootfsSha256": sha256,
    "uncompressedBytes": up.get("uncompressedBytes", archive.stat().st_size * 3),
    "dshVersion": up.get("dshVersion", ""),
    "nodeVersion": up.get("nodeVersion", ""),
    "ubuntuVersion": up.get("ubuntuVersion", ""),
    "pnpmVersion": up.get("pnpmVersion", ""),
    "pythonVersion": "3.12.15",
    "toolchain": {
        "node": up.get("nodeVersion", ""),
        "pnpm": up.get("pnpmVersion", ""),
        "python": "3.12.15",
        "git": "已安装",
        "curl": "已安装",
        "ssh": "已安装",
        "rg": "已安装",
    },
    "launch": {
        "argv": argv,
        "env": {
            "PROOT_LOADER": "{NATIVE_LIB_DIR}/libproot-loader.so",
            "PROOT_TMP_DIR": "{TMP}",
            "PROOT_L2S_DIR": "{ROOTFS}/root/.l2s",
            "LD_LIBRARY_PATH": "{NATIVE_LIB_DIR}",
        },
        "tokenLine": {
            "regex": r"^dsh web: (http://127\.0\.0\.1:[0-9]+/)\?token=([A-Za-z0-9_-]+)"
        },
    },
}
out_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding='utf-8')
print(f"Wrote {out_path} ({archive.stat().st_size} bytes, sha256={sha256[:12]}...)")
PYEOF
done

echo "[missionbook-r16] Done! Outputs in $OUT_DIR"
echo "Remember to run sign_manifest.ps1 before publishing to release."
