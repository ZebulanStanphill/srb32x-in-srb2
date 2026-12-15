"""Build the optional OpenGL Techno Hill sky shader for the standard v0.2a pack."""
import argparse
from pathlib import Path
from struct import unpack_from

from srb32x.__main__ import write_pk3
from srb32x.art import gradient
from srb32x.source import load


def ramp(number, data):
    """Emit the cartridge's fixed-point interpolation and scanline holds in GLSL."""
    lines = [f"vec3 sky{number}(float y) {{", "vec3 c;"]
    start = 0
    for i in range(data[7]):
        r, g, b, dr, dg, db, steps, hold = unpack_from(">BBBhhhBB", data, 9+11*i)
        stop = start+(steps+1)*(hold+1)
        prefix = "else " if i else ""
        lines.append(f"{prefix}if(y < {stop}.) c=vec3({r}.,{g}.,{b}.)*256."
                     f"+floor((y-{start}.)/{hold+1}.)*vec3({dr}.,{dg}.,{db}.);")
        start = stop
    tail = gradient(data)[-1]
    lines.append("else return vec3(%d.,%d.,%d.)/255.;" % tuple(tail))
    lines.append("return floor(floor(c/2048.)*255./31.+0.0001)/255.;")
    lines.append("}")
    return "\n".join(lines)


def shaders(lumps):
    lookup = {l.name: l for l in lumps}
    ramps = "\n".join(ramp(n, lookup[f"SKY{n}C1"].read()) for n in (21, 22))
    here = Path(__file__).parent
    fragment = (here/"sky.frag").read_bytes().replace(b"// GENERATED_RAMPS", ramps.encode())
    return {
        "SHADERS": b"GLSL VERTEX\nSky = X32V\nGLSL FRAGMENT\nSky = X32F\n",
        "Shaders/sh_X32V": (here/"sky.vert").read_bytes(),
        "Shaders/sh_X32F": fragment,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="v0.2a ZIP, 32X ROM or big-endian WAD")
    args = parser.parse_args()
    output = Path("build/SRB32X-THZ-Color-Test.pk3")
    write_pk3(shaders(load(args.source)), output)
    print(f"Built {output}")
