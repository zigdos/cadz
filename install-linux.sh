#!/usr/bin/env bash
# install-linux.sh [remove]: installs CADZ into ~/.local
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN=$HOME/.local/bin
DOCS=$HOME/.local/share/doc/cadz
DATA=${XDG_DATA_HOME:-$HOME/.local/share}
ICONS=$DATA/icons/hicolor/scalable/apps
if [ "${1:-}" = remove ]; then
    rm -f "$BIN/cadz" "$ICONS/cadz.svg" "$DATA/applications/cadz.desktop"
    rm -rf "$DOCS"
    echo "Removed"
    exit
fi
(cd "$HERE" && zig build native)
mkdir -p "$BIN" "$ICONS" "$DATA/applications"
install -m 755 "$HERE/build/cadz" "$BIN/cadz"
install -m 644 "$HERE/icon/cadz.svg" "$ICONS/cadz.svg"
rm -rf "$DOCS"
mkdir -p "$(dirname "$DOCS")"
cp -R "$HERE/docs" "$DOCS"
cat >"$DATA/applications/cadz.desktop" <<END
[Desktop Entry]
Type=Application
Name=CADZ
Comment=Parts and assemblies from sketches and STEP files
Exec="$BIN/cadz" %f
Icon=cadz
Categories=Graphics;3DGraphics;Engineering;
StartupWMClass=cadz
END
echo "Installed in $BIN, and in the menu"
