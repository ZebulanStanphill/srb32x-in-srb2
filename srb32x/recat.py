"""Generate a hardware-accurate 32X Record Attack remix from SRB2's D__RECAT MIDI.

Builds a strict 60 Hz Sega Genesis + 32X VGM 1.60 stream using only the
cartridge's 60 Hz VBlank wait opcode (0x62, 735 samples/frame at 120.00 BPM:
30 VBlanks/beat, 120 VBlanks/bar, 3,840 VBlanks per 32-bar loop), YM2612
(including Channel 3 Extended Mode with four individually keyed operators and
100% hardware ADSR with zero mid-note TL writes), SN76489 (including
Tone-3-clocked white noise), and the 22.05 kHz SH-2 stereo PWM mixer.

All pitched instruments use pure chip synthesis, and all percussion uses only
the cartridge's stock ROM drum bank (slots 1-28, zero extra PWM slots, <= 8
simultaneous PWM voices, exact loop register parity, and zero loop-tail
overhang).

The converter calls render_recat() when SRB2's music.pk3 is available via
--engine or --engine-data. This module can also run standalone:

    python3 -m srb32x.recat SRB32X_v0.2a.zip /path/to/music.pk3 -o build/recat
"""
import argparse
from bisect import bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass
from math import exp, pi, sin
from pathlib import Path
import struct
import zipfile

from . import audio, source
from .chsel import ARRANGERS, C, FM, FRAME, L, PSG, R, SLOTS, Chip, clamp, drum_ids, op, pitch

# Score times are relative to the first full measure. Rounding absolute times
# once keeps every 120 BPM beat split cleanly into two 15-frame eighths.
DOWN = 38
LOOP = DOWN + 8 * 120
END = LOOP + 32 * 120
ALLOWED_OPS = {0x50, 0x52, 0x53, 0x62, 0x95, 0x66}


def load_midi(path):
    """Read Music/D__RECAT from an SRB2 data folder, music.pk3, or raw MIDI file."""
    path = Path(path).expanduser().resolve()
    if path.is_dir():
        path = path / "music.pk3"
    if not path.is_file():
        raise ValueError(f"missing SRB2 music archive: {path}")
    if path.suffix.lower() == ".pk3":
        with zipfile.ZipFile(path) as archive:
            try:
                return archive.read("Music/D__RECAT")
            except KeyError as exc:
                raise ValueError(f"{path} has no Music/D__RECAT") from exc
    return path.read_bytes()


def midi_tracks(data):
    """Read absolute times, including the track-local performance controls."""
    def vlq():
        nonlocal pos
        v = 0
        while True:
            b = data[pos]
            pos += 1
            v = v * 128 + (b & 127)
            if b < 128:
                return v

    if len(data) < 14 or data[:4] != b"MThd":
        raise ValueError("D__RECAT is not a standard MIDI file")
    ppqn = struct.unpack_from(">H", data, 12)[0]
    if ppqn != 960:
        raise ValueError(f"expected 960 PPQN in D__RECAT, got {ppqn}")
    pos = 14
    while pos < len(data):
        if data[pos : pos + 4] != b"MTrk":
            raise ValueError("invalid MIDI track header in D__RECAT")
        end = pos + 8 + struct.unpack_from(">I", data, pos + 4)[0]
        pos += 8
        t, name, status = 0, "", None
        notes, controls, held = [], defaultdict(list), defaultdict(list)
        while pos < end:
            t += vlq()
            if data[pos] & 128:
                status = data[pos]
                pos += 1
            if status is None:
                raise ValueError("missing running status in D__RECAT")
            kind = status >> 4
            if status == 255:
                meta = data[pos]
                pos += 1
                size = vlq()
                if meta == 3:
                    name = data[pos : pos + size].decode("latin1")
                if meta == 81 and int.from_bytes(data[pos : pos + size], "big") != 500000:
                    raise ValueError("unexpected tempo in D__RECAT (expected 120 BPM)")
                pos += size
            elif status in (240, 247):
                size = vlq()
                pos += size
            elif kind in (12, 13):
                pos += 1
            else:
                k, v = data[pos : pos + 2]
                pos += 2
                if kind == 9 and v:
                    held[k].append((t, v))
                elif kind in (8, 9) and held[k]:
                    start, vel = held[k].pop(0)
                    notes.append((start, t, k, vel))
                elif kind == 11:
                    controls[k].append((t, v))
                elif kind == 14:
                    controls["bend"].append((t, (v << 7) + k - 8192))
        yield name, sorted(notes), controls


