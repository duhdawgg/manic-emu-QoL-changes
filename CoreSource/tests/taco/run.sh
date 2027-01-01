#!/bin/bash
# Taco Mode: taps and presses that may switch the skin, and the accidental ones that must not.
# Uses the app's own code: QoLTacoGuard.swift, and QuickTapGestureRecognizer cut out of PlayViewController.swift (on the
# stand-ins for UIKit in uikit.swift). Needs a Swift toolchain (SWIFTC=/path/to/swiftc).
# usage: CoreSource/tests/taco/run.sh [workdir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
W="${1:-/tmp/taco-test}"; mkdir -p "$W"
SWIFTC="${SWIFTC:-$(command -v swiftc || true)}"
[ -n "$SWIFTC" ] || { echo "NOT RUN: no swiftc (set SWIFTC)"; exit 1; }
APP="$ROOT/ManicEmu/ManicEmu/Sources"
awk '/^private final class QuickTapGestureRecognizer/ {p=1} p {sub(/^private /, ""); print} p && /^}$/ {exit}' \
    "$APP/Business/Play/VIewControllers/PlayViewController.swift" > "$W/recognizer.swift"
[ -s "$W/recognizer.swift" ] || { echo "FAILED: QuickTapGestureRecognizer not found"; exit 1; }
sed -i '1i import Foundation' "$W/recognizer.swift"
"$SWIFTC" -swift-version 5 -parse-as-library "$APP/Tools/QoLWidget/QoLTacoGuard.swift" "$W/recognizer.swift" \
    "$HERE/uikit.swift" "$HERE/taco_test.swift" -o "$W/taco"
"$W/taco"
