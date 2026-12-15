"""Build SRB2 TEXTURES definitions from the cartridge's vertical scroll rates."""
from functools import lru_cache
from pathlib import Path
import re
from statistics import median
from struct import iter_unpack, pack

from .art import sky, sky_layers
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


def _indices(palette):
    # The cartridge cycles white, pale pink and the transparent key between
    # slots 0, 252 and 255. Undo that permutation for SRB2's native patches.
    colors = list(iter_unpack("BBB", palette))
    colors[0], colors[252], colors[255] = colors[252], colors[255], colors[0]

    @lru_cache(None)
    def nearest(rgb):
        if rgb is None:
            return 255
        return min(range(255), key=lambda i: sum((v-c)**2 for v, c in zip(colors[i], rgb)))
    return nearest


def _layers(files, name, layers, nearest, low, high):
    patches = []
    for layer, (rate, top, rgb) in enumerate(layers):
        step = 1 << (16-rate)
        rows = [bytes(map(nearest, row)) for row in rgb]
        # Clamp the gradient above the scene, and all planes below it.
        # Include enough padding for both ends of the camera's range.
        if layer == 0:
            pad = max(0, top+high//step)
            rows = [rows[0]]*pad + rows
            top -= pad
        rows += [rows[-1]]*max(0, 1024-top-low//step-len(rows))
        for start in range(0, len(rows), 254):
            part = rows[start:start+254]
            if all(row == b'\xff'*1024 for row in part):
                continue
            key = f"X{name[3:]}L{layer}{start//254}"
            files[f"Patches/{key}"] = _patch(part)
            patches.append((key, top+start, step))
    return patches


def build_skies(lookup, palette, files, stages, info, slots):
    files.update(shaders(lookup))
    # Stages sharing the same art and offsets also share the composites.
    groups = {}
    for name in slots:
        fields = info[name]
        key = fields["sky"].upper(), int(fields["skyoffsety"])
        groups.setdefault(key, []).append(name)

    nearest = _indices(palette)
    textures, plans = [], []
    next_id = 32000
    for (name, _), maps in groups.items():
        fields = info[maps[0]]
        md = lookup.get(name+"MD")
        if not md or not any(md.read()[16:20]):
            files[f"Textures/SKY{sky_id(maps[0], fields)}.png"] = sky(lookup, name, palette, fields)
            continue
        outdoor = {m: [s for s in records(stages[m], "SECTORS", "<hh5Bx") if s[3] == 255]
                   for m in maps}
        spans = [s for sectors in outdoor.values() for s in sectors]
        low, high = min(s[0] for s in spans), max(s[1] for s in spans)
        layers = sky_layers(lookup, name, palette, fields)
        patches = _layers(files, name, layers, nearest, low, high)
        step = min(p[2] for p in patches)
        first, last = low//step, high//step

        def texture(number, z):
            body = " ".join(f"Patch {key}, 0, {y+z//div}" for key, y, div in patches)
            textures.append(f"Texture SKY{number}, 1024, 1024 {{ {body} }}")

        # Store just the offsets. SRB2 builds the full textures on demand.
        for band in range(first, last+1):
            texture(next_id+band-first, band*step)
        defaults = set()
        for m, sectors in outdoor.items():
            number = sky_id(m, info[m])
            if number not in defaults:
                defaults.add(number)
                texture(number, int(median(s[0] for s in sectors))+81 if sectors else 0)
            if sectors:
                plans.append(f"MAP{slots[m]}={{{number},{next_id},{step},{first},{last}}}")
        next_id += last-first+1

    files["TEXTURES"] = ("\n".join(textures)+"\n").encode()
    data = "local skies = {\n    " + ",\n    ".join(plans) + "\n}\n"
    files["Lua/skies.lua"] = data.encode() + Path(__file__).with_suffix(".lua").read_bytes()