def frame(t):
    return DOWN + round((t - 1920) / 32)


def wrap(commands, split):
    meta = (
        "Record Attack", "", "Sonic Robo Blast 2", "",
        "Sega Mega Drive / 32X", "", f"clairebun, {ARRANGERS}", "", "", "", "",
    )
    strings = (chr(0).join(meta) + chr(0)).encode("utf-16le")
    tag = b"Gd3 " + struct.pack("<II", 0x100, len(strings)) + strings
    header = bytearray(128)
    struct.pack_into("<4sIII", header, 0, b"Vgm ", 125 + len(commands) + len(tag), 0x160, PSG)
    struct.pack_into("<IIII", header, 20, 109 + len(commands), END * FRAME,
                     split + 100, (END - LOOP) * FRAME)
    struct.pack_into("<IHBBI", header, 36, 60, 9, 16, 0, FM)
    struct.pack_into("<I", header, 52, 76)
    return bytes(header + commands + b"\x66" + tag)


# Pure YM2612 hardware ADSR patches (zero mid-note TL stepping).
SLAP = (
    4, 5,
    op(4, 19, 31, 11, 0, 15, 4, 3), op(2, 3, 31, 10, 1, 9, 1, 2),
    op(2, 24, 31, 10, 0, 14, 3, 2), op(1, 5, 31, 10, 0, 7, 1, 2),
)
POP = (
    4, 5,
    op(5, 22, 31, 11, 0, 17, 6, 2), op(2, 8, 31, 10, 1, 14, 3, 2),
    op(2, 23, 31, 10, 0, 13, 3, 2), op(1, 4, 31, 9, 0, 9, 2, 2),
)
HORN = (
    4, 5,
    op(1, 21, 24, 7, 1, 11, 2, 0), op(1, 7, 28, 6, 1, 6, 1, 0),
    op(1, 25, 22, 6, 5, 9, 1, 0), op(2, 9, 25, 6, 5, 6, 1, 0),
)
BONE = (
    4, 5,
    op(1, 23, 24, 6, 5, 10, 1), op(1, 8, 25, 6, 5, 7, 1),
    op(2, 27, 21, 6, 2, 9, 1), op(1, 12, 24, 6, 2, 6, 1),
)
TINE = (
    4, 4,
    op(1, 29, 31, 5, 1, 11, 3, 2), op(1, 10, 30, 5, 1, 10, 3, 3),
    op(5, 32, 31, 6, 6, 16, 6, 3), op(2, 14, 31, 5, 5, 11, 4, 4),
)
CHANK = (
    4, 5,
    op(1, 22, 31, 10, 0, 15, 4, 3), op(1, 12, 31, 9, 0, 12, 4, 5),
    op(3, 26, 31, 10, 2, 17, 6, 5), op(2, 13, 31, 9, 2, 14, 5, 5),
)
PICK = (
    4, 5,
    op(1, 24, 31, 7, 0, 13, 3, 2), op(1, 9, 31, 7, 0, 9, 2, 2),
    op(3, 27, 31, 8, 6, 15, 5, 4), op(2, 12, 31, 7, 6, 11, 3, 3),
)
SAW = (
    4, 5,
    op(1, 23, 26, 6, 2, 9, 1), op(1, 7, 27, 5, 2, 7, 1),
    op(1, 25, 24, 6, 6, 10, 1), op(2, 10, 27, 5, 6, 7, 1),
)
PULSE = (
    4, 3,
    op(2, 26, 31, 5, 1, 9, 1), op(1, 9, 28, 5, 1, 6, 1, 2),
    op(3, 32, 31, 6, 5, 11, 2), op(1, 12, 28, 5, 5, 7, 1, 2),
)
ECHO = (
    4, 3,
    op(1, 29, 24, 4, 6, 10, 2), op(1, 16, 23, 4, 6, 9, 2, 2),
    op(3, 35, 26, 4, 2, 12, 4), op(2, 20, 24, 4, 2, 10, 3, 2),
)
STRINGS = (
    4, 4,
    op(1, 26, 18, 4, 2), op(1, 13, 17, 4, 2),
    op(2, 32, 19, 4, 6), op(2, 16, 18, 4, 6),
)
# Four-drawbar Hammond B3 organ paired with Leslie rotary vibrato.
DRAWBAR = (
    7, 5,
    op(1, 11, 29, 6), op(2, 13, 29, 6, 1),
    op(3, 16, 30, 6, 5, 11, 2), op(4, 20, 31, 6, 2, 13, 4),
)
# FM3's four individually keyed operators.
KEY = op(1, 15, 31, 6, 0, 10, 3, 3)
PAD = op(1, 19, 17, 4, 1)
REED = op(1, 16, 26, 6, 5)
PLUCK = op(1, 17, 31, 9, 2, 12, 3, 4)


