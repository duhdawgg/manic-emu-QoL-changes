#!/bin/bash
# Needs: apt-get install gcc-aarch64-linux-gnu qemu-user-static
set -e
here=$(cd "$(dirname "$0")" && pwd); C=$here/../../../Dependencies/PLzmaSDK/src/C; out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
cd "$C"
for asm in "" "-DLIBPLZMA_QOL_ASM"; do
  aarch64-linux-gnu-gcc -O2 -static -D_GNU_SOURCE -D__arm64__=1 $asm -I. -o "$out/t" "$here/asm_test.c" LzmaDec.c LzmaEnc.c LzFind.c LzFindOpt.c LzFindMt.c Threads.c CpuArch.c Alloc.c ../Asm/arm64/LzmaDecOpt.S -lpthread
  if [ -n "$asm" ]; then aarch64-linux-gnu-nm "$out/t" | grep -q "T LzmaDec_DecodeReal_3" || { echo "asm not linked"; exit 1; }; fi
  echo -n "${asm:-plain C} - "; qemu-aarch64-static "$out/t"
done
