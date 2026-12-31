#!/usr/bin/env bash
# install-zdos.sh [x86|x86_64|arm64|riscv64|metal-x86_64|uefi-arm64 ...]
# CPUs or single editions; everything without arguments
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "${ZIGDOS:-$HERE/../zdos}/ports/common.sh"
targets "$@"
USES="$HERE/../basicz/src $HERE/../3Dvizor/src"
for arch in $ARCHS; do
    app=$HERE/build/${arch/arm64/aarch64}-zdos/CADZ.APP
    [ -f "$HERE/build/occt/zdos-$arch/libocct.a" ] || (cd "$HERE" && ./occt.sh "zdos-$arch")
    rebuild "$app" zig build "zdos-$arch" -Dzdos="$ZIGDOS"
    select_arch "$arch"
    install_app "$app" APPS_3RD
    shortcut Design CADZ 'C:\APPS\CADZ.APP' 'C:\DATA\CADZ\cadz.png'
done
rm -rf "$ZIGDOS/build/DATA/CADZ/docs"
mkdir -p "$ZIGDOS/build/DATA/CADZ"
cp -R "$HERE/docs" "$ZIGDOS/build/DATA/CADZ/docs"
icon_png "$HERE/icon/cadz.ico" DATA/CADZ/cadz.png
