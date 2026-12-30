"""Generate a hardware-accurate 32X Character Select track from SRB2's D__CHSEL MIDI.

Builds a strict 60 Hz Sega Genesis + 32X VGM 1.60 stream (using only the
cartridge's 60 Hz VBlank wait opcode 0x62 at 150 BPM = 6 VBlanks per 16th,
YM2612 including Channel 3 Extended Mode, SN76489 including Tone-3-clocked
white noise, and 22.05 kHz SH-2 stereo PWM percussion) using the cartridge's
own drum bank plus a synthesized crystalline chime in the ROM's stubbed
DRCHIME1 slot (23) and extended orchestra hits in dedicated slots 34-36
(leaving all stock ROM drum slots 1-28 untouched).

The converter calls render_chsel() when SRB2's music.pk3 is available via
--engine or --engine-data. This module can also run standalone:

    python3 -m srb32x.chsel SRB32X_v0.2a.zip /path/to/music.pk3 -o build/chsel
"""
import argparse
from array import array
from collections import defaultdict
from dataclasses import dataclass
from math import cos, exp, pi, sin
from pathlib import Path
import struct
import zipfile

from . import audio, source

FM, PSG, RATE = 7670453, 3579545, 44100
FRAME = RATE // 60
STEPS = 32 * 16
L, C, R = 0x80, 0xc0, 0x40
PINS = (0, 1, 2, 4, 5, 6)
SLOTS = (0, 8, 4, 12)
SPECIAL = (0xa9, 0xaa, 0xa8, 0xa2)
CHIME_SLOT = 23  # SRB32X's stubbed DRCHIME1 slot in the 28-entry drum bank.
CHIME_NAME = "DRCHIME1"
# Dedicated slots for extended orchestra hits so stock ROM slots 1-28 and
# conti.py's extra slots 29-33 stay untouched.
HIT1_EXT, HIT2_EXT, HIT4_EXT = 34, 35, 36
# Shared arrangement credit for the five add-on-exclusive 32X tracks.
# Kept within SRB2's 4:3 Sound Test thin-font width (M_DrawSoundTest).
ARRANGERS = "Arr. by Zebulan Stanphill, GPT-6.3-Astra, and Gemini-4-Neon"


def clock(step):
    """Exact 150 BPM 16th-note grid at 60 Hz (6 VBlanks/16th, 24/beat)."""
    return round(step * 6) * FRAME


