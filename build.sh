#!/bin/zsh
# Builds Touch Hub.app, installs to ~/Applications, and (re)loads the login agent.
set -e
cd "$(dirname "$0")"
APP="build/Touch Hub.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
swiftc -O Sources/main.swift -o "$APP/Contents/MacOS/TouchHub" -framework AppKit -framework CoreAudio
GROK_ASAR="${GROK_ASAR:-/Applications/Grok Bot.app/Contents/Resources/app.asar}"
[ -f "$GROK_ASAR" ] || { echo "Grok Bot not found at $GROK_ASAR (set GROK_ASAR)"; exit 1; }
python3 -I scripts/extract-avatars.py "$GROK_ASAR" "$APP/Contents/Resources/avatars"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.connortabora.touchhub</string>
  <key>CFBundleName</key><string>Touch Hub</string>
  <key>CFBundleExecutable</key><string>TouchHub</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSUIElement</key><true/>
  <key>NSAudioCaptureUsageDescription</key><string>Shows a live waveform of your bot talking during a Grok voice chat.</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
</dict></plist>
PLIST
# Sign with a stable identity if you have one, so macOS keeps the Accessibility grant across rebuilds.
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)}"
codesign --force --sign "${SIGN_ID:--}" "$APP"

mkdir -p ~/Applications
pkill -x TouchHub || true
rm -rf ~/Applications/"Touch Hub.app"; cp -R "$APP" ~/Applications/

PL=~/Library/LaunchAgents/com.connortabora.touchhub.plist
cat > "$PL" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.connortabora.touchhub</string>
  <key>ProgramArguments</key><array><string>$HOME/Applications/Touch Hub.app/Contents/MacOS/TouchHub</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
PLIST
launchctl bootout gui/$(id -u) "$PL" 2>/dev/null || true
launchctl bootstrap gui/$(id -u) "$PL"
echo "Touch Hub running."
