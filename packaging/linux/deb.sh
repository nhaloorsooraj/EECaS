#!/bin/sh
# Makes dist/eecas_<version>_amd64.deb of dist/EECaS. Run it in the main folder.
set -eu
V=$(sh packaging/version.sh)
ROOT=dist/deb
rm -rf "$ROOT"
mkdir -p "$ROOT/DEBIAN" "$ROOT/opt" "$ROOT/usr/bin" "$ROOT/usr/share/applications" "$ROOT/usr/share/icons/hicolor/scalable/apps" "$ROOT/usr/share/doc/eecas"
cp -R dist/EECaS "$ROOT/opt/eecas"
find "$ROOT/opt/eecas" -type d -exec chmod 755 {} +
find "$ROOT/opt/eecas" -type f -exec chmod 644 {} +
chmod 755 "$ROOT/opt/eecas/eecas" "$ROOT"/opt/eecas/bin/*
ln -s /opt/eecas/eecas "$ROOT/usr/bin/eecas"
cp packaging/linux/eecas.desktop "$ROOT/usr/share/applications/"
cp docs/logo/eecas.svg "$ROOT/usr/share/icons/hicolor/scalable/apps/eecas.svg"
cat > "$ROOT/usr/share/doc/eecas/copyright" <<END
EECaS is under the GNU General Public License, version 3, see /usr/share/common-licenses/GPL-3.
Parts of others are listed in /opt/eecas/THIRD_PARTY.md, their licences are in /opt/eecas/licenses.
Source: https://github.com/nhaloorsooraj/EECaS
END
cat > "$ROOT/DEBIAN/control" <<END
Package: eecas
Version: $V
Section: electronics
Priority: optional
Architecture: amd64
Installed-Size: $(du -sk "$ROOT/opt" | cut -f1)
Depends: libc6 (>= 2.39), libstdc++6 (>= 13), libgomp1, libx11-6, libxcursor1, libxinerama1, libxi6, libxrandr2, libgl1, libfontconfig1
Recommends: libngspice0, libvulkan1
Suggests: gcc-arm-none-eabi, gcc-avr, avr-libc, kicad-symbols, kicad-footprints
Maintainer: Sooraj Nhaloor <nhaloorsooraj@users.noreply.github.com>
Homepage: https://github.com/nhaloorsooraj/EECaS
Description: Electronics CAD and circuit simulator
 EECaS draws circuits, runs them together with the program of a Raspberry
 Pi Pico or an Arduino, simulates them with ngspice, and makes the circuit
 board with its files for the factory.
END
dpkg-deb --root-owner-group --build "$ROOT" "dist/eecas_${V}_amd64.deb"
