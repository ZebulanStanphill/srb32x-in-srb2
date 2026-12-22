// The screen copy is RGB only. Store a small position-dependent offset
// around a cartridge shade, never an unrelated key color. Each phase
// of a 2x2 block has a different offset. Shift the pattern between
// blocks so ordinary checkerboards don't repeat it. The four triples
// avoid the base palette at full, RGB555 and RGB565 precision.
vec3 skyOffset(vec2 pixel) {
    vec2 p = mod(pixel+floor(pixel.yx*0.5),2.);
    return vec3(1.+p.x, 1.+2.*p.y, 3.-2.*p.x);
}
vec3 markSky(vec3 bytes, vec2 pixel) {
    return clamp(bytes-2.,0.,251.) + skyOffset(pixel);
}
// BGR555 gradients use 31 intervals. Genesis scenery uses seven, or
// half that brightness in shadow, so both fit on a 14-interval grid.
vec3 skyShade(vec3 bytes, float steps) {
    return floor(floor(bytes*(steps/255.)+0.5)*(255./steps)+0.0001);
}
