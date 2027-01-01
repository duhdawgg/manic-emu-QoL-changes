#!/bin/bash
# Type-checks the Swift files changed since a commit that compiled, without a Mac. "swiftc -parse" only sees the grammar;
# this finds wrong names, types, labels and places (a variable in an extension), on stand-ins for UIKit, Realm and the
# other packages (stubs/; every other package is an empty module). The stand-ins lack most of the SDK, so there are always
# thousands of errors: only the ones on changed lines, and the ones the old commit didn't have, count.
# A name it can't find may just be missing in stubs/: add it there. In a closure the compiler stops at the first such name:
# changed lines it didn't get to are listed as NOT LOOKED AT. It can't see what a stand-in gets wrong.
# usage: SWIFTC=/path/to/swiftc CoreSource/tests/swift_check/run.sh [commit, default origin/main] [workdir]   (1 minute)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"; cd "$ROOT"
BASE="${1:-origin/main}"; W="${2:-/tmp/swift-check}"; SWIFTC="${SWIFTC:-$(command -v swiftc || true)}"
[ -n "$SWIFTC" ] || { echo "NOT RUN: no swiftc (set SWIFTC)"; exit 1; }
FE="$SWIFTC -frontend -swift-version 5"; LOOSE="-experimental-allow-module-with-compiler-errors"
APP=ManicEmu/ManicEmu/Sources; DC=Dependencies/DeltaCore/DeltaCore
rm -rf "$W"; mkdir -p "$W/mods" "$W/old" "$W/new" "$W/gen"
git archive "$BASE" "$APP" "$DC" ManicEmu/ManicEmu.xcodeproj/project.pbxproj | tar xf - -C "$W/old"
tar cf - "$APP" "$DC" ManicEmu/ManicEmu.xcodeproj/project.pbxproj | tar xf - -C "$W/new"
git diff -U0 "$BASE" -- '*.swift' > "$W/diff"
git ls-files --others --exclude-standard -- "$APP" "$DC" | grep '\.swift$' > "$W/untracked" || true
# "import Darwin.Mach" and the like: the plain module (the line numbers stay)
find "$W/old" "$W/new" -name '*.swift' -print0 | xargs -0 sed -i -E 's/^( *(@_exported |@preconcurrency |public |internal |@_implementationOnly )*import) +(class |struct |enum |func |typealias |var |protocol )?([A-Za-z_0-9]+)\.[A-Za-z_.0-9]+/\1 \4/'
# the symbols the old commit used (a new one shows up as an error: check that SFSafeSymbols has it)
{ echo "@_exported import Foundation"; echo "public struct SFSymbol: Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }"
  grep -rhoE "(symbol|symbolImage)\(\.[a-zA-Z0-9_]+|SFSymbol\.[a-zA-Z0-9_]+|systemSymbol: \.[a-zA-Z0-9_]+" --include=*.swift "$W/old/ManicEmu" | sed -E 's/.*\.//' | sort -u | sed 's/.*/public static let `&` = SFSymbol(rawValue: "&")/'
  echo "}"; } > "$W/gen/SFSafeSymbols.swift"
module() { $FE -emit-module -I "$W/mods" -module-name "$1" -parse-as-library "$2" -o "$W/mods/$1.swiftmodule" 2> "$W/$1.txt" || true; [ -f "$W/mods/$1.swiftmodule" ] || { cat "$W/$1.txt"; exit 1; }; }
for m in ObjectiveC UIKit SnapKit SwifterSwift FluentDarkModeKit RealmSwift IceCream AudioToolbox ZIPFoundation AVFoundation GameController; do module $m "$HERE/stubs/$m.swift"; done
module SFSafeSymbols "$W/gen/SFSafeSymbols.swift"
echo "@_exported import Foundation" > "$W/gen/empty.swift"
for m in $(grep -rhoE "^ *(@_exported |@preconcurrency |public |internal |@testable |@_implementationOnly )*import +[A-Za-z_0-9]+" --include=*.swift "$W/old" "$W/new" | sed -E 's/.*import +//' | sort -u); do
    case $m in Foundation|DeltaCore|CoreFoundation) continue;; esac
    [ -f "$W/mods/$m.swiftmodule" ] || module "$m" "$W/gen/empty.swift"
done
python3 "$HERE/compare.py" files "$W"
check() { # old or new
    mkdir -p "$W/$1.mods"
    $FE -emit-module $LOOSE -module-name DeltaCore -I "$W/mods" -filelist "$W/$1.deltacore" -o "$W/$1.mods/DeltaCore.swiftmodule" 2> "$W/$1.0.txt" || true
    echo "$HERE/stubs/app.swift" >> "$W/$1.app"
    for i in 1 2; do [ -s "$W/$1.part$i" ] || { : > "$W/$1.$i.txt"; continue; }
        $FE -dump-ast $LOOSE -module-name ManicEmu -I "$W/mods" -I "$W/$1.mods" -D SIDE_LOAD -filelist "$W/$1.app" -primary-filelist "$W/$1.part$i" 2> "$W/$1.$i.txt" \
            | { grep -oE '^ *\((unresolved_[a-z_]+|error_expr)[^/]* location=/[^ ]+' || true; } > "$W/$1.$i.unseen" & done; wait
}
check old & check new; wait
python3 "$HERE/compare.py" errors "$W"
