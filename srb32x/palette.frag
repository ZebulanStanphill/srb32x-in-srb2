#version 120
uniform sampler2D tex;
uniform sampler3D palette_lookup_tex;
uniform sampler1D palette_tex;
varying float allowSky;
// SKY_MARK
bool readSky(vec3 c, vec2 pixel, out vec3 shade) {
    vec3 bytes = floor(c*255.+0.5);
    shade = skyShade(bytes,31.);
    if (!all(equal(markSky(shade,pixel),bytes))) shade = skyShade(bytes,14.);
    return all(equal(markSky(shade,pixel),bytes));
}
void main() {
    vec2 uv = gl_TexCoord[0].st;
    vec2 pixel = floor(gl_FragCoord.xy);
    vec3 c = texture2D(tex,uv).rgb;
    float index = texture3D(palette_lookup_tex,(c*63.+0.5)/64.).r;
    gl_FragColor = texture1D(palette_tex,(index*255.+0.5)/256.);

    // Check both adjacent pixels in this 2x2 block. Derivatives of
    // validity flags can miss an isolated match on coarse-derivative
    // hardware. Only use derivatives for the uniform screen texel size.
    vec2 dx = vec2(1.-2.*mod(pixel.x,2.),0.);
    vec2 dy = vec2(0.,1.-2.*mod(pixel.y,2.));
    vec2 stepUV = vec2(dFdx(uv.x),dFdy(uv.y));
    vec3 shade, other;
    if (allowSky > 0.5 && readSky(c,pixel,shade)
        && readSky(texture2D(tex,uv+stepUV*dx).rgb,pixel+dx,other)
        && readSky(texture2D(tex,uv+stepUV*dy).rgb,pixel+dy,other))
        gl_FragColor = vec4(shade/255.,1.);
}
