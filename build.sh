#!/bin/zsh
# RemoteHub.app 을 이 폴더에 빌드한다. (Xcode 없이 명령줄 도구만으로)
set -e
cd "$(dirname "$0")"
APP="RemoteHub.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/pc "$APP/Contents/Resources/pc"   # PC용 PowerShell 스크립트
cp Resources/pc-*.png Resources/deco-*.png Resources/glyph-*.png Resources/comfybox.png "$APP/Contents/Resources/"  # 화면에 쓰는 그림 (꺼짐·로딩·켜짐)
cp Resources/AppIcon.icns "$APP/Contents/Resources/"   # Dock 아이콘 (AppIcon.png에서 만든 것)
swiftc -O -parse-as-library -swift-version 5 \
  -target "$(uname -m)-apple-macos14.0" \
  $(find Sources -name "*.swift") -o "$APP/Contents/MacOS/RemoteHub"
# 서명 요건을 번들 ID로 고정해 두면, 다시 빌드해도 손쉬운 사용 권한이 유지된다.
codesign --force -s - -r='designated => identifier "local.remotehub"' "$APP"
echo "빌드 완료: $APP"
