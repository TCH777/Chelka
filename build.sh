#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
A=build/Chelka.app
mkdir -p "$A/Contents/MacOS"
cp .build/release/Chelka "$A/Contents/MacOS/Chelka"
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.chelka</string>
<key>CFBundleName</key><string>Chelka</string>
<key>CFBundleExecutable</key><string>Chelka</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.25</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSCameraUsageDescription</key><string>Чтобы показывать зеркало в чёлке. Видео не записывается.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Чтобы напоминать о созвонах. Календарь только читается.</string>
<key>NSRemindersFullAccessUsageDescription</key><string>Чтобы хранить дела из чёлки в «Напоминаниях».</string>
<key>NSAppleEventsUsageDescription</key><string>Чтобы сохранять заметку из чёлки в приложение «Заметки».</string>
<key>NSDownloadsFolderUsageDescription</key><string>Чтобы показывать, какие файлы загружаются. Читаются только имена файлов.</string>
</dict></plist>
P
mkdir -p "$A/Contents/Resources"
install -m 755 chelka "$A/Contents/Resources/chelka"
mkdir -p "$A/Contents/Frameworks"
clang -fobjc-arc -O2 -dynamiclib -arch arm64 -arch arm64e -mmacosx-version-min=14.0 -framework Foundation \
  -o "$A/Contents/Frameworks/nowplaying.dylib" Sources/NowPlaying/nowplaying.m
# One lasting signature: macOS ties permissions to it, and with a new one each build they are lost.
SIGN=(--sign -)
K="$HOME/Library/Application Support/Chelka/signing"
if [ -f "$K/id" ]; then
  security unlock-keychain -p "$(cat "$K/password")" "$K/chelka.keychain-db"
  # codesign only looks in the keychain search list, so ours joins it for the time of signing.
  OLD=(); while IFS= read -r l; do OLD+=("$l"); done < <(security list-keychains -d user | sed 's/^ *"//;s/"$//')
  trap 'security list-keychains -d user -s "${OLD[@]}"' EXIT
  security list-keychains -d user -s "${OLD[@]}" "$K/chelka.keychain-db"
  SIGN=(--sign "$(cat "$K/id")" --keychain "$K/chelka.keychain-db" --timestamp=none)
fi
codesign --force "${SIGN[@]}" "$A/Contents/Frameworks/nowplaying.dylib"
cp nowplaying.pl cloud-setup.template.sh windows-setup.template.ps1 "$A/Contents/Resources/"
codesign --force "${SIGN[@]}" "$A"
