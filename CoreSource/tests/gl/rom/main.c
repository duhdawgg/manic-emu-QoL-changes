// Bare-metal Nintendo DS 3D test ROM for checking melonDS's OpenGL renderer against the
// software renderer. Drives the 3D engine through its registers (GBATEK), no SDK.
// Build with -DTEST=n to pick a scene; every scene is static, so any frame can be compared.
#include <stdint.h>

typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef int32_t s32;

#define R8(a)  (*(volatile u8*)(a))
#define R16(a) (*(volatile u16*)(a))
#define R32(a) (*(volatile u32*)(a))

// 2D / display
#define DISPCNT_A   0x04000000
#define DISPCNT_B   0x04001000
#define VCOUNT      0x04000006
#define BG0CNT      0x04000008
#define BG1CNT      0x0400000A
#define BG0HOFS     0x04000010
#define DISP3DCNT   0x04000060
#define DISPCAPCNT  0x04000064
#define MASTERBRIGHT_A 0x0400006C
#define BLDCNT      0x04000050
#define BLDALPHA    0x04000052
#define POWCNT1     0x04000304
#define VRAMCNT_A   0x04000240
#define VRAMCNT_B   0x04000241
#define VRAMCNT_C   0x04000242
#define VRAMCNT_E   0x04000244
#define PAL_A       0x05000000
#define PAL_B       0x05000400
// 3D registers
#define EDGE_COLOR  0x04000330
#define ALPHA_TEST_REF 0x04000340
#define CLEAR_COLOR 0x04000350
#define CLEAR_DEPTH 0x04000354
#define FOG_COLOR   0x04000358
#define FOG_OFFSET  0x0400035C
#define FOG_TABLE   0x04000360
#define TOON_TABLE  0x04000380
#define MTX_MODE    0x04000440
#define MTX_IDENTITY 0x04000454
#define MTX_LOAD_4x4 0x04000458
#define COLOR       0x04000480
#define TEXCOORD    0x04000488
#define VTX_16      0x0400048C
#define POLYGON_ATTR 0x040004A4
#define TEXIMAGE_PARAM 0x040004A8
#define PLTT_BASE   0x040004AC
#define BEGIN_VTXS  0x04000500
#define END_VTXS    0x04000504
#define SWAP_BUFFERS 0x04000540
#define VIEWPORT    0x04000580

#define RGB(r,g,b) ((u16)((r) | ((g) << 5) | ((b) << 10)))

#ifndef TEST
#define TEST 1
#endif
// Game frame rate test (FPS counter): a 3D frame every SWAP_EVERY video frames (2 = 30 FPS,
// 3 = 20 FPS); 0 = no 3D at all (nothing drawn, no buffer swaps).
#ifndef SWAP_EVERY
#define SWAP_EVERY 1
#endif

static void wait_vblank(void)
{
    while (R16(VCOUNT) == 192) {}
    while (R16(VCOUNT) != 192) {}
}

// Screen pixel -> s3.12 clip coordinates (identity matrices: clip == vertex coords).
static s32 cx(s32 px) { return px * 32 - 4096; }
static s32 cy(s32 py) { return 4096 - (py * 4096) / 96; }

static void vtx(s32 x, s32 y, s32 z)
{
    R32(VTX_16) = (u32)(x & 0xFFFF) | ((u32)(y & 0xFFFF) << 16);
    R32(VTX_16) = (u32)(z & 0xFFFF);
}
static void tc(s32 s, s32 t) { R32(TEXCOORD) = (u32)(s & 0xFFFF) | ((u32)(t & 0xFFFF) << 16); }

static u32 attr(u32 mode, u32 alpha, u32 polyid, u32 flags)
{
    return (mode << 4) | 0xC0 /* front and back */ | (alpha << 16) | (polyid << 24) | flags;
}
#define ATTR_FOG   (1u << 15)
#define ATTR_DEPTHWRITE (1u << 11)

