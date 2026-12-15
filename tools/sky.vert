#version 120
// SRB32X v0.2a, Techno Hill, 1024-square sky composites.
// Probe the existing texture in the vertex shader to find the scroll offset.
// Use the stock path if the sky does not match or the palette pass is on.
uniform sampler2D tex;
varying vec2 plan;
vec3 sampleSky(float x, float y) {
    return texture2DLod(tex, (vec2(x,y)+0.5)/1024.0, 0.0).rgb * 255.0;
}
// SRB2 can store the sky in RGB5_A1. Compare on the 5-bit grid so
// both the 16-bit and 32-bit texture paths recognize the same colors.
bool matches(vec3 a, vec3 b) {
    return all(equal(floor((a+0.01)/8.0),floor(b/8.0)));
}
void main() {
    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;
    gl_FrontColor = gl_Color;
    gl_TexCoord[0] = gl_MultiTexCoord0;
    gl_ClipVertex = gl_ModelViewMatrix * gl_Vertex;
    plan = vec2(0.0);
#ifndef SRB2_PALETTE_RENDERING
    vec3 start = sampleSky(1.0,176.0);
    if (matches(start, vec3(72.0,0.0,159.0))) {
        // The first bright cloud after the gap tracks SKY21's copper ramp.
        for (int i=0; i<38; i++) {
            vec3 c = sampleSky(208.0,407.0+float(i));
            if (matches(c,vec3(255.0,255.0,207.0))) {
                plan = vec2(1.0,float(i)-2.0);
                break;
            }
        }
    } else if (matches(start,vec3(0.0,0.0,102.0))) {
        // SKY22's blue dither pattern shifts by one row below Z zero.
        if (matches(sampleSky(0.0,176.0),vec3(0.0,0.0,128.0)))
            plan = vec2(2.0,0.0);
        else if (matches(sampleSky(0.0,175.0),vec3(0.0,0.0,128.0)))
            plan = vec2(2.0,-1.0);
    }
#endif
}
