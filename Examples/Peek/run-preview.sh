#!/bin/zsh
set -eu
cd "${0:A:h}"
app="$PWD/.build/Peek.app"
bin="$app/Contents/MacOS"
tokens=../../Modules/UI/DesignTokens/Sources
sources=(Sources/*.swift ../../Modules/Features/TrafficFeature/Sources/{PeekMotion,PeekBackInput}.swift "$tokens"/{AppLayout,AppTypography,LensInk}.swift ../../Modules/UI/MotionUI/Sources/LensMotion.swift)
flags=(-parse-as-library -swift-version 6 -target "$(uname -m)-apple-macos26.0" -module-cache-path "$PWD/.build/cache")
mkdir -p "$bin"
if [[ "${1:-}" == --test ]]; then
  xcrun swiftc "${flags[@]}" -D PEEK_TEST "${sources[@]}" Tests/*.swift -o .build/PeekTests
  .build/PeekTests
  exit
fi
xcrun swiftc "${flags[@]}" -O "${sources[@]}" -o "$bin/Peek"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.lens.PeekExample</string>
<key>CFBundleExecutable</key><string>Peek</string>
<key>CFBundleName</key><string>Peek</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
if [[ "${1:-}" != --build ]]; then open "$app"; fi