// Screen-space quad with one color per corner.
static void quad(s32 x0, s32 y0, s32 x1, s32 y1, s32 z, u16 c0, u16 c1, u16 c2, u16 c3)
{
    R32(BEGIN_VTXS) = 1;
    R32(COLOR) = c0; vtx(cx(x0), cy(y0), z);
    R32(COLOR) = c1; vtx(cx(x0), cy(y1), z);
    R32(COLOR) = c2; vtx(cx(x1), cy(y1), z);
    R32(COLOR) = c3; vtx(cx(x1), cy(y0), z);
    R32(END_VTXS) = 0;
}
static void tquad(s32 x0, s32 y0, s32 x1, s32 y1, s32 z, s32 tw, s32 th)
{
    R32(BEGIN_VTXS) = 1;
    R32(COLOR) = RGB(31,31,31);
    tc(0, 0);          vtx(cx(x0), cy(y0), z);
    tc(0, th*16);      vtx(cx(x0), cy(y1), z);
    tc(tw*16, th*16);  vtx(cx(x1), cy(y1), z);
    tc(tw*16, 0);      vtx(cx(x1), cy(y0), z);
    R32(END_VTXS) = 0;
}
// A triangle with a repeated vertex is drawn as a line.
static void line(s32 x0, s32 y0, s32 x1, s32 y1, s32 z, u16 c)
{
    R32(BEGIN_VTXS) = 0;
    R32(COLOR) = c;
    vtx(cx(x0), cy(y0), z);
    vtx(cx(x1), cy(y1), z);
    vtx(cx(x1), cy(y1), z);
    R32(END_VTXS) = 0;
}

// ---------------------------------------------------------------- textures
// Texture VRAM (bank A, slot 0) and palette VRAM (bank E) are filled while mapped to the
// LCDC (VRAM only takes 16/32-bit writes, so texels are built in RAM first).
static u8 buf[4096] __attribute__((aligned(4)));
static void copy32(u32 dst, const void* src, u32 bytes)
{
    const u32* s = (const u32*)src;
    for (u32 i = 0; i < bytes / 4; i++) R32(dst + i * 4) = s[i];
}
#define TEXVRAM 0x06800000  // bank A in LCDC mode
#define TEXVRAM_B 0x06820000 // bank B in LCDC mode (texture slot 1 later)
#define PALVRAM 0x06880000  // bank E in LCDC mode

enum { TEX_DIRECT = 0x0000, TEX_I8 = 0x1000, TEX_I4 = 0x2000, TEX_I2 = 0x2400, TEX_A3I5 = 0x2800, TEX_A5I3 = 0x2C00, TEX_4X4 = 0x4000 };
enum { PAL_I8 = 0x0000, PAL_I4 = 0x0200, PAL_I2 = 0x0240, PAL_A3I5 = 0x0280, PAL_A5I3 = 0x0300, PAL_4X4 = 0x0320 };

