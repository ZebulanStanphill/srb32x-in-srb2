"""Convert 30 Hz SRB32X IDMO button runs into SRB2 2.2.15 title replays."""
from hashlib import md5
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


def replay(slot, wad, frames):
    # P_MakeMapMD5 sums the four individual digests bytewise.
    directory, = unpack_from("<I", wad, 8)
    parts = {k.rstrip(b"\0"): wad[p:p+n] for p, n, k in iter_unpack("<II8s", wad[directory:])}
    sums = [md5(parts[k]).digest() for k in (b"LINEDEFS", b"SECTORS", b"THINGS", b"SIDEDEFS")]
    checksum = bytes(sum(column) & 255 for column in zip(*sums))
    angle = next(a for x, y, a, kind, opt in iter_unpack("<hhHHH", parts[b"THINGS"]) if kind == 1)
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
    for tic in range((len(frames)*35+29)//30):
        mask = frames[tic*30//35]
        forward = 50*(bool(mask & 1)-bool(mask & 2))
        side = 50*(bool(mask & 8)-bool(mask & 4))
        buttons = (2048 if mask & 16 else 0) | (128 if mask & 32 else 0)
        data += pack("<BbbHH", 15, forward, side, angle*unit//360, buttons)
    data.append(128)
    return b"\xf0SRB2Replay\x0f"+pack("<BBH", 202, 15, 17)+md5(data).digest()+data


def replays(lookup, files, slots):
    result = {}
    for i in range(1, 4):
        name, frames = inputs(lookup[f"DEMO{i}"].read())
        slot = slots[name]
        result[f"DEMO_{i:03}"] = replay(slot, files[f"Maps/MAP{slot}.wad"], frames)
    return result
