//  Manic EMU QoL build: how many threads and how much memory unpacking one LZMA2 archive may use.

#include "../libplzma.h"
#include "plzma_private.h"

static unsigned qolThreads = 1;                      // 1: as before, one thread
static unsigned long long qolMemory = 256ULL << 20;

extern "C" void plzma_qol_set_decode_limits(unsigned threads, unsigned long long memory) {
    __atomic_store_n(&qolThreads, threads < 1 ? 1 : (threads > 16 ? 16 : threads), __ATOMIC_RELAXED);
    __atomic_store_n(&qolMemory, memory, __ATOMIC_RELAXED);
}

extern "C" unsigned plzma_qol_decode_threads(void) { return __atomic_load_n(&qolThreads, __ATOMIC_RELAXED); }
extern "C" unsigned long long plzma_qol_decode_memory(void) { return __atomic_load_n(&qolMemory, __ATOMIC_RELAXED); }
