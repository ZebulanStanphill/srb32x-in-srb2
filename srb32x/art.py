"""Decode paletted column graphics, split Jaguar patches and MD tile planes."""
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


def sky(lumps, name, palette, info):
    """Flatten Genesis layers at their initial position, retaining tile flips."""
    def decode(suffix):
        raw = lumps[name+suffix].read()
        return decompress(raw[2:], int.from_bytes(raw[:2], "big"))

    rows = [bytearray([int(info["skytopcolor"]) if y < 128 else int(info["skybottomcolor"])])
            * 1024 for y in range(256)]
    if name+"MD" in lumps:
        tiles = decode("TIL")
        colors = [tuple(((word >> shift) & 7)*255//7 for shift in (1, 5, 9))
                  for word, in iter_unpack(">H", lumps[name+"P1"].read())]
        # Reserve a region of this PNG palette for both Genesis palettes.
        palette = palette[:300] + bytes(v for c in colors for v in c) + palette[396:]
        md = lumps[name+"MD"].read()
        rows = [bytearray([100]) * 1024 for _ in range(256)]
        for layer, offset in [("B", 4), ("A", 8)]:
            plane = decode(layer)
            base, = unpack_from(">H", md, offset)
            if len(plane) > 8192:
                # Wide skies are stored as four consecutive 32x64 panels.
                plane = b"".join(plane[p+r:p+r+64] for r in range(0, 4096, 64)
                                 for p in range(0, len(plane), 4096))
            width = 128 if len(plane) > 8192 else 64
            height = len(plane)//(2*width)
            for y, row in enumerate(rows):
                sy = (y + base - {"SKY1": 32, "SKY21": 144}.get(name, 96)) % (height*8)
                for tx in range(128):
                    attr, = unpack_from(">H", plane, 2*((sy//8)*width + tx%width))
                    tile = (attr & 2047) - 84
                    line = 7 - sy%8 if attr & 4096 else sy%8
                    pos = 32*tile + 4*line
                    for j in range(8):
                        k = 7-j if attr & 2048 else j
                        pixel = (tiles[pos+k//2] >> (4 if k%2 == 0 else 0)) & 15
                        if pixel:
                            row[tx*8+j] = 100 + ((attr >> 9) & 16) + pixel
    else:
        # Column bitmap with a 1024-entry count, top, offset directory.
        raw = lumps[name].read()
        for x in range(1024):
            count, top, pos = unpack_from(">BBH", raw, 4*x)
            for i in range(count):
                rows[128+top-count//2+i][x] = raw[4096+pos+i]
    return png(rows, palette)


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
