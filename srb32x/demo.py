"""Convert 30 Hz SRB32X IDMO button runs into SRB2 2.2.15 title replays."""
from hashlib import md5, sha256
from pathlib import Path
from struct import iter_unpack, pack, unpack_from


def inputs(raw):
    if len(raw) < 9 or raw[:4] != b"IDMO":
        raise ValueError("invalid IDMO header")
    stage, ticks = unpack_from(">BH", raw, 5)
    frames = bytearray()
    pos = 8
    while pos < len(raw) and raw[pos] != 128:
        mask = raw[pos]
        pos += 1
        if mask > 63:
            raise ValueError("unsupported demo controller input")
        while True:
            if pos >= len(raw):
                raise ValueError("truncated demo run")
            count = raw[pos]
            pos += 1
            if len(frames)+count > ticks:
                raise ValueError("demo exceeds declared duration")
            frames.extend([mask]*count)
            if count != 255:
                break
    if raw[pos:] != b"\x80" or not ticks or len(frames) != ticks:
        raise ValueError("incomplete demo or missing end marker")
    return f"MAP{stage:02}", frames


# Each IDMO contains only controller buttons. Match it to the corresponding
# v0.2a capture before supplementing it with the chase-camera heading.
RECORDINGS = {
    "MAP01": "afd8b71faf4bd9f658be1a7f97f5e232892b6a11c718af5f78d8d17bc55934bf",
    "MAP04": "cebba0ed170394e68593b84e0d4640ed20452de600adda3d148ef4211b101888",
    "MAP61": "6a8789908322d96d3c703455638abff0c53298c013b104278292c3b6e0a1d315",
}