static void make_textures(void)
{
    R8(VRAMCNT_A) = 0x80; R8(VRAMCNT_B) = 0x80; R8(VRAMCNT_E) = 0x80;

    // direct color 32x32: gradient with a transparent checker cell pattern in the corner
    u16* t16 = (u16*)buf;
    for (int y = 0; y < 32; y++) for (int x = 0; x < 32; x++)
    {
        u16 c = RGB(x, y, 31 - x);
        int opaque = !((x < 8) && (y < 8) && ((x ^ y) & 2));
        t16[y*32+x] = c | (opaque ? 0x8000 : 0);
    }
    copy32(TEXVRAM + TEX_DIRECT, buf, 2048);

    // 256-color 32x32 + palette
    for (int y = 0; y < 32; y++) for (int x = 0; x < 32; x++) buf[y*32+x] = (u8)((x * 8 + y) & 0xFF);
    buf[0] = 0; // index 0 (transparent if color0-transparent is set)
    copy32(TEXVRAM + TEX_I8, buf, 1024);
    for (int i = 0; i < 256; i++) t16[i] = RGB((i * 3) & 31, (i >> 3) & 31, (i * 7) & 31);
    copy32(PALVRAM + PAL_I8, buf, 512);

    // 16-color 32x32 (4 bpp) + palette
    for (int i = 0; i < 512; i++) { int x = (i * 2) & 31, y = (i * 2) >> 5; buf[i] = (u8)(((x / 4 + y / 4) & 15) | ((((x + 1) / 4 + y / 4) & 15) << 4)); }
    copy32(TEXVRAM + TEX_I4, buf, 512);
    for (int i = 0; i < 16; i++) t16[i] = RGB(i * 2, 31 - i * 2, (i & 1) * 31);
    copy32(PALVRAM + PAL_I4, buf, 32);

    // 4-color 32x32 (2 bpp) + palette
    for (int i = 0; i < 256; i++) { u8 v = 0; for (int k = 0; k < 4; k++) { int x = (i * 4 + k) & 31, y = (i * 4 + k) >> 5; v |= (u8)((((x >> 3) + (y >> 3)) & 3) << (k * 2)); } buf[i] = v; }
    copy32(TEXVRAM + TEX_I2, buf, 256);
    t16[0] = RGB(31,0,0); t16[1] = RGB(0,31,0); t16[2] = RGB(0,0,31); t16[3] = RGB(31,31,0);
    copy32(PALVRAM + PAL_I2, buf, 8);

    // A3I5 32x32: alpha rises with x, 32-color palette
    for (int y = 0; y < 32; y++) for (int x = 0; x < 32; x++) buf[y*32+x] = (u8)(((x >> 2) << 5) | ((x + y) & 31));
    copy32(TEXVRAM + TEX_A3I5, buf, 1024);
    for (int i = 0; i < 32; i++) t16[i] = RGB(31 - i, i, 16);
    copy32(PALVRAM + PAL_A3I5, buf, 64);

    // A5I3 32x32: alpha rises with y, 8-color palette
    for (int y = 0; y < 32; y++) for (int x = 0; x < 32; x++) buf[y*32+x] = (u8)((y << 3) | ((x >> 2) & 7));
    copy32(TEXVRAM + TEX_A5I3, buf, 1024);
    for (int i = 0; i < 8; i++) t16[i] = RGB(i * 4, 31, 31 - i * 4);
    copy32(PALVRAM + PAL_A5I3, buf, 16);

    // 4x4 compressed 32x32: 8x8 blocks, every palette mode, each block a gradient of indices
    u32* blocks = (u32*)buf;
    for (int b = 0; b < 64; b++)
    {
        u32 v = 0;
        for (int k = 0; k < 16; k++) v |= (u32)(((k + b) & 3)) << (k * 2);
        blocks[b] = v;
    }
    copy32(TEXVRAM + TEX_4X4, buf, 256);
    // palette info for slot 1 (bank B): one u16 per block at 0x20000 + (TEX_4X4 / 2)
    u16* info = (u16*)buf;
    for (int b = 0; b < 64; b++) info[b] = (u16)(((b & 3) << 14) | ((b >> 2) & 3) * 1);
    copy32(TEXVRAM_B + TEX_4X4 / 2, buf, 128);
    for (int i = 0; i < 16; i++) t16[i] = RGB((i * 5) & 31, (i * 9) & 31, (i * 13) & 31);
    copy32(PALVRAM + PAL_4X4, buf, 32);

    // textures to slots 0/1, palettes to palette slot 0
    R8(VRAMCNT_A) = 0x83;          // texture slot 0
    R8(VRAMCNT_B) = 0x8B;          // texture slot 1
    R8(VRAMCNT_E) = 0x83;          // texture palette
}

// TEXIMAGE_PARAM for a 32x32 texture
static u32 teximage(u32 fmt, u32 vramoff, u32 flags) { return (vramoff >> 3) | (2u << 20) | (2u << 23) | (fmt << 26) | flags; }
#define TEX_COLOR0_TRANSPARENT (1u << 29)
#define TEX_REPEAT (3u << 16)

