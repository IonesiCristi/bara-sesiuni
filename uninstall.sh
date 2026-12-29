#!/bin/bash
# Oprește Bara Sesiuni și scoate tot ce a pus install.sh. Textul nesalvat din fișiere rămâne, dacă există.
set -euo pipefail
APP="$HOME/Applications/Bara Sesiuni.app"
MOD="$HOME/.claude/skills/bara-sesiuni"
DATA="$HOME/Library/Application Support/bara-sesiuni"

# Cât aplicația e încă acolo: fără ea, macOS nu mai știe a cui e permisiunea.
[ ! -x "$APP/Contents/MacOS/Bara Sesiuni" ] || "$APP/Contents/MacOS/Bara Sesiuni" --forget >/dev/null 2>&1 || true
tccutil reset Accessibility local.bara-sesiuni >/dev/null 2>&1 ||
  echo "Scoate tu „Bara Sesiuni” din Privacy & Security → Accessibility, cu butonul −."
pkill -x "Bara Sesiuni" 2>/dev/null || true
rm -rf "$APP"
if grep -q '"name": "bara-sesiuni"' "$MOD/.claude-plugin/plugin.json" 2>/dev/null; then rm -rf "$MOD"; fi
rm -rf "$DATA/answers" "$DATA/requests.jsonl" "$DATA/bar.log" "$DATA/bar.1.log"
if [ -n "$(ls -A "$DATA/unsaved" 2>/dev/null)" ]; then
  echo "Am lăsat textul nesalvat din fișiere în: $DATA/unsaved"
else
  rm -rf "$DATA"
fi
defaults delete local.bara-sesiuni >/dev/null 2>&1 || true
echo "Bara e scoasă. Repornește aplicația Claude, ca să uite și ajutorul. Folderul proiectului a rămas: $(cd "$(dirname "$0")" && pwd)"
