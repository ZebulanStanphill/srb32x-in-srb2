"""Photograph the special stages in SRB2 for their level-select thumbnails.

The cartridge has 96x72 LVLSEL pictures only for the campaign acts. Its
level select shows static for the special stages. This optional step loads
a draft of the pack in SRB2's software renderer and reduces one view of each
stage to the same size and palette, so no artwork is stored in the repository.
"""
from functools import lru_cache
from pathlib import Path
import random
import struct
import subprocess
import sys
import tempfile
import zlib

from .art import png
from .offscreen import ALERTS_HIDDEN, PreloadUnavailable, build_preload, environment, resolve_engine

HERE = Path(__file__).parent
# Cartridge map: camera x, y, z, angle and aim (degrees, negative looks
# down). The view sits 20 units above z, as for any SRB2 cutaway camera.
SHOTS = {
    # The stepped sphere platform over the checkered courtyard.
    "MAP60": (-600, -450, 600, 40, -16),
    # Rings and spheres on the purple blocks under the sunset.
    "MAP61": (-1650, 1500, 230, 330, -4),
    # A sphere and ring cluster, the path and the night glow.
    "MAP62": (1330, -1250, 430, 160, -16),
    # Spheres in a barred room of the brick hall.
    "MAP63": (1300, -1300, 200, 315, -20),
    # Spheres on an orange platform, the water and the mesa.
    "MAP64": (1100, -1300, 450, 125, -12),
    # A sphere cluster on the plateau above a lava channel at sunset.
    "MAP65": (-860, -450, 740, 250, -20),
}
# The 4:3 view of the cartridge pictures, reduced to 96x72 and then
# stretched to 160x100 like the campaign thumbnails.
VIEW = (320, 240)
SOURCE = (96, 72)
THUMB = (160, 100)


