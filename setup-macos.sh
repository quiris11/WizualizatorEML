#!/usr/bin/env bash
# setup-macos.sh — instaluje Wizualizator EML na macOS
#
# Użycie:
#   chmod +x setup-macos.sh && ./setup-macos.sh
#
# Wymagania: Xcode Command Line Tools (xcode-select --install)
# Opcjonalne: brew install duti

set -euo pipefail

# Pliki źródłowe leżą obok instalatora — niezależnie od katalogu uruchomienia
cd "$(dirname "${BASH_SOURCE[0]}")"

SCRIPT_SRC="./eml-gmail.sh"
TEMPLATE_SRC="./EML-Gmail.html"
ICON_SRC="./icons/icon.icns"

APP_NAME="Wizualizator EML"
APP_DIR="/Applications/${APP_NAME}.app"
TEMPLATE_DEST="/usr/local/share/eml-gmail/index.html"
BIN_DEST="/usr/local/bin/eml-gmail"
BUNDLE_ID="local.eml-gmail"

# Po uruchomieniu przez sudo domyślne aplikacje trzeba ustawić użytkownikowi, nie rootowi
as_user() {
    if [[ $EUID -eq 0 && -n "${SUDO_USER:-}" ]]; then sudo -H -u "$SUDO_USER" "$@"; else "$@"; fi
}

# ── Sprawdzenie plików źródłowych ──
[[ ! -f "$SCRIPT_SRC" ]]   && { echo "Błąd: brak $SCRIPT_SRC"   >&2; exit 1; }
[[ ! -f "$TEMPLATE_SRC" ]] && { echo "Błąd: brak $TEMPLATE_SRC" >&2; exit 1; }

# ── Sprawdzenie zależności ──
echo "▶ Sprawdzanie zależności…"

if ! command -v python3 &>/dev/null; then
    echo "Błąd: python3 niedostępny." >&2
    echo "  Zainstaluj: xcode-select --install  lub  brew install python3" >&2
    exit 1
fi
echo "  ✔ python3: $(python3 --version)"

if ! command -v osacompile &>/dev/null; then
    echo "Błąd: osacompile niedostępny." >&2
    echo "  Zainstaluj: xcode-select --install" >&2
    exit 1
fi
echo "  ✔ osacompile: dostępny"

# ── Instalacja szablonu HTML ──
echo "▶ Instalacja szablonu HTML → $TEMPLATE_DEST"
sudo mkdir -p "$(dirname "$TEMPLATE_DEST")"
sudo cp "$TEMPLATE_SRC" "$TEMPLATE_DEST"
sudo chmod 644 "$TEMPLATE_DEST"
echo "  ✔ Szablon zainstalowany"

# ── Instalacja skryptu CLI ──
echo "▶ Instalacja skryptu CLI → $BIN_DEST"
# Na świeżym Macu z Apple Silicon /usr/local/bin może nie istnieć
sudo mkdir -p "$(dirname "$BIN_DEST")"
sudo cp "$SCRIPT_SRC" "$BIN_DEST"
sudo chmod 755 "$BIN_DEST"
echo "  ✔ Skrypt zainstalowany"

# ── Usuń starą wersję aplikacji ──
[[ -d "$APP_DIR" ]] && { sudo rm -rf "$APP_DIR"; echo "  ✔ Usunięto starą wersję"; }

# ── Utwórz AppleScript z obsługą on open ──
# UWAGA: shell script w .app NIE otrzymuje pliku jako $1.
# macOS przekazuje plik przez Apple Events — tylko AppleScript obsługuje "on open" niezawodnie.
echo "▶ Kompilacja aplikacji AppleScript…"

TMP_AS="/tmp/eml-gmail-$$.as"  # PID-based — pewniejsze niż mktemp z suffixem na macOS
cat > "$TMP_AS" << 'ASEOF'
on run
    display notification "Otworz plik .eml dwuklikiem lub przeciagnij na ikone" with title "Wizualizator EML"
end run

on open dropped_files
    repeat with f in dropped_files
        set fp to POSIX path of f
        do shell script "/usr/local/bin/eml-gmail " & quoted form of fp
    end repeat
    tell me to quit
end open
ASEOF

osacompile -o "$APP_DIR" "$TMP_AS"
rm -f "$TMP_AS" 2>/dev/null || true
echo "  ✔ Aplikacja skompilowana: $APP_DIR"

# ── Zaktualizuj Info.plist przez Python ──
echo "▶ Konfiguracja Info.plist…"

python3 - "$APP_DIR" << 'PYEOF'
import plistlib, os, sys
app_dir = sys.argv[1]
plist_path = os.path.join(app_dir, "Contents", "Info.plist")
with open(plist_path, "rb") as f:
    plist = plistlib.load(f)
