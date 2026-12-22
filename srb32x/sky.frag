#version 120
uniform sampler2D tex;
uniform vec4 poly_color;
varying vec2 plan;
varying vec3 panorama;
// BGR555 ramp segments and Genesis scenery palettes.
// GENERATED_RAMPS
#ifdef SRB2_PALETTE_RENDERING
// SKY_MARK
#endif
void main() {
    vec2 uv = gl_TexCoord[0].st;
    if (abs(plan.x) > 0.5) {
        uv = panorama.xy/panorama.z;
        uv.y = clamp(uv.y,0.5/1024.,1.-0.5/1024.);
        // Castle Eggman and Special Stage 5 store half a turn.
        if (plan.x > 2.5 || abs(plan.x+5.) < 0.1) uv.x *= 2.;
    }
    // Wide skies repeat a 256-column plane five times per turn. The
    // fallback keeps source 160 + 5*k at texture column 4*k. Since
    // 5*205 = 1 mod 256, those anchors contain every source column.
    // Sample their centers at base level despite the jumps between repeats.
    bool wide = abs(plan.x-1.) < 0.1 || abs(plan.x-2.) < 0.1 || abs(plan.x+6.) < 0.1;
    if (wide) {
        float source = floor(fract(uv.x)*1280.);
        float anchor = mod(source*205.,256.);
        uv.x = (4.*anchor+0.5)/1024.;
    }
    vec4 c = texture2D(tex,uv,wide ? -16. : 0.);
    float y = floor(fract(uv.y)*1024.0) - floor(plan.y+0.5);
    vec3 p = c.rgb * 255.0;
    vec3 rgb5 = floor((p+0.01)/8.0);
    // Mars_UploadPalette truncates each 32X bitmap channel to five bits.
    vec3 bitmap = floor(rgb5*255./31.+0.0001)/255.;
    // A few gradient colors are also used in the tile planes. The
    // vertical extents disambiguate them across the v0.2a scroll range.
    if (abs(plan.x-1.0) < 0.1) {
        bool cloud = y < 500.0 && p.g > 125.0 && p.r > 254.0;
        bool hill = all(equal(rgb5,vec3(22.0,10.0,10.0))) || all(equal(rgb5,vec3(17.0,5.0,0.0)));
        vec3 sky = sky21(max(0.0,y-206.0));
        c.rgb = cloud || hill ? tiles21(rgb5,sky) : sky;
    } else if (abs(plan.x-2.0) < 0.1) {
        bool front = p.b < 80.0 || (y >= 466.0 && rgb5.b == 18.0);
        vec3 sky = sky22(max(0.0,y-174.0));
        c.rgb = front ? tiles22(rgb5,sky) : sky;
    } else if (abs(plan.x+1.) < 0.1) {
        // Hills and clouds share rows 232..283 with the bitmap.
        // Below them, the water reuses some of the same palette slots.
        if (y < 232.) c.rgb = sky1(max(0.,y));
        else if (y < 284.) c.rgb = tiles1(rgb5,p.b > 200. ? sky1(y) : bitmap);
        else c.rgb = bitmap;
    } else if (abs(plan.x+3.) < 0.1) {
        c.rgb = bitmap;
    } else if (abs(plan.x+5.) < 0.1) {
        c.rgb = tiles5(rgb5,bitmap);
    } else if (abs(plan.x+6.) < 0.1) {
        c.rgb = tiles6(rgb5,sky6(max(0.,y)));
    } else if (plan.x > 2.5) {
        c.rgb = castle(rgb5,y,floor(plan.x+0.5)-3.0);
    }
    gl_FragColor = c * gl_Color * poly_color;
#ifdef SRB2_PALETTE_RENDERING
    if (abs(plan.x) > 0.5) {
        // Include the paletted parts of the scenery so their edges do
        // not break the signature on adjacent gradient pixels.
        vec3 bytes = floor(gl_FragColor.rgb*255.+0.5);
        if (!all(equal(skyShade(bytes,14.),bytes)))
            bytes = skyShade(bytes,31.);
        gl_FragColor.rgb = markSky(bytes,floor(gl_FragCoord.xy))/255.;
    }
#endif
}
