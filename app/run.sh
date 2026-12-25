#!/bin/sh
# Starts EECaS without opening the Godot editor. Godot is looked for in tools/godot, then in the PATH.
here=$(dirname "$(readlink -f "$0")")
for f in "$here"/../tools/godot/Godot_v4*_linux.x86_64; do [ -x "$f" ] && GODOT=$f; done
GODOT=${GODOT:-godot}
# The first time, Godot has to read the files of the project.
[ -f "$here/.godot/global_script_class_cache.cfg" ] || "$GODOT" --headless --path "$here" --import
exec "$GODOT" --path "$here" "$@"
