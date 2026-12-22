"""Build SRB2 TEXTURES definitions from the cartridge's vertical scroll rates."""
from functools import lru_cache
from pathlib import Path
import re
from statistics import median
from struct import iter_unpack, pack

from .art import castle_tiles, sky_layers, sky_rows, sky_tiles
from .geometry import records
from .sky_colors import shaders


def sky_id(name, fields):
    # The title and special stages reuse layers at different elevations.
    if name == "MAP30" or int(fields["mapnumber"]) >= 60:
        return 3200 + int(fields["mapnumber"])
    return 3200 + int(fields["sky"][3:])


def _patch(rows):
    """Native Doom posts let SRB2 cache a shared patch after its first use."""
    width, height = len(rows[0]), len(rows)
    assert height <= 254
    pixels = bytearray()
    offsets = {}
    directory = bytearray(pack("<HHhh", width, height, 0, 0))
    for col in zip(*rows):
        if col not in offsets:
            offsets[col] = 8 + width*4 + len(pixels)
            for run in re.finditer(b"[^\xff]+", bytes(col)):
                pixels.extend((run.start(), len(run[0]), 0))
                pixels.extend(run[0])
                pixels.append(0)
            pixels.append(255)
        directory.extend(pack("<I", offsets[col]))
    return bytes(directory + pixels)


def _indices(palette, overrides=None):
    # The cartridge cycles white, pale pink and the transparent key between
    # slots 0, 252 and 255. Undo that permutation for SRB2's native patches.
    colors = list(iter_unpack("BBB", palette))
    colors[0], colors[252], colors[255] = colors[252], colors[255], colors[0]

    @lru_cache(None)
    def nearest(rgb):
        if rgb is None:
            return 255
        if overrides and rgb in overrides:
            return overrides[rgb]
        return min(range(255), key=lambda i: sum((v-c)**2 for v, c in zip(colors[i], rgb)))
    return nearest


def _fixed_texture(files, cache, number, rows):
    """Give both renderers native posts, avoiding an in-game PNG conversion."""
    # Align the strips to the artwork, independent of the horizon. The
    # title and Greenflower share 160 rows before their water colors differ.
    first = next((y for y, row in enumerate(rows) if row != rows[0]), len(rows))
    parts = []
    for start, end in ((0, first), (first, len(rows))):
        for y in range(start, end, 160):
            data = _patch(rows[y:min(y+160, end)])
            key = cache.setdefault(data, f"XFIX{len(cache)}")
            files[f"Patches/{key}"] = data
            parts.append(f"Patch {key}, 0, {y}")
    return f"Texture SKY{number}, 1024, 1024 {{ {' '.join(parts)} }}"


