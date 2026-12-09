#!/bin/bash
# swift build の成果物を AIUsageBar.app にまとめる。
#   scripts/bundle.sh [出力先ディレクトリ]   既定は ./dist
set -euo pipefail

cd "$(dirname "$0")/.."
out="${1:-dist}"
version="$(sed -n 's/^let appVersion = "\(.*\)"/\1/p' Sources/AIUsageBar/Version.swift)"

swift build -c release --disable-sandbox
bin="$(swift build -c release --show-bin-path)/AIUsageBar"

app="${out}/AIUsageBar.app"
rm -rf "${app}"
mkdir -p "${app}/Contents/MacOS"
cp "${bin}" "${app}/Contents/MacOS/AIUsageBar"

cat > "${app}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>AIUsageBar</string>
  <key>CFBundleDisplayName</key><string>AI Usage Bar</string>
  <key>CFBundleIdentifier</key><string>jp.yatatechnologies.ai-usage-bar</string>
  <key>CFBundleExecutable</key><string>AIUsageBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${version}</string>
  <key>CFBundleVersion</key><string>${version}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

# ad-hoc 署名（手元でビルドしたものなので Gatekeeper の隔離は付かない）
codesign --force --sign - "${app}"
echo "${app}"
