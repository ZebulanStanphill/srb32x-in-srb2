"""Turn external 32X drum cues into ordinary VGM DAC commands."""
from array import array
from struct import pack, pack_into, unpack_from
import subprocess
import sys

from .source import decompress, group


# SRB2 special music slots. Level music has private six-character names.
SONGS = {"NTRO": "_TITLE", "ACLR": "_CLEAR", "1UP": "_1UP", "INVC": "_INV",
         "SHOE": "_SHOES", "DRWN": "_DROWN", "OVER": "_GOVER", "CRED": "_CREDS"}


def music_id(name):
    key = name.removeprefix("VGM_")
    return SONGS.get(key, "32" + key)


def drum(wav):
    # The cartridge mixes both IMA and MS ADPCM instruments.
    proc = subprocess.run(["ffmpeg", "-v", "error", "-f", "wav", "-i", "pipe:0",
                           "-ac", "1", "-ar", "11025", "-f", "s16le", "pipe:1"],
                          input=wav, capture_output=True)
    if proc.returncode or not proc.stdout:
        raise ValueError("FFmpeg could not decode instrument: " + proc.stderr.decode())
    samples = array("h", proc.stdout)
    if sys.byteorder == "big":
        samples.byteswap()
    return samples


def standard_vgm(data, drums):
    if data[:4] != b"Vgm " or unpack_from("<I", data, 4)[0] + 4 != len(data):
        raise ValueError("invalid VGM header")
    pos = 52 + unpack_from("<I", data, 52)[0]
    old_loop = 28 + unpack_from("<I", data, 28)[0]
    header = bytearray(data[:pos])
    commands = bytearray()
    # Four 44.1 kHz VGM clock ticks per PCM sample. Keep fractional waits
    # across frame boundaries so the drums stay synchronized with the FM.
    ticks = 0
    samples = array("i")
    loop = None
    while pos < len(data):
        if pos == old_loop:
            loop = len(commands)
            commands += b"\xe0" + pack("<I", (ticks+3)//4)
        op = data[pos]
        if op == 0x66:
            commands.append(op)
            break
        if op == 0x95:
            _, index, volume, _ = data[pos+1:pos+5]
            start = ticks//4
            instrument = drums[index]
            end = start + len(instrument)
            if end > len(samples):
                samples.extend(array("i", [0]) * (end-len(samples)))
            for j, val in enumerate(instrument, start):
                samples[j] += val * volume
            pos += 5
        elif op in (0x61, 0x62, 0x63) or 0x70 <= op <= 0x7f:
            if op == 0x61:
                wait, = unpack_from("<H", data, pos+1)
                pos += 2
            else:
                wait = {0x62: 735, 0x63: 882}.get(op, op-0x6f)
            # Start each group at the next sample boundary.
            if ticks % 4:
                skip = min(wait, 4 - ticks%4)
                commands.append(0x70 + skip - 1)
                ticks += skip
                wait -= skip
            commands += b"\x84" * (wait//4)
            if wait % 4:
                commands.append(0x80 + wait%4)
            ticks += wait
            pos += 1
        elif op in (0x4f, 0x50, 0x52, 0x53):
            cmd = data[pos:pos+(2 if op < 0x52 else 3)]
            commands += b"\x52\x2b\x80" if cmd[:2] == b"\x52\x2b" else cmd
            pos += len(cmd)
        else:
            raise ValueError(f"unknown VGM command 0x{op:02x}")
    if pos >= len(data) or (old_loop != 28 and loop is None):
        raise ValueError("missing VGM terminator or invalid loop")
    count = (ticks+3)//4
    pcm = bytearray(b"\x80") * count
    for i in range(min(count, len(samples))):
        pcm[i] = max(0, min(255, 128 + (samples[i] >> 14)))
    block = b"\x67\x66\0" + pack("<I", count) + pcm + b"\x52\x2b\x80"
    if loop is not None:
        pack_into("<I", header, 28, len(header)+len(block)+loop-28)
    gd3 = data.find(b"Gd3 ", pos+1)
    end = len(header) + len(block) + len(commands)
    pack_into("<I", header, 20, 0 if gd3 < 0 else end-20)
    result = header + block + commands
    if gd3 >= 0:
        result += data[gd3:]
    pack_into("<I", result, 4, len(result)-4)
    return result


def audio(lumps, files):
    drums = {}
    for i, lump in enumerate(group(lumps, "DS"), 1):
        data = lump.read()
        if lump.name.startswith("DR"):
            if data.startswith(b"RIFF"):
                drums[i] = drum(data)
        else:
            name = lump.name.replace("S3K_", "DSS3K")
            files[f"Sounds/{name}.wav"] = data
    for lump in group(lumps, "68"):
        if lump.name.startswith("VGM_"):
            data = decompress(lump.read())
            files[f"Music/O_{music_id(lump.name)}.vgm"] = standard_vgm(data, drums)
