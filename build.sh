#!/bin/zsh
# Builds Toolbelt.app into build/. Pass --install to copy it to /Applications and relaunch it.
set -euo pipefail
cd "${0:A:h}"

mkdir -p build
# Newer SDKs implement @State as a macro, so point swiftc at SwiftUI's macro plugin.
plugins="$(xcode-select -p)/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
sdk="$(xcrun --show-sdk-path)"
flags=(-plugin-path "$plugins")
if [[ ! -d "$plugins" ]]; then
  # The Command Line Tools alone don't ship that plugin, so build against their newest macOS 26 SDK,
  # where @State is still a property wrapper.
  flags=()
  sdk=$(print -l "$(xcode-select -p)"/SDKs/MacOSX26*.sdk(Nn) | tail -1)
  [[ -n "$sdk" ]] || { echo "Needs Xcode, or Command Line Tools with a macOS 26 SDK"; exit 1; }
fi
swiftc -O -swift-version 5 -target arm64-apple-macosx26.0 -sdk "$sdk" \
  $flags -j 1 -num-threads 1 \
  Sources/Toolbelt/*.swift -o build/Toolbelt

if [[ ! -f Resources/AppIcon.icns ]]; then
  iconset=build/AppIcon.iconset
  rm -rf $iconset && mkdir -p $iconset
  swiftc scripts/make_icon.swift -o build/make_icon && build/make_icon build/icon-1024.png
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon-1024.png --out $iconset/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) build/icon-1024.png --out $iconset/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns $iconset -o Resources/AppIcon.icns
fi

app=build/Toolbelt.app
rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp build/Toolbelt $app/Contents/MacOS/Toolbelt
cp Resources/Info.plist $app/Contents/Info.plist
cp Resources/AppIcon.icns $app/Contents/Resources/AppIcon.icns
# Sign with a stable local identity when there is one, so macOS keeps permission grants across rebuilds.
identity=$(security find-identity -p codesigning 2>/dev/null | awk '/"Local Code Signing"/ {print $2; exit}')
codesign --force --sign "${identity:--}" $app
echo "Built $app"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Toolbelt 2>/dev/null && sleep 1 || true
  pkill -f "build/Toolbelt.app" 2>/dev/null || true
  rm -rf /Applications/Toolbelt.app
  cp -R $app /Applications/Toolbelt.app
  open /Applications/Toolbelt.app
  echo "Installed to /Applications/Toolbelt.app"
fi
