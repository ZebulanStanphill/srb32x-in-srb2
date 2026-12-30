"""Generate a hardware-accurate 32X NiGHTS Mode menu arrangement from SRB2's D__NITAT MIDI.

Builds a strict 60 Hz Sega Genesis + 32X VGM 1.60 stream using only the
cartridge's 60 Hz VBlank wait opcode (0x62, 735 samples/frame at exact
135.000 BPM: 36 MIDI ticks/VBlank, 2,560 VBlanks per 24-bar loop), YM2612
(Algorithm 4 paired octave carriers, Channel 3 Extended Mode with four
individually keyed operators, and 100% hardware ADSR with zero active-operator
TL writes), SN76489 (inharmonic ride bell partials and Tone-3-clocked white
noise), and the 22.05 kHz SH-2 stereo PWM mixer.

All pitched instruments use pure chip synthesis, and all percussion uses only
the cartridge's untouched stock ROM drum bank (slots 1-28, zero extra PWM
slots, <= 8 simultaneous PWM voices, exact loop register parity, and zero
loop-tail overhang).

The converter calls render_nitat() when SRB2's music.pk3 is available via
--engine or --engine-data. This module can also run standalone:

    python3 -m srb32x.nitat SRB32X_v0.2a.zip /path/to/music.pk3 -o build/nitat
"""
import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass
from math import exp, pi, sin
from pathlib import Path
import struct
import zipfile

from . import audio, recat, source
from .chsel import ARRANGERS, C, FM, FRAME, L, PSG, R, SLOTS, Chip, drum_ids, op

INTRO, BAR = 1920, 3840
FORM = 24 * BAR
LOOP = (INTRO + BAR) // 36  # 160 VBlanks: after the two-beat roll and bar 0.
END = LOOP + 2560           # 2,720 VBlanks: exact 24-bar / 2,560-VBlank loop.
CREDITS = ("NiGHTS Mode", "Sonic Robo Blast 2", "Sega Mega Drive / 32X", f"clairebun, Arrow, {ARRANGERS}")
TRACK_NAMES = [
    "Transport", "Drumkit", "Bass", "SpikeyGrand", "Lead", "Lead 2",
    "Synthetic Pluck", "Synthetic Pluck", "Dynamic Synth Bell", "Ageless Exposition",
]


def _require(ok, message):
    if not ok:
        raise ValueError(message)


def load_midi(path):
    """Read Music/D__NITAT from an SRB2 data folder, music.pk3, or raw MIDI file."""
    path = Path(path).expanduser().resolve()
    if path.is_dir():
        path = path / "music.pk3"
    if not path.is_file():
        raise ValueError(f"missing SRB2 music archive: {path}")
    if path.suffix.lower() == ".pk3":
        with zipfile.ZipFile(path) as archive:
            try:
                return archive.read("Music/D__NITAT")
            except KeyError as exc:
                raise ValueError(f"{path} has no Music/D__NITAT") from exc
    return path.read_bytes()


def frame(tick):
    # Exactly 36 MIDI ticks per 60 Hz frame at 135.000 BPM / 960 PPQN.
    return (tick + 18) // 36


def score(data):
    """Parse D__NITAT MIDI and validate its 135 BPM, 24-bar loop, and octave pairs."""
    marker = bytes.fromhex("ff510306c81c")
    _require(data.count(marker) == data.count(b"\xff\x51\x03") == 1, "expected 135 BPM in D__NITAT")
    tracks = list(recat.midi_tracks(data.replace(marker, bytes.fromhex("ff510307a120"))))
    _require([name for name, _, _ in tracks] == TRACK_NAMES, "unexpected D__NITAT track layout")
    parts = [[n for n in ns if n[0] < INTRO + FORM + BAR] for _, ns, _ in tracks]
    for notes in parts:
        first = [n for n in notes if INTRO <= n[0] < INTRO + BAR]
        repeat = [(t - FORM, e - FORM, k, v) for t, e, k, v in notes if t >= INTRO + FORM]
        _require(first == repeat, "bar 24 differs from bar 0 in D__NITAT")
    for lo, hi in ((parts[5], parts[4]), (parts[6], parts[7]), (parts[3][::2], parts[3][1::2])):
        _require([(t, e, k + 12, v) for t, e, k, v in lo] == hi, "octave pair differs in D__NITAT")
    parts[3] = parts[3][::2]  # Lower key of each validated SpikeyGrand octave.
    return parts