plist["CFBundleName"]            = "Wizualizator EML"
plist["CFBundleDisplayName"]     = "Wizualizator EML"
plist["CFBundleIdentifier"]      = "local.eml-gmail"
plist["NSHighResolutionCapable"] = True
plist["LSMinimumSystemVersion"]  = "11.0"
plist["CFBundleDocumentTypes"]   = [{
    "CFBundleTypeName":       "Email Message",
    "CFBundleTypeRole":       "Viewer",
    "LSHandlerRank":          "Owner",
    "CFBundleTypeExtensions": ["eml", "msg"],
    "CFBundleTypeMIMETypes":  ["message/rfc822", "application/vnd.ms-outlook"],
    "LSItemContentTypes":     ["com.apple.mail.email", "public.email-message", "local.eml-gmail.msg"],
}]
# macOS nie zna typu .msg, a nieznanemu typowi nie da się przypisać domyślnej aplikacji
plist["UTImportedTypeDeclarations"] = [{
    "UTTypeIdentifier":       "local.eml-gmail.msg",
    "UTTypeDescription":      "Outlook Message",
    "UTTypeConformsTo":       ["public.data"],
    "UTTypeTagSpecification": {
        "public.filename-extension": ["msg"],
        "public.mime-type":          ["application/vnd.ms-outlook"],
    },
}]
with open(plist_path, "wb") as f:
    plistlib.dump(plist, f)
print("  ✔ Info.plist zaktualizowany")
PYEOF

# ── Ikona ──
if [[ -f "$ICON_SRC" ]]; then
    # Assets.car zawiera domyślną ikonę AppleScriptu, która miałaby pierwszeństwo
    rm -f "$APP_DIR/Contents/Resources/Assets.car" "$APP_DIR/Contents/Resources/droplet.icns"
    cp "$ICON_SRC" "$APP_DIR/Contents/Resources/icon.icns"
    plutil -replace CFBundleIconFile -string icon "$APP_DIR/Contents/Info.plist"
    plutil -remove CFBundleIconName "$APP_DIR/Contents/Info.plist" 2>/dev/null || true
    touch "$APP_DIR"
    echo "  ✔ Ikona zainstalowana"
else
    echo "  ⚠  Brak $ICON_SRC — zostaje ikona domyślna"
fi

# ── Usuń quarantine (Gatekeeper) ──
xattr -cr "$APP_DIR" 2>/dev/null && echo "  ✔ Usunięto atrybut kwarantanny" || true

# ── Ad-hoc podpisanie (wymagane macOS Ventura+) ──
if command -v codesign &>/dev/null; then
    if codesign --force --deep --sign - "$APP_DIR" 2>/dev/null; then
        echo "  ✔ Ad-hoc podpisanie (codesign --sign -)"
    else
        echo "  ⚠  codesign nie powiodło się — spróbuj ręcznie:"
        echo "     codesign --force --deep --sign - \"$APP_DIR\""
    fi
fi

# ── Rejestracja w Launch Services ──
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
    as_user "$LSREGISTER" -f "$APP_DIR"
    echo "  ✔ Zarejestrowano w Launch Services"
fi

# ── Ustaw jako domyślną aplikację ──
if command -v duti &>/dev/null; then
    # .msg: najpierw typ zgłoszony przez naszą aplikację, potem typ innego programu (np. Outlooka).
    # Ta druga próba zawodzi, gdy takiego programu nie ma — dlatego liczy się wynik końcowy.
    as_user duti -s "$BUNDLE_ID" com.apple.mail.email all  || true
    as_user duti -s "$BUNDLE_ID" "$BUNDLE_ID.msg" all      || true
    as_user duti -s "$BUNDLE_ID" .msg all 2>/dev/null      || true
    echo "  Jeśli macOS zapyta o zmianę domyślnej aplikacji — potwierdź."
    for EXT in eml msg; do
        CURRENT=$(as_user duti -x "$EXT" 2>/dev/null || true)
        if [[ "$CURRENT" == *"$BUNDLE_ID"* ]]; then
            echo "  ✔ Domyślna aplikacja dla .$EXT: $APP_NAME"
        else
            echo "  ⚠  .$EXT nie otwiera się jeszcze w $APP_NAME — potwierdź okienko macOS albo ustaw ręcznie w Finderze"
        fi
    done
else
    echo ""
    echo "  ⚠  duti nie jest zainstalowane."
    echo "     CLI:  brew install duti && duti -s $BUNDLE_ID .eml all && duti -s $BUNDLE_ID $BUNDLE_ID.msg all"
    echo "     GUI:  PPM na plik .eml → Otwórz za pomocą → Inna aplikacja"
    echo "           → $APP_DIR → Zawsze otwieraj"
fi

echo ""
# Ramka dopasowana do najdłuższego wiersza ("-" = linia oddzielająca)
print_box() {
    local line bar pad width=0
    for line in "$@"; do (( ${#line} > width )) && width=${#line}; done
    printf -v bar '%*s' $((width + 4)) ''
    bar=${bar// /═}
    echo "╔${bar}╗"
    for line in "$@"; do
        if [[ "$line" == "-" ]]; then echo "╠${bar}╣"; continue; fi
        printf -v pad '%*s' $((width - ${#line})) ''
        echo "║  ${line}${pad}  ║"
    done
    echo "╚${bar}╝"
}

# Długość polskich liter i znaku ✔ liczy się poprawnie tylko w UTF-8 (sudo bywa bez LANG)
export LC_ALL=en_US.UTF-8
print_box \
    "✔  Instalacja zakończona!" \
    - \
    "Aplikacja : $APP_DIR" \
    "Szablon   : $TEMPLATE_DEST" \
    "CLI       : $BIN_DEST" \
    - \
    "Test: otwórz dowolny plik .eml w Finderze" \
    "CLI:  eml-gmail ~/plik.eml"
