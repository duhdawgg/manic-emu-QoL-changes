// FSR look test harness (Linux, Mesa EGL surfaceless): runs Manic's FSR look the way RetroArch
// runs it on the phone, or AMD's original FSR 1 code, and writes the picture it makes (PPM).
//
//   fsr_gl gl <easu.glsl> <rcas.glsl> <in.ppm> <out.ppm> <out_w> <out_h> <sharpness> <sw|hw> <pad>
//       OpenGL ES 3.0, as RetroArch's OpenGL driver (gl2) with its GLSL backend: the shader text
//       gets "#version 300 es" and RetroArch's defines (gl_glsl_compile_shader), pictures live in
//       power-of-two textures whose spare texels are the pad color (rrggbb hex), texture
//       coordinates run over the picture only. sw = a software core's frame (rows top-down),
//       hw = an OpenGL core's frame (rows bottom-up, melonDS DS at 2x-4x). The second pass is the
//       last one and draws into a bigger framebuffer at an offset, like RetroArch's viewport.
//   fsr_gl vk <easu.vert> <easu.frag> <rcas.vert> <rcas.frag> <in.ppm> <out.ppm> <out_w> <out_h> <sharpness>
//       The slang twins (turned into GLSL ES by run.sh), fed as RetroArch's Vulkan driver does:
//       textures exactly the picture's size, texture coordinates 0..1.
//   fsr_gl amd|amd-exact <ffx_a.h> <ffx_fsr1.h> <in.ppm> <out.ppm> <out_w> <out_h> <sharpness>
//       AMD's FidelityFX FSR 1 code, unchanged, on desktop OpenGL 4.5: FsrEasuF (textureGather)
//       and FsrRcasF, constants from AMD's FsrEasuCon/FsrRcasCon. RCAS reads are clamped to the
//       picture (AMD leaves the edges to the caller). amd-exact swaps AMD's fast approximations
//       (APrxLoRcpF1, APrxLoRsqF1, APrxMedRcpF1) for exact math, which is what the look computes.
//
// Every mode keeps the upscaled picture in an 8-bit (RGBA8) texture between the passes.
#define _GNU_SOURCE
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>

static void die(const char* m) { fprintf(stderr, "fsr_gl: %s\n", m); exit(1); }

static char* slurp(const char* path)
{
    FILE* f = fopen(path, "rb");
    if (!f) { perror(path); exit(1); }
    fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f);
    char* s = malloc(n + 1);
    if (fread(s, 1, n, f) != (size_t)n) die("read");
    s[n] = 0; fclose(f);
    return s;
}

static uint8_t* read_ppm(const char* path, int* w, int* h)
{
    FILE* f = fopen(path, "rb");
    if (!f) { perror(path); exit(1); }
    int maxv;
    if (fscanf(f, "P6 %d %d %d", w, h, &maxv) != 3 || maxv != 255) die("bad ppm");
    fgetc(f);
    uint8_t* p = malloc((size_t)*w * *h * 3);
    if (fread(p, 3, (size_t)*w * *h, f) != (size_t)*w * *h) die("short ppm");
    fclose(f);
    return p;
}

static void write_ppm(const char* path, const uint8_t* rgb, int w, int h)
{
    FILE* f = fopen(path, "wb");
    if (!f) { perror(path); exit(1); }
    fprintf(f, "P6\n%d %d\n255\n", w, h);
    fwrite(rgb, 3, (size_t)w * h, f);
    fclose(f);
}

static int next_pow2(int v) { int p = 1; while (p < v) p <<= 1; return p; }

static GLuint compile(GLenum type, const char** src, int n)
{
    GLuint s = glCreateShader(type);
    glShaderSource(s, n, src, NULL);
    glCompileShader(s);
    GLint ok; glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[8192]; glGetShaderInfoLog(s, sizeof log, NULL, log);
        fprintf(stderr, "fsr_gl: %s shader failed:\n%s\n", type == GL_VERTEX_SHADER ? "vertex" : "fragment", log);
        exit(1);
    }
    return s;
}

static GLuint link(GLuint vs, GLuint fs)
{
    GLuint p = glCreateProgram();
    glAttachShader(p, vs); glAttachShader(p, fs);
    glLinkProgram(p);
    GLint ok; glGetProgramiv(p, GL_LINK_STATUS, &ok);
    if (!ok) { char log[8192]; glGetProgramInfoLog(p, sizeof log, NULL, log); fprintf(stderr, "fsr_gl: link failed:\n%s\n", log); exit(1); }
    return p;
}

