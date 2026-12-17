// No #version line: the core prepends melonDS's kShaderHeader, which picks
// desktop GLSL 1.40 or GLSL ES 3.00 (see OpenGLSupport.h).
layout(std140) uniform uConfig
{
    vec2 uScreenSize;
    uint u3DScale;
    uint uFilterMode;
    vec4 cursorPos;
    bool cursorVisible;
};
uniform sampler2D ScreenTex;
in vec2 fTexcoord;
OUT(0) vec4 oColor;
void main()
{
    vec4 pixel = texture(ScreenTex, fTexcoord);
    // virtual cursor so you can see where you touch
    if(fTexcoord.y >= 0.5 && fTexcoord.y <= 1.0) {
        if(cursorVisible && cursorPos.x <= fTexcoord.x && cursorPos.y <= fTexcoord.y && cursorPos.z >= fTexcoord.x && cursorPos.w >= fTexcoord.y) {
            pixel = vec4(1.0 - pixel.r, 1.0 - pixel.g, 1.0 - pixel.b, pixel.a);
        }
    }
#ifdef MANIC_READBACK
    oColor = vec4(pixel.rgb, 1.0); // read back as XRGB8888 bytes (B, G, R, X)
#else
    oColor = vec4(pixel.bgr, 1.0);
#endif
}