def read_png(data):
    """Decode an indexed or 8-bit truecolor PNG to rows of RGB bytes."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    pos, chunks, idat = 8, {}, b""
    while pos < len(data):
        if len(data)-pos < 12:
            raise ValueError("truncated PNG chunk")
        size, kind = struct.unpack_from(">I4s", data, pos)
        if size > len(data)-pos-12:
            raise ValueError("truncated PNG chunk")
        body = data[pos+8:pos+8+size]
        if zlib.crc32(kind+body) != struct.unpack_from(">I", data, pos+8+size)[0]:
            raise ValueError("invalid PNG checksum")
        if kind == b"IDAT":
            idat += body
        else:
            chunks[kind] = body
        pos += 12+size
    if len(chunks.get(b"IHDR", b"")) != 13 or b"IEND" not in chunks:
        raise ValueError("incomplete PNG")
    width, height, depth, kind, compression, filtering, interlace = struct.unpack(">IIBBBBB", chunks[b"IHDR"])
    if not width or not height or compression or filtering:
        raise ValueError("invalid PNG header")
    channels = {2: 3, 3: 1, 6: 4}.get(kind)
    if not channels or interlace or (depth != 8 and not (kind == 3 and depth in (1, 2, 4))):
        raise ValueError("unsupported screenshot format")
    try:
        raw = zlib.decompress(idat)
    except zlib.error as exc:
        raise ValueError("invalid PNG image data") from exc
    stride = (width*channels*depth+7)//8
    if len(raw) != height*(stride+1):
        raise ValueError("incorrect PNG scanline length")
    rows, prev = [], bytearray(stride)
    for y in range(height):
        start = y*(stride+1)
        mode, line = raw[start], bytearray(raw[start+1:start+1+stride])
        if mode > 4:
            raise ValueError("invalid PNG row filter")
        for i in range(stride):
            a = line[i-channels] if i >= channels else 0
            b = prev[i]
            c = prev[i-channels] if i >= channels else 0
            if mode == 1:
                line[i] = (line[i]+a) & 255
            elif mode == 2:
                line[i] = (line[i]+b) & 255
            elif mode == 3:
                line[i] = (line[i]+(a+b)//2) & 255
            elif mode == 4:
                p = a+b-c
                near = min((abs(p-a), 0, a), (abs(p-b), 1, b), (abs(p-c), 2, c))[2]
                line[i] = (line[i]+near) & 255
        rows.append(line)
        prev = line
    if kind == 3:
        colors = chunks.get(b"PLTE", b"")
        if depth < 8:
            mask = (1 << depth)-1
            rows = [[(row[i//8] >> (8-depth-i%8)) & mask for i in range(0, width*depth, depth)]
                    for row in rows]
        if len(colors) % 3 or any(max(row) >= len(colors)//3 for row in rows):
            raise ValueError("invalid PNG palette or color index")
        return width, height, [b"".join(colors[3*v:3*v+3] for v in row) for row in rows]
    return width, height, [b"".join(row[i:i+3] for i in range(0, stride, channels)) for row in rows]


def _weights(src, dest):
    """Source pixels and their coverage for each destination pixel."""
    result = []
    for i in range(dest):
        lo, hi = i*src/dest, (i+1)*src/dest
        result.append([(j, min(j+1, hi)-max(j, lo)) for j in range(int(lo), min(src, int(-(-hi//1))))])
    return result


def thumbnail(width, height, rgb, palette):
    """Average down to the cartridge size, quantize, then stretch for SRB2."""
    colors = tuple(tuple(palette[i:i+3]) for i in range(0, 768, 3))

    @lru_cache(maxsize=None)
    def nearest(color):
        return min(range(256), key=lambda i: sum((a-b)**2 for a, b in zip(colors[i], color)))

    columns, lines = _weights(width, SOURCE[0]), _weights(height, SOURCE[1])
    small = []
    for line in lines:
        # Blend the source rows first, then the columns within the row.
        mixed = [0.0]*(3*width)
        for y, wy in line:
            row = rgb[y]
            for x in range(3*width):
                mixed[x] += row[x]*wy
        total_y = sum(w for _, w in line)
        out = bytearray()
        for column in columns:
            total = total_y*sum(w for _, w in column)
            color = tuple(round(sum(mixed[3*x+c]*wx for x, wx in column)/total) for c in range(3))
            out.append(nearest(color))
        small.append(bytes(out))
    return [bytes(small[y*SOURCE[1]//THUMB[1]][x*SOURCE[0]//THUMB[0]] for x in range(THUMB[0]))
            for y in range(THUMB[1])]


def capture(engine, pack, slots, data=None, timeout=300):
    """Run SRB2 offscreen with a disposable home and return the screenshots."""
    engine, data = resolve_engine(engine, data)
    shots = ",".join("{" + ",".join([f'"MAP{slots[name]}"', *map(str, view)]) + "}"
                     for name, view in SHOTS.items())
    with tempfile.TemporaryDirectory() as temp:
        temp = Path(temp)
        home, out = temp / "home", temp / "shots"
        home.mkdir()
        out.mkdir()
        # The library that keeps SRB2's error box off screen (offscreen.py).
        try:
            preload = build_preload(temp)
        except PreloadUnavailable as exc:
            print(f"warning: {exc}\nIf SRB2 fails to start, its error box may appear.", file=sys.stderr)
            preload = None
        script = temp / "thumbnails.lua"
        script.write_bytes(f"local shots = {{{shots}}}\n".encode() + (HERE / "thumbnails.lua").read_bytes())
        first = f"MAP{slots[next(iter(SHOTS))]}"
        cmd = [engine, "-home", home, "-nomasterserver", "-port", str(random.randrange(16000, 32000)),
               "-file", Path(pack).resolve(), script, "-window", "-width", str(VIEW[0]),
               "-height", str(VIEW[1]), "-software", "-nosplash", "-skipintro", "-nosound",
               "+fpscap", "35", "+fov", "90", "+showhud", "0", "+con_hudtime", "0",
               "+screenshot_option", "Custom", "+screenshot_folder", out,
               "+skin", "sonic", "+cheats", "on", "+map", first]
        try:
            result = subprocess.run(cmd, cwd=data, env=environment(home, preload), stdin=subprocess.DEVNULL,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
        except subprocess.TimeoutExpired as exc:
            raise ValueError(f"SRB2 did not finish the thumbnails in {timeout} seconds:\n"
                             + _tail((exc.stdout or b"").decode(errors="replace"))) from None
        log = result.stdout.decode(errors="replace")
        # Screenshots are numbered from srb20000 in the order taken.
        pictures = sorted(out.glob("srb2*.png"))
        if result.returncode or len(pictures) != len(SHOTS):
            problem = f"SRB2 saved {len(pictures)} of {len(SHOTS)} thumbnails"
            if result.returncode:
                problem += f" and exited with code {result.returncode}"
            if preload and sys.platform == "darwin" and ALERTS_HIDDEN not in log:
                problem += " (the library that hides its error box did not load)"
            raise ValueError(f"{problem}:\n{_tail(log)}")
        return [read_png(p.read_bytes()) for p in pictures]


def _tail(log):
    """The error SRB2 reported, or else the end of its output."""
    lines = log.splitlines()
    return next((line for line in lines if line.startswith("I_Error(): ")), "\n".join(lines[-8:]))


def render(engine, pack, palette, slots, data=None):
    """Level-select PNGs for the special stages, keyed by pack path."""
    files = {}
    for name, (width, height, rgb) in zip(SHOTS, capture(engine, pack, slots, data)):
        if (width, height) != VIEW:
            raise ValueError(f"unexpected {width}x{height} screenshot")
        files[f"Graphics/MAP{slots[name]}P.png"] = png(thumbnail(width, height, rgb, palette), palette)
    return files