// RetroArch's gl_glsl_compile_shader on OpenGL ES: "#version 130".."#version 329" becomes
// "#version 300 es"; then its define string, the (empty) alias defines, and the program text
// after the version number.
static GLuint compile_retroarch(GLenum type, const char* program)
{
    const char* define = type == GL_VERTEX_SHADER
        ? "#define VERTEX\n#define PARAMETER_UNIFORM\n#define _HAS_ORIGINALASPECT_UNIFORMS\n#define _HAS_FRAMETIME_UNIFORMS\n"
        : "#define FRAGMENT\n#define PARAMETER_UNIFORM\n#define _HAS_ORIGINALASPECT_UNIFORMS\n#define _HAS_FRAMETIME_UNIFORMS\n";
    char version[32] = "";
    const char* ev = strstr(program, "#version");
    if (!ev) die("no #version (RetroArch would compile it as GLSL ES 1.00)");
    char* rest;
    unsigned v = (unsigned)strtoul(ev + 8, &rest, 10);
    if (v >= 130 && v < 330) snprintf(version, sizeof version, "#version 300 es\n");
    else die("unexpected #version");
    const char* src[4] = {version, define, "", rest};
    return compile(type, src, 4);
}

static GLuint make_tex(int w, int h, const uint8_t* rgba)
{
    GLuint t; glGenTextures(1, &t);
    glBindTexture(GL_TEXTURE_2D, t);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, rgba);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    return t;
}

static GLuint make_fbo(GLuint tex)
{
    GLuint f; glGenFramebuffers(1, &f);
    glBindFramebuffer(GL_FRAMEBUFFER, f);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) die("fbo incomplete");
    return f;
}

// RetroArch gl2: FBO passes draw with these vertices; the last pass draws with
// vertexes_flipped for a software frame and with these for an OpenGL core's frame.
static const GLfloat vertexes[8] = {0, 0, 1, 0, 0, 1, 1, 1};
static const GLfloat vertexes_flipped[8] = {0, 1, 1, 1, 0, 0, 1, 0};
// ortho(0, 1, 0, 1, -1, 1), column-major (RetroArch's default MVP).
static const GLfloat mvp[16] = {2, 0, 0, 0, 0, 2, 0, 0, 0, 0, -1, 0, -1, -1, 0, 1};

static GLuint vao, vbo_pos, vbo_tex;

static void draw(GLuint prog, const char* pos_name, const GLfloat* pos, const char* tex_name, const GLfloat* tc)
{
    glUseProgram(prog);
    glBindVertexArray(vao);
    GLint lp = glGetAttribLocation(prog, pos_name), lt = tex_name ? glGetAttribLocation(prog, tex_name) : -1;
    if (lp < 0) die("no position attribute");
    glBindBuffer(GL_ARRAY_BUFFER, vbo_pos);
    glBufferData(GL_ARRAY_BUFFER, 8 * sizeof(GLfloat), pos, GL_STATIC_DRAW);
    glEnableVertexAttribArray(lp);
    glVertexAttribPointer(lp, 2, GL_FLOAT, GL_FALSE, 0, 0);
    if (tex_name) {
        if (lt < 0) die("no texcoord attribute");
        glBindBuffer(GL_ARRAY_BUFFER, vbo_tex);
        glBufferData(GL_ARRAY_BUFFER, 8 * sizeof(GLfloat), tc, GL_STATIC_DRAW);
        glEnableVertexAttribArray(lt);
        glVertexAttribPointer(lt, 2, GL_FLOAT, GL_FALSE, 0, 0);
    }
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glDisableVertexAttribArray(lp);
    if (tex_name) glDisableVertexAttribArray(lt);
}

static void set2f(GLuint p, const char* n, float a, float b) { GLint l = glGetUniformLocation(p, n); if (l >= 0) glUniform2f(l, a, b); }
static void set4f(GLuint p, const char* n, float a, float b) { GLint l = glGetUniformLocation(p, n); if (l >= 0) glUniform4f(l, a, b, 1.0f / a, 1.0f / b); }
static void set1f(GLuint p, const char* n, float a) { GLint l = glGetUniformLocation(p, n); if (l >= 0) glUniform1f(l, a); }
static void set1i(GLuint p, const char* n, int a) { GLint l = glGetUniformLocation(p, n); if (l >= 0) glUniform1i(l, a); }

static void need_uniform(GLuint p, const char* n) { if (glGetUniformLocation(p, n) < 0) { fprintf(stderr, "fsr_gl: uniform %s unused or missing\n", n); exit(1); } }

