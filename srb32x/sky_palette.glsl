// Test the active screen palette in both passes. Flashes and replacement
// palettes should use the normal lookup across the entire frame.
uniform sampler1D palette_tex;
bool paletteEntry(float index, vec3 rgb) {
    vec3 c = texture1DLod(palette_tex,(index+0.5)/256.,0.).rgb;
    vec3 bytes = floor(c*255.+0.5);
    vec3 rgb565 = floor(floor(rgb/vec3(8.,4.,8.))*255./vec3(31.,63.,31.));
    return all(equal(bytes,rgb)) || all(equal(bytes,rgb565));
}
bool normalPalette() {
    return paletteEntry(31.,vec3(0.)) && paletteEntry(128.,vec3(206.,250.,255.))
        && paletteEntry(214.,vec3(181.,83.,83.));
}
