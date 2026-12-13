#!/bin/bash
# Проверка AutoTranslate.  ./test.sh — сборка + самопроверка;  ./test.sh --offline — без нейросети;  ./test.sh --e2e — ещё и живой тест в TextEdit
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
cd "$(dirname "$0")"
echo "== Сборка"
swift build -c release >/tmp/autotranslate_build.log 2>&1 || { echo "FAIL: сборка не прошла"; grep -E "error:" /tmp/autotranslate_build.log | head -30; exit 1; }
BIN="$(swift build -c release --show-bin-path)/AutoTranslate"
echo "  OK"
ARGS="--selftest"; [ "${1:-}" = "--offline" ] && ARGS="--selftest --offline"
"$BIN" $ARGS || exit 1
if [ "${1:-}" = "--e2e" ]; then ./tests/e2e.sh || exit 1; fi
echo "ВСЁ ОК"
