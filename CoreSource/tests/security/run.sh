#!/bin/bash
# Security regression tests (Dec 27 review). Needs python3 with `cryptography`, a C compiler and, for
# safety_test.swift, a Linux Swift toolchain (SWIFTC=/path/to/swiftc; skipped with a note without one).
# usage: CoreSource/tests/security/run.sh [workdir]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
W="${1:-/tmp/security-test}"; mkdir -p "$W"
bad=0
python3 "$HERE/call_sites.py" || bad=1
echo "TLS"; python3 -W ignore "$HERE/tls_check.py" || bad=1
SWIFTC="${SWIFTC:-$(command -v swiftc || true)}"
if [ -n "$SWIFTC" ]; then
    echo "QoLSafety.swift, FileManager.safeUnpackURL"
    #the function as it is in the app, not a copy of it
    { echo "import Foundation"; echo "extension FileManager {"
      awk '/static func safeUnpackURL\(/ {p=1} p {print} p && /^    }$/ {exit}' "$ROOT/ManicEmu/ManicEmu/Sources/Tools/Extensions/FileManagerExtensions.swift"
      echo "}"; } > "$W/unpack.swift"
    "$SWIFTC" -parse-as-library "$ROOT/ManicEmu/ManicEmu/Sources/Tools/QoLWidget/QoLSafety.swift" "$W/unpack.swift" "$HERE/safety_test.swift" -o "$W/safety" \
        && "$W/safety" || bad=1
else
    echo "NOT RUN: safety_test.swift (no swiftc; set SWIFTC)"
fi
[ "$bad" = 0 ] && echo "OK: security tests passed" || { echo "FAILED"; exit 1; }
