"""Expand the compact map records into a classic SRB2 binary PWAD."""
import math
from struct import iter_unpack, pack, pack_into, unpack_from, calcsize

from . import nodes
from .art import CLEAR_WALL

# 32X stores some SRB2 executor and scroller numbers in a single byte.
LINE_TYPES = {
    0: 0, 9: 9, 48: 500, 53: 53, 54: 54, 55: 55, 60: 60, 61: 61, 62: 62,
    # The 32X overhang retains the receiving sector's light. P_SpawnSpecials
    # treats 170 exactly as 100 and never reads the SF_CRUMBLE it gives 178
    # and 179, so those only bob in water like 160 (p_spec.c:1741-1809).
    100: 101, 101: 0, 105: 105, 120: 120, 160: 160, 170: 101,
    178: 160, 179: 160, 190: 190, 200: 200, 215: 443, 218: 403, 219: 404, 220: 405,
    221: 443, 222: 407, 230: 300, 231: 301, 232: 302, 249: 0, 250: 510, 251: 510,
    254: 0,  # Slide collision handled by world.lua, not an SRB2 bustable FOF.
}
# The v0.2a maps retain the low byte of some PC actions that the cartridge
# never executes. Restrict these exceptions to the maps we matched. In
# particular, THZ2's 140 came from 908 (wall alpha), not a solid platform.
# See FEATURES.md for the original actions and the map comparison.
INACTIVE_LINES = {
    "X5": {1, 20, 22, 32, 34, 140, 158, 226, 227},
    "X7": {252},
}
# P_PlayerInSpecialSector in p_spec.c handles only 1, 2, 4, 6, 64 and 80.
# Its 6 kills on floor contact without SRB2's camera tilt. The cartridge
# ignores 7 and 13, which SRB2 reads as a death pit and a ramp sector.
# Special Stage 6 surrounds most of its spheres with a type 7 floor.
# A tag no sector uses, for the idle thinkers below.
IDLE_TAG = 32767
# Tags for 3D floors that need a wall texture per target (fof_sides).
FOF_TAG = 32000
FOF_LINES = {100, 105, 120, 160, 170, 178, 179, 190}
AMBUSH = 8
FLOATING_ITEMS = {300, 312, 1706}  # ring, token, blue sphere
HORIZONTAL_SPRINGS = {558, 559}
# The thing flags the cartridge reads (its p_mobj.c:681-699, p_setup.c:376-379):
# Ambush on the Robohood and the Egg Guard, which also takes Extra and
# Special as its facing, and Ambush and Special on mace and chain points.
# SRB2's binary loader reads flags on many other types, such as the extra
# 22.5 degree turn Ambush gives a diagonal spring (SRB2 p_setup.c:6703-6706,
# p_mobj.c:13352-13356), so clear the flags on every other type.
THING_FLAGS = {117: AMBUSH, 119: AMBUSH | 5, 1104: AMBUSH | 4, 1105: AMBUSH | 4, 1107: AMBUSH | 4}
SECTOR_TYPES = {0: 0, 1: 0x2000, 2: 0x2000, 4: 4, 6: 7, 7: 0, 13: 0, 64: 64, 80: 80, 255: 0}
# The cartridge is built with SIMPLELIGHT. Walls, flats and sprites use
# colormap row (255-light)>>4 at any distance (r_local.h HWLIGHT), and
# each row is about 1/16 darker. SRB2 darkens with distance in both
# renderers, about twice as steeply below full light. Each entry is the
# SRB2 level with the row's brightness on average over 96 to 1536 units,
# for walls and floors in Software and OpenGL. See FEATURES.md.
LIGHT_LEVELS = (255, 228, 214, 200, 192, 184, 176, 168, 160, 152, 144, 136, 128, 120, 108, 79)


def light_level(level):
    """SRB2 light level that matches a cartridge sector light."""
    return LIGHT_LEVELS[(255 - level) >> 4]


def sky_lights(parts):
    """Cartridge light of each sky-ceiling sector, as P_SpawnLightningSpawner lists them."""
    return [(n, sector[4]) for n, sector in enumerate(records(parts, "SECTORS", "<hh5Bx"))
            if sector[3] == 255]


def pwad(entries):
    body = bytearray()
    table = bytearray()
    for name, data in entries.items():
        table += pack("<II8s", 12 + len(body), len(data), name.encode("ascii"))
        body += data
    return pack("<4sII", b"PWAD", len(entries), 12 + len(body)) + body + table


def records(parts, name, fmt):
    data = parts[name].read()
    if not data or len(data) % calcsize(fmt):
        raise ValueError(f"{name}: invalid size {len(data)} for {fmt} records")
    return list(iter_unpack(fmt, data))


def signed12(n):
    return ((n & 4095) ^ 2048) - 2048


