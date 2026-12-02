#!/bin/bash
# WhisperVoice einrichten und bauen.
# Aufruf:  bash einrichten.sh
# Nach Änderungen am Code einfach nochmal ausführen.
set -euo pipefail

BASIS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$BASIS/WhisperVoice.app"
MODELL="$BASIS/modelle/ggml-large-v3-turbo.bin"
SPRACHMEMOS_MODELL="$BASIS/../sprachmemos/modelle/ggml-large-v3-turbo.bin"
MODELL_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

schritt() { printf "\n\033[1m%s\033[0m\n" "$1"; }

schritt "1/4  Programme"
if ! command -v brew >/dev/null; then
  echo "     Homebrew fehlt. Installieren: https://brew.sh" >&2
  exit 1
fi
for paket in ffmpeg whisper-cpp; do
  if brew list --formula "$paket" >/dev/null 2>&1; then
    echo "     $paket ist da"
  else
    echo "     $paket wird installiert"
    brew install "$paket"
  fi
done
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "     Swift-Compiler fehlt. Installieren: xcode-select --install" >&2
  exit 1
fi

schritt "2/4  Whisper-Modell large-v3-turbo (etwa 1,6 GB)"
mkdir -p "$BASIS/modelle"
if [ -f "$MODELL" ]; then
  echo "     liegt schon da"
elif [ -f "$SPRACHMEMOS_MODELL" ]; then
  # Harter Link: kein zusätzlicher Speicherplatz, bleibt aber erhalten,
  # falls der sprachmemos-Ordner gelöscht wird.
  ln "$SPRACHMEMOS_MODELL" "$MODELL" 2>/dev/null || cp "$SPRACHMEMOS_MODELL" "$MODELL"
  echo "     aus sprachmemos übernommen"
else
  curl -L --fail --progress-bar -o "$MODELL.teil" "$MODELL_URL"
  mv "$MODELL.teil" "$MODELL"
fi

schritt "3/4  App bauen"
BAU="$(mktemp -d)"
trap 'rm -rf "$BAU"' EXIT
mkdir -p "$BAU/WhisperVoice.app/Contents/MacOS" "$BAU/WhisperVoice.app/Contents/Resources"
xcrun swiftc -O -parse-as-library \
  -target "$(uname -m)-apple-macos14.0" \
  -o "$BAU/WhisperVoice.app/Contents/MacOS/WhisperVoice" \
  "$BASIS"/Quellen/*.swift
cp "$BASIS/Info.plist" "$BAU/WhisperVoice.app/Contents/Info.plist"
plutil -replace WVModell -string "$MODELL" "$BAU/WhisperVoice.app/Contents/Info.plist"
xcrun swift "$BASIS/werkzeuge/symbol.swift" "$BAU/AppIcon.iconset"
iconutil -c icns "$BAU/AppIcon.iconset" -o "$BAU/WhisperVoice.app/Contents/Resources/AppIcon.icns"
echo "     gebaut"

schritt "4/4  Signieren und ablegen"
codesign --force --sign - "$BAU/WhisperVoice.app" >/dev/null 2>&1
rm -rf "$APP"
mv "$BAU/WhisperVoice.app" "$APP"
# Finder und Dock das neue Symbol zeigen lassen.
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true
echo "     $APP"

cat <<FERTIG

Fertig. Starten mit:

  open "$APP"

Tipp: WhisperVoice.app ins Dock ziehen. Dann kannst du Sprachnachrichten
auch direkt auf das Dock-Symbol fallen lassen.
FERTIG