static void textured_row(s32 y, s32 z, u32 polyid)
{
    static const u32 fmt[7]  = {7, 4, 3, 2, 1, 6, 5};
    static const u32 voff[7] = {TEX_DIRECT, TEX_I8, TEX_I4, TEX_I2, TEX_A3I5, TEX_A5I3, TEX_4X4};
    static const u32 pal[7]  = {0, PAL_I8 >> 4, PAL_I4 >> 4, PAL_I2 >> 3, PAL_A3I5 >> 4, PAL_A5I3 >> 4, PAL_4X4 >> 4};
    for (int i = 0; i < 7; i++)
    {
        int translucentFormat = (fmt[i] == 1 || fmt[i] == 6);
        R32(POLYGON_ATTR) = attr(0, 31, polyid + i, 0);
        R32(TEXIMAGE_PARAM) = teximage(fmt[i], voff[i], (i == 1 || i == 2) ? TEX_COLOR0_TRANSPARENT : 0);
        R32(PLTT_BASE) = pal[i];
        (void)translucentFormat;
        tquad(4 + i * 36, y, 4 + i * 36 + 32, y + 32, z, 32, 32);
    }
    R32(TEXIMAGE_PARAM) = 0;
}

// ---------------------------------------------------------------- scenes
static void setup_tables(void)
{
    for (int i = 0; i < 8; i++)
        R16(EDGE_COLOR + i * 2) = RGB((i * 9) & 31, 31 - i * 4, (i * 5) & 31);
    for (int i = 0; i < 32; i++)
        R16(TOON_TABLE + i * 2) = RGB(i, (i * 2) & 31, 31 - i);
    for (int i = 0; i < 32; i++)
        R8(FOG_TABLE + i) = (u8)(i * 4);
    R32(FOG_COLOR) = RGB(28, 28, 31) | (31u << 16);
    R16(FOG_OFFSET) = 0x3000;
    R16(ALPHA_TEST_REF) = 0;
}

static void identity_matrices(void)
{
    R32(MTX_MODE) = 0; R32(MTX_IDENTITY) = 0;
    R32(MTX_MODE) = 3; R32(MTX_IDENTITY) = 0;
    R32(MTX_MODE) = 2; R32(MTX_IDENTITY) = 0;
}

static void scene1(void)
{
    // opaque polygons with different IDs and depths (edge marking), fog, translucency,
    // toon shading, every texture format, lines and a wireframe polygon
    R32(POLYGON_ATTR) = attr(0, 31, 1, ATTR_FOG);
    quad(8, 8, 120, 90, 0x0000, RGB(31,4,4), RGB(31,4,4), RGB(24,0,8), RGB(24,0,8));
    R32(POLYGON_ATTR) = attr(0, 31, 9, 0);
    quad(60, 40, 150, 120, -0x0800, RGB(4,28,4), RGB(4,20,8), RGB(8,31,8), RGB(4,24,4));
    R32(POLYGON_ATTR) = attr(0, 31, 17, ATTR_FOG);
    quad(170, 8, 250, 70, 0x0C00, RGB(10,10,30), RGB(10,10,30), RGB(10,10,30), RGB(10,10,30));

    // toon shading: red channel picks the toon table entry
    R32(POLYGON_ATTR) = attr(2, 31, 25, 0);
    quad(160, 80, 250, 120, -0x0400, RGB(0,10,10), RGB(0,10,10), RGB(31,10,10), RGB(31,10,10));

    textured_row(130, -0x0200, 33);

    // lines and a wireframe polygon
    R32(POLYGON_ATTR) = attr(0, 31, 41, 0);
    line(10, 170, 120, 188, -0x0600, RGB(31,31,0));
    line(10, 188, 120, 168, -0x0600, RGB(0,31,31));
    R32(POLYGON_ATTR) = attr(0, 0, 42, 0);
    quad(140, 168, 250, 190, -0x0600, RGB(31,0,31), RGB(31,0,31), RGB(31,0,31), RGB(31,0,31));

    // translucent last (auto-sorted anyway)
    R32(POLYGON_ATTR) = attr(0, 16, 20, ATTR_FOG);
    quad(100, 20, 200, 70, -0x0C00, RGB(31,31,31), RGB(31,31,31), RGB(31,31,31), RGB(31,31,31));
    R32(POLYGON_ATTR) = attr(0, 8, 21, ATTR_DEPTHWRITE);
    quad(20, 60, 90, 110, -0x0E00, RGB(31,31,0), RGB(31,31,0), RGB(31,31,0), RGB(31,31,0));
}