static void setup_context(int desktop)
{
    PFNEGLGETPLATFORMDISPLAYEXTPROC gpd = (void*)eglGetProcAddress("eglGetPlatformDisplayEXT");
    EGLDisplay d = gpd(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
    EGLint maj, min;
    if (!eglInitialize(d, &maj, &min)) die("egl init");
    eglBindAPI(desktop ? EGL_OPENGL_API : EGL_OPENGL_ES_API);
    EGLint ca[] = {EGL_RENDERABLE_TYPE, desktop ? EGL_OPENGL_BIT : EGL_OPENGL_ES3_BIT, EGL_NONE};
    EGLConfig c; EGLint n = 0;
    eglChooseConfig(d, ca, &c, 1, &n);
    EGLint es[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 0, EGL_NONE};
    EGLint gl[] = {EGL_CONTEXT_MAJOR_VERSION, 4, EGL_CONTEXT_MINOR_VERSION, 5,
                   EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT, EGL_NONE};
    EGLContext ctx = eglCreateContext(d, n ? c : NULL, EGL_NO_CONTEXT, desktop ? gl : es);
    if (!ctx) die("no context");
    eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, ctx);
    if (getenv("FSR_VERBOSE")) fprintf(stderr, "fsr_gl: %s / %s\n", glGetString(GL_VERSION), glGetString(GL_RENDERER));
    glGenVertexArrays(1, &vao);
    glGenBuffers(1, &vbo_pos);
    glGenBuffers(1, &vbo_tex);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
}

static uint8_t* to_rgba(const uint8_t* rgb, int w, int h, int tw, int th, uint32_t pad, int bottom_up)
{
    uint8_t* t = malloc((size_t)tw * th * 4);
    for (int i = 0; i < tw * th; i++) {
        t[i * 4] = pad >> 16; t[i * 4 + 1] = pad >> 8; t[i * 4 + 2] = pad; t[i * 4 + 3] = 255;
    }
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            int ty = bottom_up ? h - 1 - y : y;
            memcpy(&t[((size_t)ty * tw + x) * 4], &rgb[((size_t)y * w + x) * 3], 3);
        }
    return t;
}

// Reads w x h at (x0, y0) of the bound framebuffer; top_row_last: the picture's top row is the
// framebuffer's highest row (upright on screen).
static uint8_t* read_back(int x0, int y0, int w, int h, int top_row_last)
{
    uint8_t* px = malloc((size_t)w * h * 4);
    uint8_t* rgb = malloc((size_t)w * h * 3);
    glReadPixels(x0, y0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, px);
    for (int y = 0; y < h; y++) {
        int sy = top_row_last ? h - 1 - y : y;
        for (int x = 0; x < w; x++) memcpy(&rgb[((size_t)y * w + x) * 3], &px[((size_t)sy * w + x) * 4], 3);
    }
    free(px);
    return rgb;
}

// FSR_DUMP_EASU=<file.ppm>: also write the upscaled picture before sharpening.
static void dump_easu(int x0, int y0, int w, int h, int top_row_last)
{
    const char* p = getenv("FSR_DUMP_EASU");
    if (p) write_ppm(p, read_back(x0, y0, w, h, top_row_last), w, h);
}

static uint32_t fbits(float f) { uint32_t u; memcpy(&u, &f, 4); return u; }

