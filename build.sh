#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

echo "→ Компиляция…"
swift build -c release

APP="build/OpenPad.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/OpenPad" "$APP/Contents/MacOS/OpenPad"
cp "Resources/Info.plist" "$APP/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ]; then
  echo "→ Иконка…"
  swift Scripts/make_icon.swift build/AppIcon.iconset >/dev/null
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
  rm -rf build/AppIcon.iconset
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "→ Подпись (ad-hoc)…"
codesign --force --deep --sign - "$APP"

if [ "${1:-}" = "install" ]; then
  pkill -x OpenPad 2>/dev/null || true
  sleep 0.5
  rm -rf /Applications/OpenPad.app
  cp -R "$APP" /Applications/
  echo "✓ Установлено: /Applications/OpenPad.app"
  open /Applications/OpenPad.app
else
  echo "✓ Готово: $(pwd)/$APP"
fi