static void scene2(void)
{
    // shadow volumes, translucency against a transparent rear plane,
    // translucent-textured polygons with alpha 31 ("need opaque")
    R32(POLYGON_ATTR) = attr(0, 31, 5, 0);
    quad(16, 16, 240, 120, 0x0000, RGB(20,20,20), RGB(20,20,20), RGB(14,14,14), RGB(14,14,14));

    // shadow mask behind the floor, shadow in front of it
    R32(POLYGON_ATTR) = attr(3, 1, 0, 0);
    quad(60, 40, 160, 100, 0x0400, 0, 0, 0, 0);
    R32(POLYGON_ATTR) = attr(3, 16, 7, 0);
    quad(40, 30, 200, 110, -0x0400, RGB(0,0,0), RGB(0,0,0), RGB(0,0,0), RGB(0,0,0));

    // translucent over the transparent background (clear alpha is 0 in this scene)
    R32(POLYGON_ATTR) = attr(0, 12, 30, 0);
    quad(180, 90, 250, 180, -0x0200, RGB(31,16,0), RGB(31,16,0), RGB(31,8,0), RGB(31,8,0));
    R32(POLYGON_ATTR) = attr(0, 20, 31, ATTR_DEPTHWRITE);
    quad(8, 130, 120, 186, -0x0200, RGB(0,16,31), RGB(0,8,31), RGB(0,16,31), RGB(0,8,31));

    // alpha-31 polygons with translucent texels (A3I5, A5I3)
    R32(POLYGON_ATTR) = attr(0, 31, 40, 0);
    R32(TEXIMAGE_PARAM) = teximage(1, TEX_A3I5, 0); R32(PLTT_BASE) = PAL_A3I5 >> 4;
    tquad(130, 130, 166, 166, -0x0300, 32, 32);
    R32(TEXIMAGE_PARAM) = teximage(6, TEX_A5I3, 0); R32(PLTT_BASE) = PAL_A5I3 >> 4;
    tquad(140, 140, 176, 176, -0x0350, 32, 32);
    R32(TEXIMAGE_PARAM) = 0;
}

static void load_perspective(void)
{
    // x' = 1.5x, y' = 2y, z' = a z + b, w' = -z  (near 0.5, far 8), 20.12 fixed point
    static const s32 m[16] = {
        0x1800, 0, 0, 0,
        0, 0x2000, 0, 0,
        0, 0, -0x1222, -0x1000,
        0, 0, -0x0F77, 0,
    };
    R32(MTX_MODE) = 0;
    for (int i = 0; i < 16; i++) R32(MTX_LOAD_4x4) = (u32)m[i];
    R32(MTX_MODE) = 3; R32(MTX_IDENTITY) = 0;
    R32(MTX_MODE) = 2; R32(MTX_IDENTITY) = 0;
}

static void pvtx(s32 x, s32 y, s32 z) { vtx(x, y, z); }