def score(data):
    """Read named MIDI tracks, preserving simultaneous voices and exact gates."""
    def vlq():
        nonlocal i
        number = 0
        while True:
            b = data[i]
            i += 1
            number = (number << 7) | (b & 127)
            if b < 128:
                return number

    if data[:4] != b"MThd":
        raise ValueError("D__CHSEL is not a standard MIDI file")
    length, _, count, ppqn = struct.unpack_from(">IHHH", data, 4)
    i = length + 8
    tracks = {}
    for _ in range(count):
        if data[i:i+4] != b"MTrk":
            raise ValueError("invalid MIDI track header in D__CHSEL")
        end = i + 8 + struct.unpack_from(">I", data, i+4)[0]
        i += 8
        tick, running, name, active, notes = 0, None, "", {}, []
        while i < end:
            tick += vlq()
            status = data[i]
            if status & 128:
                i += 1
                if status < 240:
                    running = status
            else:
                status = running
            if status == 255:
                kind = data[i]
                i += 1
                n = vlq()
                if kind == 3:
                    name = data[i:i+n].decode("latin1")
                i += n
            elif status in (240, 247):
                n = vlq()
                i += n
            elif status >> 4 in (12, 13):
                i += 1
            else:
                p, v = data[i:i+2]
                i += 2
                if status >> 4 == 9 and v:
                    active[p] = tick, v
                elif status >> 4 in (8, 9) and p in active:
                    start, velocity = active.pop(p)
                    if (start * 4) % ppqn != 0:
                        raise ValueError("unexpected non-sixteenth onset in D__CHSEL")
                    notes.append((start * 4 // ppqn, p, (tick - start) * 4 / ppqn, velocity))
        if active or i != end:
            raise ValueError("unterminated MIDI notes in D__CHSEL")
        tracks[name] = sorted(notes)
    return tracks


def grouped(track):
    out = defaultdict(list)
    for t, p, d, v in track:
        out[t].append((p, d, v))
    return out


def op(multiple, level, attack=31, release=6, dt=0, decay=0, sustain=0, fade=0):
    return (dt * 16 + multiple, level, attack, decay, fade, 16 * sustain + release, 0)


# YM2612 patch format: (alg, fb, op1, op2, op3, op4).

# Sonic-style rubbery Genesis slap/synth-funk bass: punchy MUL 3->2 slap bite
# over a fat, bouncy MUL 2->1 low-end fundamental.
BASS = (4, 5,
        op(3, 18, 31, 10), op(2, 10, 31, 10, 1),
        op(2, 24, 31, 10), op(1, 8, 31, 9))

# Luminous DX7 crystal celesta bell: singing body + bright tine + RR=4 air.
GLASS = (4, 3,
         op(2, 35, 31, 4), op(1, 12, 31, 4),
         op(7, 29, 31, 5, 1, 14, 4, 3), op(2, 14, 31, 4, 5, 11, 4, 3))

# Crisp, lush stereo DX7 Rhodes + warm reed bed with tight intentional attack.
PIANO = (4, 6,
         op(1, 30, 24, 4), op(1, 12, 23, 4, 0),
         op(5, 30, 31, 4, 2, 12, 6), op(1, 14, 31, 4, 3, 8, 3, 3))

# Prominent Section B Concert Piano + gleaming Arco Strings octaves (RR=3 hall).
OCTAVE = (4, 5,
          op(2, 25, 31, 4, 0, 10, 3, 2), op(1, 10, 31, 3, 0, 4, 2, 1),
          op(2, 26, 30, 4, 3, 6, 2, 1),  op(2, 11, 29, 3, 3, 3, 1, 1))

# Prominent Section B Concert Piano + Bowed Violin melody (instant bite, RR=3).
LEAD = (4, 5,
        op(2, 25, 31, 4, 0, 9, 3, 1), op(1, 10, 31, 3, 0, 3, 2, 1),
        op(2, 29, 29, 4, 3, 5, 2, 1), op(1, 13, 28, 3, 3, 2, 1, 1))

# Warm, commanding soaring bowed strings for Bars 29-32 climax (FB=5).
SOAR_LEAD = (4, 5,
             op(1, 26, 26, 4), op(1, 9, 25, 3),
             op(2, 30, 27, 4, 3), op(1, 12, 25, 3, 3))

SOAR_WINGS = (4, 5,
              op(1, 27, 25, 4), op(1, 10, 25, 3),
              op(2, 30, 25, 4, 3), op(2, 11, 25, 3, 3))

# Continuous legato Cello / French Horn climax countermelody (Alg 4, FB=5).
CELLO = (4, 5,
         op(1, 26, 22, 4, 0, 4, 1, 0), op(1, 10, 21, 3, 0, 2, 1, 0),
         op(2, 33, 21, 4, 2, 5, 2, 0), op(1, 12, 19, 3, 3, 2, 1, 0))

# Velvety stereo ping-pong delay voice (RR=3 liquid tail).
MIST = (4, 4,
        op(2, 37, 23, 3), op(1, 19, 22, 3, 0),
        op(5, 38, 25, 4, 1, 12, 4), op(2, 24, 22, 3, 6, 8, 3))

# Lush bowed silk pad and stereo chord wash reflection (RR=3 smooth bloom).
BOW = (4, 6,
       op(1, 25, 20, 4), op(1, 14, 19, 3),
       op(2, 33, 21, 4, 1), op(2, 16, 19, 3, 2))

# Algorithm 7 on FM3 Extended Mode: 3 independent harmony operators + Op4 harp.
# Ops 0-2 switch dynamically between felt (AR=24, RR=4) and piano body (AR=31, RR=3).
BED = (7, 5,
       op(1, 17, 24, 4), op(1, 17, 24, 4), op(1, 17, 24, 4), op(1, 17, 31, 10))


def make_chime_sample():
    """Synthesize a deterministic 22.05 kHz 11-bit 32X PWM crystalline F#6->B6
    sparkle chime to populate SRB32X's stubbed DRCHIME1 slot (23)."""
    sr = 22050
    dur = 0.50
    n = int(sr * dur)
    buf = [0.0] * n
    notes = (
        (0.000, 1479.98, 0.65),  # F#6
        (0.015, 1975.53, 0.80),  # B6 (open fifth, consonant across B minor / D major)
    )
    partials = (
        (1.000, 1.00, 4.6),
        (2.000, 0.38, 9.0),
        (2.756, 0.30, 18.0),
        (4.070, 0.15, 28.0),
    )
    for onset, freq, gain in notes:
        i0 = int(onset * sr)
        for i in range(i0, n):
            t = (i - i0) / sr
            att = min(1.0, t / 0.0018)
            v = 0.0
            for ratio, amp, dec in partials:
                f = freq * ratio
                if f < sr * 0.46:
                    v += amp * exp(-dec * t) * sin(2 * pi * f * t)
            buf[i] += gain * att * v * 0.44
    fade_n = int(sr * 0.015)
    for k in range(fade_n):
        buf[n - fade_n + k] *= (fade_n - 1 - k) / fade_n
    return array("h", (int(round(max(-1.0, min(1.0, x)) * 1023)) * 32 for x in buf))


def extend_orch_hits(drums, ids=None):
    """Return a copy of the 32X drum bank with DRCHIME1 populated and cohesive
    ~0.82 s orchestra hits combining DRHIT1/DRHIT2's crisp attack with
    pitch-matched DRHIT4 sustain, leaving the caller's bank unchanged."""
    out_bank = dict(drums)
    chime_slot = ids[CHIME_NAME] if ids and CHIME_NAME in ids else CHIME_SLOT
    out_bank[chime_slot] = make_chime_sample()

    slot_h1 = ids["DRHIT1"] if ids and "DRHIT1" in ids else 18
    slot_h2 = ids["DRHIT2"] if ids and "DRHIT2" in ids else 19
    slot_h4 = ids["DRHIT4"] if ids and "DRHIT4" in ids else 26
    if not (slot_h1 in out_bank and slot_h2 in out_bank and slot_h4 in out_bank):
        return out_bank

    sr = 22050
    dur = 0.82
    h1, h2, h4 = out_bank[slot_h1], out_bank[slot_h2], out_bank[slot_h4]

    def pitch_shift(smp, semitones, max_dur=dur):
        ratio = 2.0 ** (semitones / 12.0)
        n_out = min(int(sr * max_dur), max(1, int((len(smp) - 2) / ratio)))
        out = []
        for i in range(n_out):
            pos = i * ratio
            j = int(pos)
            frac = pos - j
            out.append(smp[j] * (1.0 - frac) + smp[j + 1] * frac)
        fade = min(int(sr * 0.06), len(out))
        for k in range(fade):
            out[-fade + k] *= (fade - 1 - k) / fade
        return out

    def hybrid(dry_smp, tail_smp, dry_gain=0.92, tail_gain=0.72):
        out = array("h")
        for i, tail in enumerate(tail_smp):
            t = i / sr
            env = min(1.0, t / 0.035) * tail_gain
            d = dry_smp[i] if i < len(dry_smp) else 0.0
            v = max(-32767, min(32767, int(round(d * dry_gain + tail * env))))
            out.append((v // 32) * 32)
        return out

    out_bank[HIT1_EXT] = hybrid(h1, pitch_shift(h4, -1.0))
    out_bank[HIT2_EXT] = hybrid(h2, pitch_shift(h4, -3.0))
    out_bank[HIT4_EXT] = hybrid(pitch_shift(h1, +1.0, 0.55), pitch_shift(h4, 0.0), 0.55, 0.90)
    return out_bank


# Continuous 4-bar lyrical countermelody (Bars 29-32, step 448..512) played in
# one unbroken YM2612 hardware-legato breath with portamento glides.
CLIMAX_LEGATO = (
    (0,  55),  # G3  (Gmaj7)
    (4,  57),  # A3
    (6,  59),  # B3
    (10, 62),  # D4
    (12, 59),  # B3
    (14, 57),  # A3  (A)
    (18, 59),  # B3
    (20, 61),  # C#4
    (24, 64),  # E4
    (28, 61),  # C#4
    (30, 59),  # B3  (Bm)
    (34, 61),  # C#4
    (36, 62),  # D4
    (40, 64),  # E4
    (42, 66),  # F#4
    (46, 64),  # E4  (A, octave below E5)
    (50, 66),  # F#4
    (54, 69),  # A4  (A, octave lock below A5)
)
CLIMAX_LEGATO_TIMES = [(clock(448 + ofs), pit) for ofs, pit in CLIMAX_LEGATO]


def clamp(v, lo=0, hi=127):
    return max(lo, min(hi, round(v)))


def pitch(p):
    return 440 * 2**((p - 69) / 12)


def fnum(p):
    """Prefer high f-numbers for fine cent resolution on pitch bends and vibrato."""
    n = pitch(p) * 144 * (1 << 21) / FM
    block = 0
    while n > 1850 and block < 7:
        n /= 2
        block += 1
    assert 0 < round(n) <= 2047
    return (block << 11) | round(n)


@dataclass
class Note:
    start: int
    end: int
    p: float
    voice: str
    level: float
    pan: int
    detune: float
    bend: float
    phase: float


class Band:
    """Absolute sample-accurate timeline for FM, FM3-extended, PSG, and 32X PWM."""

    def __init__(self, names):
        self.names = names
        self.lines = defaultdict(list)
        self.hits = defaultdict(list)
        self.events = defaultdict(list)

    def add(self, lane, t, duration, p, voice, level=0, pan=C, detune=0, bend=0,
            late=0, trim=0, phase=0):
        late_fr = round(late) if late >= 1.0 else 0
        start = clock(t) + late_fr * FRAME
        end = clock(t + duration) + (late_fr - round(trim)) * FRAME
        if end <= start:
            end = start + FRAME
        assert 0 <= start < end and start % FRAME == 0 and end % FRAME == 0, (lane, t, duration, voice)
        self.lines[lane].append(Note(start, end, p, voice, level, pan, detune, bend, phase))

    def hit(self, t, name, volume, pan=128, late=0):
        key = "DR" + name
        if key not in self.names:
            return
        late_fr = round(late) if late >= 1.0 else 0
        pos = clock(t) + late_fr * FRAME
        assert 0 <= pos < clock(STEPS) and pos % FRAME == 0
        self.hits[pos].append((self.names[key], clamp(volume, 1, 255), pan))

    def prepare(self):
        for lane, notes in self.lines.items():
            notes.sort(key=lambda n: n.start)
            for i, n in enumerate(notes):
                stop = notes[i + 1].start if i + 1 < len(notes) else clock(STEPS)
                assert stop > n.start, (lane, n, notes[i + 1])
                if lane < 10 and n.end >= stop and stop - FRAME > n.start:
                    n.end = stop - FRAME
                else:
                    n.end = min(stop, n.end)
                self.events[n.end].append((0, lane, n))
                self.events[n.start].append((1, lane, n))
                for pos in range(n.start + FRAME, n.end, FRAME):
                    self.events[pos].append((2, lane, n))
        return self


def foundation(band, tracks):
    """Tight 90s house bass + unified sparkling FM3/PSG harp ostinato."""
    bass = tracks.get("Bass", [])
    for i, (s, p, d, _) in enumerate(bass):
        after = bass[i + 1][0] if i + 1 < len(bass) else STEPS
        gap = after - s
        accent = s % 16 == 0 or s in (110, 222, 318, 382, 446, 462, 478, 494, 502)
        bend = 24 if accent else 12
        if i and p != bass[i - 1][1] and s % 16 in (14, 10, 6):
            bend = max(-140, min(130, (bass[i - 1][1] - p) * 55))
        duration = min(gap - .15, max(d, 1.75 if s >= 256 and gap >= 4 else .75))
        sec_level = 3.0 if s < 64 else (2.2 if s < 128 else (1.2 if s < 256 else (1.2 if s < 448 else 1.5)))
        level = (-1 if accent else 0) + sec_level
        band.add(0, s, duration, p, "bass", level, bend=bend, phase=s % 16)
        if s in (134, 166, 198) and gap == 4:
            band.add(0, s + 3, .55, p + 12, "ghost", 10, bend=-55)
        if 256 <= s < 448 and gap == 4 and s % 32 in (6, 26):
            band.add(0, s + 3, .62, p + 12, "ghost", 9, bend=50)

    for s, p, d, _ in tracks.get("High Run", []):
        shape = (0, 2, 1, 3)[s % 4]
        sec_h = 2.2 if s < 64 else (1.4 if s < 128 else (0.3 if s < 256 else (-0.5 if s < 448 else 0.5)))
        attenuation = (0, 0, 1, -1)[s // 4 % 4] + sec_h
        if s >= 506:
            attenuation += (s - 505) * 2
        band.add(9, s, d, p, "harp", shape + attenuation, trim=1)
        band.add(11, s, .82, p, "pick", shape // 2 + attenuation, detune=-4, late=0.0)


def opening(b, tracks):
    """Sparse, dreamy Bars 1-8 intro blooming cleanly at Bar 9 into Pad and groove."""
    dream = grouped(tracks.get("Dream Of The 90's", []))
    chords = [s for s in sorted(dream) if s < 256]
    if chords:
        chords.append(256)
    for s, end in zip(chords, chords[1:]):
        chord = [p for p, _, _ in dream[s]]
        if len(chord) == 2 and len(chords) >= 3:
            chord.insert(1, dream[chords[-3]][1][0])
        dur = end - s
        felt_arc = 3.2 if s < 64 else (2.4 if s < 128 else 0.8)
        piano_arc = 2.8 if s < 64 else (2.0 if s < 128 else 0.3)
        for i, p in enumerate(chord):
            if i == 1 and len(dream[s]) == 2:
                continue
            length = 32 if i == 1 and s == 224 else dur
            b.add(6 + i, s, length, p, "felt", (0, 2, 1)[i] + felt_arc,
                  detune=(1.5, -2.0, 2.5)[i], late=0.0, trim=1.5, phase=i)
        if len(chord) >= 2:
            for i, (p, pan) in enumerate(((chord[-1], L), (chord[0], R))):
                b.add(3 + i, s, dur, p, "piano", piano_arc,
                      pan, (-5.5, 5.5)[i], late=0.25 * i, trim=1.5 + 0.25 * i, phase=i * pi)

    for s, p, d, v in tracks.get("Motif", []):
        high = p >= 78
        lev = (91 - v) * .11 + (0.5 if high else 0)
        b.add(1, s, d, p, "glass", lev, detune=-1, bend=6 if high else -7)
        if s < 128:
            pan = (L, R)[(s // 4 + s // 32) % 2]
            b.add(5, s + 3, min(3.4, d + 1.0), p, "return", lev - 3.5,
                  pan, 6 if pan == R else -6, late=0.0)
        elif s % 32 in (0, 14):
            pan = R if s % 32 == 0 else L
            b.add(5, s + 2, 2.0, p, "return", lev - 3.0, pan, 6 if pan == R else -6, late=0.0)

    for s, p, d, v in tracks.get("Motif 2", []):
        b.add(10, s, d, p, "glint", (91 - v) / 14, detune=2, late=0.0)

    pad = [p for _, p, _, _ in tracks.get("Pad", [])]
    if len(pad) >= 4:
        for j in range(4):
            start = 128 + j * 32
            v1, v2 = ((1, 2), (2, 3), (3, 2), (2, 3))[j]
            b.add(5, start + 4, 10.0, pad[v1], "silk", 1.5, L if j % 2 == 0 else R, -4, -10)
            b.add(5, start + 18, 12.0, pad[v2], "silk", 1.5, R if j % 2 == 0 else L, +4, -10)
            for slot, vi in ((4, 2), (8, 3), (16, 2), (24, 1), (28, 3)):
                b.add(10, start + slot, 1.9, pad[vi], "cloud", 0.5, detune=3)


def refrain(b, tracks):
    """Prominent Section B melodic hits and continuous legato Bars 29-32 climax."""
    strings = grouped(tracks.get("Arco Strings", []))
    piano = grouped(tracks.get("Concert Piano", []))
    dream = grouped(tracks.get("Dream Of The 90's", []))
    prev = None
    climax_lifts = (0.1, -0.4, -0.9, -1.5, -2.0)

    for i, s in enumerate(sorted(strings)):
        chord = [p for p, d, _ in strings[s]]
        low = [p for p, d, _ in piano[s]][1:]
        top, d, _ = strings[s][-1]
        if chord != [p + 12 for p in low] or d != piano[s][-1][1]:
            raise ValueError("unexpected Arco Strings / Concert Piano voicing in D__CHSEL")
        peak = s >= 448
        sustained = d >= 6
        lift = climax_lifts[min(len(climax_lifts) - 1, max(0, i - 15))] if peak else (-1.0, -1.4, -1.8)[min(2, i // 5)]

        if peak and prev is not None and top > prev:
            dip = max(-230, (prev - top) * 56)
        elif peak and prev is not None:
            dip = max(-160, (prev - top) * 50)
        else:
            dip = -24 if sustained else -8

        b.add(1, s, d, top, "soar" if peak else "brass", lift, C, 1, dip, phase=i)
        prev = top

        for k, p in enumerate(low):
            if peak and s in dream and k < len(dream[s]):
                p, hold, _ = dream[s][k]
                b_lev = (0, 0, 1)[k] + lift * 0.5 + 4.5
            else:
                hold = d if sustained else d + 2.2
                b_lev = (0, 0, 0.5)[k] + lift * 0.75 + 1.0
            b.add(6 + k, s, hold, p, "body", b_lev, detune=(-2, 2.5, -2.5)[k], phase=k)

        haas_step = 0.75 if peak else 0.35
        for k, pan in enumerate((L, R)):
            vi = (k + i % 2) % 2
            p = low[vi]
            if i in (6, 7, 10, 12, 15, 16, 17, 18, 19) and k == 1:
                p = low[2]
            b.add(3 + k, s, d, p, "wings" if peak else "octave", lift, pan,
                  (-8.5, 8.0)[k], -22 if peak else -4, late=k * haas_step, phase=k * pi)
            if not sustained:
                b.add(3 + k, s + 3.25, 7.8, low[1 - vi], "wash", lift + 0.8, pan,
                      (5, -5)[k], late=(1 - k) * .35, phase=k * pi)

        psg_boost = -0.5 if i in (18, 19) else (-0.5 if not peak else 0.5)
        b.add(10, s, d + 2.5, top, "ribbon" if peak else "sheen", psg_boost, detune=-4, late=0.0)

        if not peak:
            first = (L, R)[i % 2]
            if sustained:
                b.add(5, s, d + 1.5, top, "double", 0.5, first, -7.5, -12, late=0.5)
            else:
                for k, offset in enumerate((3, 6, 9)):
                    pan = first if k % 2 == 0 else C ^ first
                    b.add(5, s + offset, 2.6, top, "return", (-6.0, -2.8, 1.0)[k],
                          pan, 6.5 if pan == R else -6.5, late=0.0)

    motif = {s: p for s, p, _, _ in tracks.get("Motif", []) if s < 32}
    if {0, 2, 12, 14} <= motif.keys():
        for start in (320, 384):
            for ofs in (0, 14, 30):
                for j, key in enumerate((12, 14) if start == 320 else (0, 2)):
                    b.add(5, start + ofs + 10 + j * 2, 1.8, motif[key], "answer", 1.0 + j * 2,
                          R if j == 0 else L, 4 if j == 0 else -4)

    # Single unbroken YM2612 hardware-legato countermelody across Bars 29-32.
    if strings:
        b.add(5, 448, 64, CLIMAX_LEGATO[0][1], "cello", 0.0, C, 0.0, 0.0, trim=0.25, phase=0)


def percussion(b, tracks):
    """Tight 32X stereo PWM groove, extended orchestra hits, and DRCHIME1 sparkle."""
    put = b.hit

    for idx_a, bar in enumerate((0, 4, 8, 10, 12, 14)):
        major = bar % 4 == 0
        put(bar * 16, "CHIME1", 14 if major else 10, 176 if idx_a % 2 == 0 else 80, 0.0)

    hit1 = "HIT1_EXT" if "DRHIT1_EXT" in b.names else "HIT1"
    hit2 = "HIT2_EXT" if "DRHIT2_EXT" in b.names else "HIT2"
    hit4 = "HIT4_EXT" if "DRHIT4_EXT" in b.names else "HIT4"
    for phrase_i, start in enumerate((256, 320, 384, 448)):
        climax = start == 448
        put(start, hit2, 27 if climax else 32, 88, 0.0)
        put(start, "CHIME1", 20 if climax else 19, 176, 0.0)
        put(start + 14, hit1, 28 if climax else 33, 168, 0.0)
        put(start + 14, "CHIME1", 20 if climax else 19, 80, 0.0)
        put(start + 30, hit2, 28 if climax else 32, 96, 0.0)
        put(start + 30, "CHIME1", 20 if climax else 19, 176, 0.0)
        if phrase_i in (1, 3):
            put(start + 46, hit1, 28 if climax else 31, 164, 0.0)
            put(start + 46, "CHIME1", 21 if climax else 19, 84, 0.0)
        else:
            put(start + 46, hit4, 28, 100, 0.0)
            put(start + 46, "CHIME1", 19, 172, 0.0)
        put(start + 54, hit1, 30 if climax else 31, 164, 0.0)
        put(start + 54, "CHIME1", 22 if climax else 19, 84, 0.0)

    for s, p, d, v in tracks.get("!Percussion", []):
        bar, slot = divmod(s, 16)
        backbeat = slot in (4, 12)
        in_b = 256 <= s < 448
        if p in (42, 46, 70) and (245 <= s < 256 or 440 <= s < 448):
            continue
        if p in (35, 36):
            base_k = 44 if s < 64 else (47 if s < 128 else (52 if s < 256 else (51 if in_b else 52)))
            put(s, "KICK2", base_k + (3 if slot == 0 else 0) - (3 if backbeat else 0))
        elif p == 42:
            b.add(12, s, .82, 4, "hat", (0 if s < 128 else -1) if slot == 0 else (1 if s < 64 else 0))
        elif p == 46:
            skip_oh = (
                (bar in (7, 23, 30) and slot in (10, 14))
                or (bar in (19, 23, 27) and slot in (6, 10))
                or (bar == 28 and slot == 2)
            )
            if not skip_oh:
                oh_vol = 33 if s < 64 else (38 if s < 128 else (47 if s < 256 else (46 if in_b else 47)))
                put(s, "OHAT1", oh_vol + (4 if slot == 6 else 0), 178 if bar % 2 else 78)
            b.add(12, s, .88, 3, "open", 1 if s < 64 else 0)
        elif p == 69 and s not in (260, 388):
            t_vol = 8 if s < 64 else (10 if s < 128 else 14)
            put(s, "TMBRN1", t_vol + (3 if backbeat else 1), 64 if bar % 2 else 192, 0.0)
        elif p == 70 and slot % 2 and slot not in (7, 15):
            if s >= 64:
                b.add(12, s, .75, 2, "air", 0 if v == 127 else 1)
        elif p == 84:
            for j, key in enumerate((95, 90, 85, 83, 78, 73, 71, 66, 71, 73, 78, 83, 90, 95)):
                b.add(10, s, 1.2, key, "chime", j // 5, late=1.2 + j * 1.65)
        elif p in (49, 57):
            put(s, "CYMCR1", 32, 96 if p == 49 else 160, 0.0)
            put(s + 3, "TMBRN1", 9, 178 if p == 49 else 78, 0.0)
        elif p in (47, 45, 43, 41):
            k = (47, 45, 43, 41).index(p)
            put(s, "TOM" + str(k + 1), v * .52, (70, 108, 148, 186)[k])

    for bar in range(31):
        base = bar * 16
        for slot in (4, 12):
            if bar in (15, 27, 30) and slot == 12:
                continue
            s = base + slot
            if bar < 4:
                sn_vol, cl_vol = 0, 0
            elif bar < 8:
                sn_vol, cl_vol = 0, 10
            elif bar < 16:
                sn_vol, cl_vol = 18 + (slot == 12), 14
            elif bar < 28:
                sn_vol, cl_vol = 19 + 2 * (slot == 12), 14
            else:
                sn_vol, cl_vol = 20 + 2 * (slot == 12), 14
            if sn_vol:
                put(s, "SNARE3" if bar < 8 or 16 <= bar < 20 else "SNARE2", sn_vol, 124, 0.0)
            if cl_vol:
                put(s, "CLAP1", cl_vol, 148, 0.18)

        if 16 <= bar < 28:
            put(base + 7, "BONGO1", 14, 76, 0.0)
            put(base + 10, "BONGO2", 18, 180, 0.0)

        if bar in (7, 15, 23, 27):
            put(base + 10, "TOM6", 22, 180, 0.0)
            put(base + 12, "TOM5", 25, 122, 0.0)
            put(base + 14, "TOM1", 34, 72, 0.0)
        if bar in (8, 16, 24, 28):
            put(base, "CYMCR1", 26, 102 if bar in (8, 24) else 154, 0.0)

    for t, length, pk in ((245, 11, 3.8), (440, 8, 3.6), (506, 6, 3.0)):
        b.add(12, t, length, pk, "rise", 0)
    for t, volume in ((503, 9), (507, 14), (509, 18), (511, 22)):
        put(t, "TMBRN1", volume, 190 - (t - 503) * 14, 0.0)


class Chip:
    def __init__(self):
        self.data = bytearray()
        self.state = {}
        self.pitches = {}
        self.keys = 0
        self.att = [None] * 4
        self.period = [None] * 3
        self.ym(0, 0x22, 0)
        self.ym(0, 0x27, 0x40)
        self.ym(0, 0x2b, 0)
        for raw in PINS:
            self.ym(0, 0x28, raw, True)
        for i in range(4):
            self.volume(i, 15)
        self.data.extend((0x50, 0xe7))
        self.patch(2, BED, C)

    def ym(self, port, reg, val, force=False):
        if force or self.state.get((port, reg)) != val:
            self.data.extend((0x52 + port, reg, val))
            self.state[port, reg] = val

    def patch(self, ch, instrument, pan):
        alg, fb = instrument[0], instrument[1]
        port, c = divmod(ch, 3)
        self.ym(port, 0xb0 + c, fb * 8 + alg)
        self.ym(port, 0xb4 + c, pan)
        for i, params in enumerate(instrument[2:]):
            for row, val in enumerate(params, 3):
                if row != 4:
                    self.ym(port, row * 16 + SLOTS[i] + c, val)

    def bed_env(self, op_idx, ar, rr):
        self.ym(0, 0x50 + SLOTS[op_idx] + 2, ar)
        self.ym(0, 0x80 + SLOTS[op_idx] + 2, rr)

    def level(self, ch, slot, tl):
        self.ym(ch // 3, 0x40 + SLOTS[slot] + ch % 3, clamp(tl))

    def frequency(self, lane, p):
        f = fnum(p)
        if self.pitches.get(lane) != f:
            self.pitches[lane] = f
            port, reg = (lane // 3, 0xa0 + lane % 3) if lane < 6 else (0, SPECIAL[lane - 6])
            self.ym(port, reg + 4, f >> 8, True)
            self.ym(port, reg, f & 255, True)

    def gate(self, lane, on):
        if lane < 6:
            self.ym(0, 0x28, PINS[lane] + (0xf0 if on else 0), True)
        else:
            bit = 16 << (lane - 6)
            self.keys = (self.keys & ~bit) | (bit if on else 0)
            self.ym(0, 0x28, self.keys + 2, True)

    def volume(self, c, value):
        value = clamp(value, 0, 15)
        if self.att[c] != value:
            self.att[c] = value
            self.data.extend((0x50, 0x90 + c * 32 + value))

    def divider(self, c, period):
        if self.period[c] != period:
            self.period[c] = period
            self.data.extend((0x50, 0x80 + 32 * c + period % 16, 0x50, period >> 4))

    def psg(self, c, n, age, duration):
        v, att = n.voice, n.level
        cents = n.detune
        if c == 2:
            if v == "rise":
                f = min(1.0, age / max(1.0, duration))
                peak_att = n.p
                self.divider(2, round(15 - 12 * f))
                self.volume(3, 14.5 - (14.5 - peak_att) * (f ** 1.35))
                return
            env = {"hat": (5, 8, 11, 13, 14), "air": (8, 10, 13, 14),
                   "open": (5, 6, 8, 9, 11, 13)}
            self.divider(2, int(n.p + min(2, age // 2)))
            curve = env[v]
            self.volume(3, att + (curve[age] if age < len(curve) else 15))
            return
        if v == "pick":
            att += 9 + age * 1.45
        elif v == "glint":
            att += 6.5 + age * .44
        elif v == "chime":
            att += 1.5 + age * 1.25
        elif v == "cloud":
            att += 10.2
        elif v == "sheen":
            att += 4.0 + min(4, age * .32) + max(0, age - duration + 10) * .50
        elif v == "ribbon":
            att += 8.6 - 1.8 * sin(pi * age / duration) + max(0, age - duration + 10) * .50
            cents += 7 * sin(.53 * age)
        self.divider(c, clamp(PSG / (32 * pitch(n.p + cents / 100)), 1, 1023))
        self.volume(c, att)

    def play(self, pos, action, lane, n, song_pos):
        if action == 0:
            if lane < 10:
                self.gate(lane, False)
            else:
                self.volume(lane - 10 if lane != 12 else 3, 15)
            return
        t = (pos - n.start) // FRAME
        dur = max(1.0, (n.end - n.start) / FRAME)
        if lane >= 10:
            self.psg(lane - 10, n, t, dur)
            return

        v, amp, ph = n.voice, n.level, n.phase
        if v == "soar" and abs(n.bend) > 80:
            bend_tau = 2.6
        else:
            bend_tau = 1.2 if abs(n.bend) > 50 else .75
        dt = n.detune + n.bend * exp(-t / bend_tau)
        move = sin(pi * min(1.0, t / dur))
        swell = 1 - exp(-t / 8)
        shimmer = sin(.535 * t + ph) * (1 - exp(-max(0, t - 5) / 12))
        pulse = min(1, (song_pos / (FRAME * 24) % 1) * 4)

        if v == "felt":
            if action == 1:
                self.bed_env(lane - 6, 24, 4)
            amp += 22 + 0.9 * cos(t * .07 + ph) - 1.5 * swell + 2.2 * (1 - pulse)
            dt += 1.4 * sin(.08 * t + ph)
        elif v == "body":
            if action == 1:
                self.bed_env(lane - 6, 31, 3)
            damper = max(0, t - 12) * 0.20 if dur < 32 else 0
            amp += 12.0 + 1.2 * swell - 1.8 * move + (2.0 if dur > 54 else 0) + damper
            dt += 2.6 * shimmer
        elif v == "harp":
            amp += 20.5 + 1.55 * t
        elif v in ("bass", "ghost"):
            inst = BASS
            snap = exp(-t / 4.6)
            sub_snap = exp(-t / 3.8)
            dt += 1.2 * shimmer
            m1 = 19 * (1 - snap) + (6 if v == "ghost" else 0)
            m2 = 16 * (1 - sub_snap) + (4 if v == "ghost" else 0)
            a1 = amp + min(12, t * .58)
            a2 = amp + min(3.5, t * .17)
            deltas = (m1, a1, m2, a2)
        elif v in ("glass", "answer"):
            inst = GLASS
            dt += 3.2 * shimmer
            m1 = 5.0 * swell
            m2 = 4.2 * swell + max(0, n.p - 71) * .45
            a1 = amp + min(6.0, t * .18)
            a2 = amp + min(7.0, t * .26)
            deltas = (m1, a1, m2, a2)
        elif v == "piano":
            inst = PIANO
            dt += 1.3 * sin(.08 * t + ph) + 1.2 * shimmer
            m1 = 3.0 * cos(min(1, t / 75) * pi) + 1.2 * sin(.065 * t + ph)
            m2 = 2.8 * swell
            a1 = amp + 0.8 * cos(.06 * t + ph) - 1.5 * swell + 3.0 * (1 - pulse)
            a2 = amp + 0.5 * sin(.07 * t + ph) + min(3.5, t / 18)
            deltas = (m1, a1, m2, a2)
        elif v == "brass":
            inst = LEAD
            dt += (9.0 if dur >= 30 else 4.5) * shimmer
            held_bloom = (4.5 * move) if dur >= 30 else (1.5 * move)
            m1 = 3.5 * swell - held_bloom + max(0, n.p - 74) * .35
            m2 = 3.5 * swell - 0.8 * held_bloom
            a1 = amp + 1.0 * swell - (2.2 if dur >= 30 else 0.8) * move
            a2 = amp + 1.5 * swell - (2.2 if dur >= 30 else 0.8) * move
            deltas = (m1, a1, m2, a2)
        elif v == "soar":
            inst = SOAR_LEAD
            dt += 12.0 * shimmer
            m1 = 3.0 * swell - 4.0 * move + max(0, n.p - 74) * .40
            m2 = 3.0 * swell - 2.8 * move
            a1 = amp + 0.5 * swell - 2.2 * move + max(0, n.p - 74) * .16
            a2 = amp + 0.8 * swell - 2.5 * move
            deltas = (m1, a1, m2, a2)
        elif v == "octave":
            inst = OCTAVE
            dt += (4.5 if dur >= 30 else 2.2) * shimmer
            held_bloom = (4.0 * move) if dur >= 30 else (1.5 * move)
            m1 = 3.0 * swell - held_bloom
            m2 = 3.5 * swell - held_bloom
            a1 = amp + 1.0 * swell - (1.8 if dur >= 30 else 0.6) * move
            a2 = amp + 1.2 * swell - (2.0 if dur >= 30 else 0.6) * move
            deltas = (m1, a1, m2, a2)
        elif v == "wings":
            inst = SOAR_WINGS
            dt += 6.0 * shimmer
            m1 = 3.0 * swell - 4.0 * move
            m2 = 3.5 * swell - 4.0 * move
            a1 = amp + 1.5 * swell - 2.8 * move
            a2 = amp + 1.5 * swell - 3.2 * move
            deltas = (m1, a1, m2, a2)
        elif v == "cello":
            inst = CELLO
            seg_i = 0
            for idx_l, (t_l, _) in enumerate(CLIMAX_LEGATO_TIMES):
                if pos >= t_l:
                    seg_i = idx_l
                else:
                    break
            seg_start, seg_pit = CLIMAX_LEGATO_TIMES[seg_i]
            prev_pit = CLIMAX_LEGATO_TIMES[seg_i - 1][1] if seg_i > 0 else seg_pit
            seg_frames = (pos - seg_start) / FRAME
            glide_c = (prev_pit - seg_pit) * 100.0 * exp(-seg_frames / 2.2) if seg_i > 0 else 0.0
            seg_vib = 8.0 * (1.0 - exp(-max(0.0, seg_frames - 4.0) / 8.0)) * sin(0.54 * t)
            arc = min(1.0, t / max(1.0, dur))
            breath = 0.7 * sin(pi * min(1.0, seg_frames / 16.0))
            m1 = 1.0 - 3.2 * arc - 1.2 * breath
            m2 = 1.5 - 2.8 * arc - 1.0 * breath
            a1 = amp + 0.7 - 2.4 * arc - 0.8 * breath
            a2 = amp + 0.9 - 2.6 * arc - 0.8 * breath
            if action == 1:
                self.patch(lane, inst, n.pan)
            for i, delta in enumerate((m1, a1, m2, a2)):
                self.level(lane, i, inst[2 + i][1] + delta)
            self.frequency(lane, seg_pit + (glide_c + seg_vib) / 100.0)
            if action == 1:
                self.gate(lane, True)
            return
        elif v == "silk":
            inst = BOW
            dt += 5.5 * shimmer
            m1, m2 = 5 - 8.0 * move, 3.5 - 6.0 * move
            a1 = amp + 5.0 - 9.5 * move
            a2 = amp + 4.0 - 8.5 * move
            deltas = (m1, a1, m2, a2)
        elif v in ("wash", "double"):
            inst = BOW
            dt += 5.5 * shimmer
            m1, m2 = 6 - 4.0 * move, 4 - 3.0 * move
            a1 = a2 = amp + 1.5 * swell + 4.0 * t / dur
            deltas = (m1, a1, m2, a2)
        elif v == "return":
            inst = MIST
            dt += 4.0 * shimmer
            m1, m2 = 3.5 * swell, 4.5 * swell
            a1 = a2 = amp + min(6, t * .25)
            deltas = (m1, a1, m2, a2)
        else:
            raise ValueError(v)

        if lane >= 6:
            self.level(2, lane - 6, amp)
        else:
            if action == 1:
                self.patch(lane, inst, n.pan)
            for i, delta in enumerate(deltas):
                self.level(lane, i, inst[2 + i][1] + delta)
        self.frequency(lane, n.p + dt / 100)
        if action == 1:
            self.gate(lane, True)


def wait(n):
    assert n >= 0 and n % FRAME == 0
    return b"\x62" * (n // FRAME)


def gd3_block():
    """Standard VGM GD3 tag for Sound Test metadata."""
    fields = (
        "Get ready!", "", "Sonic Robo Blast 2", "",
        "Sega Mega Drive / 32X", "", f"clairebun, {ARRANGERS}", "", "", "", "",
    )
    strings = "".join(s + "\0" for s in fields).encode("utf-16-le")
    return b"Gd3 " + struct.pack("<II", 0x100, len(strings)) + strings


def compile_vgm(band):
    """Render continuously across 0..end+loop so Bar 32 release tails cross Bar 1
    cleanly and the loop jump at Bar 1 beat 3 has identical hardware chip state."""
    chip = Chip()
    out = bytearray()
    prev = 0
    loop = clock(8)
    end = clock(STEPS)
    split = None

    all_events = defaultdict(list)
    all_hits = defaultdict(list)

    for pos, evs in band.events.items():
        if pos < end:
            all_events[pos].extend((action, lane, note, pos) for action, lane, note in evs)
        elif pos == end:
            all_events[end].extend((action, lane, note, pos) for action, lane, note in evs if action == 0)
        if pos < loop:
            all_events[end + pos].extend((action, lane, note, pos) for action, lane, note in evs)

    for pos, hs in band.hits.items():
        if pos < end:
            all_hits[pos].extend(hs)
        if pos < loop:
            all_hits[end + pos].extend(hs)

    total = end + loop
    positions = sorted(set(all_events) | set(all_hits) | {loop, total})
    for pos in positions:
        if pos == loop:
            out += wait(pos - prev)
            prev = pos
            split = len(out)
        if pos == total:
            out += wait(pos - prev)
            prev = pos
            break
        for action, lane, note, orig_pos in sorted(all_events[pos], key=lambda e: (e[0], e[1])):
            chip.play(orig_pos, action, lane, note, pos % end)
        for hit in all_hits[pos]:
            chip.data.extend((0x95, 0, *hit))
        if chip.data:
            out += wait(pos - prev)
            prev = pos
            out += chip.data
            chip.data.clear()

    assert split is not None
    out.append(0x66)
    tag = gd3_block()
    header = bytearray(128)
    struct.pack_into("<4sIII", header, 0, b"Vgm ", len(out) + len(tag) + 124, 0x160, PSG)
    struct.pack_into("<I", header, 0x14, 128 + len(out) - 0x14)
    struct.pack_into("<IIIIHBBI", header, 24, total, 128 + split - 28, end, 60, 9, 16, 0, FM)
    struct.pack_into("<I", header, 52, 128 - 52)
    return bytes(header + out + tag)


def arrange(midi, ids):
    tracks = score(midi)
    b = Band(ids)
    for part in (foundation, opening, refrain, percussion):
        part(b, tracks)
    return b.prepare()


def verify(data, drums):
    """Verify strict 60 Hz VGM opcodes, loop geometry, <=8 PWM polyphony, and loop chip parity."""
    _, ticks, loop, events = audio.split_music(data)
    if loop != clock(8) or ticks - loop != clock(STEPS):
        raise ValueError("unexpected VGM_CHSEL loop geometry")
    if events != audio.playable(events, drums):
        raise ValueError("VGM_CHSEL references an unplayable drum sample")
    allowed_ops = {0x50, 0x52, 0x53, 0x62, 0x95, 0x66}
    for _, op, sample_pos in audio.commands(data):
        if op not in allowed_ops:
            raise ValueError(f"non-60Hz or unsupported VGM opcode 0x{op:02x} in VGM_CHSEL")
        if sample_pos % FRAME != 0:
            raise ValueError(f"off-VBlank event at sample {sample_pos} in VGM_CHSEL")

    active = []
    for pos, index, _, _ in events:
        active = [off for off in active if off > pos // 2]
        active.append(pos // 2 + len(drums[index]))
        if len(active) > 8:
            raise ValueError(f"VGM_CHSEL exceeds 8 concurrent 32X PWM voices at sample {pos}")

    ym = [{}, {}]
    keys = {}
    psg_att, psg_div, psg_noise, psg_latch = [15] * 4, [0] * 3, None, (0, 0)
    t, snap_loop = 0, None
    for pos, op, _ in audio.commands(data):
        if t >= loop and snap_loop is None:
            snap_loop = (dict(ym[0]), dict(ym[1]), dict(keys), list(psg_att), list(psg_div), psg_noise)
        if op == 0x61:
            t += int.from_bytes(data[pos + 1:pos + 3], "little")
        elif op == 0x62:
            t += FRAME
        elif op == 0x52:
            r, v = data[pos + 1], data[pos + 2]
            if r == 0x28:
                keys[v & 7] = v & 0xF0
            else:
                ym[0][r] = v
        elif op == 0x53:
            ym[1][data[pos + 1]] = data[pos + 2]
        elif op == 0x50:
            b = data[pos + 1]
            if b & 0x80:
                ch, kind = (b >> 5) & 3, (b >> 4) & 1
                psg_latch = (ch, kind)
                if kind == 1:
                    psg_att[ch] = b & 15
                elif ch == 3:
                    psg_noise = b & 7
                else:
                    psg_div[ch] = (psg_div[ch] & ~15) | (b & 15)
            else:
                ch, kind = psg_latch
                if kind == 0 and ch < 3:
                    psg_div[ch] = (psg_div[ch] & 15) | ((b & 63) << 4)
    snap_end = (dict(ym[0]), dict(ym[1]), dict(keys), list(psg_att), list(psg_div), psg_noise)
    if snap_loop != snap_end:
        raise ValueError("VGM_CHSEL chip register state differs across loop jump")


def load_midi(engine_data):
    """Read Music/D__CHSEL from SRB2's music.pk3 in engine_data (or a direct PK3 path)."""
    path = Path(engine_data).expanduser()
    pk3 = path if path.is_file() else path / "music.pk3"
    if not pk3.is_file():
        raise ValueError(f"no music.pk3 in {path}")
    try:
        with zipfile.ZipFile(pk3) as archive:
            return archive.read("Music/D__CHSEL")
    except (KeyError, zipfile.BadZipFile) as exc:
        raise ValueError(f"could not read Music/D__CHSEL from {pk3}: {exc}") from None


def drum_ids(lumps, drums):
    """Map DR* sample names to their VGM instrument numbers for a drum bank."""
    ids = {l.name: i for i, l in enumerate(source.group(lumps, "DS"), 1) if i in drums}
    if CHIME_SLOT in drums:
        ids.setdefault(CHIME_NAME, CHIME_SLOT)
    for name, slot in (("DRHIT1_EXT", HIT1_EXT), ("DRHIT2_EXT", HIT2_EXT), ("DRHIT4_EXT", HIT4_EXT)):
        if slot in drums:
            ids.setdefault(name, slot)
    return ids


def compose(midi_bytes, ids):
    """Build the VGM 1.60 bytes for the 32X Character Select track."""
    return compile_vgm(arrange(midi_bytes, ids))


def render_chsel(gme, lumps, drums, midi_bytes, tempo):
    """Generate and render VGM_CHSEL + Music/O_32CHSL.ogg using the cartridge drum bank."""
    base_ids = drum_ids(lumps, drums)
    chsel_drums = extend_orch_hits(drums, base_ids)
    ids = drum_ids(lumps, chsel_drums)
    vgm = compose(midi_bytes, ids)
    verify(vgm, chsel_drums)
    ogg = audio.render(gme, vgm, chsel_drums, tempo, name="32CHSL")
    return vgm, ogg


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("source", type=Path, help="v0.2a ZIP, 32X ROM, or big-endian WAD")
    parser.add_argument("music", type=Path, help="SRB2 music.pk3 or SRB2 data directory containing it")
    parser.add_argument("-o", "--output", type=Path, default=Path("build/chsel-32x"),
                        help="output directory for VGM_CHSEL.vgm and O_32CHSL.ogg")
    args = parser.parse_args(argv)
    audio.check_tools()
    lumps = source.load(args.source)
    drums = audio.drum_bank(lumps)
    midi = load_midi(args.music)
    gme = audio.load_gme()
    # Calibrate libgme against the generated VGM header's exact clocks.
    base_ids = drum_ids(lumps, drums)
    chsel_drums = extend_orch_hits(drums, base_ids)
    vgm = compose(midi, drum_ids(lumps, chsel_drums))
    verify(vgm, chsel_drums)
    tempo = audio.clock_ratio(gme, vgm)
    ogg = audio.render(gme, vgm, chsel_drums, tempo, name="32CHSL")
    args.output.mkdir(parents=True, exist_ok=True)
    vgm_path = args.output / "VGM_CHSEL.vgm"
    ogg_path = args.output / "O_32CHSL.ogg"
    vgm_path.write_bytes(vgm)
    ogg_path.write_bytes(ogg)
    print(f"Wrote {vgm_path} ({len(vgm):,} bytes) and {ogg_path} ({len(ogg):,} bytes)")


if __name__ == "__main__":
    main()
