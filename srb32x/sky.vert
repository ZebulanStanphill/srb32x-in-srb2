#version 120
// SRB32X v0.2a, 1024-line sky composites.
// Probe the existing texture in the vertex shader to find the scroll offset.
// Use the stock path if the sky does not match or the palette is tinted.
uniform sampler2D tex;
#ifdef SRB2_PALETTE_RENDERING
// SKY_PALETTE
#endif
varying vec2 plan;
varying vec3 panorama;
vec3 sampleSky(float x, float y) {
    return texture2DLod(tex, (vec2(x,y)+0.5)/1024.0, 0.0).rgb * 255.0;
}
// SRB2 can store the sky in RGB5_A1. Compare on the 5-bit grid so
// both the 16-bit and 32-bit texture paths recognize the same colors.
bool matches(vec3 a, vec3 b) {
    return all(equal(floor((a+0.01)/8.0),floor(b/8.0)));
}
// Probe close to a known color boundary at both magnification and
// minification. Blended samples cannot reliably distinguish art from sky.
bool sharpEdge(vec2 point, vec3 color) {
    vec2 uv = (point+0.5)/1024.0;
    return matches(texture2DLod(tex,uv,0.0).rgb*255.0,color)
        && matches(texture2DLod(tex,uv,1.0).rgb*255.0,color);
}
// Castle Eggman and Special Stage 4 share a 512-wide sky. The first
// non-solid scanline in column 2 identifies the gradient's height.
// Its scroll is floor(z/512), from -3 through +12 across both maps.
vec2 castlePlan(vec3 top) {
    vec3 bottom = sampleSky(4.5,960.0);
    float flash;
    float edge;
    if (matches(bottom,vec3(7.,30.,48.))) {
        if (matches(top,vec3(0.,0.,32.))) { flash=0.; edge=466.; }
        else if (matches(top,vec3(79.))) { flash=9.; edge=466.; }
        else if (matches(top,vec3(159.))) { flash=19.; edge=471.; }
        else return vec2(0.);
    } else if (matches(bottom,vec3(0.,95.,95.))) {
        if (matches(top,vec3(255.))) {
            // The brightest flash has no gradient. Check filtering at
            // the silhouette, which starts at 508 + floor(z/128).
            float lo = 496., hi = 557.;
            for (int i=0; i<6; i++) {
                float mid = floor((lo+hi)/2.);
                if (matches(sampleSky(4.5,mid),top)) lo = mid+1.;
                else hi = mid;
            }
            return sharpEdge(vec2(4.5,lo-0.375),bottom) ? vec2(34.,0.) : vec2(0.);
        }
        if (!matches(top,vec3(127.))) return vec2(0.);
        flash=15.; edge=470.;
    } else return vec2(0.);
    for (int i=-3; i<=12; i++) {
        float y = edge+float(i);
        vec3 c = sampleSky(4.5,y);
        if (!matches(c,top)) {
            if (sharpEdge(vec2(4.5,y-0.375),c))
                return vec2(3.+flash,float(i));
            break;
        }
    }
    return vec2(0.);
}
// The converted skies hold a solid fill above the art and another below
// it in every column. No stock sky matches at all eight probe columns,
// so those keep SRB2's dome mapping.
bool same(vec4 a, vec4 b) {
    return all(lessThan(abs(a-b),vec4(0.002)));
}
bool filled() {
    for (int i=0; i<8; i++) {
        float x = (float(i)+0.5)/8.0;
        vec4 top = texture2DLod(tex,vec2(x,0.02),0.0);
        vec4 bottom = texture2DLod(tex,vec2(x,0.97),0.0);
        if (same(top,bottom))
            return false;
        for (int j=1; j<5; j++) {
            float f = float(j)/4.0;
            if (!same(top,texture2DLod(tex,vec2(x,0.02+0.14*f),0.0))
                || !same(bottom,texture2DLod(tex,vec2(x,0.97-0.26*f),0.0)))
                return false;
        }
    }
    return true;
}
void main() {
    bool x32 = filled();
    // r_opengl.c RenderSkyDome scales Y by sky->height/200 (5.12x for 1024px
    // skies), pushing the upper/lower rings and cap fans (y_world up to 45876)
    // past FAR_CLIPPING_PLANE (32768). HWR_DrawSkyBackground leaves the dome
    // at the origin, so scaling xyz uniformly keeps every projected direction
    // identical while pulling the entire dome inside the far plane.
    vec4 pos = x32 ? vec4(gl_Vertex.xyz * 0.25, gl_Vertex.w) : gl_Vertex;
    gl_Position = gl_ModelViewProjectionMatrix * pos;
    gl_FrontColor = gl_Color;
    // hw_main.c HWR_SkyDomeVertex maps each hemisphere to one texture
    // height, so the rings above 72 degrees wrap to the bottom fill, and
    // the cap fans have no coordinates. Hold the top and bottom rows past
    // the second ring (object y 5300 and -4700) instead.
    vec4 t = gl_MultiTexCoord0;
    if (abs(gl_Vertex.y) > 4000.0 && x32) {
        t.t = gl_Vertex.y > 0.0 ? 1.0+0.5/1024.0 : 2.0-0.5/1024.0;
        // Zero uninitialized u on the cap fans (|y-300| == 7071.07) or any
        // non-finite u, while preserving strip u so dithered skies stay clean.
        if (abs(abs(gl_Vertex.y - 300.0) - 7071.0678) < 0.02 || !(abs(t.s) < 1.0e6))
            t.s = 0.0;
    }
    gl_TexCoord[0] = t;
    gl_ClipVertex = gl_ModelViewMatrix * pos;
    panorama = vec3(0.,0.,1.);
    plan = vec2(0.0);
#ifdef SRB2_PALETTE_RENDERING
    if (!x32 || !normalPalette()) return;
#endif
    vec3 start = sampleSky(1.0,176.0);
    if (matches(start, vec3(72.0,0.0,159.0))) {
        // The first bright cloud after the gap tracks SKY21's copper ramp.
        for (int i=0; i<38; i++) {
            vec3 c = sampleSky(208.0,407.0+float(i));
            vec3 cloud = vec3(255.0,255.0,207.0);
            if (matches(c,cloud)) {
                if (sharpEdge(vec2(208.0,407.0+float(i)-0.375),cloud))
                    plan = vec2(1.0,float(i)-2.0);
                break;
            }
        }
    } else if (matches(start,vec3(0.0,0.0,102.0))) {
        // SKY22's blue dither pattern shifts by one row below Z zero.
        vec3 blue = vec3(0.0,0.0,128.0);
        if (sharpEdge(vec2(0.375,176.0),blue))
            plan = vec2(2.0,0.0);
        else if (sharpEdge(vec2(0.375,175.0),blue))
            plan = vec2(2.0,-1.0);
    } else if (x32 && matches(start,vec3(21.,83.,134.))) {
        // Greenflower, the title and Special Stage 1 each have a fixed
        // horizon. The first dithered row is 116 lines into the ramp.
        vec3 blue = vec3(24.,111.,182.);
        for (int i=0; i<3; i++) {
            float base = i == 0 ? 236. : (i == 1 ? 241. : 266.);
            if (matches(sampleSky(0.,base+115.),start)
                && sharpEdge(vec2(0.,base+115.625),blue)) {
                plan = vec2(-1.,base);
                break;
            }
        }
    } else if (x32 && matches(start,vec3(7.))
               && matches(sampleSky(0.,960.),vec3(0.,0.,63.))
               && sharpEdge(vec2(0.,469.625),vec3(0.,0.,32.))) {
        // Special Stage 3 is a fixed 32X bitmap starting at row 470.
        plan = vec2(-3.,0.);
    } else if (x32 && matches(start,vec3(206.,250.,255.))
               && matches(sampleSky(0.,960.),vec3(121.,24.,0.))) {
        // Special Stage 5 uses three solid fills. Check filtering on
        // the first cloud in column 7 of its half-width panorama.
        for (int i=-2; i<=6; i++) {
            float y = 332.+float(i);
            if (!matches(sampleSky(14.5,y),start)) {
                if (sharpEdge(vec2(14.5,y-0.375),vec3(166.,241.,255.)))
                    plan = vec2(-5.,0.);
                break;
            }
        }
    } else if (x32 && matches(start,vec3(33.,34.,78.))
               && matches(sampleSky(0.,960.),vec3(71.,0.,0.))) {
        // Special Stage 6's back plane scrolls twice as fast as the ramp.
        for (int i=0; i<=20; i++) {
            float y = 263.+float(i);
            if (!matches(sampleSky(0.,y),start)) {
                if (sharpEdge(vec2(0.,y-0.375),vec3(135.,79.,135.)))
                    plan = vec2(-6.,302.+floor(float(i)/2.));
                break;
            }
        }
    } else if (x32) {
        plan = castlePlan(start);
    }
    if (abs(plan.x) > 0.5) {
        // Undo RenderSkyDome's vertical stretch and the viewport aspect.
        // The depth row gives the camera heading independently of roll.
        mat4 m = gl_ModelViewMatrix;
        float stretch = 1024./200.;
        vec2 forward = -vec2(m[0].z,m[2].z);
        float cosine = length(forward);
        vec2 heading = cosine > 0.0001 ? forward/cosine : vec2(-m[2].x,m[0].x);
        float turn = atan(heading.y,heading.x)/6.28318530718;
        // Match the projected horizon at a focal length of 160 rows.
        // Once the whole view is in the solid fill, stop scrolling.
        float pitch = clamp(-m[1].z/stretch/max(cosine,0.0001),-6.,6.);
        float aspect = length(vec3(m[0].y,m[1].y/stretch,m[2].y));
        vec2 scale = vec2(1.,aspect);
        vec2 right = (m[0].xy*heading.y-m[2].xy*heading.x)/scale;
        vec2 up = cosine > 0.0001 ? normalize(m[1].xy/scale) : vec2(0.,1.);
        vec2 eye = (m*pos).xy/scale;
        // Interpolate homogeneous coordinates. Dividing by W after
        // interpolation makes the pixel spacing uniform across triangles.
        float w = gl_Position.w;
        vec2 offset = vec2(dot(eye,right),-dot(eye,up));
        // Keep sub-texel camera motion. Nearest sampling moves the grid
        // one display pixel at a time without blending adjacent shades.
        // At exact half-pixel turns, interpolation error can put adjacent
        // triangles on opposite sides of a texel boundary. Break ties by
        // 1/1024 of a texture column and keep pitch off the same boundary.
        float row = floor(pitch*160.*512.+0.5)/512.;
        vec2 center = vec2(-turn,0.5-row/1024.)+vec2(1./1048576.);
        panorama = vec3(center*w+offset*vec2(0.125,160./1024.),w);
    }
}
