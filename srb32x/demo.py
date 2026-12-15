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
            or any(len(row) != 11 for row in samples)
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
        yield (*row, a[10])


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


def replays(lookup, files, slots):
    result = {}
    routes = []
    for i in range(1, 4):
        raw = lookup[f"DEMO{i}"].read()
        name, frames = inputs(raw)
        if sha256(raw).hexdigest() != RECORDINGS.get(name):
            raise ValueError(f"DEMO{i} has no matching camera recording")
        slot = slots[name]
        track = list(poses(name, len(frames)))
        result[f"DEMO_{i:03}"] = replay(slot, files[f"Maps/MAP{slot}.wad"], frames, track)
        rows = ",\n".join("{" + ",".join(map(str, pose)) + "}" for pose in track)
        routes.append(f"MAP{slot}={{\n{rows}\n}}")
    data = "local routes = {\n" + ",\n".join(routes) + "\n}\n"
    result["Lua/demo.lua"] = data.encode() + Path(__file__).with_suffix(".lua").read_bytes()
    return result
