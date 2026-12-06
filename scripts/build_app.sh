#!/usr/bin/env bash
# Собирает FaceUnlock.app в build/ и подписывает.
#   scripts/build_app.sh                 — собрать (arm64)
#   scripts/build_app.sh --universal     — arm64 + x86_64
#   scripts/build_app.sh --with-model    — вложить модели из ~/Library/Application Support/FaceUnlock/Models
#   scripts/build_app.sh --dmg           — ещё и собрать build/FaceUnlock-<версия>.dmg
#   scripts/build_app.sh --install       — скопировать в /Applications и запустить
# Флаги можно сочетать. CODESIGN_IDENTITY="…" — явная identity; иначе первая "Developer ID Application",
# затем "Apple Development", иначе ad-hoc (после каждой пересборки macOS заново спросит доступы).
set -euo pipefail
cd "$(dirname "$0")/.."

UNIVERSAL=0 WITH_MODEL=0 DMG=0 INSTALL=0
for a in "$@"; do
  case "$a" in
    --universal) UNIVERSAL=1 ;;
    --with-model) WITH_MODEL=1 ;;
    --dmg) DMG=1 ;;
    --install) INSTALL=1 ;;
    *) echo "неизвестный флаг: $a" >&2; exit 1 ;;
  esac
done

if [ "$UNIVERSAL" = 1 ]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/FaceUnlock"
else
  swift build -c release --arch arm64
  BIN="$(swift build -c release --arch arm64 --show-bin-path)/FaceUnlock"
fi

APP="build/FaceUnlock.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/FaceUnlock"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Локализации (en, ru): описание доступа к камере в системном запросе.
cp -R Resources/en.lproj Resources/ru.lproj "$APP/Contents/Resources/"

if [ "$WITH_MODEL" = 1 ]; then
  MODELS="$HOME/Library/Application Support/FaceUnlock/Models"
  found=0
  for name in FaceEmbedder AntiSpoof; do
    for ext in mlpackage mlmodel; do
      src="$MODELS/$name.$ext"
      if [ -e "$src" ]; then
        xcrun coremlcompiler compile "$src" "$APP/Contents/Resources/" >/dev/null
        echo "📦 Модель вложена: $name"
        [ "$name" = FaceEmbedder ] && found=1
        break
      fi
    done
  done
  [ "$found" = 1 ] || { echo "❌ Нет $MODELS/FaceEmbedder.mlpackage — запустите Tools/convert_model.py" >&2; exit 1; }
fi

IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')"
fi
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
codesign --verify --deep --strict --verbose=1 "$APP"
echo "✅ Собрано: $APP ($(lipo -archs "$APP/Contents/MacOS/FaceUnlock"))"

if [ "$DMG" = 1 ]; then
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
  OUT="build/FaceUnlock-$VERSION.dmg"
  rm -f "$OUT"
  # Красивый DMG через dmgbuild (pip install dmgbuild); путь можно задать в DMGBUILD.
  DMGBUILD="${DMGBUILD:-$(command -v dmgbuild || true)}"
  if [ -n "$DMGBUILD" ]; then
    # Фон в два разрешения склеиваем в один TIFF — Finder сам возьмёт @2x на Retina.
    BG="build/dmg-background.tiff"
    tiffutil -cathidpicheck Resources/dmg-background.png Resources/dmg-background@2x.png -out "$BG" 2>/dev/null
    "$DMGBUILD" -s scripts/dmg_settings.py -D app="$APP" -D bg="$BG" -D icon=Resources/AppIcon.icns \
      "FaceUnlock $VERSION" "$OUT" >/dev/null
  else
    echo "⚠️  dmgbuild не найден — простой DMG без фона (pip install dmgbuild)" >&2
    STAGE="build/dmg-stage"
    rm -rf "$STAGE"; mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -quiet -volname "FaceUnlock $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT"
    rm -rf "$STAGE"
  fi
  [ "$IDENTITY" != "-" ] && codesign --force --sign "$IDENTITY" --timestamp=none "$OUT"
  echo "✅ DMG: $OUT ($(du -h "$OUT" | cut -f1))"
fi

if [ "$INSTALL" = 1 ]; then
  pkill -x FaceUnlock 2>/dev/null || true
  rm -rf /Applications/FaceUnlock.app
  cp -R "$APP" /Applications/
  echo "✅ Установлено в /Applications/FaceUnlock.app"
  open /Applications/FaceUnlock.app
fi
