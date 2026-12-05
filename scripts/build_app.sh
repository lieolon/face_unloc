#!/usr/bin/env bash
# Собирает FaceUnlock.app в build/ и подписывает.
#   CODESIGN_IDENTITY="Apple Development: …" scripts/build_app.sh   — явная identity
#   scripts/build_app.sh --install                                  — ещё и скопировать в /Applications
# Без CODESIGN_IDENTITY берётся первая "Apple Development" identity, иначе ad-hoc (не рекомендуется:
# после каждой пересборки macOS заново спросит доступ к Keychain/камере/Универсальному доступу).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64
BIN=".build/arm64-apple-macosx/release/FaceUnlock"
[ -f "$BIN" ] || BIN="$(swift build -c release --arch arm64 --show-bin-path)/FaceUnlock"

APP="build/FaceUnlock.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/FaceUnlock"
cp Resources/Info.plist "$APP/Contents/Info.plist"

IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')"
fi
if [ -z "$IDENTITY" ]; then
  echo "⚠️  Не найдена identity для подписи — ad-hoc подпись." >&2
  IDENTITY="-"
fi
codesign --force --options runtime --timestamp=none \
  --entitlements Resources/FaceUnlock.entitlements \
  --identifier com.lielon.FaceUnlock \
  --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=1 "$APP"
echo "✅ Собрано: $APP"

if [ "${1:-}" = "--install" ]; then
  pkill -x FaceUnlock 2>/dev/null || true
  rm -rf /Applications/FaceUnlock.app
  cp -R "$APP" /Applications/
  echo "✅ Установлено в /Applications/FaceUnlock.app"
  open /Applications/FaceUnlock.app
fi
