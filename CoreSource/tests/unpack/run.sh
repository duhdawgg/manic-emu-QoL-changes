#!/bin/bash
# Runs the app's QoLUnpacker.swift on Linux with the real 7z and zip libraries.
# usage: CoreSource/tests/unpack/run.sh <folder holding a ZIPFoundation checkout> [workdir]
# (the pinned one in Package.resolved; PLzmaSDK is ours, in Dependencies). Needs 7z (apt-get install 7zip) and a Linux Swift toolchain: SWIFT=/path/to/swift.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"
PKGS="$(cd "$1" && pwd)"; W="${2:-/tmp/unpack-test}"; SWIFT="${SWIFT:-swift}"
SRC="$ROOT/ManicEmu/ManicEmu/Sources/Tools"
mkdir -p "$W/Sources/unz" "$W/dep" "$W/files"
[ -d "$W/dep/ZIPFoundation" ] || cp -r "$PKGS/ZIPFoundation" "$W/dep/"
rm -rf "$W/dep/PLzmaSDK"; cp -rp "$ROOT/Dependencies/PLzmaSDK" "$W/dep/"
for p in PLzmaSDK ZIPFoundation; do
    sed -i 's/swift-tools-version: *6\.[1-9]/swift-tools-version:6.0/' "$W/dep/$p/Package.swift"
done
cat > "$W/Package.swift" <<'P'
// swift-tools-version:6.0
import PackageDescription
let package = Package(name: "unz", dependencies: [.package(path: "dep/PLzmaSDK"), .package(path: "dep/ZIPFoundation")],
  targets: [.executableTarget(name: "unz", dependencies: [.product(name: "PLzmaSDK", package: "PLzmaSDK"),
    .product(name: "ZIPFoundation", package: "ZIPFoundation")], swiftSettings: [.swiftLanguageMode(.v5)])])
P
cp "$HERE/main.swift" "$SRC/QoLWidget/QoLUnpacker.swift" "$W/Sources/unz/"
{ echo 'import Foundation'; echo 'func autoreleasepool<T>(_ f: () throws -> T) rethrows -> T { try f() }'; echo 'extension FileManager {'
  awk '/static func safeUnpackURL\(/ {p=1} p {print} p && /^    }$/ {exit}' "$SRC/Extensions/FileManagerExtensions.swift"
  echo '}'; } > "$W/Sources/unz/shim.swift"
cd "$W"
"$SWIFT" build -c release -Xcc -D_GNU_SOURCE -Xcxx -D_GNU_SOURCE 2>&1 | grep -E "error|Build comp"
python3 - <<'P'
import random, subprocess, os
for i in (1, 2, 3):
    r = random.Random(i); f = f'files/game{i}.gba'
    open(f, 'wb').write(b''.join(r.randbytes(24 << 10) + bytes(8 << 10) for _ in range(512)))
    if os.path.exists(f'files/game{i}.zip'): os.remove(f'files/game{i}.zip')
    subprocess.run(['zip', '-qj', f'files/game{i}.zip', f], check=True)
if not os.path.exists('files/blocks.7z'):
    r = random.Random(9); words = [r.randbytes(r.randint(3, 24)) for _ in range(4000)]
    with open('files/blocks.gba', 'wb') as f:
        for i in range(96): f.write(r.randbytes(1 << 20) if i % 2 else b''.join(r.choices(words, k=90000))[:1 << 20])
    subprocess.run(['7z', 'a', '-mx=3', '-bso0', '-bsp0', 'files/blocks.7z', 'files/blocks.gba'], check=True)
P
.build/release/unz "$W/files"
