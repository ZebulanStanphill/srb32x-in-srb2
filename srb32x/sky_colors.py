"""Generate the OpenGL sky shader from the cartridge's color tables."""
from pathlib import Path
from struct import unpack_from

from .art import SKY_TILES, castle_tiles, gradient, sky_tiles


def ramp(number, data):
    """Emit the cartridge's fixed-point interpolation and scanline holds in GLSL."""
    args = "float y, float flash" if number == 4 else "float y"
    lines = [f"vec3 sky{number}({args}) {{", "vec3 c;"]
    start = 0
    for i in range(data[7]):
        r, g, b, dr, dg, db, steps, hold = unpack_from(">BBBhhhBB", data, 9+11*i)
        stop = start+(steps+1)*(hold+1)
        prefix = "else " if i else ""
        lines.append(f"{prefix}if(y < {stop}.) c=vec3({r}.,{g}.,{b}.)*256."
                     f"+floor((y-{start}.)/{hold+1}.)*vec3({dr}.,{dg}.,{db}.);")
        start = stop
    tail = gradient(data)[-1]
    if number == 4:
        # Lightning brightens the five-bit channels before RGB expansion.
        lines.append("else c=vec3(%d.,%d.,%d.)*2048.;" % tuple(v >> 3 for v in tail))
        lines.append("c=floor(c/2048.);")
        lines.append("c+=floor((31.-c)*flash/31.+0.0001);")
        lines.append("return floor(c*255./31.+0.0001)/255.;")
    else:
        lines.append("else return vec3(%d.,%d.,%d.)/255.;" % tuple(tail))
        lines.append("return floor(floor(c/2048.)*255./31.+0.0001)/255.;")
    lines.append("}")
    return "\n".join(lines)


def decode(palette, tiles):
    """Map a 5-bit texture sample back to its cartridge color."""
    for rgb, index in tiles.items():
        if index == 0:
            index = 252  # White in PLAYPALS.
        key = tuple(v >> 3 for v in palette[3*index:3*index+3])
        yield ("if (all(equal(rgb5,vec3(%d.,%d.,%d.)))) " % key
               + "return vec3(%d.,%d.,%d.)/255.;" % tuple(rgb))


def scenery(lookup, name):
    tiles = sky_tiles(lookup, name)
    lines = [f"vec3 tiles{name[3:]}(vec3 rgb5, vec3 background) {{"]
    lines.extend(decode(lookup["PLAYPALS"].read(), tiles))
    lines.extend(["return background;", "}"])
    return "\n".join(lines)


def castle(lookup):
    """Decode the scenery palette before filling the remaining sky pixels."""
    palette = lookup["PLAYPALS"].read()
    lines = ["vec3 castle(vec3 rgb5, float y, float flash) {",
             "if (flash == 0. || flash == 9. || flash == 19.) {"]
    for shadow in (True, False):
        if not shadow:
            lines.append("} else {")
        lines.extend(decode(palette, castle_tiles(lookup, shadow)))
    lines.extend(["}", "return sky4(max(0.,y-286.),flash);", "}"])
    return "\n".join(lines)


def shaders(lookup, palette_sky=True):
    ramps = "\n".join(ramp(n, lookup[f"SKY{n}C1"].read()) for n in (1, 21, 22, 4, 6))
    ramps += "\n" + castle(lookup)
    ramps += "\n" + "\n".join(scenery(lookup, name) for name in SKY_TILES)
    here = Path(__file__).parent
    guard = ((here/"sky_palette.glsl").read_bytes() if palette_sky else
             b"bool normalPalette() { return false; }")
    marker = (here/"sky_mark.glsl").read_bytes()

    def vertex(name):
        return (here/name).read_bytes().replace(b"// SKY_PALETTE", guard)

    def fragment(name):
        return ((here/name).read_bytes()
                .replace(b"// GENERATED_RAMPS", ramps.encode())
                .replace(b"// SKY_MARK", marker))

    files = {"Shaders/sh_X32V": vertex("sky.vert"), "Shaders/sh_X32F": fragment("sky.frag")}
    stages = ["GLSL VERTEX", "Sky = X32V", "GLSL FRAGMENT", "Sky = X32F"]
    if palette_sky:
        stages.extend(["GLSL VERTEX", "PalettePostprocess = X32PV",
                       "GLSL FRAGMENT", "PalettePostprocess = X32PF"])
        files["Shaders/sh_X32PV"] = vertex("palette.vert")
        files["Shaders/sh_X32PF"] = fragment("palette.frag")
    files["SHADERS"] = ("\n".join(stages)+"\n").encode()
    return files
