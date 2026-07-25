#!/usr/bin/env bash
# Install MDreader into the user's desktop environment (GNOME Activities/dash, .md handler) —
# user-scope only, no root, fully reversible. Re-runnable; overwrites with the current release
# build. The TUI binary installs standalone (no icons/mime) for use anywhere a terminal runs,
# including over SSH on headless boxes where the GTK GUI can't.
#
#   ./scripts/install.sh                 # install GUI (binary + .desktop + icons + metainfo)
#   ./scripts/install.sh --set-default   # also make the GUI the default app for text/markdown
#   ./scripts/install.sh --uninstall     # remove the GUI install
#   ./scripts/install.sh --tui           # install TUI binary only (+ terminal .desktop launcher)
#   ./scripts/install.sh --tui --uninstall
#
# Why a script (not done at runtime): the .desktop/icon-theme/mime registration must live on disk
# under standard freedesktop paths; GTK4/GNOME do not read the in-process GResource for these.
set -euo pipefail

# Linux-only: relies on freedesktop (.desktop, xdg-mime, gtk-update-icon-cache) and GNU
# coreutils `install -D` semantics; macOS install(1) interprets -D as a destdir-taking option.
[[ "$(uname -s)" == Linux ]] || { echo "install.sh is Linux-only (freedesktop/.desktop/xdg-mime)." >&2; exit 1; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LINUX="$HERE/.."
APP_ID="com.mdreader.MDreader"
TUI_APP_ID="com.mdreader.MDreader-tui"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"

DO_TUI=0
DO_UNINSTALL=0
SET_DEFAULT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tui)         DO_TUI=1; shift ;;
    --uninstall)   DO_UNINSTALL=1; shift ;;
    --set-default) SET_DEFAULT=1; shift ;;
    -h|--help)
      sed -n '2,/^$/p' "$0" | sed 's/^# \?//'; exit 0 ;;
    *) echo "Unknown option: $1" >&2
       echo "Usage: $0 [--tui] [--set-default|--uninstall]" >&2; exit 2 ;;
  esac
done

# --- TUI path ---------------------------------------------------------------
# The TUI is a single self-contained binary with no shared resources, so install is just
# binary + a Terminal=true .desktop launcher (no icons, no .md MimeType — leave .md to the GUI
# to avoid a conflict). Works on headless / SSH-only boxes too.
if [[ $DO_TUI = 1 ]]; then
  if [[ $SET_DEFAULT = 1 ]]; then
    echo "Note: --set-default is a GUI option (TUI doesn't register as a .md handler); ignored." >&2
  fi
  if [[ $DO_UNINSTALL = 1 ]]; then
    rm -f "$BIN_DIR/mdreader-tui" "$DATA/applications/$TUI_APP_ID.desktop"
    update-desktop-database "$DATA/applications" 2>/dev/null || true
    echo "Removed MDreader TUI (user-scope)."
    exit 0
  fi
  BIN="$(find "$LINUX/../tui/target" -path '*/release/mdreader-tui' -type f 2>/dev/null | head -1)"
  if [[ -z "$BIN" ]]; then
    echo "TUI release binary not found. Build it first:  (cd $LINUX/../tui && cargo build --release)" >&2
    echo "  or:  $HERE/build-tui.sh" >&2
    exit 1
  fi
  install -v -Dm755 "$BIN"                                 "$BIN_DIR/mdreader-tui"
  install -v -Dm644 "$LINUX/data/$TUI_APP_ID.desktop"      "$DATA/applications/$TUI_APP_ID.desktop"
  update-desktop-database "$DATA/applications" 2>/dev/null || true
  echo
  echo "Ensure $BIN_DIR is on \$PATH (Ubuntu's ~/.profile adds it by default)."
  echo "Run:  mdreader-tui [file.md]"
  exit 0
fi

# --- GUI path ---------------------------------------------------------------
if [[ $DO_UNINSTALL = 1 ]]; then
  rm -f "$BIN_DIR/mdreader" \
        "$DATA/applications/$APP_ID.desktop" \
        "$DATA/metainfo/$APP_ID.metainfo.xml"
  for s in 128x128 256x256 512x512; do
    rm -f "$DATA/icons/hicolor/$s/apps/$APP_ID.png"
  done
  update-desktop-database "$DATA/applications" 2>/dev/null || true
  gtk-update-icon-cache -f "$DATA/icons/hicolor" >/dev/null 2>&1 || true
  echo "Removed MDreader (user-scope)."
  echo "If you'd set it as the .md default, pick another with:  xdg-mime default <id>.desktop text/markdown"
  exit 0
fi

BIN="$(find "$LINUX/target" -path '*/release/mdreader' -type f 2>/dev/null | head -1)"
if [[ -z "$BIN" ]]; then
  echo "Release binary not found. Build it first:  (cd $LINUX && cargo build --release)" >&2
  exit 1
fi

install -v -Dm755 "$BIN"                                 "$BIN_DIR/mdreader"
install -v -Dm644 "$LINUX/data/$APP_ID.desktop"          "$DATA/applications/$APP_ID.desktop"
install -v -Dm644 "$LINUX/data/$APP_ID.metainfo.xml"     "$DATA/metainfo/$APP_ID.metainfo.xml"
for s in 128x128 256x256 512x512; do
  install -v -Dm644 "$LINUX/resources/icons/hicolor/$s/apps/$APP_ID.png" \
                   "$DATA/icons/hicolor/$s/apps/$APP_ID.png"
done

update-desktop-database   "$DATA/applications" 2>/dev/null || true
gtk-update-icon-cache -f  "$DATA/icons/hicolor" >/dev/null 2>&1 || true

if [[ $SET_DEFAULT = 1 ]]; then
  xdg-mime default "$APP_ID.desktop" text/markdown text/x-markdown
  echo "Default app for text/markdown -> MDreader"
else
  echo "Tip: make it the default for .md:  $0 --set-default"
fi

echo
echo "Ensure $BIN_DIR is on \$PATH (Ubuntu's ~/.profile adds it by default)."
echo "If MDreader doesn't appear in Activities immediately, log out/in once."
echo "Want the terminal reader too?  $0 --tui"