int main(int argc, char** argv)
{
    if (argc < 2) die("usage: see the top of fsr_gl.c");
    const char* mode = argv[1];

    if (!strcmp(mode, "gl")) {
        if (argc != 11) die("gl: wrong argument count");
        int w, h, ow = atoi(argv[6]), oh = atoi(argv[7]);
        float sharp = atof(argv[8]);
        int hw = !strcmp(argv[9], "hw");
        uint32_t pad = (uint32_t)strtoul(argv[10], NULL, 16);
        uint8_t* in = read_ppm(argv[4], &w, &h);
        setup_context(0);
        char* easu = slurp(argv[2]);
        char* rcas = slurp(argv[3]);
        GLuint p1 = link(compile_retroarch(GL_VERTEX_SHADER, easu), compile_retroarch(GL_FRAGMENT_SHADER, easu));
        GLuint p2 = link(compile_retroarch(GL_VERTEX_SHADER, rcas), compile_retroarch(GL_FRAGMENT_SHADER, rcas));
        need_uniform(p1, "TextureSize"); need_uniform(p1, "InputSize"); need_uniform(p2, "TextureSize");
        need_uniform(p2, "InputSize"); need_uniform(p2, "FSR_SHARPENING");

        // The frame's texture: bigger than the picture (gl2: a power of two for a software
        // frame; the OpenGL core's framebuffer: a power-of-two square).
        int tw = next_pow2(w + 1), th = next_pow2(h + 1);
        if (hw) { tw = th = next_pow2((w > h ? w : h) + 1); }
        uint8_t* rgba = to_rgba(in, w, h, tw, th, pad, hw);
        GLuint tin = make_tex(tw, th, rgba);

        // Pass 1 (EASU), scale_type viewport: an FBO of the output size, rounded up to powers
        // of two (gl2_renderchain_init).
        int fw = next_pow2(ow), fh = next_pow2(oh);
        uint8_t* padtex = to_rgba(in, 0, 0, fw, fh, pad, 0);
        GLuint t1 = make_tex(fw, fh, padtex);
        make_fbo(t1);
        glViewport(0, 0, ow, oh);
        glActiveTexture(GL_TEXTURE0); glBindTexture(GL_TEXTURE_2D, tin);
        glUseProgram(p1);
        glUniformMatrix4fv(glGetUniformLocation(p1, "MVPMatrix"), 1, GL_FALSE, mvp);
        set1i(p1, "Texture", 0);
        set2f(p1, "TextureSize", tw, th); set2f(p1, "InputSize", w, h); set2f(p1, "OutputSize", ow, oh);
        set1i(p1, "FrameCount", 0); set1i(p1, "FrameDirection", 1);
        GLfloat tc1[8] = {0, 0, (GLfloat)w / tw, 0, 0, (GLfloat)h / th, (GLfloat)w / tw, (GLfloat)h / th};
        draw(p1, "VertexCoord", vertexes, "TexCoord", tc1);
        dump_easu(0, 0, ow, oh, hw);

        // Pass 2 (RCAS), the last pass: to the "back buffer" (bigger, the viewport at an offset).
        const int ox = 3, oy = 5;
        int bw = ow + 2 * ox, bh = oh + 2 * oy;
        uint8_t* padbb = to_rgba(in, 0, 0, bw, bh, pad, 0);
        GLuint t2 = make_tex(bw, bh, padbb);
        make_fbo(t2);
        glViewport(ox, oy, ow, oh);
        glBindTexture(GL_TEXTURE_2D, t1);
        glUseProgram(p2);
        glUniformMatrix4fv(glGetUniformLocation(p2, "MVPMatrix"), 1, GL_FALSE, mvp);
        set1i(p2, "Texture", 0);
        set2f(p2, "TextureSize", fw, fh); set2f(p2, "InputSize", ow, oh); set2f(p2, "OutputSize", ow, oh);
        set1i(p2, "FrameCount", 0); set1i(p2, "FrameDirection", 1);
        set1f(p2, "FSR_SHARPENING", sharp);
        GLfloat tc2[8] = {0, 0, (GLfloat)ow / fw, 0, 0, (GLfloat)oh / fh, (GLfloat)ow / fw, (GLfloat)oh / fh};
        draw(p2, "VertexCoord", hw ? vertexes : vertexes_flipped, "TexCoord", tc2);

        uint8_t* out = read_back(ox, oy, ow, oh, 1);
        // The pad color must still be all around the viewport (nothing drawn outside it).
        uint8_t* all = read_back(0, 0, bw, bh, 0);
        for (int y = 0; y < bh; y++)
            for (int x = 0; x < bw; x++) {
                if (x >= ox && x < ox + ow && y >= oy && y < oy + oh) continue;
                const uint8_t* q = &all[((size_t)y * bw + x) * 3];
                if (q[0] != (uint8_t)(pad >> 16) || q[1] != (uint8_t)(pad >> 8) || q[2] != (uint8_t)pad) die("drew outside the viewport");
            }
        if (glGetError() != GL_NO_ERROR) die("GL error");
        write_ppm(argv[5], out, ow, oh);
        return 0;
    }

    if (!strcmp(mode, "vk")) {
        if (argc != 11) die("vk: wrong argument count");
        int w, h, ow = atoi(argv[8]), oh = atoi(argv[9]);
        float sharp = atof(argv[10]);
        uint8_t* in = read_ppm(argv[6], &w, &h);
        setup_context(0);
        const char* s[1];
        GLuint vs1, fs1, vs2, fs2;
        s[0] = slurp(argv[2]); vs1 = compile(GL_VERTEX_SHADER, s, 1);
        s[0] = slurp(argv[3]); fs1 = compile(GL_FRAGMENT_SHADER, s, 1);
        s[0] = slurp(argv[4]); vs2 = compile(GL_VERTEX_SHADER, s, 1);
        s[0] = slurp(argv[5]); fs2 = compile(GL_FRAGMENT_SHADER, s, 1);
        GLuint p1 = link(vs1, fs1), p2 = link(vs2, fs2);
        need_uniform(p1, "SourceSize"); need_uniform(p2, "SourceSize"); need_uniform(p2, "FSR_SHARPENING");
        uint8_t* rgba = to_rgba(in, w, h, w, h, 0, 0);
        GLuint tin = make_tex(w, h, rgba);
        uint8_t* blank = calloc((size_t)ow * oh, 4);
        GLuint t1 = make_tex(ow, oh, blank);
        make_fbo(t1);
        glViewport(0, 0, ow, oh);
        glActiveTexture(GL_TEXTURE0); glBindTexture(GL_TEXTURE_2D, tin);
        glUseProgram(p1);
        glUniformMatrix4fv(glGetUniformLocation(p1, "MVP"), 1, GL_FALSE, mvp);
        set1i(p1, "Source", 0);
        set4f(p1, "SourceSize", w, h); set4f(p1, "OriginalSize", w, h); set4f(p1, "OutputSize", ow, oh);
        draw(p1, "Position", vertexes, "TexCoord", vertexes);
        dump_easu(0, 0, ow, oh, 0);
        GLuint t2 = make_tex(ow, oh, blank);
        make_fbo(t2);
        glBindTexture(GL_TEXTURE_2D, t1);
        glUseProgram(p2);
        glUniformMatrix4fv(glGetUniformLocation(p2, "MVP"), 1, GL_FALSE, mvp);
        set1i(p2, "Source", 0);
        set4f(p2, "SourceSize", ow, oh); set4f(p2, "OriginalSize", w, h); set4f(p2, "OutputSize", ow, oh);
        set1f(p2, "FSR_SHARPENING", sharp);
        draw(p2, "Position", vertexes, "TexCoord", vertexes);
        if (glGetError() != GL_NO_ERROR) die("GL error");
        write_ppm(argv[7], read_back(0, 0, ow, oh, 0), ow, oh);
        return 0;
    }

    if (!strcmp(mode, "amd") || !strcmp(mode, "amd-exact")) {
        if (argc != 9) die("amd: wrong argument count");
        int exact = !strcmp(mode, "amd-exact");
        int w, h, ow = atoi(argv[6]), oh = atoi(argv[7]);
        float sharp = atof(argv[8]);
        uint8_t* in = read_ppm(argv[4], &w, &h);
        setup_context(1);
        char* ffx_a = slurp(argv[2]);
        char* ffx_fsr1 = slurp(argv[3]);
        const char* head = "#version 450\n#define A_GPU 1\n#define A_GLSL 1\n";
        const char* rename = exact ? "#define APrxLoRcpF1 AmdLoRcpF1_\n#define APrxLoRsqF1 AmdLoRsqF1_\n#define APrxMedRcpF1 AmdMedRcpF1_\n" : "";
        const char* swap = exact ?
            "\n#undef APrxLoRcpF1\n#undef APrxLoRsqF1\n#undef APrxMedRcpF1\n"
            "AF1 APrxLoRcpF1(AF1 a){return AF1_(1.0)/max(a,AF1_(1.0e-30));}\n"
            "AF1 APrxLoRsqF1(AF1 a){return inversesqrt(a);}\n"
            "AF1 APrxMedRcpF1(AF1 a){return AF1_(1.0)/a;}\n" : "\n";
        const char* easu_io =
            "#define FSR_EASU_F 1\n"
            "uniform sampler2D Tex;\nuniform uvec4 Con0, Con1, Con2, Con3;\n"
            "AF4 FsrEasuRF(AF2 p){return textureGather(Tex,p,0);}\n"
            "AF4 FsrEasuGF(AF2 p){return textureGather(Tex,p,1);}\n"
            "AF4 FsrEasuBF(AF2 p){return textureGather(Tex,p,2);}\n";
        const char* easu_main =
            "\nlayout(location=0) out vec4 FragColor;\n"
            "void main(){AF3 c; FsrEasuF(c, AU2(gl_FragCoord.xy), Con0, Con1, Con2, Con3); FragColor = vec4(c, 1.0);}\n";
        const char* rcas_io =
            "#define FSR_RCAS_F 1\n"
            "uniform sampler2D Tex;\nuniform uvec4 Con;\nuniform ivec2 InSize;\n"
            "AF4 FsrRcasLoadF(ASU2 p){return texelFetch(Tex, clamp(p, ivec2(0), InSize - 1), 0);}\n"
            "void FsrRcasInputF(inout AF1 r, inout AF1 g, inout AF1 b){}\n";
        const char* rcas_main =
            "\nlayout(location=0) out vec4 FragColor;\n"
            "void main(){AF1 r, g, b; FsrRcasF(r, g, b, AU2(gl_FragCoord.xy), Con); FragColor = vec4(r, g, b, 1.0);}\n";
        const char* vsrc[1] = {"#version 450\nlayout(location=0) in vec2 P;\nvoid main(){gl_Position = vec4(P * 2.0 - 1.0, 0.0, 1.0);}\n"};
        GLuint vs = compile(GL_VERTEX_SHADER, vsrc, 1);
        const char* e[7] = {head, rename, ffx_a, swap, easu_io, ffx_fsr1, easu_main};
        const char* r[7] = {head, rename, ffx_a, swap, rcas_io, ffx_fsr1, rcas_main};
        GLuint p1 = link(vs, compile(GL_FRAGMENT_SHADER, e, 7));
        GLuint p2 = link(vs, compile(GL_FRAGMENT_SHADER, r, 7));

        // FsrEasuCon(con0..3, input viewport = input size = the picture, output size), as on the CPU.
        float ivx = w, ivy = h, isx = w, isy = h, osx = ow, osy = oh;
        uint32_t c0[4], c1[4], c2[4], c3[4], rc[4];
        c0[0] = fbits(ivx * (1.0f / osx)); c0[1] = fbits(ivy * (1.0f / osy));
        c0[2] = fbits(0.5f * ivx * (1.0f / osx) - 0.5f); c0[3] = fbits(0.5f * ivy * (1.0f / osy) - 0.5f);
        c1[0] = fbits(1.0f / isx); c1[1] = fbits(1.0f / isy);
        c1[2] = fbits(1.0f * (1.0f / isx)); c1[3] = fbits(-1.0f * (1.0f / isy));
        c2[0] = fbits(-1.0f * (1.0f / isx)); c2[1] = fbits(2.0f * (1.0f / isy));
        c2[2] = fbits(1.0f * (1.0f / isx)); c2[3] = fbits(2.0f * (1.0f / isy));
        c3[0] = fbits(0.0f * (1.0f / isx)); c3[1] = fbits(4.0f * (1.0f / isy)); c3[2] = c3[3] = 0;
        // FsrRcasCon: con[0] = exp2(-sharpness) (con[1] is for the 16-bit path).
        rc[0] = fbits(exp2f(-sharp)); rc[1] = rc[2] = rc[3] = 0;

        uint8_t* rgba = to_rgba(in, w, h, w, h, 0, 0);
        GLuint tin = make_tex(w, h, rgba);
        uint8_t* blank = calloc((size_t)ow * oh, 4);
        GLuint t1 = make_tex(ow, oh, blank);
        make_fbo(t1);
        glViewport(0, 0, ow, oh);
        glActiveTexture(GL_TEXTURE0); glBindTexture(GL_TEXTURE_2D, tin);
        glUseProgram(p1);
        set1i(p1, "Tex", 0);
        glUniform4uiv(glGetUniformLocation(p1, "Con0"), 1, c0);
        glUniform4uiv(glGetUniformLocation(p1, "Con1"), 1, c1);
        glUniform4uiv(glGetUniformLocation(p1, "Con2"), 1, c2);
        glUniform4uiv(glGetUniformLocation(p1, "Con3"), 1, c3);
        draw(p1, "P", vertexes, NULL, NULL);
        dump_easu(0, 0, ow, oh, 0);
        GLuint t2 = make_tex(ow, oh, blank);
        make_fbo(t2);
        glBindTexture(GL_TEXTURE_2D, t1);
        glUseProgram(p2);
        set1i(p2, "Tex", 0);
        glUniform4uiv(glGetUniformLocation(p2, "Con"), 1, rc);
        glUniform2i(glGetUniformLocation(p2, "InSize"), ow, oh);
        draw(p2, "P", vertexes, NULL, NULL);
        if (glGetError() != GL_NO_ERROR) die("GL error");
        write_ppm(argv[5], read_back(0, 0, ow, oh, 0), ow, oh);
        return 0;
    }
    die("unknown mode");
}