@dataclass
class Voice:
    start: int
    stop: int
    key: int
    patch: tuple | str
    trim: int
    pan: int
    cents: float
    scoop: float
    source_tick: int


class Band:
    def __init__(self, tracks):
        self.parts = {name: (notes, ctrl) for name, notes, ctrl in tracks}
        self.notes = defaultdict(list)
        self.hits = defaultdict(list)

    def chords(self, name):
        notes = self.parts.get(name, ([], None))[0]
        grouped = defaultdict(list)
        for t, e, k, v in notes:
            if frame(t) < END:
                grouped[t].append((k, e, v))
        for t, pitches in sorted(grouped.items()):
            bar, tick = divmod(t - 1920, 3840)
            keys, ends, vels = zip(*sorted(pitches))
            yield t, bar % 32, tick / 240, keys, frame(max(ends)) - frame(t), max(vels)

    def add(self, lane, tick, dur, key, patch, trim=0, pan=C, cents=0, scoop=0, delay=0):
        start = max(1, frame(tick) + delay)
        if start < END:
            self.notes[lane].append(
                Voice(start, start + dur, key, patch, trim, pan, cents, scoop, tick)
            )

    def wheel(self, name, cc, t):
        if name not in self.parts:
            return 0
        values = self.parts[name][1][cc]
        i = bisect_right(values, (t, 9999))
        if not i:
            return 0
        a, x = values[i - 1]
        if i == len(values):
            return x
        b, y = values[i]
        return x + (y - x) * (t - a) / (b - a) if b - a < 150 else x

    def tune(self, n, age):
        cent = n.cents + n.scoop * exp(-age / 1.22)
        if n.patch == DRAWBAR:
            cent += min(1, age / 6) * 7.5 * sin(2 * pi * 6.25 * age / 60)
        elif n.patch in (HORN, BONE, STRINGS, PAD):
            rate = 4.85 if n.patch == HORN else 5.3
            cent += min(1, max(0, age - 5) / 15) * 6.5 * sin(2 * pi * rate * age / 60)
        if n.patch in (SAW, ECHO, PULSE, "lead", "pulse", "trail"):
            tick = n.source_tick + 32 * age
            name = "Saw" if n.source_tick < 94080 else "Square"
            cent += 200 * self.wheel(name, "bend", tick) / 8192
            depth = self.wheel(name, 1, tick) / 127
            cent += (3.5 * min(1, age / 8) + 24 * depth) * sin(2 * pi * 5.45 * age / 60)
        return n.key + cent / 100


def rhythm(b):
    for t, bar, s, keys, d, v in b.chords("Bass"):
        pop = bar >= 8 and d <= 5 and t >= 1920
        accent = s % 4 == 0 or t < 1920
        b.add(
            0, t, d + (3 if pop or bar < 8 else 0), keys[0], POP if pop else SLAP,
            (3 if pop else 5) + (1 if v < 120 else 0) - accent,
            scoop=55 if pop else 34,
        )
    for t, bar, s, keys, d, v in b.chords("Piano"):
        top = keys[-1]
        turnaround = (bar == 30 and s == 15) or (bar == 31 and s == 7)
        if bar < 16 or turnaround or (bar == 31 and s >= 11):
            b.add(
                5, t, d + 2, top, TINE,
                -4 if turnaround or bar == 31 else (-1 if bar < 8 else -3),
                R if turnaround else L, -3,
            )
        if bar < 8:
            b.add(6, t, d + 1, keys[0], KEY, -1, cents=4)
        else:
            for i, k in enumerate(keys):
                if bar >= 24 and i == 1:
                    continue
                if turnaround or bar == 31:
                    trim = -2
                elif bar == 30:
                    trim = -3 if i == 2 else 0
                else:
                    trim = 2 if bar >= 24 else 0
                b.add(6 + i, t, d + 2, k, KEY, trim, cents=(-3, 2, 5)[i])
            if len(keys) == 1 and bar < 23:
                b.add(11, t, d, top, "glint", 2)
    for t, bar, s, keys, d, v in b.chords("Guitar"):
        mute = d <= 3
        pick = (int(s) + bar) % len(keys)
        b.add(
            4, t, d, keys[pick], CHANK,
            (6 if mute else -2) - (1 if 16 <= bar < 24 else 0),
            R, 4, 28 if mute else 14,
        )
        if bar < 15 and len(keys) > 1:
            b.add(7 if bar < 8 else 9, t, d, keys[1 - pick], PLUCK, 7 if mute else 2, cents=-4)
    for t, bar, s, keys, d, v in b.chords("Guitar 2"):
        if bar < 16:
            b.add(1, t, d + 2, keys[0], PICK, -3, R, -2, -26 if s in (2, 8) else 14)
            if bar < 12:
                b.add(3, t, d, keys[0], ECHO, -2, L, 6, delay=11)
        elif bar < 24:
            b.add(3, t, d, keys[0], PICK, -2, L, -3, 16)
        else:
            b.add(9, t, d, keys[0], PLUCK, -4 if bar == 30 else -1, cents=2)


