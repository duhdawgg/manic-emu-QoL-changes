/* The ARM64 assembly LZMA decoder (iPhone) against 7-Zip's encoder: same bytes back, whatever the settings and
   however the input and output are cut up. Run by asm.sh under qemu. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "LzmaDec.h"
#include "LzmaEnc.h"
#include "Alloc.h"
static unsigned long long x = 88172645463325252ULL;
static unsigned rnd(void) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return (unsigned)(x >> 11); }
int main(void) {
  int bad = 0, runs = 0;
  for (int t = 0; t < 60; t++) {
    size_t n = t < 6 ? (size_t)t : 1000 + rnd() % 700000;
    Byte *src = malloc(n + 1), *enc = malloc(n * 2 + 100000), *dst = malloc(n + 1);
    for (size_t i = 0; i < n;) { /* noise, copies from far and near, runs */
      unsigned k = rnd() % 4, len = 1 + rnd() % 3000;
      if (k == 0) while (len-- && i < n) src[i++] = (Byte)rnd();
      else if (k == 1 || i == 0) { Byte b = (Byte)rnd(); while (len-- && i < n) src[i++] = b; }
      else { size_t d = 1 + rnd() % (k == 2 ? (i < 40 ? i : 40) : i); while (len-- && i < n) { src[i] = src[i - d]; i++; } }
    }
    CLzmaEncProps p; LzmaEncProps_Init(&p);
    p.level = t % 10; p.dictSize = 1u << (12 + t % 9); p.lc = t % 5; p.lp = p.lc > 4 ? 0 : t % (5 - p.lc); p.pb = t % 5; p.numThreads = 1;
    if (p.lc + p.lp > 4) p.lp = 0;
    Byte props[5]; SizeT ps = 5, en = n * 2 + 100000;
    SRes r = LzmaEncode(enc, &en, src, n, &p, props, &ps, t & 1, NULL, &g_Alloc, &g_Alloc);
    if (r) { printf("encode %d: %d\n", t, r); return 2; }
    for (int mode = 0; mode < 2; mode++) {
      CLzmaDec d; LzmaDec_CONSTRUCT(&d)
      if (LzmaDec_Allocate(&d, props, 5, &g_Alloc)) return 3;
      LzmaDec_Init(&d);
      size_t in = 0, out = 0; memset(dst, 0xEE, n + 1); r = 0;
      while (out < n) {
        SizeT dl = mode ? 1 + rnd() % 5000 : n - out, sl = mode ? 1 + rnd() % 3000 : en - in; ELzmaStatus st;
        if (dl > n - out) dl = n - out;
        if (sl > en - in) sl = en - in;
        r = LzmaDec_DecodeToBuf(&d, dst + out, &dl, enc + in, &sl, LZMA_FINISH_ANY, &st);
        in += sl; out += dl;
        if (r || (!sl && !dl)) break;
      }
      LzmaDec_Free(&d, &g_Alloc); runs++;
      if (r || out != n || memcmp(src, dst, n)) { printf("BAD t=%d mode=%d r=%d out=%zu/%zu\n", t, mode, r, out, n); bad++; }
      /* damaged input must end, and stay inside the buffers */
      if (mode && en > 50) { SizeT dl = n, sl = en; ELzmaStatus st; Byte k = enc[en / 2]; enc[en / 2] ^= 0x55;
        LzmaDecode(dst, &dl, enc, &sl, props, 5, LZMA_FINISH_ANY, &st, &g_Alloc); enc[en / 2] = k;
        if (dst[n] != 0xEE) { printf("OVERRUN t=%d\n", t); bad++; } }
    }
    free(src); free(enc); free(dst);
  }
  printf("%s: %d runs, %d bad\n", bad ? "FAILED" : "OK: ARM64 decoder", runs, bad);
  return bad != 0;
}
