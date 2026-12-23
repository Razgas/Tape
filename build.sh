#!/bin/zsh
# Builds Tape.app next to this script. "./build.sh install" also copies it to ~/Applications and opens it.
set -e
cd "${0:A:h}"
# The speech engine needs the macOS 26 tools, which come with Xcode 26 or later.
[[ -d /Applications/Xcode.app ]] && export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
APP=build/Tape.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Tape.icns "$APP/Contents/Resources/"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macosx26.0 Sources/*.swift -o "$APP/Contents/MacOS/Tape"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tape</string>
<key>CFBundleName</key><string>Tape</string>
<key>CFBundleExecutable</key><string>Tape</string>
<key>CFBundleIconFile</key><string>Tape</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.3</string>
<key>CFBundleVersion</key><string>4</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Records your voice in meetings. The recording stays on this Mac.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Turns the recording into text on this Mac.</string>
</dict></plist>
P
# A real certificate keeps macOS permissions valid across rebuilds; otherwise sign for this Mac only.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
codesign --force --sign "${ID:--}" "$APP" 2>/dev/null || codesign --force --sign - "$APP"
"$APP/Contents/MacOS/Tape" --selftest
if [[ "$1" == install ]]; then
  mkdir -p ~/Applications
  pkill -x Tape && sleep 1 || true
  rm -rf ~/Applications/Tape.app
  cp -R "$APP" ~/Applications/
  open ~/Applications/Tape.app
fi
