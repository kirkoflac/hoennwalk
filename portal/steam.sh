#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Adds online play through Steam to the portal of this working tree: GodotSteam (MIT) and Valve's steam_api library, which this repository
# does not carry, into portal/project/addons/godotsteam/ (git-ignored). Without it the portal builds and runs as before, with no Steam in it.
# Usage: sh portal/steam.sh             downloads, verifies and installs it (Linux x86_64 and Windows x86_64)
#        sh portal/steam.sh --remove    takes it out again (the Android export needs that: Steam is PC only)
#        sh portal/steam.sh --live      checks it against the Steam client running on this PC, as Spacewar (AppID 480)
#        sh portal/steam.sh --live <ROM>    the same with two real games, on your own dump
# Before you give a build with Steam in it to anybody, read docs/steam.md, "Licence".
set -eu

VERSION=4.24
URL="https://codeberg.org/godotsteam/godotsteam/releases/download/v$VERSION-gde/godotsteam-$VERSION-gdextension-plugin-4.4.zip"
SHA256=d4358888959a03f4df0c71aafbcdca8f34b8cb9d4522aa5c8454f0e9e3debbf7

P=$(cd "$(dirname "$0")" && pwd)
DEPS="$P/.deps"
[ "$(uname -s)" = Linux ] && DEPS="${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/deps"
OUT="$P/project/addons/godotsteam"
GODOT=${GODOT:-$(command -v godot || true)}

reimport() { # Godot keeps the list of extensions in .godot/: a run from the source tree reads it from there
  [ -n "$GODOT" ] || { echo "no Godot found (set GODOT): open the project once in the editor so it finds the change" >&2; return; }
  "$GODOT" --headless --path "$P/project" --import >/dev/null 2>&1 || true
}

case "${1:-}" in
  --remove)
    rm -rf "$OUT"
    reimport
    echo "Steam removed from the portal"
    exit 0
    ;;
  --live)
    [ -f "$OUT/godotsteam.gdextension" ] || { echo "run sh portal/steam.sh first" >&2; exit 1; }
    [ -n "$GODOT" ] || { echo "missing Godot (set GODOT)" >&2; exit 1; }
    [ -n "${2:-}" ] || exec "$GODOT" --headless --path "$P/project" --script res://tests/live_steam.gd
    [ -f "$2" ] || { echo "no such file: $2" >&2; exit 1; }
    rom=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
    tmp=$(mktemp -d) # its own library, saves and ports: a portal that is open, and your games, are left alone
    trap 'rm -rf "$tmp"' EXIT
    rc=0
    env -u COOP_PORTAL_CFG XDG_DATA_HOME="$tmp" APPDATA="$tmp" COOP_PORTAL_ROMS="$tmp/roms" COOP_LOCAL_PORT=17777 COOP_PHONE_PORT_BASE=17800 \
      "$GODOT" --headless --path "$P/project" --script res://tests/live_steam_game.gd -- "$rom" || rc=$?
    exit "$rc"
    ;;
  '') ;;
  *) echo "usage: sh portal/steam.sh [--remove | --live [ROM]]" >&2; exit 2 ;;
esac

mkdir -p "$DEPS"
zip="$DEPS/godotsteam-$VERSION.zip"
if [ ! -f "$zip" ] || ! echo "$SHA256  $zip" | sha256sum -c - >/dev/null 2>&1; then
  curl -fsSL -o "$zip" "$URL"
fi
echo "$SHA256  $zip" | sha256sum -c - >/dev/null || { echo "SHA-256 of $zip differs from the expected one" >&2; exit 1; }

# Only what the portal's PC builds load: no editor plugin (it updates itself from the network), no other platforms
rm -rf "$OUT"
mkdir -p "$OUT"
for f in license.md linux64/libgodotsteam.linux.template_debug.x86_64.so linux64/libgodotsteam.linux.template_release.x86_64.so linux64/libsteam_api.so \
  win64/libgodotsteam.windows.template_debug.x86_64.dll win64/libgodotsteam.windows.template_release.x86_64.dll win64/steam_api64.dll; do
  mkdir -p "$(dirname "$OUT/$f")"
  unzip -p "$zip" "addons/godotsteam/$f" >"$OUT/$f"
  [ -s "$OUT/$f" ] || { echo "$f is missing in $zip" >&2; exit 1; }
done
cat >"$OUT/godotsteam.gdextension" <<EOF
[configuration]
entry_symbol = "godotsteam_init"
compatibility_minimum = "4.4"

[libraries]
linux.debug.x86_64 = "res://addons/godotsteam/linux64/libgodotsteam.linux.template_debug.x86_64.so"
linux.release.x86_64 = "res://addons/godotsteam/linux64/libgodotsteam.linux.template_release.x86_64.so"
windows.debug.x86_64 = "res://addons/godotsteam/win64/libgodotsteam.windows.template_debug.x86_64.dll"
windows.release.x86_64 = "res://addons/godotsteam/win64/libgodotsteam.windows.template_release.x86_64.dll"

[dependencies]
linux.x86_64 = { "res://addons/godotsteam/linux64/libsteam_api.so": "" }
windows.x86_64 = { "res://addons/godotsteam/win64/steam_api64.dll": "" }
EOF
reimport
echo "Steam $VERSION added to the portal: $OUT"
