"""Decode paletted column graphics, split Jaguar patches and MD tile planes."""
from functools import lru_cache
from math import isqrt
from struct import pack, unpack_from, iter_unpack
import zlib

from .source import group, decompress


def chunk(kind, data):
    return pack(">I", len(data)) + kind + data + pack(">I", zlib.crc32(kind + data))


def png(rows, palette, origin=None, transparent=False, zoom=1, wide=1):
    width, height = len(rows[0]), len(rows)
    if len(palette) != 768 or any(len(row) != width for row in rows):
        raise ValueError("bad PNG dimensions or palette")
    result = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", pack(
        ">IIBBBBB", width*zoom*wide, height*zoom, 8, 3, 0, 0, 0))
    if origin is not None:
        x, y = origin
        result += chunk(b"grAb", pack(">ii", x*zoom*wide, y*zoom))
    result += chunk(b"PLTE", palette)
    if transparent:
        result += chunk(b"tRNS", b"\0")
    raw = bytearray()
    for row in rows:
        expanded = bytearray(width*zoom*wide)
        for i in range(zoom*wide):
            expanded[i::zoom*wide] = row
        raw += (b"\0" + expanded) * zoom
    return result + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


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


def materials(lumps, files, palette, patches):
    walls, flats = {0: b"-"}, {255: b"F_SKY1"}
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
        if i:
            walls[i] = key.encode()
    for i, lump in enumerate(group(lumps, "F")):
        data = lump.read()
        w = isqrt(len(data))
        if w*w != len(data) or not w:
            raise ValueError(f"{lump.name}: expected square flat")
        if lump.name == "F_SKY1":
            flats[i] = b"F_SKY1"
            continue
        key = f"XF{i:03}"
        rows = [data[p:p+w] for p in range(0, len(data), w)]
        files[f"Flats/{key}.png"] = png(rows, palette, zoom=2)
        flats[i] = key.encode()
    # Adjacent source frames remain adjacent within each PK3 namespace.
    files["ANIMDEFS"] = b"""flat XF009 range XF016 tics 4
flat XF018 range XF021 tics 4
flat XF022 range XF029 tics 4
flat XF087 range XF088 tics 4
texture XW019 range XW022 tics 4
texture XW091 range XW094 tics 4
texture XW128 range XW130 tics 4
"""
    return walls, flats


