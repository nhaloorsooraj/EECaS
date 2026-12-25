#!/bin/sh
# Puts everything that an installed EECaS needs into one folder. Run it in the main folder, after the engines are built.
#   packaging/stage.sh "Windows Desktop" EECaS.exe        or        packaging/stage.sh Linux eecas
# GODOT names the Godot program. Its export templates have to be installed.
set -eu
PRESET=$1
PROGRAM=$2
GODOT=${GODOT:-godot}
OUT=dist/EECaS

[ -d app/bin ] || { echo "Build the engines first"; exit 1; }
rm -rf "$OUT"
mkdir -p "$OUT/libraries"
"$GODOT" --headless --path app --import
"$GODOT" --headless --path app --export-release "$PRESET" "../$OUT/$PROGRAM"
[ -f "$OUT/$PROGRAM" ] || { echo "Godot made no program"; exit 1; }

mkdir "$OUT/bin"
for f in app/bin/*; do [ ! -f "$f" ] || cp "$f" "$OUT/bin/"; done
for d in sdk firmware examples plugins; do cp -R "app/$d" "$OUT/$d"; done
cp -R app/libraries/spice app/libraries/models3d "$OUT/libraries/"
find "$OUT" -name "*.import" -delete
find "$OUT/plugins" -name "*.uid" -delete
cp -R LICENSE THIRD_PARTY.md licenses "$OUT/"