def _trim_layers(planes, heights):
    """Remove rows that are behind opaque foreground at every camera height."""
    # The planes are padded through the bottom of the texture. Walk from
    # front to back, keeping the first fully covered row at each height.
    covered = [1024] * len(heights)
    for top, step, rows in reversed(planes):
        offsets = [top + z//step for z in heights]
        end = max(edge-y for edge, y in zip(covered, offsets))
        opaque = len(rows)
        while opaque and 255 not in rows[opaque-1]:
            opaque -= 1
        for i, y in enumerate(offsets):
            covered[i] = min(covered[i], y+opaque)
        del rows[max(0, end):]


# p_tick.c P_Weather brightens the copper gradient for four ticks of
# each strike: distant 9, 19, 9, 0 and close 15, 31, 15, 0 (of 31). A
# close strike also turns off shadow mode for its first three ticks.
FLASHES = ((9, None), (19, None), (15, False), (31, False))


def _layers(files, name, layers, nearest, heights, seen, tiles=None):
    planes = []
    for layer, (rate, top, rgb) in enumerate(layers):
        step = 1 << (16-rate)
        encode = tiles.__getitem__ if layer and tiles else nearest
        rows = [bytes(map(encode, row)) for row in rgb]
        # Clamp the gradient above the scene, and all planes below it.
        # Include enough padding for both ends of the camera's range.
        if layer == 0:
            pad = max(0, top+max(heights)//step)
            rows = [rows[0]]*pad + rows
            top -= pad
        rows += [rows[-1]]*max(0, 1024-top-min(heights)//step-len(rows))
        planes.append((top, step, rows))

    _trim_layers(planes, heights)
    # Both renderers wrap narrower skies at their native width. Only
    # shorten a turn when every layer repeats exactly, including holes.
    width = 512 if all(row[:512] == row[512:] for _, _, rows in planes for row in rows) else 1024
    patches = []
    for layer, (top, step, rows) in enumerate(planes):
        for start in range(0, len(rows), 254):
            part = rows[start:start+254]
            if all(row == b'\xff'*1024 for row in part):
                continue
            # Lightning variants share each unchanged layer.
            data = _patch([row[:width] for row in part])
            key = seen.get(data)
            if not key:
                key = f"X{name}L{layer}{start//254}"
                seen[data] = key
                files[f"Patches/{key}"] = data
            patches.append((key, top+start, step))
    return width, patches


def build_skies(lookup, palette, files, stages, info, slots, *, palette_sky=True):
    files.update(shaders(lookup, palette_sky=palette_sky))
    # Stages sharing the same art and offsets also share the composites.
    groups = {}
    for name in slots:
        fields = info[name]
        key = fields["sky"].upper(), int(fields["skyoffsety"])
        groups.setdefault(key, []).append(name)

    nearest = _indices(palette)
    textures, plans = [], []
    fixed = {}
    next_id = 32000
    for (name, _), maps in groups.items():
        fields = info[maps[0]]
        overrides = sky_tiles(lookup, name)
        encode = _indices(palette, overrides) if overrides else nearest

        md = lookup.get(name+"MD")
        if not md or not any(md.read()[16:20]):
            rows = [bytes(map(encode, row)) for row in sky_rows(lookup, name, palette, fields)]
            textures.append(_fixed_texture(files, fixed, sky_id(maps[0], fields), rows))
            continue
        outdoor = {m: [s for s in records(stages[m], "SECTORS", "<hh5Bx") if s[3] == 255]
                   for m in maps}
        spans = [s for sectors in outdoor.values() for s in sectors]
        low, high = min(s[0] for s in spans), max(s[1] for s in spans)
        layers = list(sky_layers(lookup, name, palette, fields))
        step = min(1 << (16-rate) for rate, _, _ in layers)
        first, last = low//step, high//step
        defaults = {}
        for m, sectors in outdoor.items():
            z = int(median(s[0] for s in sectors))+81 if sectors else 0
            defaults.setdefault(sky_id(m, info[m]), z)
        heights = [band*step for band in range(first, last+1)]
        seen = {}

        def compose(suffix, layers, shadow=None):
            tiles = None
            if name == "SKY4":
                tiles = castle_tiles(lookup, shadow is not False)
                tiles[None] = 255
            return _layers(files, name[3:]+suffix, layers, encode,
                           heights+list(defaults.values()), seen, tiles)

        width, patches = compose("", layers)

        def texture(number, z, patches):
            body = " ".join(f"Patch {key}, 0, {y+z//div}" for key, y, div in patches)
            textures.append(f"Texture SKY{number}, {width}, 1024 {{ {body} }}")

        # Store just the offsets. SRB2 builds the full textures on demand.
        for i, z in enumerate(heights):
            texture(next_id+i, z, patches)
        for number, z in defaults.items():
            texture(number, z, patches)
        bands = last-first+1
        flash = ""
        if any(info[m].get("weather") == "1" for m in maps):
            flash = f",{next_id+bands}"
            for v, (brightness, shadow) in enumerate(FLASHES, 1):
                variant = sky_layers(lookup, name, palette, fields, brightness, shadow)
                _, lit = compose(f"F{v}", variant, shadow)
                for i, z in enumerate(heights):
                    texture(next_id+v*bands+i, z, lit)
        for m, sectors in outdoor.items():
            number = sky_id(m, info[m])
            if sectors:
                extra = flash if info[m].get("weather") == "1" else ""
                plans.append(f"MAP{slots[m]}={{{number},{next_id},{step},{first},{last}{extra}}}")
        next_id += bands*(1+len(FLASHES) if flash else 1)

    files["TEXTURES"] = ("\n".join(textures)+"\n").encode()
    data = "local skies = {\n    " + ",\n    ".join(plans) + "\n}\n"
    files["Lua/skies.lua"] = data.encode() + Path(__file__).with_suffix(".lua").read_bytes()
