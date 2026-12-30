"""Decode paletted column graphics, split Jaguar patches, and MD tile planes."""
from functools import lru_cache
from itertools import groupby
from math import isqrt
from pathlib import Path
from struct import pack, unpack_from, iter_unpack
import zlib

from .source import group, decompress

# A transparent copy of wall texture 0 (materials).
CLEAR_WALL = b"XWCLEAR"


def chunk(kind, data):
    return pack(">I", len(data)) + kind + data + pack(">I", zlib.crc32(kind + data))


class _IndexedPNG(bytes):
    """Keep the winning ZIP size with the image until the pack is written."""


def png_size(data):
    """Size in the PK3, using the smaller of stored and raw ZIP deflate."""
    if isinstance(data, _IndexedPNG):
        return data.zip_size
    compressor = zlib.compressobj(wbits=-15)
    return min(len(data), len(compressor.compress(data)) + len(compressor.flush()))


def _encode_png(width, height, depth, kind, extra, raw):
    header = pack(">IIBBBBB", width, height, depth, kind, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + extra
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def _pack_row(row, depth):
    if depth == 8:
        return row
    # PNG starts a fresh byte on each scanline, high bits first.
    per_byte = 8 // depth
    packed = bytearray((len(row)+per_byte-1)//per_byte)
    for x, index in enumerate(row):
        packed[x//per_byte] |= index << (8-depth-(x%per_byte)*depth)
    return packed


def _indexed_png(rows, colors, origin=None, transparent=False):
    extra = chunk(b"grAb", pack(">ii", *origin)) if origin is not None else b""
    extra += chunk(b"PLTE", colors)
    if transparent:
        extra += chunk(b"tRNS", b"\0")

    def encode(depth):
        raw = b"".join(b"\0" + _pack_row(row, depth) for row in rows)
        return _encode_png(len(rows[0]), len(rows), depth, 3, extra, raw)

    # Packing neighbors into the same byte can break repeated sequences.
    candidates = (encode(d) for d in (1, 2, 4, 8) if len(colors)//3 <= 1 << d)
    size, best = min(((png_size(data), data) for data in candidates), key=lambda pair: pair[0])
    result = _IndexedPNG(best)
    result.zip_size = size
    return result


def png(rows, palette, origin=None, transparent=False, zoom=1, wide=1):
    if not rows or not rows[0] or zoom < 1 or wide < 1:
        raise ValueError("bad PNG dimensions")
    width = len(rows[0])
    if len(palette) != 768 or any(len(row) != width for row in rows):
        raise ValueError("bad PNG dimensions or palette")
    if origin is not None:
        x, y = origin
        origin = (x*zoom*wide, y*zoom)
    # Each PNG is independently compressed in the PK3. Store just the
    # entries this image uses. Reserve index zero for the transparency key
    # even on fully opaque frames in a masked animation.
    used = set(b"".join(rows))
    if transparent:
        used.add(0)
    indices = sorted(used)
    table = bytearray(256)
    for dest, src in enumerate(indices):
        table[src] = dest
    colors = b"".join(palette[3*i:3*i+3] for i in indices)
    scaled = []
    for row in rows:
        row = row.translate(table)
        expanded = bytearray(width*zoom*wide)
        for i in range(zoom*wide):
            expanded[i::zoom*wide] = row
        scaled.extend([expanded]*zoom)
    return _indexed_png(scaled, colors, origin, transparent)


def patch(header, pixels):
    width, height, x, y = unpack_from(">HHhh", header)
    if not 0 < width <= 1024 or not 0 < height <= 1024:
        raise ValueError("invalid patch size")
    rows = [bytearray(width) for _ in range(height)]
    for col, pos in enumerate(unpack_from(f">{width}H", header, 8)):
        while header[pos] != 255:
            top, length, offset = unpack_from(">BBH", header, pos)
            if top + length > height or offset + length > len(pixels):
                raise ValueError("invalid patch column")
            for j in range(length):
                rows[top+j][col] = pixels[offset+j]
            pos += 4
    return rows, (x, y)


def sprite_pairs(lumps):
    sprites = group(lumps, "S")
    for i in range(0, len(sprites), 2):
        if i+1 == len(sprites) or sprites[i+1].name != ".":
            raise ValueError(f"{sprites[i].name}: missing sprite pixel lump")
        yield sprites[i].name, (sprites[i].read(), sprites[i+1].read())


# v0.2a's R_SetFlatData sets FLF_ROTATE by flat index, outside the WAD.
ROTATED_FLATS = frozenset((
    7, 8, 39, 40, 41, 44, 46, 47, 48, 49, 52, 53, 55, 57, 58, 61, 62,
    63, 64, 65, 66, 72, 75, 77, 78, 82, 83, 91, 95, 97, 100, 101, 107, 108,
))


def flat_rows(index, data):
    width = isqrt(len(data))
    if not width or width*width != len(data):
        raise ValueError(f"flat {index}: expected square flat")
    if index in ROTATED_FLATS:
        # R_DrawPlanes2 maps these at (u, v) = (-y, -x) in half units,
        # other flats at (x, -y), so the texel at world cell (x, y) is ROM
        # row n-1-x, column n-1-y. SRB2 shows baked row n-1-y, column x.
        # Bake row r, column c from ROM row n-1-c, column r, a clockwise
        # quarter turn. A frozen-camera probe of the emulated cartridge
        # confirms it (CONTRIBUTING.md).
        return [data[col::width][::-1] for col in range(width)]
    return [data[p:p+width] for p in range(0, len(data), width)]


def materials(lumps, files, palette, patches):
    # Texture 0 is a real texture on the cartridge. R_WallEarlyPrep draws it
    # on one-sided walls and on every upper and lower (r_phase1.c:300-308,
    # 432-475). Only two-sided middles need a texture above 0, and
    # convert_map leaves those blank.
    walls, flats = {}, {255: b"F_SKY1"}
    textures = {l.name: l for l in group(lumps, "T")}
    table = next(l.read() for l in lumps if l.name == "TEXTURE1")
    count, = unpack_from("<I", table)
    for i in range(count):
        offset, = unpack_from("<I", table, 4+i*4)
        key, masked, w, h = unpack_from("<8sIHH", table, offset)
        name = key.rstrip(b"\0").decode("ascii")
        if name not in textures:
            continue  # Unused slots in the ROM's texture catalog.
        if masked:
            rows, _ = patch(*patches[name])
        else:
            texels = textures[name].read()
            if not 0 < w*h <= len(texels):
                raise ValueError(f"{name}: incomplete wall texture")
            rows = [texels[y:w*h:h] for y in range(h)]
        key = f"XW{i:03}"
        files[f"Textures/{key}.png"] = png(rows, palette, transparent=bool(masked), zoom=2)
        walls[i] = key.encode()
        if i == 0:
            # Line flag 512 makes a two-sided middle of texture 0 solid,
            # though the cartridge never draws it (geometry.py). Those
            # middles get a transparent texture of the same size.
            files[f"Textures/{CLEAR_WALL.decode()}.png"] = png(
                [bytes(w)]*h, palette, transparent=True, zoom=2)
    for i, lump in enumerate(group(lumps, "F")):
        if lump.name == "F_SKY1":
            flats[i] = b"F_SKY1"
            continue
        key = f"XF{i:03}"
        rows = flat_rows(i, lump.read())
        files[f"Flats/{key}.png"] = png(rows, palette, zoom=2)
        flats[i] = key.encode()
    # Adjacent source frames remain adjacent within each PK3 namespace.
    # ANIMDEFS only accepts whole tics. Five at 35 Hz is closest to
    # four at the cartridge’s nominal 30 Hz.
    # The final ranges overlap. STATIC2 and REDEGG2 are both noise,
    # so STATIC2 walls stay on static. Only the second pair flashes
    # Eggman’s face (REDEGG3). The order sets REDEGG2’s final cycle.
    files["ANIMDEFS"] = b"""flat XF009 range XF016 tics 5
flat XF018 range XF021 tics 5
flat XF022 range XF029 tics 5
flat XF087 range XF088 tics 5
texture XW019 range XW022 tics 5
texture XW091 range XW094 tics 5
texture XW128 range XW129 tics 5
texture XW129 range XW130 tics 5
"""
    return walls, flats


def gradient(data, brightness=0):
    """Expand the cartridge's scanline color table, including its hold times."""
    def level(v):
        # marshw.c brightens each 5-bit channel toward 31 for lightning.
        return (v + (31-v)*brightness//31)*255//31

    result = []
    for i in range(data[7]):
        r, g, b, dr, dg, db, steps, hold = unpack_from(">BBBhhhBB", data, 9+11*i)
        for step in range(steps+1):
            color = bytes(level(((v*256 + step*d) >> 11) & 31)
                          for v, d in ((r, dr), (g, dg), (b, db)))
            result.extend([color]*(hold+1))
    # The last BGR555 entry fills the unused tail of the scanline table.
    tail, = unpack_from(">H", data, 9+11*data[7])
    color = bytes(level((tail >> shift) & 31) for shift in (0, 5, 10))
    result.extend([color]*((data[2]+1)*4-len(result)))
    return result


# Thresholds in texture space keep the pattern fixed to the sky as it pans.
BAYER = (
    (0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5),
)

# Map each visible Genesis shade to an SRB2 color the shader can identify
# even in RGB5_A1. Greenflower's bitmap uses greens 126 and 127 on the
# same rows as the hills, so keep those two indices free.
SKY_TILES = {
    "SKY1": {2: 132, 3: 131, 4: 129, 5: 120, 6: 128, 7: 0,
             17: 108, 18: 143, 19: 125, 20: 26, 21: 239, 22: 47, 23: 22, 24: 46,
             25: 237, 26: 17, 27: 44, 28: 79, 29: 61, 30: 229, 31: 60},
    "SKY21": {1: 61, 2: 53, 3: 50, 4: 80, 18: 214},
    "SKY22": {1: 156, 17: 31, 18: 44, 19: 70, 20: 26, 21: 61, 22: 69, 23: 35, 24: 73},
    "SKY5": {1: 134, 2: 131, 3: 133, 4: 148, 5: 147, 6: 170, 7: 146, 8: 129,
             9: 144, 17: 214, 18: 34, 19: 212, 20: 221, 21: 218},
    "SKY6": {1: 46, 2: 44, 3: 42, 4: 40, 5: 37, 6: 35, 7: 54, 8: 53, 9: 195,
             10: 202, 11: 51, 12: 73, 22: 50},
}


def sky_tiles(lookup, name):
    """Return the cartridge colors the sky shader can recover by index."""
    if name not in SKY_TILES:
        return {}
    palette = lookup[name+"P1"].read()
    tiles = {}
    for slot, index in SKY_TILES[name].items():
        word, = unpack_from(">H", palette, 2*slot)
        tiles[bytes(((word >> shift) & 7)*255//7 for shift in (1, 5, 9))] = index
    if name == "SKY5":
        # Three solid fills, each with its own index apart from the tiles.
        colors = dict.fromkeys(gradient(lookup["SKY5C1"].read()))
        tiles.update(zip(colors, (128, 130, 132)))
    return tiles


# SKY4P1 entries 17-23 are the seven visible scenery colors. Nearest
# matching merges three shades of the castle. Give each a distinct game
# color so the OpenGL shader can also recover the exact Genesis colors.
CASTLE_TILES = {True: (139, 127, 175, 174, 138, 143, 126),
                False: (143, 137, 173, 142, 136, 135, 122)}


def castle_tiles(lookup, shadow):
    words = iter_unpack(">H", lookup["SKY4P1"].read()[34:48])
    divisor = 14 if shadow else 7
    return {bytes(((word >> shift) & 7)*255//divisor for shift in (1, 5, 9)): index
            for (word,), index in zip(words, CASTLE_TILES[shadow])}


def sky_hue_penalty(color, target):
    """Squared distance from the target hue, independent of brightness."""
    def chroma(rgb):
        r, g, b = rgb
        return r-g, g-b, b-r

    # Channel differences remove gray. Project onto the target hue ray
    # so a paler shade is fine but the opposite hue still costs extra.
    c, t = chroma(color), chroma(target)
    dot = max(0, sum(x*y for x, y in zip(c, t)))
    scale = dot / max(1, sum(y*y for y in t))
    error = sum((x-scale*y)**2 for x, y in zip(c, t))
    # Allow small hue shifts between neighboring palette shades. A
    # 32-unit tint in one RGB channel affects two channel differences.
    return 0.01 * max(0, error - 2*32**2)


def sky_brightness_penalty(color, target, contrast):
    """Discourage individual dots much lighter or darker than the scanline."""
    # Approximate luma with 30/60/10 weights. Allow neighboring shades
    # to blend freely, then penalize more distant dots. Techno Hill's
    # lower contrast weight leaves more room for its saturated colors.
    r, g, b = (v-t for v, t in zip(color, target))
    gap = abs(3*r + 6*g + b) / 10
    weight, allowance = (0.25, 10) if contrast < 0.1 else (0.4, 12)
    return weight * max(0, gap - allowance)**2


@lru_cache(maxsize=512)
def sky_mix(target, palette, contrast=0.07):
    """Approximate a copper scanline with a low-contrast pair of game colors."""
    def distance(color):
        return sum((v-t)**2 for v, t in zip(color, target))

    near = sorted(palette, key=distance)[:12]
    penalties = {c: sky_hue_penalty(c, target) + sky_brightness_penalty(c, target, contrast)
                 for c in near}
    best = distance(near[0])
    a, b, count = near[0], near[0], 0
    for i, first in enumerate(near):
        for second in near[i+1:]:
            vec = tuple(b-a for a, b in zip(first, second))
            length = sum(d*d for d in vec)
            if not length:
                continue
            # Project onto the line joining the two colors. Penalize
            # high-contrast pairs that would sparkle while turning.
            n = round(16*sum((t-a)*d for a, t, d in zip(first, target, vec))/length)
            if not 0 < n < 16:
                continue
            error = distance([a+d*n/16 for a, d in zip(first, vec)])
            # Reduce the general RGB contrast weight now that luma is
            # scored separately. Keep the full cost of a stray dot even
            # when it occupies just one pixel of the 4x4 block.
            score = error + 0.75*contrast*length*n*(16-n)/256
            score += penalties[first] + penalties[second]
            if score < best:
                best, a, b, count = score, first, second, n
    if a > b:
        return b, a, 16-count
    return a, b, count


# Shift each four-pixel group down one Bayer row. Every scanline then
# contains all 16 thresholds, even when its neighbors use different mixes.
STAGGERED = tuple(tuple(t for j in range(4) for t in BAYER[(y+j) % 4])
                  for y in range(4))


def _linear(v):
    s = v / 255
    return s / 12.92 if s <= 0.04045 else ((s+0.055)/1.055)**2.4


@lru_cache(None)
def _luminance(rgb):
    return sum(w*_linear(v) for w, v in zip((0.2126, 0.7152, 0.0722), rgb))


def _lightness(y):
    return 116*y**(1/3)-16 if y > 0.008856 else 903.3*y


@lru_cache(None)
def _sky_levels(rgb):
    # Software and reduced-depth OpenGL textures can order two shades
    # differently. Check the mean in linear light on both paths.
    reduced = bytes((v >> 3)*255//31 for v in rgb)
    return _luminance(rgb), _luminance(reduced)


def _sky_options(target, palette, contrast):
    def distance(rgb):
        return sum((v-t)**2 for v, t in zip(rgb, target))

    goal = _lightness(_luminance(target))
    near = sorted(sorted(palette, key=distance)[:12])
    penalties = {}
    for c in near:
        gap = 2.55*abs(_lightness(_luminance(c))-goal)
        penalties[c] = sky_hue_penalty(c, target) + max(
            sky_brightness_penalty(c, target, contrast), 0.25*max(0, gap-10)**2)
    for i, a in enumerate(near):
        for b in near[i:]:
            spread = sum((x-y)**2 for x, y in zip(a, b))
            penalty = penalties[a]+penalties[b] if spread else 0
            for n in range(1, 16) if spread else (0,):
                q = n/16
                levels = tuple(x+(y-x)*q for x, y in zip(_sky_levels(a), _sky_levels(b)))
                error = distance(x+(y-x)*q for x, y in zip(a, b))
                error += 10*sum((_lightness(v)-goal)**2 for v in levels)
                yield error + 0.1*spread*q*(1-q) + penalty, levels, (a, b, n)


@lru_cache(maxsize=32)
def _sky_ramp(name, scanlines, available, backdrop, contrast):
    """Choose blends together so adjacent shades follow the original brightness."""
    if name == "SKY22":
        # Keep equal red and green channels in Techno Hill 2's blue ramp.
        backdrop = tuple(c for c in backdrop if c[0] == c[1] and c[2] > c[0])
    cap = min(available, key=lambda c: sum((v-t)**2 for v, t in zip(c, scanlines[0])))
    paths = [(0, None, ())]
    start = 0
    for color, run in groupby(scanlines):
        span = sum(1 for _ in run)
        choices = backdrop
        if name == "SKY1":
            # Use the restricted palette for the entire shade spanning
            # the first clouds, so there is no seam at row 232.
            choices = (tuple(c for c in available if c[0] < c[1] < c[2] and c[1] > 0.45*c[2])
                       if start+span <= 232 else tuple(c for c in backdrop if c[0] <= c[1] <= c[2]))
        # Keep the solid cap and the color boundaries that sky.vert probes.
        if color == scanlines[0] and name in ("SKY1", "SKY4", "SKY6"):
            mix = (cap, cap, 0)
        elif start == 0 or (name == "SKY1" and start == 116):
            mix = sky_mix(color, available if name == "SKY1" else backdrop, contrast)
        else:
            mix = None
        if mix:
            a, b, n = mix
            levels = tuple(x+(y-x)*n/16 for x, y in zip(_sky_levels(a), _sky_levels(b)))
            options = [(0, levels, mix)]
        else:
            options = sorted(_sky_options(color, choices, contrast))
            if name == "SKY4" and start <= 185:
                # castlePlan finds the first change in column 2. Preserve
                # its location while choosing the rest of the row freely.
                def edge(blend):
                    a, b, n = blend
                    return next((y for y in range(start, start+span)
                                 if (b if STAGGERED[(286+y) % 4][2] < n else a) != cap), None)
                probe = edge(sky_mix(color, choices, contrast))
                options = [(cost, levels, blend) for cost, levels, (a, b, n) in options
                           for blend in ((a, b, n), (b, a, 16-n)) if edge(blend) == probe]
        delta = _luminance(color) - _luminance(scanlines[start-1])
        paths_next = []
        for error, levels, blend in options:
            for cost, last, path in paths:
                if mix or delta == 0 or all((v > u if delta > 0 else v < u) for u, v in zip(last, levels)):
                    paths_next.append((cost+span*error, levels, path+(blend,)*span))
                    break
            # Retain alternatives for the next step without searching
            # every pair of successive blends.
            if len(paths_next) == 64:
                break
        if not paths_next:
            raise ValueError(f"{name}: no compatible sky blend at row {start}")
        paths = sorted(paths_next)
        start += span
    return paths[0][2]


def _wide_sky_rows(rows):
    """Fit five repeats of a 256-pixel H40 plane into one 1024-column turn."""
    # Keep the first sample of each group fixed so sky.frag can
    # recover every original column across the five repeats.
    # Pick a consistent cut through a layer so uprights stay straight.
    # Prefer losing repeated pixels to losing one-pixel details or gaps.
    if not rows:
        return []
    width = len(rows[0])
    costs = []
    for x in range(width):
        thin = gaps = edges = 0
        for row in rows:
            left, pixel, right = row[x-1], row[x], row[(x+1) % width]
            if left != pixel != right:
                if pixel is None:
                    gaps += 1
                else:
                    thin += 1
            edges += left != pixel or pixel != right
        costs.append((thin, gaps, edges))

    result = [[] for _ in rows]
    for start in range(160, 160+1280, 5):
        group = [(start+i) % width for i in range(6)]
        order = sorted(range(4, 0, -1), key=lambda i: costs[group[i]])
        for row, dest in zip(rows, result):
            # A cut through empty sky may hit a light or wire farther
            # down. Move it to a repeated pixel on that row if possible.
            cut = order[0]
            for i in order:
                pixel = row[group[i]]
                if pixel == row[group[i-1]] or pixel == row[group[i+1]]:
                    cut = i
                    break
                if pixel is None:
                    cut = i
            for i in range(5):
                if i != cut:
                    dest.append(row[group[i]])
    return result


def sky_layers(lumps, name, palette, info, brightness=0, shadow=None):
    """Yield (vertical rate, top row at eye Z zero, RGB rows) back to front.

    Lightning brightens the copper gradient and can lift the Genesis
    planes out of shadow. By default, use the mode in the sky's VDP byte.
    """
    def decode(suffix):
        raw = lumps[name+suffix].read()
        return decompress(raw[2:], int.from_bytes(raw[:2], "big"))

    colors = [palette[i:i+3] for i in range(0, 768, 3)]
    # The title raises the horizon by 27 lines within the 180-line view.
    horizon = 90 - (27 if info["mapnumber"] == "30" else 0)
    origin = 512 - horizon + int(info["skyoffsety"])
    md = lumps[name+"MD"].read() if name+"MD" in lumps else None
    # The cartridge starts at the left edge, SRB2 at the center. H40
    # scrolls five 256-pixel repeats per turn instead of four.
    h40 = md and md[2] & 0x81
    columns = [((x + 128) * 5 // 4 if h40 else x + 128) % 1024 for x in range(1024)]
    if md:
        if shadow is None:
            shadow = bool(md[2] & 8)
        copper = lumps[name+"C1"].read()
        base, = unpack_from(">H", copper, 4)
        ramp = []
        reserved = set(SKY_TILES.get(name, {}).values())
        if 0 in reserved:
            reserved.add(252)  # White moves from 252 to 0 in the native palette.
        # Techno Hill can reuse cloud and distant hill indices on other
        # scanlines. Keep those colors available for the dithered fallback.
        if name == "SKY21":
            reserved = {61, 214}
        if name == "SKY22":
            reserved.clear()
        if name == "SKY4":
            reserved.update(CASTLE_TILES[True], CASTLE_TILES[False])
        available = tuple(colors[1:])
        backdrop = tuple(c for j, c in enumerate(colors) if j and j not in reserved)
        if name == "SKY1":
            # sky.frag keeps the darker hills and water below the clouds.
            backdrop = tuple(c for c in backdrop if c[2] > 200)
        # Prefer closer colors on the blue skies to avoid bright speckles.
        techno = name in ("SKY21", "SKY22")
        contrast = 0.07 if techno else 0.15
        scanlines = gradient(copper, brightness)
        if name == "SKY5":
            ramp = [[color]*1024 for color in scanlines]
        else:
            blends = _sky_ramp(name, tuple(scanlines), available, backdrop, contrast)
            for line, (a, b, n) in enumerate(blends):
                y = line if name == "SKY1" else origin-base+line
                ramp.append([b if t < n else a for t in STAGGERED[y % 4]] * 64)
        yield copper[6], origin-base, ramp

        tiles = decode("TIL")
        md_colors = [bytes(((word >> shift) & 7)*255//7 for shift in (1, 5, 9))
                     for word, in iter_unpack(">H", lumps[name+"P1"].read())]
        # VDP register 12 bit 3 selects shadow/highlight mode. The cartridge
        # loads it from the MD lump. It halves every low-priority tile pixel,
        # the reason Castle Eggman's comment calls the shadowed sky "normal".
        dark = [bytes(((word >> shift) & 7)*255//14 for shift in (1, 5, 9))
                for word, in iter_unpack(">H", lumps[name+"P1"].read())]
        for i, layer in enumerate(("B", "A")):
            plane = decode(layer)
            start, lower = unpack_from(">HH", md, 4+4*i)
            split, = unpack_from(">H", md, 12+2*i)
            # VDP register 16 encodes the plane width. The wide GFZ
            # foreground is streamed as four consecutive 32x64 panels.
            width = 32 << (md[3] & 3)
            if len(plane) > 8192:
                plane = b"".join(plane[p:p+64] for r in range(0, 4096, 64)
                                 for p in range(r, len(plane), 4096))
                width = 128
            rows = []
            for sy in range(len(plane)//(2*width)*8):
                row = [None]*(width*8)
                for tx in range(width):
                    attr, = unpack_from(">H", plane, 2*((sy//8)*width + tx))
                    tile = (attr & 2047) - 84
                    line = 7 - sy%8 if attr & 4096 else sy%8
                    pos = 32*tile + 4*line
                    for j in range(8):
                        k = 7-j if attr & 2048 else j
                        pixel = (tiles[pos+k//2] >> (4 if k%2 == 0 else 0)) & 15
                        if pixel:
                            shade = dark if shadow and not attr & 0x8000 else md_colors
                            row[tx*8+j] = shade[((attr >> 9) & 16)+pixel]
                rows.append(row if h40 else [row[x % len(row)] for x in columns])
            # In v0.2a only THZ1's back plane splits. Its faster lower
            # section starts at the break (src-md/crt0.s, HINT setup).
            if split < len(rows):
                upper, lower_rows = rows[:split], rows[split:]
                if h40:
                    upper, lower_rows = _wide_sky_rows(upper), _wide_sky_rows(lower_rows)
                yield md[16+2*i], origin-start, upper + [[None]*1024]
                yield md[17+2*i], origin-lower+split, lower_rows
            else:
                yield md[16+2*i], origin-start, _wide_sky_rows(rows) if h40 else rows
    else:
        yield 0, 0, [[colors[int(info["skytopcolor"])]]*1024]

    if name in lumps:
        raw = lumps[name].read()
        bottom = colors[int(info["skybottomcolor"])]
        spans = [unpack_from(">BBH", raw, 4*x) for x in columns]
        rows = [[None]*1024 for _ in range(1+max(y+n for n,y,_ in spans))]
        for x, (count, y, pos) in enumerate(spans):
            for j, pixel in enumerate(raw[4096+pos:4096+pos+count], y):
                if pixel:
                    rows[j][x] = colors[pixel]
            for j in range(y+count, len(rows)):
                rows[j][x] = bottom
        yield int(info.get("skybitmapscrollrate", 0)), origin+int(info.get("skybitmapoffsety", 0)), rows


def sky_rows(lumps, name, palette, info):
    """Flatten a fixed sky, extending edge colors to leave room for pitch."""
    layers = [(top, rows) for _, top, rows in sky_layers(lumps, name, palette, info)]
    for y in range(1024):
        top, rows = layers[0]
        row = rows[max(0, min(len(rows)-1, y-top))].copy()
        for top, rows in layers[1:]:
            if y >= top:
                for x, pixel in enumerate(rows[min(len(rows)-1, y-top)]):
                    if pixel:
                        row[x] = pixel
        yield row


# Index within PLAY maps to an animation and frame in the SRB2 skin namespace.
ANIMATIONS = {
    "STND": "A", "WAIT": "BC", "WALK": "DEFGHIJK", "RUN_": "LMNO",
    "PAIN": "P", "DEAD": "Q", "DRWN": "R", "ROLL": "STUVW", "SPIN": "XYZ[",
    "GASP": "\\", "SPNG": "]", "FALL": "^`", "EDGE": "ab", "RIDE": "c",
}
FRAMES = {s: (anim, chr(65+i)) for anim, seq in ANIMATIONS.items() for i, s in enumerate(seq)}

# Private sprite slots keep the PC state tables from mixing full-resolution
# frames into shorter cartridge animations. See enemies.lua for the actors.
ENEMY_SPRITES = {
    "POSS", "SPOS", "FISH", "BUZZ", "RBUZ", "DETN", "TRET", "SSHL",
    "ARCH", "CBFS", "SPSH", "ESHI", "EGGM", "EGGN",
}
# R_PrepRing doubles the width of scenery stored outside the blockmap.
# R_PrepMobj does the same for actors marked MF2_NARROWGFX.
NARROW_SPRITES = set((
    "THZP THZT FWR1 FWR2 FWR3 FWR4 FWR5 FWR6 BUS1 BUS2 BANR ESTA "
    "FL01 FL02 FL03 FL12 ELEM MAGN FORC ARMA WIND JETF DUST GFZC "
    "BOM1 BOM2 BOM3 LASR LASF").split())
WORLD_SPRITES = {s: "X"+s[1:] for s in (
    "SIGN RING FWR1 FWR2 FWR3 FWR4 FWR5 FWR6 BUS1 BUS2 THZP THZT "
    "SPRY SPRR SSWY SSWR TOKE STPT GFZC FLAM ESTA BANR SPHR").split()}
WORLD_SPRITES.update(YSPR="XYSR", RSPR="XRSR", MBWN="XMWN", FRET="XFRT")
# The PC shield cycles use different frames and extra overlays.
WORLD_SPRITES.update(FORC="XFOR", ELEM="XELE", MAGN="XMAG", WIND="XWND", ARMA="XARM")
BOSS_BASE = {"EGGM": "EGG1", "EGGN": "EGG2"}
# Cartridge art for objects that keep SRB2's own states. Under these names
# it would also replace SRB2's art on every other map, merged frame by frame
# with SRB2's own. The level pack's separate.lua swaps each private sprite
# in on the converted maps, after every thinker, where it has the frame.
SHARED_SPRITES = {
    "AROW": "XROW", "BBLS": "XBLS", "BMCE": "XBCE", "BMCH": "XBCH", "BOM1": "XOM1",
    "BOM2": "XOM2", "BOM3": "XOM3", "BUBL": "XUBL", "DRWN": "XRWN", "DUST": "XUST",
    "EGLZ": "XGLZ", "FL01": "XL01", "FL02": "XL02", "FL03": "XL03", "FL12": "XL12",
    "GOOP": "XOOP", "IVSP": "XVSP", "JETF": "XETF", "LASF": "XASF", "LASR": "XASR",
    "MINE": "XINE", "MISL": "XISL", "MSTV": "XSTV", "SCOR": "XCOR", "SMCE": "XSCE",
    "SMCH": "XSCH", "SPLH": "XPLH", "SPRK": "XPRK", "STEM": "XTEM", "TANK": "XANK",
    "TRLS": "XRLS", "TV1U": "XV1U", "TVAR": "XVAR", "TVAT": "XVAT", "TVEL": "XVEL",
    "TVFO": "XVFO", "TVIV": "XVIV", "TVRI": "XVRI", "TVSS": "XVSS", "TVWW": "XVWW",
}
# The frame letters of R_Char2Frame (r_things.h).
FRAME_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789abcdefghijklmnopqrstuvwxyz!@"
# The cartridge's view to use for each missing one, by rotation (1-8).
NEAREST_VIEW = {1: (1,), 2: (1, 3), 3: (1, 5), 4: (5, 3), 5: (5,), 6: (5, 7), 7: (1, 5), 8: (1, 7)}


def overlay(base, front):
    """Align two Doom patches at their world origins. Index zero is clear."""
    x = max(base[1][0], front[1][0])
    y = max(base[1][1], front[1][1])
    width = x + max(len(rows[0])-ox for rows, (ox, oy) in (base, front))
    height = y + max(len(rows)-oy for rows, (ox, oy) in (base, front))
    result = [bytearray(width) for _ in range(height)]
    for rows, (ox, oy) in (base, front):
        for j, row in enumerate(rows, y-oy):
            for i, pixel in enumerate(row, x-ox):
                if pixel:
                    result[j][i] = pixel
    return result, (x, y)


def player_frame(name):
    anim, first = FRAMES[name[4]]
    result = anim + first + name[5]
    if len(name) == 8:
        other, second = FRAMES[name[6]]
        if other != anim:
            raise ValueError(f"{name}: mirrored frame crosses animations")
        result += second + name[7]
    return result


def catalog(lumps):
    """Names in the ROM's texture catalog, including slots without art."""
    table = next(l.read() for l in lumps if l.name == "TEXTURE1")
    count, = unpack_from("<I", table)
    return {table[o:o+8].rstrip(b"\0").decode("ascii")
            for o in (unpack_from("<I", table, 4+i*4)[0] for i in range(count))}


def gold_stripe(dx, dy):
    """Offsets from the portrait origin, shared by all three panels."""
    return (dx+dy) % 15 < 9


def sign_badge(face, menu):
    """Add the box's red 32X mark to the shared portrait."""
    # SRB2 fills the transparent gaps with prefoppositecolor.
    # M_DrawLoad draws the portrait over a 50-row zigzag panel.
    # The in-world sign has a smaller rectangular opening.
    left, top = (35, 49) if menu else (31, 44)
    rows = [bytearray(2*left) for _ in range(top+4)]
    for y, row in enumerate(face, top-44):
        rows[y][left-25:left-25+len(row)] = row
    # Lay out the lettering horizontally, then turn it counterclockwise
    # like the box spine, with the 3 at the bottom and the X at the top.
    mark = (
        "..######.. ..######.. ####...####",
        ".########. .########. .####.####.",
        ".......##. ##.....### ..#######..",
        "...#####.. ......###. ....###....",
        "...######. ....####.. ...#####...",
        ".......### ..####.... ..###.###..",
        "#########. ########## .###...###.",
        ".#######.. ########## ####...####",
    )
    # The half-scale save frame narrows to 70 full pixels between
    # its tips. Only 49 rows clear the bottom bevel. Clip each tooth.
    for y in range(0 if menu else top-37, top):
        inset = min(y % 7, 7-y % 7) if menu else 0
        for x in range(inset, len(rows[y])-inset):
            if not rows[y][x] and gold_stripe(x-left, y-top):
                rows[y][x] = 65
    # Keep the shadow down and to the right in screen coordinates.
    bottom = top-3
    for offset, color in ((1, 31), (0, 37)):
        for y, line in enumerate(mark):
            for x, dot in enumerate(line):
                if dot == "#":
                    rows[bottom-x+offset][left-30+y+offset] = color
    # Only the glove's gray ramp goes in front of the lettering and
    # its shadow. Leave the blue quills behind the 2.
    for y, row in enumerate(face, top-44):
        for x, pixel in enumerate(row[:4], left-25):
            if pixel in (1, 3, 6, 11, 16):
                rows[y][x] = pixel
    return rows


def sprites(lumps, files, palette, patches):
    # ASPECW2 sits among the sprites, but its catalog slot is unused.
    textures = {l.name for l in group(lumps, "T")} | catalog(lumps)
    for name, pair in patches.items():
        if name.startswith("PLAY"):
            rows, origin = patch(*pair)
            key = player_frame(name)
            files[f"Skins/32X/{key}.png"] = png(rows, palette, origin, transparent=True)
        elif name[:4] not in {"NULL", "EGG1", "EGG2"}:
            # Masked walls are also in the sprite namespace in the cartridge.
            if name in textures:
                continue
            rows, origin = patch(*pair)
            if name[:4] in BOSS_BASE:
                # The ROM draws a separate vehicle at exactly the pilot's
                # position. Each mirrored pair shares the first view's base.
                angle = name[5]
                suffix = angle if angle in "15" else angle+"A"+str(10-int(angle))
                base = patches[BOSS_BASE[name[:4]]+"A"+suffix]
                rows, origin = overlay(patch(*base), (rows, origin))
            if name[:4] in ENEMY_SPRITES:
                name = "X"+name[1:]
            wide = 2 if name[:4] in NARROW_SPRITES else 1
            if name[:4] in WORLD_SPRITES:
                name = WORLD_SPRITES[name[:4]] + name[4:]
            if name.startswith("IVSP") and ord(name[4]) > ord("Z"):
                name = "IVSP" + str(ord(name[4])-91) + "0"
            if name[:4] in SHARED_SPRITES:
                name = SHARED_SPRITES[name[:4]] + name[4:]
            files[f"Sprites/{name}.png"] = png(rows, palette, origin, True, wide=wide)
    face = next(l.read() for l in lumps if l.name == "STFACE")
    icon = [face[p:p+16] for p in range(16, 272, 16)]
    files["Skins/32X/XTRAA0.png"] = png(icon, palette, (0, 0), True, zoom=2)
    # Custom 128x128 SRB2-style Character Select portrait (1024x1024 master in assets/).
    portrait = Path(__file__).with_name("X32CHAR.png").read_bytes()
    files["Graphics/X32CHAR.png"] = portrait
    files["Skins/32X/XTRAB0.png"] = portrait
    # Extract 32X Sonic's transparent 16x16 face from the cartridge's rising
    # 1-up icon (TV1UC0), stripping its alternating scanline background, at
    # SRB2's stock LIFEA0 origin (8, 12) so it fits vanilla 1-up monitors.
    tv1c, _ = patch(*patches["TV1UC0"])
    scan = (tv1c[4][4], tv1c[5][4])
    life = [bytearray(0 if tv1c[4+y][4+x] == scan[y & 1] else tv1c[4+y][4+x] for x in range(16))
            for y in range(16)]
    files["Skins/32X/LIFEA0.png"] = png(life, palette, (8, 12), True)
    # The cartridge has no continues. SRB2 draws XTRA frame C for each one in
    # the special-stage tally and on the Continue screen, and falls back to
    # its own star without it. Use the life face, bottom-aligned like the
    # stock icons: v_video.c V_DrawContinueIcon draws it at its offsets.
    files["Skins/32X/XTRAC0.png"] = png(icon, palette, (8, 13), True)
    # Extract 32X Sonic's signpost portrait from the cartridge's finished
    # signpost (SIGND0) by stripping the frame shared with SIGNA0 and the
    # board's solid-row background, shifted by the 29-unit height of SRB2's
    # signpost overlay (p_enemy.c A_SignPlayer) to match stock SIGNA0.
    signd, sign_origin = patch(*patches["SIGND0"])
    signa, _ = patch(*patches["SIGNA0"])
    bg = [[y == 0 or y >= 49 or x <= 6 or x >= 69 for x in range(len(signd[0]))]
          for y in range(len(signd))]
    for y in range(1, 8):
        for x in range(7, 69):
            if signd[y][x] == signa[y][x]:
                bg[y][x] = True
    for y in range(8, 46):
        fill = signd[y][7]
        for x in range(7, 69):
            if signd[y][x] == fill:
                bg[y][x] = True
    for y in range(46, 49):
        for start, step in ((7, 1), (68, -1)):
            x = start
            while 7 <= x <= 68 and signd[y][x] == signa[y][x]:
                bg[y][x] = True
                x += step
    xs = [x for y in range(1, 49) for x in range(7, 69) if not bg[y][x] and signd[y][x]]
    ys = [y for y in range(1, 49) for x in range(7, 69) if not bg[y][x] and signd[y][x]]
    x0, x1, y0, y1 = min(xs), max(xs), min(ys), max(ys)
    sign_face = [bytearray(0 if bg[y][x] else signd[y][x] for x in range(x0, x1+1))
                 for y in range(y0, y1+1)]
    files["Skins/32X/SIGNA0.png"] = png(sign_badge(sign_face, True), palette, (35, 49), True)
    badge = sign_badge(sign_face, False)
    files["Skins/32X/SIGNB0.png"] = png(badge, palette, (31, 44), True)

    # Eggman's sign has clean top and bottom rails. Take the sides from
    # Sonic's sign where the mustache crosses them. Only the 64x38 window
    # uses the green translation ramp, with the inset shadow of SRB2's
    # SIGNM0 (the board shade for blue Sonic).
    blank = signa[:]
    for y in range(8, 46):
        if y == 8:
            panel = bytes([107])*64
        else:
            panel = bytes([105]) + bytes([103 if y == 9 else 101])*62 + bytes([105])
        blank[y] = signd[y][:6] + panel + signd[y][70:]
    files["Sprites/XIGNF0.png"] = png(blank, palette, sign_origin, True)

    # Restore the bare frame behind the old silhouette before placing
    # the entire vanilla portrait, including the projecting quills and chin.
    # The cartridge opening extends one pixel beyond the vanilla panel
    # on both sides and below it. Keep the badge origin at (38, 45).
    for y, row in enumerate(badge, y0):
        if 8 <= y <= 45:
            for x in range(6, 70):
                signd[y][x] = 65 if gold_stripe(x-38, y-45) else 74
        for x, pixel in enumerate(row, 7):
            if pixel:
                signd[y][x] = pixel
            elif not 8 <= y <= 45:
                signd[y][x] = signa[y][x]
    files["Sprites/XIGNE0.png"] = png(signd, palette, sign_origin, True)


def shared_sprites(files):
    """Complete each private copy of a shared sprite for SRB2's loader and
    return the frames the cartridge has, as a Lua table for separate.lua.

    SRB2 refuses a sprite with a gap in its frames or a frame missing some
    of its eight views (r_things.c CheckFrame). A gap gets a blank patch,
    which separate.lua never shows: on such a frame it leaves SRB2's own
    sprite in place, as the merged sprite did. A missing view repeats the
    cartridge's nearest view of the same frame.
    """
    views = {}
    for path in files:
        stem = path[8:-4]
        if path.startswith("Sprites/") and stem[:4] in SHARED_SPRITES.values():
            frames = views.setdefault(stem[:4], {})
            for frame, angle in zip(stem[4::2], stem[5::2]):
                frames.setdefault(frame, {})[int(angle)] = path
    blank = png([bytes(1)], bytes(768), (0, 0), True)
    entries = []
    for vanilla, private in sorted(SHARED_SPRITES.items()):
        frames = views[private]
        last = max(FRAME_CHARS.index(f) for f in frames)
        for frame in FRAME_CHARS[:last+1]:
            angles = frames.get(frame)
            if angles is None:
                files[f"Sprites/{private}{frame}0.png"] = blank
            elif 0 not in angles:
                for angle in range(1, 9):
                    if angle not in angles:
                        source = next(angles[a] for a in NEAREST_VIEW[angle] if a in angles)
                        files[f"Sprites/{private}{frame}{angle}.png"] = files[source]
        present = ",".join(f"[{FRAME_CHARS.index(f)}]=true" for f in sorted(frames, key=FRAME_CHARS.index))
        entries.append(f"{vanilla}={{\"{private}\",{{{present}}}}}")
    return "local shared = {\n" + ",\n".join(entries) + "\n}\n"


def bitmap(lookup, key):
    data = lookup[key].read()
    w, h, depth = unpack_from(">HHH", data)
    if depth != 3 or w*h+16 != len(data):
        raise ValueError(f"{key}: unexpected Jaguar bitmap")
    return [data[p:p+w] for p in range(16, len(data), w)]

# hud.lua draws these with the level-title font, but v0.2a has no glyph
# for them: the special-stage numbers, the digits in 32X Sonic's results
# line and the question mark. Without them it would mix in SRB2's font.
# Each glyph copies strokes of cartridge letters (source, x0, y0, x1, y1,
# x offset): A's diagonal and stem for 1 and 4, B's bars and bowls for 2,
# 3, 5 and the question mark, G's curve for 6 and the dot from !.
TITLE_GLYPHS = {
    "1": [("A", 4, 0, 12, 7, -4), ("A", 12, 0, 20, 20, -4)],
    "2": [("B", 0, 0, 20, 2, 0), ("B", 8, 2, 20, 8, 0), ("B", 6, 8, 20, 10, 0),
          ("B", 8, 8, 14, 10, -8), ("B", 0, 10, 8, 16, 0), ("B", 0, 16, 20, 20, 0)],
    "3": [("B", 0, 0, 20, 2, 0), ("B", 8, 2, 20, 8, 0), ("B", 6, 8, 20, 10, 0),
          ("B", 10, 10, 20, 16, 0), ("B", 0, 16, 20, 20, 0), ("B", 8, 16, 14, 18, -8)],
    "4": [("A", 0, 0, 20, 12, 0), ("A", 10, 12, 20, 20, 0)],
    "5": [("E", 0, 0, 20, 8, 0), ("B", 0, 8, 20, 10, 0), ("B", 10, 10, 20, 16, 0),
          ("B", 0, 16, 20, 20, 0), ("B", 8, 16, 14, 18, -8)],
    "6": [("G", 0, 0, 20, 4, 0), ("G", 0, 4, 12, 8, 0), ("G", 0, 8, 6, 20, 0),
          ("B", 6, 8, 20, 12, 0), ("G", 6, 12, 20, 20, 0)],
    "?": [("B", 0, 0, 20, 2, 0), ("B", 8, 2, 20, 8, 0), ("B", 6, 8, 20, 10, 0),
          ("!", 0, 6, 8, 16, 5)],
}
TITLE_SHADOW = 26
# The drop shadow falls below and to the right of the letter face.
SHADOW_STEPS = ((0, 1), (1, 1), (1, 2), (2, 2))


def title_glyph(font, pieces, height=20):
    """Join strokes of cap-height glyphs and recast the shadow at the seams.

    Shorter glyphs sit on the same baseline. A copied shadow pixel keeps the
    artist's choice when everything that casts it was copied with it.
    """
    width = 20
    value = [[0]*width for _ in range(height)]
    owner = [[None]*width for _ in range(height)]
    whole = [[False]*width for _ in range(height)]
    for n, (char, x0, y0, x1, y1, dx) in enumerate(pieces):
        src = font[char]
        dy = height - len(src)
        for y in range(y0, y1):
            for x in range(x0, x1):
                tx, ty = x+dx, y+dy
                if 0 <= tx < width and 0 <= ty < height:
                    value[ty][tx], owner[ty][tx] = src[y][x], n
                    whole[ty][tx] = x-2 >= x0 and y-2 >= y0
    rows = [bytearray(width) for _ in range(height)]
    for y in range(height):
        for x in range(width):
            v = value[y][x]
            if (v and v != TITLE_SHADOW) or whole[y][x]:
                rows[y][x] = v
                continue
            casters = {owner[y-dy][x-dx] for dx, dy in SHADOW_STEPS
                       if y >= dy and x >= dx and value[y-dy][x-dx] not in (0, TITLE_SHADOW)}
            # A seam can expose an edge the original letter never had.
            if casters and (v or casters != {owner[y][x]}):
                rows[y][x] = TITLE_SHADOW
    while not any(row[width-1] for row in rows):
        width -= 1
    return [bytes(row[:width]) for row in rows]


# Private names for the cartridge's interface graphics. Under SRB2's names
# they would replace SRB2's HUD, title cards, results and menus everywhere.
# hud.lua draws them on the converted maps in place of SRB2's own.
HUD_GRAPHICS = {
    "STTSCORE": "X32SCORE", "STTTIME": "X32TIME", "STTRINGS": "X32RINGS", "STTRRING": "X32RRING",
    "STTCOLON": "X32COLON", "STTPERIO": "X32PERIO", "STTMINUS": "X32MINUS", "STLIVEX": "X32LIVEX",
    "NRNG1": "X32NRNG1", "NSSHUD": "X32SSHUD", "NBRACKET": "X32BRACK",
    "YB_SCORE": "X32YBSCO", "YB_RING": "X32YBRIN", "YB_TIME": "X32YBTIM", "YB_TOTAL": "X32YBTOT",
    "YB_PERFE": "X32YBPER", "LTACTBLU": "X32ACTBL", "LTACTRED": "X32ACTRD",
    "LTZIGZAG": "X32ZIGBL", "LTZIGRED": "X32ZIGRD", "LTZZTEXT": "X32ZZBL", "LTZZWARN": "X32ZZRD",
    **{f"STTNUM{i}": f"X32NUM{i}" for i in range(10)},
    **{f"TTL{i:02}": f"X32TTL{i:02}" for i in range(10)},
    **{f"CHAOS{i}": f"X32CHAO{i}" for i in range(1, 8)},
    **{f"NARROW{i}": f"X32ARRO{i}" for i in range(1, 10)},
    **{f"LTFNT{i:03}": f"X32F{i:03}" for i in range(22, 127)},
}


def interface(lookup, files, palette, slots):
    def graphic(key):
        return bitmap(lookup, key)

    for key in ("STTSCORE STTTIME STTRINGS STTRRING STTCOLON STTPERIO STLIVEX STTMINUS "
                "TTL01 TTL02 TTL03 NRNG1 NSSHUD").split() + [f"STTNUM{i}" for i in range(10)]:
        files[f"Graphics/{key}.png"] = png(graphic(key), palette, transparent=True)
    for i in range(1, 8):
        key = f"CHAOS{i}"
        files[f"Graphics/{key}.png"] = png(graphic(key), palette, (3, 3), True)
    # SRB2 positions patches by a stored origin. The 32X draws the
    # same bitmaps with an explicit offset at each call site.
    for key, origin in {
        "SLIDGAME": (85, 12), "SLIDOVER": (0, 12),
        "YB_SCORE": (45, 0), "YB_RING": (84, 0), "YB_TIME": (84, 0),
        "YB_TOTAL": (63, 0), "YB_PERFE": (109, 0),
        "LTACTBLU": (25, 20), "LTACTRED": (25, 20),
    }.items():
        files[f"Graphics/{key}.png"] = png(graphic(key), palette, origin, True)
    font = {}
    for key in lookup:
        if key.startswith("LTFNT") and lookup[key].read():
            font[chr(int(key[5:]))] = rows = graphic(key)
            files[f"Graphics/{key}.png"] = png(rows, palette, (0, len(rows)-20), True)
    for char, pieces in TITLE_GLYPHS.items():
        if char in font:
            raise ValueError(f"title font already has {char!r}")
        files[f"Graphics/LTFNT{ord(char):03}.png"] = png(title_glyph(font, pieces), palette, (0, 0), True)
    # Tile the short scrolling strips to at least one full screen.
    for src, dest in (("CHEVBLUE", "LTZIGZAG"), ("CHEVRED", "LTZIGRED")):
        rows = [bytes(16)+row for row in graphic(src)]
        files[f"Graphics/{dest}.png"] = png(rows*10, palette, transparent=True)
    for key in ("LTZZTEXT", "LTZZWARN"):
        rows = graphic(key)
        files[f"Graphics/{key}.png"] = png(rows*((319//len(rows))+1), palette, transparent=True)

    # ST_Drawer assembles one bracket from four strips. SRB2 asks for
    # eight arrow frames, the console cycles through four at a time.
    bracket = [bytearray(32) for _ in range(32)]
    for side, x, y in (("T", 2, 0), ("L", 0, 3), ("R", 28, 3), ("B", 2, 29)):
        for j, row in enumerate(graphic("NBRACK"+side), y):
            bracket[j][x:x+len(row)] = row
    files["Graphics/NBRACKET.png"] = png(bracket, palette, transparent=True)
    for i in range(9):
        rows = graphic("NARROW"+str(9 if i == 8 else i%4+1))
        files[f"Graphics/NARROW{i+1}.png"] = png(rows, palette, transparent=True)

    for key in [k for k in files if k[9:-4] in HUD_GRAPHICS]:
        files[f"Graphics/{HUD_GRAPHICS[key[9:-4]]}.png"] = files.pop(key)

    # F_TitleScreenDrawer advances native title pictures on every draw,
    # including the wipe and interpolated frames before Lua's first HUD
    # tick. Cover that interval even at 360 fps. The last (clear) picture
    # stays behind the HUD, which reveals the landscape after 53 tics.
    black = png([bytes(1024)]*512, bytes(768), (352, 156))
    for i in range(1, 13):
        files[f"Graphics/X32IN{i:02}.png"] = black
    files["Graphics/X32IN13.png"] = png([bytes(1)], bytes(768), transparent=True)
    title = graphic("M_TITLE")
    files["Graphics/X32TITLE.png"] = png(title, palette, transparent=True)
    # The intro overlays TITLE on M_TITLE to cover the characters and
    # give the logo a solid orange ramp before palette cycling starts.
    files["Graphics/X32RING.png"] = png(graphic("TITLE"), palette, transparent=True)
    for prefix, count in (("M_HAND", 5), ("TAILWAG", 6), ("KFIST", 7),
                          ("SBLINK", 3), ("TBLINK", 2), ("KBLINK", 2)):
        for i in range(1, count+1):
            key = prefix + str(i)
            files[f"Graphics/{key}.png"] = png(graphic(key), palette, transparent=True)
    # Color 255 is a window onto the scrolling 32X scanline palette.
    colors = gradient(lookup["32XC1"].read())
    mask = [(x, y) for y, row in enumerate(title) for x, pixel in enumerate(row) if pixel == 255]
    x0, y0 = min(x for x, _ in mask), min(y for _, y in mask)
    logo = [bytearray(max(x for x, _ in mask)-x0+1) for _ in range(max(y for _, y in mask)-y0+1)]
    for x, y in mask:
        logo[y-y0][x-x0] = 1+y-y0
    # Mars_UpdateCopper starts the 24-line window at raster 143,
    # advancing two entries per title tick and wrapping at 128.
    offset = 16+y0-143
    for i in range(64):
        ramp = b"".join(colors[offset+i*2:offset+i*2+len(logo)])
        files[f"Graphics/X32C{i}.png"] = png(logo, palette[:3]+ramp+palette[3+len(ramp):],
                                               (-x0, -y0), True)
    for name, slot in slots.items():
        key = "LVLSEL" + name[-2:]
        if key in lookup:
            rows = graphic(key)
            thumb = [bytes(rows[y*72//100][x*96//160] for x in range(160)) for y in range(100)]
            files[f"Graphics/MAP{slot}P.png"] = png(thumb, palette)