# Algorithm 4 gives two independent modulator/carrier pairs. MUL 1 and 2
# reproduce the source octaves on a common gate with 100% hardware ADSR.
BASS = (4, 5,
        op(3, 20, 31, 11, 0, 17, 5, 3), op(2, 11, 31, 9, 0, 13, 3, 2),
        op(1, 25, 31, 11, 0, 13, 4, 2), op(1, 4, 31, 9, 0, 9, 1, 1))
PLUCK = (4, 4,
         op(3, 21, 31, 12, 0, 18, 6, 4), op(1, 15, 31, 9, 0, 13, 4, 5),
         op(6, 25, 31, 12, 0, 19, 5, 5), op(2, 15, 30, 9, 0, 14, 3, 6))
BELL = (4, 2,
        op(3, 28, 31, 11, 0, 17, 6, 4), op(1, 13, 29, 8, 0, 12, 3, 5),
        op(7, 28, 31, 11, 1, 18, 5, 5), op(2, 16, 31, 9, 2, 16, 5, 6))
LEAD = (4, 5,
        op(1, 22, 26, 6, 0, 11, 2, 1), op(1, 10, 25, 5, 0, 8, 1, 1),
        op(2, 24, 27, 6, 0, 10, 2, 2), op(2, 10, 26, 5, 0, 8, 1, 1))
GLOW = (4, 3,
        op(2, 25, 22, 5, 0, 9, 2, 1), op(1, 15, 22, 4, 1, 7, 1, 2),
        op(4, 31, 23, 5, 0, 11, 2, 2), op(2, 13, 22, 4, 2, 7, 1, 2))
# Wet, airy dotted-eighth stereo echo for the rests after held Lead notes.
ECHO = (4, 2,
        op(2, 29, 23, 4, 1, 10, 2, 2), op(1, 18, 22, 4, 1, 8, 2, 2),
        op(4, 34, 24, 4, 5, 12, 3, 2), op(2, 16, 22, 4, 5, 8, 2, 2))
PIANO = (4, 6,
         op(3, 17, 31, 10, 0, 13, 4, 3), op(1, 12, 31, 7, 0, 11, 3, 5),
         op(8, 18, 31, 10, 0, 15, 5, 4), op(2, 9, 31, 7, 0, 10, 3, 4))
HAMMER = (4, 5,
          op(7, 18, 31, 10, 0, 16, 6, 3), op(2, 9, 31, 6, 2, 12, 4, 4),
          op(12, 19, 31, 10, 0, 17, 6, 4), op(4, 6, 31, 6, 3, 13, 4, 5))
PAD = (7, 3, *(op(1, tl, ar, 4) for tl, ar in ((13, 12), (12, 11), (13, 12), (14, 11))))
# In Bars 0-7 and 24, the four FM3 operators rotate catching left-ear bell reflections.
DUST = (7, 1, *(op(1, 24, 25, 6, 0, 13, 5, 6) for _ in range(4)))
CHORDS = ((60, 65, 67, 72), (60, 63, 67, 70))


@dataclass(frozen=True)
class Note:
    start: int
    end: int
    key: int
    patch: tuple
    pan: int
    trim: int
    cents: float
    scoop: float