def bsp(parts, vertices, lines, remap=None):
    """The cartridge's segs as (v1, v2, line, side). remap moves the seg on
    (line, side) to the front of another line that runs along the seg's
    direction. srb32x/nodes.py builds the tree SRB2 loads from them."""
    # Each subsector includes its sector number. The final entry is a sentinel.
    segs = records(parts, "SEGS", ">4H")
    subs = records(parts, "SSECTORS", ">HH")
    tree = records(parts, "NODES", ">4h4H")
    if subs[0][0] or subs[-1][0] != len(segs) or len(subs) != len(tree) + 2:
        raise ValueError("inconsistent subsector sentinel or node count")
    output = []
    for a, b, packed, line in segs:
        side = packed & 1
        if line >= len(lines) or lines[line][2+side] == 65535:
            raise ValueError("seg references absent line or side")
        # A back seg's offset runs from the line's second vertex, the first
        # vertex of the reversed copy.
        if remap and (line, side) in remap:
            line, side = remap[line, side], 0
        output.append((a, b, line, side))
    return output


def expand_reject(data, count):
    """Mirror the packed upper triangle into SRB2's full visibility table."""
    if len(data) != (count * (count + 1) + 15) // 16:
        raise ValueError("wrong size for triangular REJECT matrix")
    matrix = bytearray((count * count + 7) // 8)
    bit = 0
    for a in range(count):
        for b in range(a, count):
            if data[bit >> 3] & (1 << (bit & 7)):
                ab, ba = a*count + b, b*count + a
                matrix[ab >> 3] |= 1 << (ab & 7)
                matrix[ba >> 3] |= 1 << (ba & 7)
            bit += 1
    return matrix


# P_MapThingSpawnsMobj ignores PC-only editor remnants in the demo.
# Filter before assigning Lua mapthing indices, including the chain anchors.
UNUSED_THINGS = {
    "X2": {410, 435, 523},
    "X4": {322},
    "X5": {322, 760, 761, 762},
    "X7": {322},
}


def active_things(slot, parts):
    skipped = UNUSED_THINGS.get(slot, ())
    return [thing for thing in records(parts, "THINGS", "<hhHHH") if (thing[3] & 4095) not in skipped]


def fof_sides(vertices, lines, flags, sides, textures, sectors):
    """The wall texture the cartridge shows on the sides of each 3D floor.

    Returns {line: {target sector: texture}} for the 3D floor lines whose
    own middle texture differs. P_SpawnSpecials gives each target one
    control sector, and each control sector the last line naming it
    (p_spec.c:1735-1809). R_WallEarlyPrep draws that line's middle texture
    on the sides (r_phase1.c:381-400). For water (120), 160, and 100 and
    170 with ML_BLOCKMONSTERS, it draws no sides at all. R_FakeFlat instead
    raises the target's floor to the top of the 3D floor while the view is
    above its middle, or lowers its ceiling to the bottom (r_phase1.c:695-
    740), so the neighbors' lower or upper textures show. SRB2 draws one
    texture on every side, so take the lower texture that covers the most
    length, or the upper one where no lower texture shows (for non-water
    3D floors; water fills down to the sector's floor)."""
    found, last = {}, {}
    for i, ((_, _, front, _), (bits, code, tag)) in enumerate(zip(lines, flags)):
        if code not in FOF_LINES or not tag:
            continue
        targets = [n for n, sec in enumerate(sectors) if sec[-1] == tag]
        if targets:
            control = sides[front][0]
            if code != 120:
                last[control] = i
            swap = code in (120, 160) or code in (100, 170) and bits & 2
            found[i] = (control, code, swap, targets)
    raised = {t: sectors[c][:2] for c, code, swap, targets in found.values()
              if swap and code != 120 for t in targets}
    water_top = {t: sectors[c][1] for c, code, _, targets in found.values()
                 if code == 120 for t in targets}
    choice = {}
    for i, (control, code, swap, targets) in found.items():
        own = textures[sides[lines[i][2]][1]][1]
        wanted = {}
        for target in targets:
            if not swap:
                wanted[target] = textures[sides[lines[last[control]][2]][1]][1]
                continue
            bottom, top = sectors[control][:2]
            lower, upper = {}, {}
            if code != 120 or top > sectors[target][0]:
                for a, b, front, back in lines:
                    if back == 65535 or sides[front][0] == sides[back][0]:
                        continue
                    if target == sides[front][0]:
                        near = back
                    elif target == sides[back][0]:
                        near = front
                    else:
                        continue
                    sector = sides[near][0]
                    floor, ceiling = sectors[sector][:2]
                    if code == 120:
                        if sector in water_top:
                            floor = max(floor, water_top[sector])
                        low_ok = floor < top and ceiling > max(bottom, sectors[target][0])
                        high_ok = False
                    else:
                        if sector in raised:
                            fl_above, ce_below = raised[sector][1], raised[sector][0]
                        elif sector in water_top:
                            fl_above = max(floor, water_top[sector])
                            ce_below = min(ceiling, water_top[sector])
                        else:
                            fl_above, ce_below = floor, ceiling
                        low_ok = fl_above < top < ceiling
                        high_ok = floor < bottom < ce_below
                    length = math.dist(vertices[a], vertices[b])
                    high, _, low = textures[sides[near][1]]
                    if low_ok:
                        lower[low] = lower.get(low, 0) + length
                    if high_ok:
                        upper[high] = upper.get(high, 0) + length
            shown = lower or upper
            wanted[target] = (max(shown, key=lambda tex: (shown[tex], upper.get(tex, 0), tex == own))
                              if shown else None)
        # Unexposed targets draw nothing and should not force a multi-target
        # FOF to split when another target has a single exposed texture.
        if swap:
            exposed = {tex for tex in wanted.values() if tex is not None}
            fallback = next(iter(exposed)) if len(exposed) == 1 else own
            wanted = {t: fallback if tex is None else tex for t, tex in wanted.items()}
        if any(tex != own for tex in wanted.values()):
            choice[i] = wanted
    return choice


def convert_map(slot, parts, walls, flats, warnings, breakables=None, secrets=None, platforms=None,
                scrollers=None, conveyors=None, movers=None, wall_heights=None, *, layouts=None):
    """wall_heights gives each wall texture's height in map units, if known, so
    that middle textures no opening can show are left out."""
    def translate(table, kind, code):
        if code not in table:
            warnings.add(f"{slot}: disabled unknown {kind} special {code}")
        return table.get(code, 0)

    vertices = records(parts, "VERTEXES", ">hh")
    lines = records(parts, "LINEDEFS", ">4H")
    flags = records(parts, "LDFLAGS", ">HBB")
    sides = records(parts, "SIDEDEFS", "<HBBH")
    textures = records(parts, "SIDETEX", "BBB")
    sectors = records(parts, "SECTORS", "<hh5Bx")
    things = active_things(slot, parts)
    if not any(t[3] & 4095 == 1 for t in things):
        raise ValueError("missing player start")
    if len(flags) != len(lines):
        raise ValueError("LINEDEFS and LDFLAGS have different record counts")
    # The console stores legacy difficulty bits on two player starts. In
    # SRB2 bit 1 would instead place the player upside down on the ceiling.
    thing_data = bytearray()
    for x, y, angle, kind, options in things:
        thing_type = kind & 4095
        if 1 <= thing_type <= 32:
            options &= ~7
            if slot == "XT":
                # SRB2 places the title camera at the start's exact Z.
                options = 32 << 4
                # Offset 53 hidden tics of title rotation during the emblem.
                angle = (angle - 22) % 360
        elif thing_type in FLOATING_ITEMS:
            # p_mobj.c floats rings, tokens and spheres 24 units only when
            # their Z is 0. SRB2's binary format floats them when Ambush is set.
            options = (options & ~15) | (AMBUSH if not options >> 4 else 0)
        elif thing_type in HORIZONTAL_SPRINGS:
            # The cartridge never raises these. SRB2 adds 16 with Ambush.
            options &= ~15
        else:
            options &= ~15 | THING_FLAGS.get(thing_type, 0)
        thing_data += pack("<hhHHH", x, y, angle, kind, options)

    linedefs = bytearray()
    inactive = INACTIVE_LINES.get(slot, ())
    actions = {}
    executors, triggers, chain_lines = [], [], []
    windowsides = {}
    water = {}
    adjacent = [set() for _ in sectors]
    for a, b, front, back in lines:
        if max(a, b) >= len(vertices) or front >= len(sides) or (back != 65535 and back >= len(sides)):
            raise ValueError("linedef references absent vertex or side")
        if back != 65535:
            a, b = sides[front][0], sides[back][0]
            adjacent[a].add(b)
            adjacent[b].add(a)
    # R_WallEarlyPrep draws only sky through a closed sky sector and drops the
    # near side's textures. Keep the sector closed so chase cameras cannot
    # enter it and OpenGL's sky walls above and below the horizon meet in
    # the depth buffer. Otherwise distant sprites show through the gap.
    # CheckClip still traverses a textureless closed door when its plane
    # lies strictly inside the room's vertical span. Include every step.
    windows = {}
    for _, _, front, back in lines:
        if back == 65535:
            continue
        for face, far in ((front, back), (back, front)):
            near = sides[face][0]
            sky = sides[far][0]
            floor, ceiling, f, c = sectors[sky][:4]
            if floor != ceiling or (f, c) != (255, 255) or sectors[near][3] == 255:
                continue
            windows.setdefault(sky, set()).add(near)
    for sky, neighbors in windows.items():
        floor = max(sectors[n][0] for n in neighbors)
        ceiling = min(sectors[n][1] for n in neighbors)
        plane = (floor + ceiling) // 2
        if floor < plane < ceiling:
            sectors[sky] = (plane, plane, *sectors[sky][2:])
        else:
            # Castle Eggman shares one sky across three disjoint storeys.
            # Retain the full span so all three can see the horizon.
            low = min(sectors[n][0] for n in neighbors)
            high = max(sectors[n][1] for n in neighbors)
            sectors[sky] = (low, high, *sectors[sky][2:])

    # P_SpawnSpecials gives these sectors' tagged targets a 3D floor. Its
    # top is the control sector's ceiling, drawn with the floor offsets.
    claimed = set()
    # Sectors whose planes lifts.lua moves.
    scripted = set()
    fof_controls = {sides[front][0] for (_, _, front, _), (_, code, _) in zip(lines, flags)
                    if code in FOF_LINES}
    fof_walls = fof_sides(vertices, lines, flags, sides, textures, sectors)
    floor_lifts = {tag for bits, code, tag in flags if code == 60 and bits & 16}
    split_fofs = []
    for i, ((a, b, front, back), (bits, code, tag)) in enumerate(zip(lines, flags)):
        special = None
        # Discard renderer culling flags, restore two-sided bit from geometry.
        bits &= 0x65B
        horizon = back == 65535 and sides[front][0] in windows and not code
        if back != 65535:
            bits |= 4
            # On a lift the cartridge pegs the lower wall to the front
            # ceiling (r_phase1.c), but SRB2 uses the moving front floor.
            # Anchor to the fixed ledge when the two origins align, and
            # keep the grass on the ledge with ML_MIDPEG (Greenflower 2).
            if bits & 16 and not code:
                for near, far in ((front, back), (back, front)):
                    lift, ledge = sectors[sides[near][0]], sectors[sides[far][0]]
                    height = (wall_heights or {}).get(textures[sides[near][1]][2])
                    if (lift[-1] in floor_lifts and not ledge[-1] and lift[0] < ledge[0]
                            and height and (lift[1] - ledge[0]) % height == 0):
                        bits = (bits & ~16) | 256
                        break
            if sides[front][0] in windows or sides[back][0] in windows:
                bits |= 1
                # Seen from inside the window, the cartridge shows nothing
                # but sky, even where the window joins another room. Give
                # that side's seg its own one-sided horizon line.
                side = int(sides[back][0] in windows)
                windowsides[i, side] = (b, a) if side else (a, b)
                # A closed sky must have no upper or lower wall either.
                # Copy the room side since another wall may share it.
                near = front if side else back
                sky = sides[back if side else front][0]
                top, mid, bottom = textures[sides[near][1]]
                closed = sectors[sky][0] == sectors[sky][1]
                if closed or mid:
                    actions[len(sides)] = (b"-", b"-", b"-") if closed else (walls[top], walls[bottom], b"-")
                    if side:
                        front = len(sides)
                    else:
                        back = len(sides)
                    sides.append(sides[near])
        # Greenflower uses wall contact for secrets. SRB2 interprets
        # special 200 as a light block, so only export the line index.
        if code == 200 and slot in ("X1", "X2"):
            if secrets is not None:
                secrets.append(i)
            code = 0
        if code == 254 and tag and back != 65535 and breakables is not None:
            sector = sides[back][0]
            # P_SlideMove opens the back sector up (NOCLIMB) or down.
            plane = int(bool(bits & 64))
            heights = [sectors[n][plane] for n in adjacent[sector]]
            old = sectors[sector][plane]
            new = (min((h for h in heights if h > old), default=old) if plane
                   else max((h for h in heights if h < old), default=old))
            if new != old:
                breakables.append(f"[{i}]={{{sector},{plane},{new}}}")
        if code in (53, 54, 55, 61, 62) and movers is not None:
            # SRB2 runs these at its own 35 Hz rate, 17% faster than the
            # cartridge. lifts.lua runs the cartridge thinkers instead.
            dx, dy = (abs(u-v) for u, v in zip(vertices[b], vertices[a]))
            targets = [n for n, sec in enumerate(sectors) if sec[-1] == tag]
            _, _, low_y, xy = sides[front]
            if code >= 61:
                # EV_DoCeiling skips sectors that already have a thinker.
                # Speeds use quarter units per tick.
                if bits & 512:  # ML_MIDTEXTUREBLOCK
                    up = down = dx
                else:
                    up = int(math.hypot(dx, dy)) >> 1
                    down = up >> 2
                for n in targets:
                    if n in claimed:
                        continue
                    top = sectors[n][1]
                    if code == 62:
                        top = max((sectors[m][1] for m in adjacent[n]), default=top)
                    movers.append(f"{{{n},{code},{up << 14},{down << 14},{sectors[n][0]+1},{top}}}")
                    claimed.add(n)
                    scripted.add(n)
            else:
                if back == 65535:
                    raise ValueError(f"{slot}: mover line {i} has no back sector")
                # EV_DoFloorTag takes P_AproxDistance/4 as the full speed,
                # the front sector as the first destination and the back
                # as the other. Delays use the 12-bit texture offsets.
                speed = (((dx+dy) << 16) - (min(dx, dy) << 15)) >> 2
                delay, timer = signed12(xy), signed12((xy >> 12) << 8 | low_y)
                for plane in {53: (0, 1), 54: (0,), 55: (1,)}[code]:
                    for n in targets:
                        movers.append(f"{{{n},{plane},{sides[front][0]},{sides[back][0]},"
                                      f"{speed},{delay},{timer}}}")
                claimed.update(targets)
                scripted.update(targets)
            code = 0
        if code == 60:
            claimed.update(n for n, sec in enumerate(sectors) if sec[-1] == tag)
        if code == 60 and platforms is not None:
            # EV_DoFloor always selects the nearest higher/lower neighbors of
            # the control sector, falling back to the control floor itself.
            # ML_DONTPEGBOTTOM chooses floor-only vs moving floor and ceiling.
            control, _, low_y, xy = sides[front]
            delay = signed12((xy >> 12) << 8 | low_y)
            heights = [sectors[n][0] for n in adjacent[control]]
            dx, dy = sorted(abs(x-y) for x, y in zip(vertices[a], vertices[b]))
            both = int(not (bits & 16))
            for target, sector in enumerate(sectors):
                if sector[-1] != tag:
                    continue
                low = max((h for h in heights if h < sector[0]), default=sectors[control][0])
                high = min((h for h in heights if h > sector[0]), default=sectors[control][0])
                platforms.append(f"{{{target},{low},{high},{2*dy+dx},{delay},"
                                 f"{int(bool(bits & 64))},{both}}}")
                scripted.add(target)
            code = 0
        if code == 120:
            control = sides[front][0]
            water[control] = (a, b, front)
            # A 32X heightsec has no lower bound. A finite SRB2 volume
            # can leave a pocket of dry air at the bottom of a deep pool.
            floor = min((s[0] for s in sectors if s[-1] == tag), default=sectors[control][0])
            if floor < sectors[control][0]:
                sectors[control] = (floor, *sectors[control][1:])
            # The 32X ripples every span of flats 9-30 (r_main.c IsWavyFlat,
            # r_phase7.c R_MapPlane). SRB2 ripples 3D floor planes, and
            # binary water lines need ML_WRAPMIDTEX for it. On two-sided
            # lines that flag also reads a repeat count from the x offset.
            offsets = [signed12(sides[s][3]) for s in (front, back) if s != 65535]
            if 9 <= sectors[control][3] <= 30 and all(0 <= x < 2048 for x in offsets):
                bits |= 1024
        if code == 160 and sides[front][0] not in water:
            # R_FakeFlat keeps the target's own light on both sides of a
            # swapped platform (r_phase1.c:709-745). SRB2's bobbing 3D
            # floor casts its control sector's light below it instead.
            control = sides[front][0]
            lights = {s[4] for s in sectors if s[-1] == tag}
            if len(lights) == 1:
                sectors[control] = (*sectors[control][:4], *lights, *sectors[control][5:])
        if code == 249:
            # T_ScrollTex moves the front texture by the tagged sector's
            # floor and ceiling heights every tick. world.lua runs it.
            if scrollers is not None and tag:
                scrollers.append(i)
        if code in (250, 251) and not any(sector[-1] == tag for sector in sectors):
            # P_StartScrollFlat never runs without a tagged sector. MAPX5
            # has three such lines, too long for SRB2's offset speed.
            code = 0
        if code in (250, 251) and tag:
            # T_ScrollFlat moves the flat by the line's dx/dy texels each
            # 30 Hz tick. Flats are doubled. SRB2 scrolls (speed/32) units per
            # tick along the line, taking speed from the offset with ML_EFFECT6.
            dx, dy = (u-v for u, v in zip(vertices[b], vertices[a]))
            speed = round(32*2*math.hypot(dx, dy)*30/35)
            if not -2048 <= speed < 2048:
                raise ValueError(f"{slot}: line {i} scrolls too fast")
            sector, index, low_y, xy = sides[front]
            sides.append((sector, index, low_y, (xy & ~4095) | (speed & 4095)))
            front = len(sides) - 1
            bits |= 8192  # ML_EFFECT6
            targets = [n for n, sec in enumerate(sectors) if sec[-1] == tag]
            controls = sum(n in fof_controls for n in targets)
            if controls not in (0, len(targets)):
                raise ValueError(f"{slot}: line {i} scrolls both 3D floors and plain floors")
            # Scroll a 3D floor's top and bottom. SRB2's own carry would
            # also move other objects and ramp up through friction, so
            # world.lua carries players as P_InnerCheckConveyor does.
            if code == 251 and conveyors is not None:
                # A later line's T_ScrollFlat claims the sector's belt.
                for n in targets:
                    conveyors[n] = (2*dx, 2*dy)
            special = 516 if controls else 510
        if code in (215, 221):
            # SRB2 clears every texture of a 443 sidedef to read the Lua
            # function name from it, and two of these are THZ2 walls you
            # can see. Keep the wall plain and move the executor to a copy
            # of the line that the BSP never draws.
            if back != 65535:
                raise ValueError(f"{slot}: executor line {i} is two-sided")
            executors.append((a, b, tag, front, code))
            if code == 215:
                # lifts.lua drops the turret block's planes.
                scripted.update(n for n, sec in enumerate(sectors) if sec[-1] == tag)
            code = 0
        if code == 9:
            # SRB2 also clears both sidedefs of a mace parameter line, and
            # Castle Eggman shares them with walls that show texture 0.
            chain_lines.append((a, b, bits, tag, front, back))
            code = 0
        if 230 <= code <= 239:
            triggers.append((i, sides[front][0]))
        if i in fof_walls:
            # Show the cartridge's side texture (fof_sides). One wall for
            # every target fits in a copy of the line's own sidedef.
            groups = {}
            for target, texture in fof_walls[i].items():
                groups.setdefault(texture, []).append(target)
            top, _, bottom = textures[sides[front][1]]
            if len(groups) == 1:
                texture, = groups
                actions[len(sides)] = (walls[top], walls[bottom], walls[texture])
                sides.append(sides[front])
                front = len(sides) - 1
            else:
                split_fofs.append((a, b, bits, code, front, groups))
                code = 0
        action = 0 if code in inactive else translate(LINE_TYPES, "line", code)
        if special is not None:
            action = special
        if horizon:
            action = 41
        # Line flag 512 (ML_MIDTEXTUREBLOCK) makes the front middle texture
        # of a two-sided line solid in the cartridge's P_TryMove (p_move.c:
        # 244-291), whatever the special. SRB2 reads it as ML_MIDSOLID only
        # on lines without one. On most specials it is an option instead,
        # such as FOF_COLORMAPONLY on the Techno Hill 2 water (p_setup.c:
        # 4809-4810). A one-sided line blocks anyway.
        if action or back == 65535:
            bits &= ~512
        linedefs += pack("<7H", a, b, bits, action, tag, front, back)

    # P_LinedefExecute runs every line in the trigger's front sector, in
    # index order. SRB2 walks the sector's outline from the trigger
    # instead and never reaches a duplicate edge, unless the trigger has
    # ML_WRAPMIDTEX. That flag does nothing else for a one-sided wall.
    moved = {sides[front][0] for *_, front, _ in executors}
    for i, sector in triggers:
        if sector in moved:
            if lines[i][3] != 65535:
                raise ValueError(f"{slot}: trigger line {i} is two-sided")
            bits, = unpack_from("<H", linedefs, i*14 + 4)
            pack_into("<H", linedefs, i*14 + 4, bits | 1024)  # ML_WRAPMIDTEX
    remap = {}
    for (i, side), (a, b) in windowsides.items():
        remap[i, side] = len(linedefs) // 14
        linedefs += pack("<7H", a, b, 1, 41, 0, len(sides), 65535)
        actions[len(sides)] = (b"-", b"-", b"-")
        sides.append(sides[lines[i][2+side]])
    # Different walls need a 3D floor of their own for each group of
    # targets. Line special 97 gives each target one more tag for it.
    # The tag line runs along one of the target's own boundary lines, with
    # the target on both sides, like the idle thinker lines below.
    extra_tags = iter(range(FOF_TAG, IDLE_TAG))
    for a, b, bits, code, front, groups in split_fofs:
        top, _, bottom = textures[sides[front][1]]
        for texture, targets in groups.items():
            tag = next(extra_tags)
            linedefs += pack("<7H", a, b, bits & ~512, translate(LINE_TYPES, "line", code), tag, len(sides), 65535)
            actions[len(sides)] = (walls[top], walls[bottom], walls[texture])
            sides.append(sides[front])
            for n in targets:
                u, v = next((u, v) for u, v, f, k in lines
                            if sides[f][0] == n or k != 65535 and sides[k][0] == n)
                linedefs += pack("<7H", u, v, 4, 97, tag, len(sides), len(sides) + 1)
                for _ in range(2):
                    actions[len(sides)] = (b"-", b"-", b"-")
                    sides.append((n, 0, 0, 0))
    for a, b, bits, tag, front, back in chain_lines:
        linedefs += pack("<7H", a, b, bits & ~512, 9, tag, len(sides), 65535 if back == 65535 else len(sides)+1)
        for side in (front, back):
            if side != 65535:
                actions[len(sides)] = (b"-", b"-", b"-")
                sides.append(sides[side])
    for a, b, tag, front, code in executors:
        linedefs += pack("<7H", a, b, 0, 443, tag, len(sides), 65535)
        actions[len(sides)] = (b"X32DROP" if code == 215 else b"X32FOCUS", b"-", b"-")
        sides.append(sides[front])
    # SRB2 interpolates a plane between tics only while a native thinker
    # registers it (r_fps.c R_CreateInterpolator_SectorPlane), and Lua
    # cannot register one. Give each sector lifts.lua moves an idle Thwomp
    # thinker, which registers both planes: its tag matches no sector, so
    # P_AddFakeFloorsByLine adds no 3D floor and T_ThwompSector returns
    # before it looks for players or moves anything. The extra line lies on
    # one of the sector's own boundary lines, keeping its bounding box, and
    # has that sector on both sides, so it blocks nothing. It has no segs,
    # so it is never drawn.
    for n in sorted(scripted):
        a, b = next((a, b) for a, b, front, back in lines
                    if sides[front][0] == n or back != 65535 and sides[back][0] == n)
        helper = len(sides)
        for _ in range(2):
            actions[len(sides)] = (b"-", b"-", b"-")
            sides.append((n, 0, 0, 0))
        linedefs += pack("<7H", a, b, 4, 251, IDLE_TAG, helper, helper+1)

    # SRB2 applies 606 to every sector with the specified tag. Never
    # target tag zero (ordinary scenery). Preserve moving pools' tags,
    # and allocate above the cartridge's byte-sized tags for static ones.
    # Approximate R_ColorShiftPalette shifts 11, 13 and 14 in the volume.
    # Dark colors fade toward the same shift applied to black.
    tint, fade = {
        "X4": (b"#FF00FFM", b"#7F007F"),
        "X5": (b"#FF00FFM", b"#7F007F"),
        "X7": (b"#3F2F17T", b"#2F2311"),
    }.get(slot, (b"#40A0FFM", b"#20507F"))
    scenery_tags = {sec[-1] for i, sec in enumerate(sectors) if i not in water}
    tagged = set()
    for control, (a, b, front) in water.items():
        tag = sectors[control][-1]
        if not tag:
            tag = 256 + control
            sectors[control] = (*sectors[control][:-1], tag)
        if tag in tagged:
            continue
        if tag in scenery_tags:
            raise ValueError(f"{slot}: water tag {tag} also affects scenery")
        tagged.add(tag)
        linedefs += pack("<7H", a, b, 0, 606, tag, len(sides), 65535)
        actions[len(sides)] = (tint, fade, b"-")
        sides.append(sides[front])

    # R_WallEarlyPrep draws a two-sided middle only above texture 0
    # (r_phase1.c:353). Water control lines (120) draw no sides on the
    # cartridge, which uses them for R_FakeFlat, and SRB2 draws no wall on
    # a horizon line (41). Leave texture 0 off those middles. A sidedef
    # that a textured one-sided wall shares gets a blank copy.
    blank, solid = set(), set()
    for start in range(0, len(linedefs), 14):
        *_, action, _, front, back = unpack_from("<7H", linedefs, start)
        if back != 65535:
            blank.update((front, back))
        elif action in (41, 120):
            blank.add(front)
        else:
            solid.add(front)
    copies = {n: None for n in blank & solid if n not in actions and not textures[sides[n][1]][1]}
    for start in range(0, len(linedefs), 14):
        line = list(unpack_from("<7H", linedefs, start))
        ends = (5, 6) if line[6] != 65535 else (5,) if line[3] in (41, 120) else ()
        for end in ends:
            if line[end] in copies:
                if copies[line[end]] is None:
                    copies[line[end]] = len(sides)
                    sides.append(sides[line[end]])
                line[end] = copies[line[end]]
        pack_into("<7H", linedefs, start, *line)
    blank = (blank - solid) | set(copies.values())
    hidden = hidden_middles(linedefs, sides, sectors, textures, wall_heights or {}, scripted)
    # P_TryMove still collides with that undrawn texture 0 on a line with
    # flag 512, as with any front middle, and SRB2's ML_MIDSOLID needs a
    # texture of its height. Show a transparent one.
    clear = set()
    for start in range(0, len(linedefs), 14):
        _, _, bits, _, _, front, _ = unpack_from("<7H", linedefs, start)
        if bits & 512 and front in blank and not textures[sides[front][1]][1]:
            clear.add(front)

    sidedefs = bytearray()
    for i, (sector, index, low_y, xy) in enumerate(sides):
        if sector >= len(sectors) or index >= len(textures):
            raise ValueError("invalid sidedef sector or texture tuple")
        top, mid, bottom = textures[index]
        x, y = signed12(xy), signed12((xy >> 12) << 8 | low_y)
        middle = b"-" if i in blank and not mid or i in hidden else walls[mid]
        if i in clear:
            middle = CLEAR_WALL
        names = actions[i] if i in actions else (walls[top], walls[bottom], middle)
        sidedefs += pack("<hh8s8s8sH", x, y, *names, sector)

    sector_data = bytearray()
    for floor, ceiling, f, c, light, code, tag in sectors:
        sector_data += pack("<hh8s8sHHH", floor, ceiling, flats[f], flats[c], light_level(light),
                            translate(SECTOR_TYPES, "sector", code), tag)

    ends = [unpack_from("<2H6x2H", linedefs, i) for i in range(0, len(linedefs), 14)]
    segs = bsp(parts, vertices, lines, remap)
    # A fence inside one sector may show a texture on only one side.
    # OpenGL still needs both sides to cut the floor up to the fence
    # (Greenflower 1 line 405). Leave lines without any segs alone.
    drawn = {(line, side) for _, _, line, side in segs}
    for a, b, line, side in segs[:]:
        front, back = ends[line][2:]
        if back != 65535 and sides[front][0] == sides[back][0] and (line, 1-side) not in drawn:
            segs.append((b, a, line, 1-side))
    tree = nodes.xnod(vertices, [(a, b) for a, b, *_ in ends], segs,
                      lambda line, side: sides[ends[line][2+side]][0])
    if layouts is not None:
        layouts["MAP"+slot] = len(ends), len(sectors)
    # Empty BLOCKMAP asks SRB2 to build a fresh collision grid on load.
    return pwad({
        "MAP" + slot: b"", "THINGS": thing_data, "LINEDEFS": linedefs,
        "SIDEDEFS": sidedefs, "VERTEXES": b"".join(pack("<hh", *p) for p in vertices),
        "SEGS": b"", "SSECTORS": b"", "NODES": tree, "SECTORS": sector_data,
        "REJECT": expand_reject(parts["REJECT"].read(), len(sectors)), "BLOCKMAP": b"",
    })


def hidden_middles(linedefs, sides, sectors, textures, heights, moving):
    """Sidedefs whose two-sided middle texture lies wholly outside the opening
    on every line that uses them, between sectors that never move.

    Both renderers peg the texture to the lower ceiling, or with ML_MIDPEG
    to the higher floor, and add the row offset (r_segs.c R_StoreWallRange,
    hw_main.c HWR_RenderMidtexture). A binary map gets ML_MIDPEG where
    exactly one of ML_DONTPEGBOTTOM, the flag the cartridge pegs with
    (r_phase1.c:352-371), and ML_MIDPEG is set (p_setup.c
    P_ConvertBinaryLinedefFlags). Software clips the texture to
    the opening and draws nothing. OpenGL clips its top to the opening and
    its bottom to the texture and does not check that the top is still
    above the bottom, so it stretches the texture from one to the other: a
    column of repeated grass edge in Greenflower 1 line 769, whose offset
    of 864 puts it 848 units above a 320-unit opening."""
    seen, shown = set(), set()
    for start in range(0, len(linedefs), 14):
        a, b, bits, action, tag, front, back = unpack_from("<7H", linedefs, start)
        if back == 65535:
            # A one-sided line draws its middle as the wall.
            shown.add(front)
            continue
        pair = (sides[front][0], sides[back][0])
        for n in (front, back):
            mid = textures[sides[n][1]][1]
            if not mid:
                continue
            seen.add(n)
            height = heights.get(mid)
            static = action == 0 and not bits & 1024 and not any(
                sectors[s][-1] or s in moving for s in pair)
            if not static or height is None:
                shown.add(n)
                continue
            low = max(sectors[s][0] for s in pair)
            high = min(sectors[s][1] for s in pair)
            _, _, low_y, xy = sides[n]
            offset = signed12((xy >> 12) << 8 | low_y)
            if bool(bits & 16) != bool(bits & 256):  # ML_DONTPEGBOTTOM xor ML_MIDPEG
                bottom = low + offset
                top = bottom + height
            else:
                top = high + offset
                bottom = top - height
            if top > low and bottom < high:
                shown.add(n)
    return seen - shown


def chain_paths(parts):
    """Recover the two rotation vectors packed into Castle Eggman's type 9 lines."""
    vertices = records(parts, "VERTEXES", ">hh")
    lines = records(parts, "LINEDEFS", ">4H")
    sides = records(parts, "SIDEDEFS", "<HBBH")
    sectors = records(parts, "SECTORS", "<hh5Bx")

    def vector(side):
        sec, _, low, xy = sides[side]
        return (signed12(xy), signed12((xy >> 12) << 8 | low), sectors[sec][0]), sectors[sec][4]

    paths = {}
    for (a, b, front, back), (flags, code, tag) in zip(lines, records(parts, "LDFLAGS", ">HBB")):
        if code != 9 or back == 65535:
            continue
        axis, skip = vector(front)
        radius, arc = vector(back)
        length = abs(vertices[a][0]-vertices[b][0])
        speed = abs(vertices[a][1]-vertices[b][1])
        # P_SSNMaceRotate uses signed vectors scaled by 128. Precompute
        # the constant, cosine and sine terms of Rodrigues' rotation in
        # 16.16 units, keeping the small deviations from unit length.
        dot = sum(n*r for n, r in zip(axis, radius))
        norm = sum(a*a for a in axis)
        bias = [n*dot//32 for n in axis]
        cosine = [(r*norm-n*dot)//32 for r, n in zip(radius, axis)]
        sine = [4*(axis[i-2]*radius[i-1]-axis[i-1]*radius[i-2]) for i in range(3)]
        paths[tag] = (length, min(length, skip), speed, arc if flags & 32 else 0,
                      *bias, *cosine, *sine)
    return {index: paths[tag] for index, (_, _, tag, kind, _) in
            enumerate(active_things("X7", parts)) if kind in (1104, 1107)}
