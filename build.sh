#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="PDF Studio"
EXECUTABLE="PDFStudio"
APP_DIR="dist/${APP_NAME}.app"
DMG_PATH="dist/${APP_NAME}.dmg"

echo "==> 清理旧产物"
rm -rf "$APP_DIR" "$DMG_PATH"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

echo "==> 编译 Swift 源码"
swiftc -O \
  -target arm64-apple-macosx13.0 \
  -framework AppKit \
  -framework PDFKit \
  -framework Vision \
  -framework Quartz \
  Sources/*.swift \
  -o "$APP_DIR/Contents/MacOS/$EXECUTABLE"

echo "==> 写入 Info.plist 与图标资源"
cp Info.plist "$APP_DIR/Contents/Info.plist"

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP_DIR/Contents/Resources/AppIcon.icns"
  plutil -replace CFBundleIconFile -string AppIcon "$APP_DIR/Contents/Info.plist"
fi

echo "==> 清除扩展属性、执行本地签名并刷新图标缓存"
xattr -cr "$APP_DIR" 2>/dev/null || true
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
touch "$APP_DIR"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR" >/dev/null 2>&1 || true

echo "==> 生成 .dmg"
if hdiutil create -volname "$APP_NAME" -srcfolder "$APP_DIR" -ov -format UDZO "$DMG_PATH" >/dev/null 2>&1; then
  echo "==> 完成"
  echo "   App : $(pwd)/$APP_DIR"
  echo "   DMG : $(pwd)/$DMG_PATH"
else
  echo "⚠️  DMG 打包在当前受限环境中已跳过（可在终端中单独执行 hdiutil 打包），.app 已构建成功"
  echo "   App : $(pwd)/$APP_DIR"
fi