def fanfare(b):
    for name, lane, patch, pan in [("Brass", 1, HORN, R), ("Brass 2", 3, BONE, L)]:
        for t, bar, s, keys, d, v in b.chords(name):
            k = keys[0]
            held = d > 12
            trim = (-2 if held else -1) if lane == 1 else (0 if held else 1)
            b.add(lane, t, d, k, patch, trim, pan,
                  3 if lane == 1 else -5, -42 if held else -23)
            if lane == 1:
                b.add(10, t, d, k, "brass", 0, cents=-6, scoop=-30)
                if t < 1920 or bar == 31:
                    b.add(4, t, min(d, 8), k, HORN, 6, C, 8, -17, delay=1)
                if held:
                    b.add(11, t, 21, k + 12, "glint", 4, delay=2)


def strings(b):
    for t, bar, s, keys, d, v in b.chords("Piano"):
        if 12 <= bar < 15 and (s == 0 or s == 15 and len(keys) == 3):
            b.add(3, t, 126, keys[0], STRINGS, -2, L, -6)
            if len(keys) > 1:
                b.add(11, t, 110, keys[1], "wash", 1, cents=6)
    for t, bar, s, keys, d, v in b.chords("Strings"):
        if bar < 8:
            for i, k in enumerate(keys):
                b.add(8 + i, t, d, k, PAD, 2, cents=6 - i * 11)
        elif bar == 15:
            b.add(3, t, d, keys[0], STRINGS, -2, L, -5)
            b.add(9, t, d, keys[-1], PAD, -3, cents=5)
        elif bar < 24:
            b.add(9, t, d, keys[0], PAD, -2, cents=-4)
            b.add(11, t, d, keys[-1], "wash", 1, cents=5)
        else:
            limit = min(d, max(1, frame(1920 + 30 * 3840 + 15 * 240) - frame(t)))
            b.add(5, t, limit, keys[0], STRINGS, -2, R, 4)
            b.add(11, t, limit, keys[-1], "wash", 2, cents=-5)