def poses(name, duration):
    # Several cartridge tics can elapse between rendered frames. Interpolate
    # in the source timebase and take the short arc through angle wraparound.
    path = Path(__file__).with_name("routes") / (name+".csv")
    samples = [tuple(map(int, row.split(","))) for row in path.read_text().splitlines()]
    if (not samples or samples[0][0] != 0 or samples[-1][0] < duration-4
            or any(len(row) != 12 for row in samples)
            or any(b[0] <= a[0] for a, b in zip(samples, samples[1:]))):
        raise ValueError(f"incomplete capture for {name}")
    j = 0
    for tic in range((duration*35+29)//30):
        time = tic*30/35
        while j+1 < len(samples) and samples[j+1][0] <= time:
            j += 1
        a = samples[j]
        b = samples[min(j+1, len(samples)-1)]
        f = (time-a[0])/max(1, b[0]-a[0])
        row = []
        for i in range(1, 10):
            delta = b[i]-a[i]
            if i in (4, 8):
                delta = (delta+32768) % 65536 - 32768
            row.append(round(a[i]+f*delta))
        yield (*row, a[10], a[11])


# Cartridge mobjtype_t numbers (info.h) of the objects the recordings
# destroy or collect, with the add-on's matching object.
CART_TYPES = {30: "MT_BLUECRAWLA", 31: "MT_REDCRAWLA", 32: "MT_GFZFISH", 33: "MT_SPRINGSHELL",
              34: "MT_GOLDBUZZ", 35: "MT_REDBUZZ", 46: "MT_TOKEN", 47: "MT_BLUESPHERE",
              48: "MT_RING"}
POINTS = (0, 100, 200, 500, 1000)


def events(name, duration):
    """Destroyed and collected objects, at the 35 Hz tic that first shows them."""
    path = Path(__file__).with_name("routes") / (name+"-events.csv")
    result = []
    for row in path.read_text().splitlines():
        tick, kind, x, y, z, points = map(int, row.split(","))
        if kind not in CART_TYPES or points not in POINTS or not 0 < tick < duration:
            raise ValueError(f"unsupported {name} event {row}")
        result.append(((tick*35+29)//30, CART_TYPES[kind], x, y, z, points))
    if result != sorted(result, key=lambda e: e[0]):
        raise ValueError(f"unordered {name} events")
    return result


def robots(name, duration):
    """Each robot's type and 35 Hz path, {tic, x, y, z, angle} whenever it moves."""
    path = Path(__file__).with_name("routes") / (name+"-robots.csv")
    paths = {}
    for row in path.read_text().splitlines():
        tick, robot, kind, x, y, z, angle = map(int, row.split(","))
        samples = paths.setdefault(robot, (CART_TYPES.get(kind), []))[1]
        if (paths[robot][0] is None or paths[robot][0] != CART_TYPES.get(kind)
                or not samples and tick or samples and tick <= samples[-1][0]):
            raise ValueError(f"unsupported {name} robot {row}")
        samples.append((tick, x, y, z, angle))
    if sorted(paths) != list(range(len(paths))):
        raise ValueError(f"incomplete {name} robots")
    for robot in sorted(paths):
        kind, samples = paths[robot]
        rows, j = [], 0
        for tic in range((duration*35+29)//30):
            time = tic*30/35
            while j+1 < len(samples) and samples[j+1][0] <= time:
                j += 1
            a = samples[j]
            b = samples[min(j+1, len(samples)-1)]
            f = (time-a[0])/max(1, b[0]-a[0])
            pose = (*(round(a[i]+f*(b[i]-a[i])) for i in (1, 2, 3)), a[4])
            if not rows or rows[-1][1:] != pose:
                rows.append((tic, *pose))
        yield kind, rows


def replay(slot, wad, frames, track):
    # P_MakeMapMD5 sums the four individual digests bytewise.
    directory, = unpack_from("<I", wad, 8)
    parts = {k.rstrip(b"\0"): wad[p:p+n] for p, n, k in iter_unpack("<II8s", wad[directory:])}
    sums = [md5(parts[k]).digest() for k in (b"LINEDEFS", b"SECTORS", b"THINGS", b"SIDEDEFS")]
    checksum = bytes(sum(column) & 255 for column in zip(*sums))
    number = 100 + (ord(slot[0])-65)*36 + int(slot[1], 36)
    # Native replay 0x11, no ghost or file dependencies. Record the skin
    # parameters explicitly since the engine restores them after skin load.
    data = bytearray(pack("<4sH16sBHI16s16s32s", b"PLAY", number, checksum, 0,
                          0, 0x32a0, b"SRB32X Demo", b"sonic32x", b"Blue"))
    unit = 65536
    data += pack("<2B5i3B5iIBH", 4, 1, 45*unit, unit, 60*unit, 30*unit, 25*unit,
                 5, 96, 40, 48*unit, 31*unit, unit, unit, round(1.23077*unit), 0, 2, 0)
    # ZT_FWD, ZT_SIDE, ZT_ANGLE and ZT_BUTTONS. Sample the original
    # timeline as a whole to prevent rounding drift between button runs.
    for tic, pose in enumerate(track):
        mask = frames[tic*30//35]
        forward = 50*(bool(mask & 1)-bool(mask & 2))
        side = 50*(bool(mask & 8)-bool(mask & 4))
        buttons = (2048 if mask & 16 else 0) | (128 if mask & 32 else 0)
        data += pack("<BbbHH", 15, forward, side, pose[7] & 65535, buttons)
    data.append(128)
    return b"\xf0SRB2Replay\x0f"+pack("<BBH", 202, 15, 17)+md5(data).digest()+data


def action_sounds(track, frames):
    """Player sounds at 35 Hz, independent of the host's floor contacts."""
    for tic in range(1, len(track)):
        prev, row = track[tic-1], track[tic]
        pressed = frames[tic*30//35] & ~frames[(tic-1)*30//35]
        if row[10] and not prev[10]:
            yield tic, "sfx_thok"
        elif pressed & 32 and prev[9] < 21 and 21 <= row[9] <= 25:
            yield tic, "sfx_spin"
        elif pressed & 16:
            # The jump button also attempts homing in midair. A jump
            # from a roll in Techno Hill rises without changing pose.
            if prev[9] < 21 or row[2] > prev[2]:
                yield tic, "sfx_jump"
            # A capture can show the lock one sample after the press.
            elif not any(p[10] for p in track[tic:tic+3]):
                yield tic, "sfx_ngskid"


def replays(lookup, files, slots):
    result = {}
    routes, touches, paths = [], [], []
    for i in range(1, 4):
        raw = lookup[f"DEMO{i}"].read()
        name, frames = inputs(raw)
        if sha256(raw).hexdigest() != RECORDINGS.get(name):
            raise ValueError(f"DEMO{i} has no matching camera recording")
        slot = slots[name]
        track = list(poses(name, len(frames)))
        result[f"DEMO_{i:03}"] = replay(slot, files[f"Maps/MAP{slot}.wad"], frames, track)
        sounds = dict(action_sounds(track, frames))
        rows = ",\n".join("{" + ",".join(map(str, pose))
                          + (","+sounds[t] if t in sounds else "") + "}"
                          for t, pose in enumerate(track))
        routes.append(f"MAP{slot}={{\n{rows}\n}}")
        rows = ",\n".join("{" + ",".join(map(str, e)) + "}" for e in events(name, len(frames)))
        touches.append(f"MAP{slot}={{\n{rows}\n}}")
        rows = ",\n".join(f"{{{kind},{{" + ",".join(str(v) for row in path for v in row) + "}}"
                          for kind, path in robots(name, len(frames)))
        paths.append(f"MAP{slot}={{\n{rows}\n}}")
    data = ("local routes = {\n" + ",\n".join(routes) + "\n}\n"
            + "local events = {\n" + ",\n".join(touches) + "\n}\n"
            + "local robots = {\n" + ",\n".join(paths) + "\n}\n")
    result["Lua/demo.lua"] = data.encode() + Path(__file__).with_suffix(".lua").read_bytes()
    return result
