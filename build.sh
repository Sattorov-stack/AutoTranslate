#!/bin/bash
# Сборка AutoTranslate.app.  ./build.sh — собрать;  ./build.sh install — собрать, положить в ~/Applications и запустить
set -euo pipefail
cd "$(dirname "$0")"
APP=AutoTranslate

swift build -c release
BIN="$(swift build -c release --show-bin-path)/$APP"

OUT="build/$APP.app"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/$APP"
cp Resources/Info.plist "$OUT/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$OUT/Contents/Resources/AppIcon.icns"

# Постоянная подпись нужна, чтобы macOS не сбрасывала разрешение «Универсальный доступ» после каждой сборки.
SIGN_ID="${SIGN_ID:-}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 'Apple Development' | sed -E 's/.*"(.+)"/\1/' || true)"
fi
# Свой сертификат «AutoTranslate Dev» (создан локально) — подпись не меняется между сборками
if [ -z "$SIGN_ID" ] && security find-certificate -c "AutoTranslate Dev" >/dev/null 2>&1; then
  SIGN_ID="AutoTranslate Dev"
fi
codesign --force --deep --sign "${SIGN_ID:--}" "$OUT"
echo "Подписано: ${SIGN_ID:-ad-hoc}"
echo "Готово: $OUT"

if [ "${1:-}" = "install" ]; then
  mkdir -p "$HOME/Applications"
  pkill -x "$APP" 2>/dev/null || true
  rm -rf "$HOME/Applications/$APP.app"
  cp -R "$OUT" "$HOME/Applications/"
  open "$HOME/Applications/$APP.app"
  echo "Установлено в ~/Applications и запущено"
fi