static void scene3(void)
{
    // perspective: textured floor (perspective-correct texturing), boxes, W-buffer, fog
    load_perspective();
    R32(POLYGON_ATTR) = attr(0, 31, 3, ATTR_FOG);
    R32(TEXIMAGE_PARAM) = teximage(7, TEX_DIRECT, TEX_REPEAT); R32(PLTT_BASE) = 0;
    R32(BEGIN_VTXS) = 1;
    R32(COLOR) = RGB(31,31,31);
    tc(0, 0);          pvtx(-0x2000, -0x0800, -0x0800);
    tc(0, 32*16*6);    pvtx(-0x2000, -0x0800, -0x7000);
    tc(32*16*6, 32*16*6); pvtx(0x2000, -0x0800, -0x7000);
    tc(32*16*6, 0);    pvtx(0x2000, -0x0800, -0x0800);
    R32(END_VTXS) = 0;
    R32(TEXIMAGE_PARAM) = 0;

    // standing walls at different depths, different polygon IDs
    for (int i = 0; i < 4; i++)
    {
        s32 z = -0x1000 - i * 0x1400, x = -0x1800 + i * 0x0E00;
        R32(POLYGON_ATTR) = attr(0, 31, 10 + i * 8, ATTR_FOG);
        R32(BEGIN_VTXS) = 1;
        R32(COLOR) = RGB(31 - i * 6, 8 + i * 6, 12);
        pvtx(x, 0x0400, z); pvtx(x, -0x0800, z); pvtx(x + 0x0A00, -0x0800, z - 0x0400); pvtx(x + 0x0A00, 0x0400, z - 0x0400);
        R32(END_VTXS) = 0;
    }
    R32(POLYGON_ATTR) = attr(0, 14, 60, ATTR_FOG);
    R32(BEGIN_VTXS) = 0;
    R32(COLOR) = RGB(31,31,31);
    pvtx(-0x0800, 0x0C00, -0x1800); pvtx(-0x0400, -0x0400, -0x2000); pvtx(0x1000, 0x0800, -0x3000);
    R32(END_VTXS) = 0;
}

static void scene4(void)
{
    // display capture of the 3D layer (accelerated readback path) shown through VRAM
    // display mode, with master brightness
    scene1();
}

static u32 frame_counter;
static void scene6(void)
{
    // animated textures: every frame a moving stripe in the direct texture, one changing row
    // of the 256-color texture far away in VRAM, and one palette color. The data is built
    // in RAM, then copied while the banks are briefly mapped to the LCDC, like games do.
    u32 f = frame_counter++;
    u16* t16 = (u16*)buf;
    for (int y = 0; y < 32; y++)
        for (int x = 0; x < 32; x++)
            t16[y*32+x] = 0x8000 | ((((x + f) & 15) < 4) ? RGB(31, 31, 31) : RGB(x, y, (f * 3) & 31));
    u32 row[8];
    for (int i = 0; i < 8; i++) row[i] = 0x01010101u * (u32)((f * 5) & 0xFF);
    u16 pal = RGB(f & 31, 31 - (f & 31), 8);

    // the 3D engine snapshots textures at the start of vblank: update VRAM after that
    while (R16(VCOUNT) < 200) {}
    R8(VRAMCNT_A) = 0x80;
    copy32(TEXVRAM + TEX_DIRECT, buf, 2048);
    copy32(TEXVRAM + TEX_I8 + (f & 31) * 32, row, 32);
    R8(VRAMCNT_A) = 0x83;
    R8(VRAMCNT_E) = 0x80;
    R16(PALVRAM + PAL_I8 + 2) = pal;
    R8(VRAMCNT_E) = 0x83;

    textured_row(40, 0, 1);
    R32(POLYGON_ATTR) = attr(0, 31, 50, 0);
    R32(TEXIMAGE_PARAM) = teximage(7, TEX_DIRECT, TEX_REPEAT); R32(PLTT_BASE) = 0;
    tquad(16, 90, 240, 180, 0x0100, 96, 48);
    R32(TEXIMAGE_PARAM) = 0;
}

static void scene5(void)
{
    // compositor: 3D layer scrolled with BG0HOFS, blended over a 2D layer, brightness down
    R32(POLYGON_ATTR) = attr(0, 31, 1, 0);
    quad(0, 0, 255, 191, 0x0000, RGB(31,0,0), RGB(0,31,0), RGB(0,0,31), RGB(31,31,0));
    R32(POLYGON_ATTR) = attr(0, 12, 2, 0);
    quad(40, 40, 200, 150, -0x0400, RGB(31,31,31), RGB(31,31,31), RGB(31,31,31), RGB(31,31,31));
}

