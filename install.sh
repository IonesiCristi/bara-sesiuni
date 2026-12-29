#!/bin/bash
# Construiește Bara Sesiuni pe Mac-ul tău, o pune în ~/Applications, pune ajutorul ei în ~/.claude/skills și o pornește.
#   ./install.sh              instalează sau actualizează
#   ./install.sh --test       rulează și testele înainte (cam un minut în plus)
#   ./install.sh --no-start   nu pornește bara la final
set -euo pipefail
cd "$(dirname "$0")"

NAME="Bara Sesiuni"
VERSION="1.0.0"
APP="$HOME/Applications/$NAME.app"
MOD="$HOME/.claude/skills/bara-sesiuni"
OUT=".build/$NAME.app"
START=1
TEST=0
IS_NEW=0
MOD_NEW=0
for one in "$@"; do
  case "$one" in
    --no-start) START=0 ;;
    --test) TEST=1 ;;
    *) echo "Nu cunosc opțiunea $one"; exit 1 ;;
  esac
done
stop() { echo; echo "M-am oprit: $1"; exit 1; }

[ "$(uname -s)" = Darwin ] || stop "bara merge doar pe Mac."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "e nevoie de macOS 14 sau mai nou."
[ -d /Applications/Claude.app ] || [ -d "$HOME/Applications/Claude.app" ] || stop "nu găsesc aplicația Claude. O iei de la https://claude.ai/download"
if ! xcrun --find swiftc >/dev/null 2>&1; then
  xcrun --find swiftc 2>&1 | head -3 || true
  xcode-select --install >/dev/null 2>&1 || true
  stop "lipsesc Command Line Tools de la Apple. Dacă s-a deschis o fereastră, apasă Install și așteaptă să termine, apoi rulează din nou ./install.sh"
fi
if [ -e "$MOD" ] && ! grep -q '"name": "bara-sesiuni"' "$MOD/.claude-plugin/plugin.json" 2>/dev/null; then
  stop "în $MOD e deja altceva. Mută folderul acela, apoi rulează din nou."
fi

# Același cod dă aceeași aplicație: atunci rămâne cea de acum, cu permisiunea ei.
STAMP="$(export LC_ALL=C; cat Sources/*.swift install.sh | shasum -a 256 | cut -d' ' -f1)"
if [ "$(cat "$APP/Contents/Resources/sources.sha256" 2>/dev/null || true)" = "$STAMP" ]; then
  echo "Aplicația e deja la zi."
else
  echo "Construiesc aplicația. Durează un minut sau două…"
  rm -rf "$OUT"
  mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources" "$HOME/Applications"
  cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.bara-sesiuni</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
  echo "$STAMP" > "$OUT/Contents/Resources/sources.sha256"
  if ! swiftc -O -suppress-warnings Sources/*.swift -o "$OUT/Contents/MacOS/$NAME" 2> .build/errors.txt; then
    { grep "error:" .build/errors.txt || tail -5 .build/errors.txt; } 2>/dev/null | sort -u | head -5 || true
    stop "codul nu s-a construit (tot ce a spus compilatorul e în .build/errors.txt). De obicei ajută o versiune mai nouă de Command Line Tools: System Settings → General → Software Update."
  fi
  # Semnată cu „runtime”: alt program nu își poate băga codul în bară, ca să-i folosească permisiunea.
  /usr/bin/xattr -cr "$OUT"
  /usr/bin/codesign --force --options runtime --sign - "$OUT" 2>> .build/errors.txt || stop "aplicația nu a putut fi semnată. Mută proiectul într-un folder care nu e în iCloud, de exemplu ~/code."
  if [ "$TEST" = 1 ]; then "$OUT/Contents/MacOS/$NAME" --test | grep -v "^ok"; fi
  # Mutată, nu copiată: două aplicații cu același nume încurcă lista de permisiuni din macOS.
  rm -rf "$APP"
  mv "$OUT" "$APP"
  IS_NEW=1
fi

diff -rq mod "$MOD" >/dev/null 2>&1 || MOD_NEW=1
mkdir -p "$(dirname "$MOD")"
rm -rf "$MOD"
cp -R mod "$MOD"

# O copie nouă ia singură locul celei care merge.
[ "$START" = 0 ] || open -n "$APP"

echo
echo "Gata. Bara e în $APP"
if [ "$IS_NEW" = 1 ]; then
  cat <<'NEXT'
Mai ai de făcut cu mâna ta:
  1. Închide aplicația Claude cu ⌘Q și deschide-o din nou, ca să încarce ajutorul barei.
  2. Deschide o sesiune în Code. Apasă nota portocalie de pe bară, apoi butonul care deschide setările Mac-ului
     (Open System Settings). Dacă nota nu mai e acolo: click dreapta pe locul gol din bară → „Dă voie barei…”.
  3. Pornește „Bara Sesiuni” în listă (Privacy & Security → Accessibility, pe un Mac în română
     Intimitate și securitate → Accesibilitate).
NEXT
elif [ "$MOD_NEW" = 1 ]; then
  echo "Ajutorul e nou: închide aplicația Claude cu ⌘Q și deschide-o din nou, ca să-l încarce."
fi