def gradient(data):
    """Expand the cartridge's scanline color table, including its hold times."""
    result = []
    for i in range(data[7]):
        r, g, b, dr, dg, db, steps, hold = unpack_from(">BBBhhhBB", data, 9+11*i)
        for step in range(steps+1):
            color = bytes((((v*256 + step*d) >> 11) & 31)*255//31
                          for v, d in ((r, dr), (g, dg), (b, db)))
            result.extend([color]*(hold+1))
    # The last BGR555 entry fills the unused tail of the scanline table.
    tail, = unpack_from(">H", data, 9+11*data[7])
    color = bytes(((tail >> shift) & 31)*255//31 for shift in (0, 5, 10))
    result.extend([color]*((data[2]+1)*4-len(result)))
    return result


# Thresholds in texture space keep the pattern fixed to the sky as it pans.
BAYER = (
    (0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5),
)


@lru_cache(maxsize=512)
def sky_mix(target, palette):
    """Approximate a copper scanline with a low-contrast pair of game colors."""
    def distance(color):
        return sum((v-t)**2 for v, t in zip(color, target))

    near = sorted(palette, key=distance)[:12]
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
            score = error + 0.07*length*n*(16-n)/256
            if score < best:
                best, a, b, count = score, first, second, n
    if a > b:
        return b, a, 16-count
    return a, b, count


def sky(lumps, name, palette, info, eye_z=0):
    """Composite the copper gradient, Genesis planes and 32X column art."""
    def decode(suffix):
        raw = lumps[name+suffix].read()
        return decompress(raw[2:], int.from_bytes(raw[:2], "big"))

    colors = [palette[i:i+3] for i in range(0, 768, 3)]
    # R_SetupFrame moves the title horizon up 27 lines in its 180-line
    # viewport. SRB2 anchors the horizon at the middle of the texture.
    horizon = 90 - (27 if info["mapnumber"] == "30" else 0)
    # Leave room for pitch. A 256-line panorama wraps its bottom back
    # into the top of the screen even at a 22.5 degree upward aim.
    height = 1024
    origin = height//2 - horizon + int(info["skyoffsety"])
    h40 = False
    top, bottom = int(info["skytopcolor"]), int(info["skybottomcolor"])
    # Only the end of each bitmap column switches to the lower fill.
    backdrop = [colors[top]]*height
    rows = [[None]*1024 for _ in range(height)]
    if name+"MD" in lumps:
        md = lumps[name+"MD"].read()
        h40 = bool(md[2] & 0x81)
        copper = lumps[name+"C1"].read()
        ramp = gradient(copper)
        base, = unpack_from(">H", copper, 4)
        base -= eye_z >> (16-copper[6])
        for y in range(height):
            backdrop[y] = ramp[max(0, min(len(ramp)-1, y+base-origin))]
        tiles = decode("TIL")
        md_colors = [bytes(((word >> shift) & 7)*255//7 for shift in (1, 5, 9))
                     for word, in iter_unpack(">H", lumps[name+"P1"].read())]
        for i, layer in enumerate(("B", "A")):
            plane = decode(layer)
            start, lower = unpack_from(">HH", md, 4+4*i)
            start -= eye_z >> (16-md[16+2*i])
            lower -= eye_z >> (16-md[17+2*i])
            split, = unpack_from(">H", md, 12+2*i)
            # VDP register 16 encodes the plane width. The wide GFZ
            # foreground is streamed as four consecutive 32x64 panels.
            width = 32 << (md[3] & 3)
            if len(plane) > 8192:
                plane = b"".join(plane[p+r:p+r+64] for r in range(0, 4096, 64)
                                 for p in range(0, len(plane), 4096))
                width = 128
            plane_height = len(plane)//(2*width)*8
            for y, row in enumerate(rows):
                base = lower if y+start-origin >= split else start
                sy = y+base-origin
                if sy < 0:
                    continue
                if sy >= plane_height:
                    # Extend the bottom edge instead of repeating clouds.
                    rows[y] = rows[y-1].copy()
                    continue
                for tx in range(128):
                    attr, = unpack_from(">H", plane, 2*((sy//8)*width + tx%width))
                    tile = (attr & 2047) - 84
                    line = 7 - sy%8 if attr & 4096 else sy%8
                    pos = 32*tile + 4*line
                    for j in range(8):
                        k = 7-j if attr & 2048 else j
                        pixel = (tiles[pos+k//2] >> (4 if k%2 == 0 else 0)) & 15
                        if pixel:
                            row[tx*8+j] = md_colors[((attr >> 9) & 16)+pixel]
    if name in lumps:
        # Bitmap top offsets are measured from the viewport, not its
        # midpoint. Transparent scanlines above it reveal the MD layers.
        raw = lumps[name].read()
        origin += int(info.get("skybitmapoffsety", 0))
        origin += eye_z >> (16-int(info.get("skybitmapscrollrate", 0)))
        for x in range(1024):
            count, y, pos = unpack_from(">BBH", raw, 4*x)
            start = origin + y
            for i in range(max(0, start), min(height, start+count)):
                pixel = raw[4096+pos+i-start]
                if pixel:
                    rows[i][x] = colors[pixel]
            for i in range(max(0, start+count), height):
                rows[i][x] = colors[bottom]
    # The 32X scroll starts at the left edge, whereas SRB2 samples
    # column -angle at screen center. H32 shows 256 pixels of 1024.
    # H40 shows 320 of 1280, scrolling five 256-pixel repeats per turn.
    columns = [((x + 128) * 5 // 4 if h40 else x + 128) % 1024 for x in range(1024)]
    # SRB2 quantizes even RGB skies to its game palette. Techno Hill
    # loses most of its sunset and night gradients. Dither just those
    # exposed scanlines, keeping clouds, silhouettes and other skies intact.
    # Index zero in PLAYPALS is the cartridge transparency key.
    available = tuple(colors[1:]) if name in ("SKY21", "SKY22") else None
    raw = bytearray()
    for y, row in enumerate(rows):
        if available:
            a, b, n = sky_mix(backdrop[y], available)
            pattern = [b if threshold < n else a for threshold in BAYER[y % 4]]
        else:
            pattern = [backdrop[y]]*4
        raw.append(0)
        raw.extend(b"".join(row[x] or pattern[i % 4] for i, x in enumerate(columns)))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", pack(">IIBBBBB", 1024, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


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
BOSS_BASE = {"EGGM": "EGG1", "EGGN": "EGG2"}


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


def sprites(lumps, files, palette, patches):
    textures = {l.name for l in group(lumps, "T")}
    for name, pair in patches.items():
        if name.startswith("PLAY"):
            rows, origin = patch(*pair)
            key = player_frame(name)
            files[f"Skins/32X/{key}.png"] = png(rows, palette, origin, transparent=True)
            if key == "STNDA5":
                files["Graphics/X32CHAR.png"] = png(rows, palette, transparent=True, zoom=2)
        elif name[:4] not in {"FRET", "MBWN", "NULL", "EGG1", "EGG2", "GFZC"}:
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
            wide = 2 if name[:4] in {"THZP", "THZT", "FWR1", "FWR2", "FWR3", "FWR4",
                                       "FWR5", "FWR6", "FL01", "FL02", "FL03", "FL12",
                                       "ELEM", "MAGN", "FORC", "ARMA", "WIND", "JETF", "DUST"} else 1
            if name.startswith("IVSP") and ord(name[4]) > ord("Z"):
                name = "IVSP" + str(ord(name[4])-91) + "0"
            files[f"Sprites/{name}.png"] = png(rows, palette, origin, True, wide=wide)
    face = next(l.read() for l in lumps if l.name == "STFACE")
    icon = [face[p:p+16] for p in range(16, 272, 16)]
    files["Skins/32X/XTRAA0.png"] = png(icon, palette, (0, 0), True)
    files["Skins/32X/XTRAB0.png"] = files["Graphics/X32CHAR.png"]
    files["Skins/32X/LIFEA0.png"] = png(icon, palette, (8, 8), True)
    files["Skins/32X/SIGNA0.png"] = png(icon, palette, (8, 8), True, zoom=2)


def interface(lookup, files, palette, slots):
    def graphic(key):
        data = lookup[key].read()
        w, h, depth = unpack_from(">HHH", data)
        if depth != 3 or w*h+16 != len(data):
            raise ValueError(f"{key}: unexpected Jaguar bitmap")
        return [data[p:p+w] for p in range(16, len(data), w)]

    for key in ("STTSCORE STTTIME STTRINGS STTRRING STTCOLON STTPERIO STLIVEX "
                "TTL01 TTL02 TTL03 NRNG1 NSSHUD").split() + [f"STTNUM{i}" for i in range(10)]:
        files[f"Graphics/{key}.png"] = png(graphic(key), palette, transparent=True)
    for i in range(1, 8):
        key = f"CHAOS{i}"
        files[f"Graphics/{key}.png"] = png(graphic(key), palette, (3, 3), True)
    files["Graphics/X32TITLE.png"] = png(graphic("M_TITLE"), palette, transparent=True)
    for name, slot in slots.items():
        key = "LVLSEL" + name[-2:]
        if key in lookup:
            rows = graphic(key)
            thumb = [bytes(rows[y*72//100][x*96//160] for x in range(160)) for y in range(100)]
            files[f"Graphics/MAP{slot}P.png"] = png(thumb, palette)
