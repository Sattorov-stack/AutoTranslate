#!/bin/bash
# Живой тест: печатает в TextEdit и проверяет, что AutoTranslate исправил текст.
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
# Нужно: запущенный AutoTranslate.app, режим исправления включён, у Терминала есть «Универсальный доступ».
pgrep -x AutoTranslate >/dev/null || { echo "FAIL: AutoTranslate не запущен"; exit 1; }
fail=0
check() {
  local input="$1" must="$2"
  local out
  out=$(osascript <<OSA
tell application "TextEdit"
  activate
  make new document
  set text of document 1 to "$input"
end tell
delay 0.7
tell application "System Events"
  key code 125 using command down
  keystroke " "
end tell
delay 5
tell application "TextEdit"
  set t to text of document 1
  close document 1 saving no
end tell
return t
OSA
)
  if [[ "$out" == *"$must"* ]]; then echo "  PASS  $input → $out"; else echo "  FAIL  $input → $out   (нет «$must»)"; fail=1; fi
}
echo "== E2E в TextEdit"
check "я думаю что ты прав но давай завтра" "думаю, что"
check "привет как дела" "Привет,"
exit $fail
