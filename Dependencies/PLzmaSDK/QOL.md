PLzmaSDK (github.com/Daiuno/PLzmaSDK, bf5378f2, 7-Zip 26.01 inside), kept here with these changes:
- threads on (`LIBPLZMA_QOL_MT`): an LZMA2 .7z is unpacked on several cores. `setDecodeLimits(threads:memory:)` sets how many
  and how much memory (`src/plzma_qol.cpp`, `HandlerOut.h`, `plzma_private.h`). Default: 1 thread, as before.
- 7-Zip's ARM64 assembly decoder on iOS and macOS (`LIBPLZMA_QOL_ASM`, `src/C/LzmaDec.c`).
- added from 7-Zip 26.01, unchanged: `src/C/MtDec.c`, `src/CPP/7zip/Common/StreamBinder.cpp`.
- left out: tests, other platforms' files.
Tests: `CoreSource/tests/unpack/run.sh` and `asm.sh`.
