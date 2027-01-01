#!/bin/bash
# Two games that would share files (the same file name, or the same 3DS title): importing and deleting one must
# leave the other's ROM and save alone. Runs the app's own code: QoLGameFiles.swift, FileManagerExtensions.swift
# and the part of GameOptionPerform.swift that deletes a game's files, on small stand-ins for Game and Realm.
# usage: SWIFTC=/path/to/swiftc CoreSource/tests/game_files/run.sh [workdir] [another GameOptionPerform.swift]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/../../../ManicEmu/ManicEmu/Sources"
W="${1:-/tmp/game-files-test}"; mkdir -p "$W"
PERFORM="${2:-$APP/Business/Games/Models/GameOptionPerform.swift}"
SWIFTC="${SWIFTC:-$(command -v swiftc || true)}"
[ -n "$SWIFTC" ] || { echo "NOT RUN: no swiftc (set SWIFTC)"; exit 1; }
{ echo "import Foundation"; cat "$APP/Tools/Extensions/FileManagerExtensions.swift"; } > "$W/files.swift"
{ echo "import Foundation"; echo "func deleteFiles(of games: [Game], realm: Realm) throws {"
  awk '/let performDelete = \{/ {inside=1} inside && /for game in games \{/ {p=1} p && /if let coverData = game.gameCover/ {exit} p {print}' "$PERFORM"
  echo "        realm.delete(game)"; echo "    }"; echo "}"; } > "$W/delete.swift"
grep -q "gameSaveUrl" "$W/delete.swift" || { echo "FAILED: the delete code isn't where it was"; exit 1; }
"$SWIFTC" -parse-as-library "$APP/Tools/QoLWidget/QoLGameFiles.swift" "$W/files.swift" "$W/delete.swift" "$HERE/stand_ins.swift" "$HERE/game_files_test.swift" -o "$W/game_files" 2> "$W/compile.txt" \
    || { grep error "$W/compile.txt"; echo "FAILED to compile"; exit 1; }
"$W/game_files"
