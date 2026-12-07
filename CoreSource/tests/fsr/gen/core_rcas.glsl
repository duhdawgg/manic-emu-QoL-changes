// ---- FSR 1 RCAS: the same text in the slang and GLSL versions of this file ----
#define FSR_RCAS_LIMIT (0.25 - (1.0 / 16.0))
#define FSR_RCAS_NONE (-1.0e30)

// sp: the pixel (the input is the upscaled picture, same size as the output).
// con: exp2(-sharpness) (AMD's FsrRcasCon).
vec3 fsrRcas(ivec2 sp, float con)
{
    // 3x3 cross:
    //    b
    //  d e f
    //    h
    vec3 b = fsrFetch(sp + ivec2( 0, -1));
    vec3 d = fsrFetch(sp + ivec2(-1,  0));
    vec3 e = fsrFetch(sp);
    vec3 f = fsrFetch(sp + ivec2( 1,  0));
    vec3 h = fsrFetch(sp + ivec2( 0,  1));
    // Min and max of the ring.
    vec3 mn4 = min(min(b, d), min(f, h));
    vec3 mx4 = max(max(b, d), max(f, h));
    // Limits that keep the result inside {0, 1}. AMD divides without guards: a black ring
    // (mx4 = 0) or a white one (mn4 = 1) gives 0/0 in that channel, which max() then drops.
    // The same is done explicitly here: such a limit is left out (FSR_RCAS_NONE).
    vec3 dMin = 4.0 * mx4;
    vec3 dMax = 4.0 * mn4 - 4.0;
    bvec3 noMin = lessThanEqual(dMin, vec3(0.0));
    bvec3 noMax = equal(dMax, vec3(0.0));
    vec3 hitMin = min(mn4, e) / mix(dMin, vec3(1.0), noMin);
    vec3 hitMax = (1.0 - max(mx4, e)) / mix(dMax, vec3(-1.0), noMax);
    vec3 lobeRGB = max(mix(-hitMin, vec3(FSR_RCAS_NONE), noMin),
                       mix(hitMax, vec3(FSR_RCAS_NONE), noMax));
    float lobe = max(lobeRGB.r, max(lobeRGB.g, lobeRGB.b));
    lobe = lobe <= FSR_RCAS_NONE ? 0.0 : max(-FSR_RCAS_LIMIT, min(lobe, 0.0)) * con;
    // Resolve.
    return (lobe * b + lobe * d + lobe * h + lobe * f + e) / (4.0 * lobe + 1.0);
}
// ---- end of FSR 1 RCAS ----
