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
// These names must match the attribute locations bound in render/opengl.cpp
// (vPosition = 0, vTexcoord = 1); a mismatch silently leaves the driver to choose.
in vec2 vPosition;
in vec2 vTexcoord;
out vec2 fTexcoord;
void main()
{
    vec4 fpos;
    fpos.xy = ((vPosition * 2.0) / uScreenSize) - 1.0;
#ifndef MANIC_READBACK
    fpos.y *= -1.0; // the frontend reads the framebuffer bottom-up
#endif
    fpos.z = 0.0;
    fpos.w = 1.0;
    gl_Position = fpos;
    fTexcoord = vTexcoord;
}