def solo(b):
    for t, bar, s, keys, d, v in b.chords("Saw"):
        k = keys[0]
        b.add(1, t, d + 1, k, SAW, -3, C)
        b.add(10, t, d, k, "lead", 0, cents=-7)
        b.add(5, t, d + 2, k, ECHO, -5, R if (bar + s // 8) % 2 == 0 or bar % 2 else L, 7, delay=11)
        if bar in (17, 19, 21) and s < 10:
            b.add(11, t, d + 1, k, "trail", 2, cents=-8, delay=22)
    for t, bar, s, keys, d, v in b.chords("Square"):
        k = keys[0]
        b.add(1, t, d, k, PULSE, -1, C, -4)
        b.add(10, t, d, k, "pulse", 0, cents=4)
    for t, bar, s, keys, d, v in b.chords("Organ"):
        if bar == 31:
            riff = len(keys) == 1
            b.add(3, t, d, keys[-1], DRAWBAR, -4 if riff else -3, L, -5 if riff else -3)
            if riff:
                b.add(5, t, d, keys[-1], DRAWBAR, -3, R, 5)
                b.add(7, t, d, keys[-1], REED, -2)
                b.add(11, t, d, keys[-1], "pulse", -1, cents=4)
            else:
                b.add(7, t, d, keys[0], REED, -2)
                if len(keys) >= 3:
                    b.add(9, t, d, keys[1], REED, -2)
                b.add(11, t, min(d, 24), keys[-1], "pulse", 0 if s >= 7 else -1, cents=4)
        else:
            b.add(3, t, d, keys[-1], DRAWBAR, -1, L, -3)
            if len(keys) >= 2:
                b.add(7, t, d, keys[0], REED, 0)


def drums(b, ids):
    def hit(tick, name, vol, pan=128, lag=0):
        b.hits[frame(tick) + lag].append((ids["DR" + name], vol, pan))

    perc = b.parts.get("Percussion", ([], None))[0]
    for t, _, k, v in perc:
        if frame(t) >= END:
            break
        measure, tick = divmod(t - 1920, 3840)
        s, bar = tick / 240, measure % 32
        if k == 36:
            hit(t, "KICK2", 41 if s in (0, 8) else 35)
            if s in (0, 8):
                hit(t, "KICK1", 17)
        elif k == 40:
            fill = bar == 7 or (bar == 31 and s >= 8)
            hit(t, "SNARE1" if fill else "SNARE2",
                (29 if v < 110 else 37) if fill else 46,
                122 if s < 8 else 132)
            if not fill:
                hit(t, "CLAP1", 23 if bar < 24 else 26, 196 if s == 4 else 60, 1)
        elif k == 39:
            hit(t, "CLAP1", 33, 57 if s == 14 else 196)
        elif k in (42, 46):
            loud = k == 46
            b.add(
                12, t, 8 if loud else 4, 4 if loud else 3,
                "open" if loud else "hat",
                2 if v < 110 else int(s % 2 == 1),
            )
            if loud and (bar >= 8 or bar < 4):
                # Keep bar 7 clear of DROHAT1 so no hi-hat tail crosses the loop point.
                if "DROHAT1" in ids and bar not in (7, 15, 23, 31) and s in (6, 14):
                    hit(t, "OHAT1", 19 if bar < 24 else 21, 196 if s < 8 else 60)
                else:
                    hit(t, "TMBRN1", 15 if bar < 24 else 17, 46 if s < 8 else 208)
        elif k in (51, 53):
            hit(t, "BONGO1" if s == 2 else "BONGO2",
                36 if k == 53 else 30, 195 if s == 2 else 56)
        elif k in (49, 55):
            hit(t, "CYMCR1", 29 if k == 49 else 26, 160 if bar % 8 < 4 else 92)
        elif k in (47, 45, 43, 41):
            i = (47, 45, 43, 41).index(k)
            name = ("TOM1", "TOM2", "TOM3", "TOM4")[i]
            if v < 127:
                name = "TOM6" if t < 880 else "TOM5"
            vol = 38 if v < 127 else (59, 56, 55, 46)[i]
            if bar == 7 and s >= 12:
                name = ("CONGA2", "TOM6", "TOM5", "KICK1")[i]
                vol = (51, 51, 55, 34)[i]
            hit(t, name, vol, (49, 99, 158, 201)[i])

    for measure in range(40):
        base = 1920 + 3840 * measure
        bar = measure % 32
        if bar < 7:
            for s in (0, 8):
                if s == 0 or bar < 4:
                    hit(base + 240 * s, "KICK2", 40)
                    hit(base + 240 * s, "KICK1", 17)
            if bar < 4:
                for s in (4, 12):
                    hit(base + 240 * s, "SNARE3", 39, 131)
        elif 8 <= bar < 31:
            step = 11 if bar % 2 == 0 else 7
            hit(base + 240 * step, "KICK1", 21)
            if bar % 2:
                hit(base + 240 * 11, "CONGA1", 25, 62)
                hit(base + 240 * 13, "CONGA2", 24, 184)
            if bar >= 16:
                hit(base + 240 * 6, "TMBRN1", 12, 190)
                hit(base + 240 * 14, "TMBRN1", 13, 56)


def play(chip, b, lane, n, age, duration):
    if age == duration:
        if lane < 10:
            chip.gate(lane, False)
        else:
            chip.volume(3 if lane == 12 else lane - 10, 15)
        return
    if lane == 12:
        curve = (5, 6, 7, 8, 9, 11, 13, 14) if n.patch == "open" else (6, 8, 11, 14)
        chip.divider(2, n.key + age // 3)
        chip.volume(3, n.trim + curve[age])
        return
    key = b.tune(n, age)
    if lane >= 10:
        att = {
            "brass": 5.5 + min(age / 18, 3),
            "glint": 6.0 + age * 0.56,
            "lead": 6.0 + min(age / 12, 2.5),
            "trail": 6.0 + age * 0.28,
            "pulse": 5.0 + min(age / 16, 1.5) + max(0, (age - 32) / 10),
            "wash": 8.5 - 2 * sin(pi * age / duration),
        }[n.patch]
        chip.divider(lane - 10, clamp(PSG / (32 * pitch(key)), 1, 1023))
        chip.volume(lane - 10, n.trim + att + max(0, 4 - duration + age))
        return
    if not age:
        if lane < 6:
            chip.patch(lane, n.patch, n.pan)
            for i, params in enumerate(n.patch[2:]):
                carrier = i in (1, 3) or n.patch[0] == 7
                chip.level(lane, i, params[1] + (n.trim if carrier else 0))
        else:
            for row, v in enumerate(n.patch, 3):
                chip.ym(0, row * 16 + SLOTS[lane - 6] + 2, v + (n.trim if row == 4 else 0))
    chip.frequency(lane, key)
    if not age:
        chip.gate(lane, True)


def compile_vgm(b):
    chip = Chip()
    events = defaultdict(list)
    for lane, notes in b.notes.items():
        notes.sort(key=lambda n: n.start)
        for i, n in enumerate(notes):
            stop = min(n.stop, END - 1)
            if i + 1 < len(notes):
                stop = min(stop, notes[i + 1].start - 1)
            if stop <= n.start:
                raise ValueError(f"overlapping or zero-length note on lane {lane}: {n}")
            for f in range(n.start, min(END, stop + 1)):
                events[f].append((f != stop, lane, n, f - n.start, stop - n.start))
    out = bytearray()
    split = None
    for f in range(END):
        if f == LOOP:
            split = len(out)
        for _, lane, n, age, d in sorted(events[f]):
            play(chip, b, lane, n, age, d)
        for hit in b.hits[f]:
            chip.data.extend((0x95, 0, *hit))
        out += chip.data
        chip.data.clear()
        out.append(0x62)
    return wrap(out, split)


def verify(data, bank):
    """Verify VGM 1.60 layout, strict 60 Hz 0x62 waits, stock ROM drums, zero mid-note TL writes,
    exact loop register parity, and <= 8 concurrent 32X PWM voices."""
    _, ticks, loop, hits = audio.split_music(data)
    if (loop, ticks) != (LOOP * FRAME, END * FRAME):
        raise ValueError(f"unexpected VGM_RECAT layout: loop={loop}, ticks={ticks}")
    if struct.unpack_from("<I", data, 8)[0] != 0x160:
        raise ValueError("VGM_RECAT is not VGM 1.60")
    if struct.unpack_from("<I", data, 24)[0] != ticks:
        raise ValueError("VGM_RECAT header total samples mismatch")
    if struct.unpack_from("<I", data, 32)[0] != ticks - loop or ticks - loop != 3840 * FRAME:
        raise ValueError("VGM_RECAT loop length is not 3,840 VBlanks")
    if hits != audio.playable(hits, bank):
        raise ValueError("VGM_RECAT references unplayable PWM slots")
    if not all(1 <= slot <= 28 for _, slot, _, _ in hits):
        raise ValueError("VGM_RECAT uses non-stock PWM drum slots")
    if audio.extend(hits, bank, ticks, loop)[:2] != (ticks, loop):
        raise ValueError("PWM drum tail overhangs VGM_RECAT loop boundary")
    tag = 20 + struct.unpack_from("<I", data, 20)[0]
    if data[tag : tag + 4] != b"Gd3 ":
        raise ValueError("missing GD3 tag in VGM_RECAT")
    gd3_fields = data[tag + 12 :].decode("utf-16le").split(chr(0))[:8:2]
    if gd3_fields != ["Record Attack", "Sonic Robo Blast 2", "Sega Mega Drive / 32X", f"clairebun, {ARRANGERS}"]:
        raise ValueError(f"unexpected GD3 tags in VGM_RECAT: {gd3_fields!r}")

    ops, regs, changes = Counter(), {}, set()
    latch, snapshot = None, None
    split = struct.unpack_from("<I", data, 28)[0] + 28
    for pos, code, clock in audio.commands(data):
        if pos == split:
            snapshot = regs.copy(), latch
        if clock % FRAME != 0:
            raise ValueError(f"off-VBlank event at sample {clock}")
        if code not in ALLOWED_OPS:
            raise ValueError(f"unsupported VGM opcode 0x{code:02x} at sample {clock}")
        ops[code] += 1
        if code in (0x52, 0x53):
            r, v = data[pos + 1 : pos + 3]
            if r == 0x28:
                pin = v & 7
                if pin != 2:
                    if (clock, pin) in changes:
                        raise ValueError(f"same-frame FM key collision on pin {pin} at {clock}")
                    changes.add((clock, pin))
                regs["key", pin] = v & 240
            else:
                if 0x40 <= r < 0x50:
                    pin = 4 * (code - 0x52) + r % 4
                    mask = 16 << SLOTS.index((r - 0x40) & 12)
                    if regs.get(("key", pin), 0) & mask:
                        raise ValueError(f"mid-note TL write on pin {pin} reg 0x{r:02x} at {clock}")
                regs[code, r] = v
        elif code == 0x50:
            v = data[pos + 1]
            if v & 128:
                latch = (v >> 4) & 7
                regs["psg", latch] = v & 15
            else:
                if latch not in (0, 2, 4):
                    raise ValueError(f"unexpected PSG data byte for latch {latch}")
                regs["psg", latch] |= v << 4
    if not {0x62, 0x66} <= set(ops):
        raise ValueError("VGM_RECAT missing 60 Hz waits or terminator")
    if (regs, latch) != snapshot:
        raise ValueError("VGM_RECAT loop register parity mismatch")

    peak, active = 0, []
    for clock, index, _, _ in hits + [(t + ticks - loop, *h) for t, *h in hits if t >= loop]:
        active = [off for off in active if off > clock // 2]
        active.append(clock // 2 + len(bank[index]))
        peak = max(peak, len(active))
        if peak > 8:
            raise ValueError(f"VGM_RECAT exceeds 8 concurrent 32X PWM voices ({peak} at {clock})")
    return peak


def build(midi, lumps, base_drums=None):
    """Build VGM_RECAT bytes from D__RECAT MIDI and ROM lumps without mutating base_drums."""
    bank = audio.drum_bank(lumps) if base_drums is None else base_drums
    ids = drum_ids(lumps, bank)
    b = Band(midi_tracks(midi))
    for part in (rhythm, fanfare, strings, solo):
        part(b)
    drums(b, ids)
    vgm = compile_vgm(b)
    verify(vgm, bank)
    return vgm


def render_recat(gme, lumps, drums_bank, midi, tempo=1.0):
    """Build VGM_RECAT and render Music/O_32RECA.ogg through audio.render()."""
    vgm = build(midi, lumps, base_drums=drums_bank)
    song = audio.render(gme, vgm, drums_bank, tempo, "32RECA")
    return vgm, song


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="v0.2a ZIP, 32X ROM, or big-endian WAD")
    parser.add_argument("music", type=Path, help="SRB2 data directory, music.pk3, or D__RECAT MIDI")
    parser.add_argument("-o", "--output", type=Path, default=Path("build/recat"), metavar="DIR",
                        help="directory for VGM_RECAT.vgm and O_32RECA.ogg (default: %(default)s)")
    args = parser.parse_args()
    audio.check_tools()
    lumps = source.load(args.source)
    drums_bank = audio.drum_bank(lumps)
    midi = load_midi(args.music)
    gme = audio.load_gme()
    first = next(l for l in source.group(lumps, "68") if l.name.startswith("VGM_"))
    tempo = audio.clock_ratio(gme, source.decompress(first.read()))
    vgm, song = render_recat(gme, lumps, drums_bank, midi, tempo)
    args.output.mkdir(parents=True, exist_ok=True)
    vgm_path = args.output / "VGM_RECAT.vgm"
    ogg_path = args.output / "O_32RECA.ogg"
    vgm_path.write_bytes(vgm)
    ogg_path.write_bytes(song)
    print(f"Wrote {vgm_path} ({len(vgm):,} bytes) and {ogg_path} ({len(song):,} bytes)")


if __name__ == "__main__":
    main()
