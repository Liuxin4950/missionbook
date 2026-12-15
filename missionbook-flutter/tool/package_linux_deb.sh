#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
install_package=false
if [[ "${1:-}" == "--install" ]]; then
  install_package=true
  shift
fi
if [[ $# -ne 0 ]]; then
  echo "Usage: $0 [--install]" >&2
  exit 2
fi
if [[ "$(dpkg --print-architecture)" != arm64 && "$(dpkg --print-architecture)" != amd64 ]]; then
  echo "当前脚本仅支持 Debian 系 arm64/amd64，检测到：$(dpkg --print-architecture)" >&2
  exit 1
fi

version="$(sed -n 's/^version: *//p' "$root/pubspec.yaml" | head -n1)"
if [[ ! "$version" =~ ^[0-9][A-Za-z0-9.+:~_-]*$ ]]; then
  echo "无法从 pubspec.yaml 读取有效版本：$version" >&2
  exit 1
fi
arch="$(dpkg --print-architecture)"
bundle="$root/build/linux/$( [[ "$arch" == arm64 ]] && echo arm64 || echo x64 )/release/bundle"
out="$root/build/packages/missionbook_${version}_${arch}.deb"

flutter build linux --release --no-pub
[[ -x "$bundle/mission_book" ]] || { echo "Linux release bundle 不完整：$bundle" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
pkg="$tmp/package"
mkdir -p "$pkg/usr/lib/missionbook" "$pkg/usr/bin" \
  "$pkg/usr/share/applications" "$pkg/usr/share/icons/hicolor/512x512/apps" "$pkg/DEBIAN"
cp -a "$bundle/." "$pkg/usr/lib/missionbook/"
cat > "$pkg/usr/bin/missionbook" <<'EOF'
#!/bin/sh
exec /usr/lib/missionbook/mission_book "$@"
EOF
chmod 0755 "$pkg/usr/bin/missionbook"
install -m 0644 "$root/assets/branding/mission_book_logo_v4.png" \
  "$pkg/usr/share/icons/hicolor/512x512/apps/missionbook.png"
cat > "$pkg/usr/share/applications/chat.liuxin.mission_book.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=MissionBook
Name[zh_CN]=书祺
Comment=MissionBook task planning and assistant
Exec=/usr/bin/missionbook
Icon=missionbook
Terminal=false
Categories=Office;
StartupWMClass=mission_book
EOF

if dpkg-query -W -f='${Status}' libgtk-3-0t64 2>/dev/null | grep -q 'install ok installed'; then
  deps='libc6, libgtk-3-0t64, libwebkit2gtk-4.1-0, libsecret-1-0, libasound2t64'
else
  deps='libc6, libgtk-3-0, libwebkit2gtk-4.1-0, libsecret-1-0, libasound2'
fi
cat > "$pkg/DEBIAN/control" <<EOF
Package: missionbook
Version: $version
Section: office
Priority: optional
Architecture: $arch
Depends: $deps
Maintainer: MissionBook Local Build <local@missionbook.invalid>
Description: MissionBook task planner and assistant
 Local desktop build of MissionBook for testing.
EOF

mkdir -p "$(dirname "$out")"
dpkg-deb --build --root-owner-group "$pkg" "$out"
dpkg-deb --info "$out"
sha256sum "$out"
if [[ "$install_package" == true ]]; then
  if [[ "$EUID" == 0 ]]; then
    dpkg -i "$out"
  else
    sudo dpkg -i "$out"
  fi
  dpkg-query -W -f='${Package} ${Version} ${Architecture} ${Status}\n' missionbook
fi
echo "DEB: $out"