int main(void)
{
    R32(POWCNT1) = 0x820F; // LCDs, 2D A/B, 3D render/geometry, A on top
    R32(DISPCNT_B) = 0x00010000;
    R16(PAL_B) = RGB(6, 2, 10);
    R16(PAL_A) = RGB(2, 8, 4);

    make_textures();
    setup_tables();

    u32 disp3d = (1 << 0)   // textures
               | (1 << 3)   // alpha blending
               | (1 << 5);  // edge marking
    u32 clear = RGB(4, 4, 12) | (31u << 16) | (0u << 24);

#if TEST == 1 || TEST == 4
    disp3d |= (1 << 7) | (6 << 8); // fog, shift 6
#elif TEST == 2
    clear = RGB(4, 4, 12) | (0u << 16);   // transparent rear plane
#elif TEST == 3
    disp3d |= (1 << 7) | (4 << 8);
    clear = RGB(10, 14, 24) | (31u << 16) | (1u << 15);  // fog flag on the rear plane
#endif
    R32(DISP3DCNT) = disp3d;
    R32(CLEAR_COLOR) = clear;
    R16(CLEAR_DEPTH) = 0x7FFF;
    R32(VIEWPORT) = 0 | (0 << 8) | (255u << 16) | (191u << 24);

#if TEST == 4
    // bank B is the capture target and what the top screen shows (VRAM display mode)
    R8(VRAMCNT_B) = 0x80;
    R32(DISPCNT_A) = 0x00020000 | (1u << 18);            // display mode 2, block B
    R32(MASTERBRIGHT_A) = (1u << 14) | 6;                 // brightness up 6/16
#elif TEST == 5
    // BG1: a text background behind the 3D layer (bank C as BG VRAM), blended with it
    R8(VRAMCNT_C) = 0x81;                                  // main BG at 0x06000000
    for (int i = 0; i < 16; i++) R32(0x06000020 + i * 4) = 0x11111111; // tile 1: color 1
    for (int i = 0; i < 1024; i++) R16(0x06008000 + i * 2) = 1;      // map at 0x8000: tile 1
    R16(PAL_A + 2) = RGB(0, 20, 24);
    R16(BG1CNT) = (1 << 0) | (16 << 8);                  // priority 1, map base 16 (0x8000)
    R16(BG0CNT) = 0;
    R16(BG0HOFS) = 40;
    R16(BLDCNT) = (1 << 0) | (1 << 6) | (1 << 9);         // BG0 over BG1, alpha blend
    R16(BLDALPHA) = 10 | (6 << 8);
    R32(DISPCNT_A) = 0x00010000 | (1 << 3) | (1 << 8) | (1 << 9);
    R32(MASTERBRIGHT_A) = (2u << 14) | 4;                 // brightness down 4/16
#else
    R32(DISPCNT_A) = 0x00010000 | (1 << 3) | (1 << 8);    // display mode 1, BG0 = 3D
#endif

    for (;;)
    {
#if SWAP_EVERY == 0
        wait_vblank();
        continue;
#endif
        identity_matrices();
#if TEST == 1 || TEST == 4
        scene1();
#elif TEST == 2
        scene2();
#elif TEST == 3
        scene3();
#elif TEST == 5
        scene5();
#elif TEST == 6
        scene6();
#endif
        R32(SWAP_BUFFERS) = (TEST == 3) ? 2 : 0;   // W-buffer in scene 3
        wait_vblank();
        for (int i = 1; i < SWAP_EVERY; i++) wait_vblank();
#if TEST == 4
        // capture the 3D layer into bank B (256x192, source A = 3D)
        R32(DISPCAPCNT) = (1u << 31) | (1u << 16) | (3u << 20) | (1u << 24) | 16;
#endif
    }
}
