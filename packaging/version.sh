#!/bin/sh
# Prints the version of app/project.godot, with three numbers.
set -eu
V=$(sed -n 's/^config\/version="\([0-9.]*\)".*/\1/p' app/project.godot)
case $V in *.*.*) echo "$V" ;; *.*) echo "$V.0" ;; *) echo "No version in app/project.godot" >&2; exit 1 ;; esac
