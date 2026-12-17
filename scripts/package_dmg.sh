#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/RetinaScale.app"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "==> RetinaScale.app not found, running build_app.sh first..."
  "$SCRIPT_DIR/build_app.sh"
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo '1.0.0')"
ARCH="$(uname -m)"
DMG_NAME="RetinaScale-${VERSION}-${ARCH}.dmg"
DMG_PATH="$BUILD_DIR/$DMG_NAME"

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/RetinaScale-dmg.XXXXXX")"
cleanup() {
  rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

echo "==> Preparing DMG staging directory..."
ditto "$APP_BUNDLE" "$STAGING_DIR/RetinaScale.app"
ln -s /Applications "$STAGING_DIR/Applications"

cat > "$STAGING_DIR/首次打开说明.txt" << 'EOF'
RetinaScale 安装与首次打开说明
==============================

适用环境：Apple Silicon (M1 / M2 / M3 / M4) · macOS 14.0 及以上

一、安装方法
1. 将本窗口中的 RetinaScale.app 拖动到右侧 Applications（应用程序）文件夹中。
2. 打开「应用程序」，双击 RetinaScale 启动（程序运行在顶部菜单栏，不占 Dock 图标）。

二、首次打开如被 macOS 拦截怎么办？
由于本工具为个人开发、未经过 Apple 付费公证，通过微信或网盘下载后 macOS 可能会提示
「无法验证开发者」或「已损坏，无法打开」。只需执行以下任一方法即可（仅首次需要）：

方法 A（最稳，终端执行一行命令后双击打开）：
  xattr -dr com.apple.quarantine /Applications/RetinaScale.app

方法 B（系统设置放行）：
  打开「系统设置」->「隐私与安全性」-> 滑到最下方点击「仍要打开」。

三、常用功能提示
- 菜单栏点击图标可调节：亮度（原生/DDC/软件自动切换）、外接屏 DDC 音量与静音、等比例 HiDPI 分辨率。
- 二级菜单支持：显示模式、刷新率、色彩模式（RGB/YCbCr/位深/HDR）、屏幕旋转、图像调整、DDC 输入源、颜色描述文件、配置保护与 HiDPI 双引擎（原生系统覆写 / 即时虚拟屏）。
- DDC/CI 提示：M1/M1 Pro 机身自带 HDMI 口常屏蔽 I2C，使用 USB-C / Type-C 转 DP 连接支持 DDC 的外接显示器时硬件亮度与音量最稳定。
EOF

rm -f "$DMG_PATH"

echo "==> Creating compressed DMG: $DMG_PATH"
hdiutil create \
  -volname "RetinaScale" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

echo "==> Verifying DMG integrity..."
hdiutil verify "$DMG_PATH"

echo "==> Packaged successfully: $DMG_PATH"
