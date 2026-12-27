#!/bin/sh
# Zip-slip guard: mirrors FileManager.safeUnpackURL path math. Needs a Swift toolchain.
set -e
DIR=$(dirname "$0")
swiftc -o /tmp/zipslip_check "$DIR/check.swift"
/tmp/zipslip_check
