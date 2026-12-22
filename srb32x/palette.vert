#version 120
// SKY_PALETTE
varying float allowSky;
void main() {
    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;
    gl_TexCoord[0] = gl_MultiTexCoord0;
    gl_ClipVertex = gl_ModelViewMatrix * gl_Vertex;
    allowSky = normalPalette() ? 1. : 0.;
}