def arrange(parts):
    lines = defaultdict(list)

    def add(lane, patch, pan, trim, cents, scoop, delay=0, extra=0):
        lines[lane].append(Note(frame(t) + delay, frame(e) + delay + extra, key,
                                patch, pan, trim, cents, scoop))

    for track in (2, 3, 5, 6, 8, 9):
        for t, e, key, _ in parts[track]:
            measure, tick = divmod(t - INTRO, BAR)
            bar, step = measure % 24, tick // 240
            accent = step in (0, 8)
            if track == 2:
                add(0, BASS, C, (2 if bar >= 16 else 0) + int(not accent), 0, 39, extra=-1)
            elif track == 3:
                add(1, PIANO, C, int(not accent), -3, 12)
                add(5, HAMMER, L if (bar + step // 8) % 2 else R, int(not accent), 8, 9, 2, 2)
            elif track == 5:
                held = e - t > 1000
                lift = -1 if bar >= 8 else 0
                pan_g = R if (bar + step // 8) % 2 else L
                add(1, LEAD, C, lift - int(held), -3, -22, extra=1)
                if held:
                    f0 = frame(t)
                    lines[5].append(Note(f0 + 1, f0 + 19, key, GLOW, pan_g, lift, 7, -12))
                    lines[5].append(Note(f0 + 20, frame(e) + 18, key, ECHO, C ^ pan_g, lift + 1, -7, -6))
                else:
                    add(5, GLOW, pan_g, lift, 7, -13, 1, -1)
            elif track == 6:
                add(3, PLUCK, L, (0, 3, -1, 2)[step % 4] + int(bar >= 16), -3, 9)
            elif track == 8:
                add(4, BELL, R, (2, 1, 0, 2)[step % 4] + int(key >= 77), 4, 3)
                if bar < 8 and (bar != 7 or step < 12):
                    delay = 10
                    if bar == 0 and step >= 14:
                        continue
                    start = frame(t) + delay
                    stop = min(start + 13, frame(INTRO + (measure + 1) * BAR) - 1) if bar == 0 else start + 13
                    lines[6 + step % 4].append(Note(start, stop, key, DUST, L, 0, -7, 0))
            else:
                _require(bar in (8, 16), "unexpected pad entrance in D__NITAT")
                index = CHORDS[bar // 8 - 1].index(key)
                mid = t + 4 * BAR
                f0, fm, f1 = frame(t), frame(mid), frame(e)
                c = (-5.5, 3.5, -2.5, 6.0)[index]
                lines[6 + index].append(Note(f0 + index, fm - 2, key, PAD, C, 0, c, 0))
                lines[6 + index].append(Note(fm + index, f1 - 2, key, PAD, C, 0, c, 0))
    return lines


def drums(notes, ids):
    hits, noise, ride = defaultdict(list), {}, {}

    def hit(name, vol, pan=128, lag=0):
        hits[f + lag].append((ids["DR" + name], vol, pan))

    def hiss(curve):
        for j, level in enumerate(curve):
            noise[f + j] = min(level, noise.get(f + j, 15))

    for t, _, k, vel in notes:
        f = frame(t)
        measure, tick = divmod(t - INTRO, BAR)
        bar, s = measure % 24, tick // 240
        if t < INTRO:
            if k == 40:
                hit("SNARE1" if 0 < t < 960 else "SNARE2", round(33 * (vel / 127) ** 1.65),
                    98 + round(60 * t / INTRO))
                if t == 0 or t >= 960:
                    hit("CLAP1", 17, 158 if t < 1200 else 98)
            elif k in (52, 57):
                hit("CYMCR1", 24 if k == 52 else 26, 73 if k == 52 else 182)
            elif k == 46:
                hiss((7, 8, 9, 10, 11, 12, 13, 14))
            continue
        if k == 35:
            hit("KICK2", 40 if s in (0, 8) else 35)
            if s in (0, 8):
                hit("KICK1", 15)
        elif k == 40:
            fill = s >= 14
            hit("SNARE1" if fill else "SNARE2", 33 if fill else 42, 119 if s in (4, 14) else 136)
        elif k == 39:
            hit("CLAP1", 17 if s >= 14 else 24, 63 if s in (4, 15) else 192, 1)
        elif k == 49:
            hit("CYMCR1", 36, 151 if bar != 8 else 102)
        elif k in (69, 70):
            # End the PWM shaker before the splice; PSG carries the final 16th pickup.
            if not (bar == 0 and s >= 14 or bar == 23 and s == 15):
                hit("TMBRN1", (14, 9, 18, 11)[s % 4] if bar < 16 else (8, 7, 10, 7)[s % 4],
                    (104, 51, 182, 212)[s % 4] if bar % 2 == 0 else (151, 204, 73, 43)[s % 4])
            elif s == 15:
                hiss((9, 11, 13))
        elif k == 42:
            hiss((8, 10, 12, 14) if s % 4 == 0 else (10, 12, 14))
        elif k == 46:
            hiss((6, 7, 8, 9, 11, 12, 13))
        elif k == 53:
            # Two quiet inharmonic PSG partials supply the ride bell attack.
            for j, att in enumerate((7, 8, 10, 11, 13, 14)):
                ride[f + j] = att
            hiss((9, 11, 12, 13))
        elif k == 59:
            hit("CYMCR1", 17 if s in (2, 10) else 13, 182 if s < 8 else 76)
            hiss((8, 9, 10, 11, 12, 13, 14))
    return hits, noise, ride


def pitch_at(n, age):
    cents = n.cents + n.scoop * exp(-age / 1.08)
    if n.patch in (LEAD, GLOW, ECHO):
        rate = 5.3 if n.patch == LEAD else (5.0 if n.patch == GLOW else 4.7)
        cents += min(1, max(0, age - 4) / 12) * 6.5 * sin(2 * pi * age * rate / 60)
    if n.patch == PAD:
        cents += 5.2 * sin(2 * pi * age * (0.37 + n.key / 280) / 60) + 1.8 * sin(2 * pi * age * 3.9 / 60)
    return n.key + cents / 100


def compile_vgm(lines, percussion):
    hits, noise, ride = percussion
    chip = Chip()
    modes = {
        frame(INTRO): (DUST, L),
        frame(INTRO + 8 * BAR) - 1: (PAD, C),
        frame(INTRO + FORM) + 8: (DUST, L),
    }
    for channel, period in enumerate((43, 31, 4)):
        chip.divider(channel, period)
    events = defaultdict(list)
    for lane, notes in lines.items():
        notes.sort(key=lambda n: n.start)
        for i, n in enumerate(notes):
            next_start = notes[i + 1].start if i + 1 < len(notes) else END
            stop = min(n.end, next_start - 1)
            _require(n.start < stop, f"overlap on lane {lane}")
            for f in range(n.start, stop + 1):
                events[f].append((f != stop, lane, n))
    out = bytearray()
    split = None
    for f in range(END):
        if f == LOOP:
            split = len(out)
        if f in modes:
            patch, pan = modes[f]
            chip.patch(2, patch, pan)
            for i, params in enumerate(patch[2:]):
                chip.level(2, i, params[1])
        for active, lane, n in sorted(events[f]):
            if not active:
                chip.gate(lane, False)
                continue
            if f == n.start and lane < 6:
                chip.patch(lane, n.patch, n.pan)
                for i, params in enumerate(n.patch[2:]):
                    chip.level(lane, i, params[1] + (n.trim if i in (1, 3) else 0))
            chip.frequency(lane, pitch_at(n, f - n.start))
            if f == n.start:
                chip.gate(lane, True)
        chip.volume(0, ride.get(f, 15))
        chip.volume(1, ride.get(f, 15) + 1)
        chip.volume(3, noise.get(f, 15))
        for hit in hits[f]:
            chip.data.extend((0x95, 0, *hit))
        out.extend(chip.data)
        chip.data.clear()
        out.append(0x62)
    fields = [x for name in CREDITS for x in (name, "")] + ["", "", ""]
    strings = ("\0".join(fields) + "\0").encode("utf-16le")
    tag = b"Gd3 " + struct.pack("<II", 0x100, len(strings)) + strings
    header = bytearray(128)
    struct.pack_into("<4sIII", header, 0, b"Vgm ", 125 + len(out) + len(tag), 0x160, PSG)
    struct.pack_into("<IIII", header, 20, 109 + len(out), END * FRAME, split + 100, (END - LOOP) * FRAME)
    struct.pack_into("<IHBBI", header, 36, 60, 9, 16, 0, FM)
    struct.pack_into("<I", header, 52, 76)
    return bytes(header + out + b"\x66" + tag)


def verify(data, bank, *, require_pads=True):
    """Verify VGM 1.60 layout, strict 60 Hz 0x62 waits, untouched stock ROM drums,
    zero active-operator TL writes, exact loop register parity, and <= 8 PWM voices."""
    def word(offset):
        return struct.unpack_from("<I", data, offset)[0]

    _, ticks, loop, hits = audio.split_music(data)
    _require((word(8), word(12), word(36), word(44)) == (0x160, PSG, 60, FM), "VGM clocks")
    _require(loop == LOOP * FRAME and ticks == END * FRAME == word(24), "incorrect VGM_NITA transport")
    _require(ticks - loop == word(32) == 1881600 == 2560 * FRAME, "VGM_NITA loop length")
    _require(all(1 <= i <= 28 for i in bank) and hits == audio.playable(hits, bank), "VGM_NITA PWM slots")
    _require(audio.extend(hits, bank, ticks, loop)[:2] == (ticks, loop), "VGM_NITA PWM overhang")
    tag = 20 + word(20)
    _require(data[tag : tag + 4] == b"Gd3 " and word(tag + 8) == len(data) - tag - 12, "GD3 length")
    _require(tuple(data[tag + 12 :].decode("utf-16le").split("\0")[:8:2]) == CREDITS, "GD3 fields")

    split = 28 + word(28)
    regs, changes, ops = {}, set(), Counter()
    latch = snapshot = None
    pad_keys = []
    for pos, code, clock in audio.commands(data):
        if pos == split:
            snapshot = regs.copy(), latch
        _require(clock % FRAME == 0, f"off-VBlank event at {clock}")
        _require(code in recat.ALLOWED_OPS, f"invalid opcode {code:#x}")
        ops[code] += 1
        if code in (0x52, 0x53):
            r, v = data[pos + 1 : pos + 3]
            if r == 0x28:
                pin = v & 7
                _require(code == 0x52 and pin in (0, 1, 2, 4, 5, 6), "invalid key register")
                if pin != 2:
                    _require((clock, pin) not in changes, f"key collision at {clock} on {pin}")
                    changes.add((clock, pin))
                elif v & 240:
                    _require(regs[0x52, 0x27] == 0x40 and regs[0x52, 0xb2] & 7 == 7, "FM3 mode")
                    pad_keys.append((clock // FRAME, v & 240))
                regs["key", pin] = v & 240
            else:
                if 0x40 <= r <= 0x4f:
                    pin = 4 * (code - 0x52) + r % 4
                    mask = 16 << SLOTS.index(r & 12)
                    _require(not regs.get(("key", pin), 0) & mask, f"active TL at {clock} on {pin}")
                regs[code, r] = v
        elif code == 0x50:
            v = data[pos + 1]
            if v & 128:
                latch = (v >> 4) & 7
                regs["psg", latch] = v & 15
            else:
                _require(latch in (0, 2, 4), "invalid PSG state")
                regs["psg", latch] |= v << 4
        elif code == 0x95:
            _require(data[pos + 1] == 0 and 1 <= data[pos + 2] <= 28, "non-stock PWM hit")
        elif code == 0x66:
            _require(pos + 1 == tag, "data after terminator")
    _require(ops[0x62] == END and ops[0x66] == 1, "wait count or terminator")
    _require((regs, latch) == snapshot, "VGM_NITA loop registers or PSG latch differ")
    if require_pads:
        for bar in (8, 16):
            start = frame(INTRO + BAR * bar)
            for i, mask in enumerate((16, 48, 112, 240)):
                _require((start + i, mask) in pad_keys, f"missing pad operator {i + 1} in bar {bar}")

    active, peak = [], 0
    for t, slot, _, _ in hits + [(t + ticks - loop, *hit) for t, *hit in hits if t >= loop]:
        active = [end for end in active if end > t // 2]
        active.append(t // 2 + len(bank[slot]))
        peak = max(peak, len(active))
        _require(peak <= 8, f"VGM_NITA PWM voice limit exceeded ({peak} at {t})")
    return peak


def build(midi, lumps, base_drums=None):
    """Build VGM_NITA bytes from D__NITAT MIDI and ROM lumps without mutating base_drums."""
    bank = audio.drum_bank(lumps) if base_drums is None else base_drums
    parts = score(midi)
    vgm = compile_vgm(arrange(parts), drums(parts[1], drum_ids(lumps, bank)))
    verify(vgm, bank, require_pads=bool(parts[9]))
    return vgm


def render_nitat(gme, lumps, drums_bank, midi, tempo=1.0):
    """Build VGM_NITA and render Music/O_32NITA.ogg through audio.render()."""
    vgm = build(midi, lumps, base_drums=drums_bank)
    song = audio.render(gme, vgm, drums_bank, tempo, "32NITA")
    return vgm, song


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="v0.2a ZIP, 32X ROM, or big-endian WAD")
    parser.add_argument("music", type=Path, help="SRB2 data directory, music.pk3, or D__NITAT MIDI")
    parser.add_argument("-o", "--output", type=Path, default=Path("build/nitat"), metavar="DIR",
                        help="directory for VGM_NITA.vgm and O_32NITA.ogg (default: %(default)s)")
    args = parser.parse_args()
    audio.check_tools()
    lumps = source.load(args.source)
    drums_bank = audio.drum_bank(lumps)
    midi = load_midi(args.music)
    gme = audio.load_gme()
    first = next(l for l in source.group(lumps, "68") if l.name.startswith("VGM_"))
    tempo = audio.clock_ratio(gme, source.decompress(first.read()))
    vgm, song = render_nitat(gme, lumps, drums_bank, midi, tempo)
    args.output.mkdir(parents=True, exist_ok=True)
    vgm_path = args.output / "VGM_NITA.vgm"
    ogg_path = args.output / "O_32NITA.ogg"
    vgm_path.write_bytes(vgm)
    ogg_path.write_bytes(song)
    print(f"Wrote {vgm_path} ({len(vgm):,} bytes) and {ogg_path} ({len(song):,} bytes)")


if __name__ == "__main__":
    main()
