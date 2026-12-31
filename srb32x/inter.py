"""Arrange SRB2's Music/D__INTER for the Genesis and the 32X percussion mixer.

The 120 BPM sequence starts with a 2/4 pickup. The digital soundtrack takes
an 80-second loop from the longer MIDI performance, halfway through a bar.
Keep the sustained Rhodes chord ringing through that cut on the chip.

    python3 -m srb32x.inter SRB32X_v0.2a.zip /path/to/music.pk3 -o build/inter-32x
"""
import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass
from itertools import groupby
from math import exp, pi, sin
from pathlib import Path
import struct
import zipfile

from . import audio, recat, source
from .chsel import (ARRANGERS, C, FM, FRAME, L, PINS, PSG, R, SLOTS, SPECIAL,
                    Chip, drum_ids, fnum, op, pitch)

BEAT, PPQN = 30, 960
BAR, PICKUP, MEASURE = 4 * BEAT, 2 * PPQN, 4 * PPQN
TICKS_PER_FRAME = PPQN // BEAT
LOOP, END = 7 * BAR, 47 * BAR
CREDITS = ("Intermission", "Sonic Robo Blast 2", "Sega Mega Drive / 32X",
           f"clairebun, Masato Nakamura, {ARRANGERS}")
TRACKS = ("Transport", "!Percussion", "Partners in Crime", "Rhodes Underdrive", "Warm Pad",
          "Symphonic Strings Trad", "Vintage Section", "TRPS Long ff", "Funk Notes", "Glockenspiel 3.0")


def _require(ok, message):
    if not ok:
        raise ValueError(message)


def load_midi(path):
    """Read Music/D__INTER from music.pk3, its parent directory, or a raw SMF."""
    path = Path(path).expanduser().resolve()
    if path.is_dir():
        path /= "music.pk3"
    if not path.is_file():
        raise ValueError(f"missing SRB2 music archive: {path}")
    if path.suffix.lower() == ".pk3":
        with zipfile.ZipFile(path) as archive:
            try:
                return archive.read("Music/D__INTER")
            except KeyError as exc:
                raise ValueError(f"{path} has no Music/D__INTER") from exc
    return path.read_bytes()


def frame(tick):
    # Resolve alternate sixteenths on the late side of the half-VBlank.
    return (tick + TICKS_PER_FRAME // 2) // TICKS_PER_FRAME


def position(tick):
    """Zero-based 4/4 bar and sixteenth. The pickup occupies bar -1, steps 8-15."""
    bar, offset = divmod(tick - PICKUP, MEASURE)
    return bar, offset // 240


def score(data):
    """Validate the pickup, the MIDI repeats, and the cut used by O__INTER."""
    _require(data.count(b"\xff\x51\x03\x07\xa1\x20") == 1, "expected 120 BPM in D__INTER")
    _require(b"\xff\x58\x04\x02\x02\x18\x08\x8f\x00\xff\x58\x04\x04\x02" in data,
             "expected a two-beat pickup before 4/4 in D__INTER")
    tracks = list(recat.midi_tracks(data))
    _require(tuple(n.strip() for n, _, _ in tracks) == TRACKS, "unexpected D__INTER track layout")
    start, end, repeat = LOOP * TICKS_PER_FRAME, END * TICKS_PER_FRAME, 42 * MEASURE
    parts = []
    for name, notes, _ in tracks:
        # In the SMF, the 42-bar band performance repeats verbatim here.
        first = [n for n in notes if start <= n[0] < end]
        second = [(t - repeat, e - repeat, k, v) for t, e, k, v in notes if start + repeat <= t < end + repeat]
        _require(first == second, f"inconsistent D__INTER repeat on {name}")
        # In the Ogg edit, bars 6 and 46 meet on beat 3. Their first two
        # beats have the same notes with small velocity and gate differences.
        # Use the same performance on both approaches, including held notes.
        pre = [n for n in notes if start - PICKUP <= n[0] < start]
        post = [n for n in notes if end - PICKUP <= n[0] < end]
        _require(sorted((t - start, k) for t, _, k, _ in pre) == sorted((t - end, k) for t, _, k, _ in post),
                 f"incompatible D__INTER splice on {name}")
        parts.append([n for n in notes if n[0] < end - PICKUP] +
                     [(t + end - start, e + end - start, k, v) for t, e, k, v in pre])
    _require(tuple(map(len, parts)) == (0, 1879, 417, 670, 60, 135, 133, 233, 517, 141),
             "incomplete D__INTER performance")
    section = {(t, e, k) for t, e, k, _ in parts[6]}
    _require(section <= {(t, e, k) for t, e, k, _ in parts[7]}, "missing brass unison")
    bells = {(t, e): k for t, e, k, _ in parts[9]}
    _require(all(bells.get((t, e), 0) - k in (12, 24) for t, e, k, _ in parts[5]), "glockenspiel doubling")
    return parts


# All full voices use algorithm 4. The first pair often supplies a short
# transient, so a quieter stroke can lose bite independently of body level.
# On the low thumb, most of the energy belongs one octave above the open D.
THUMB = (4, 5,
         op(6, 22, 31, 11, 0, 15, 4, 3), op(2, 9, 31, 10, 0, 10, 1, 2),
         op(3, 27, 31, 11, 0, 13, 3, 2), op(1, 13, 31, 10, 0, 9, 1, 2))
POP = (4, 5,
       op(7, 20, 31, 11, 0, 18, 6, 4), op(2, 10, 31, 10, 1, 13, 3, 4),
       op(3, 31, 31, 11, 0, 13, 3, 3), op(1, 9, 31, 10, 0, 9, 1, 3))
PICK = (4, 5,
        op(3, 23, 31, 10, 0, 15, 4, 3), op(2, 10, 31, 10, 1, 10, 1, 2),
        op(1, 33, 31, 10, 0, 13, 3, 2), op(1, 12, 31, 10, 0, 9, 1, 2))
FRET = (4, 7,
        op(1, 10, 31, 12, 0, 17, 3, 4), op(5, 14, 31, 11, 0, 15, 4, 3),
        op(1, 28, 31, 11, 0, 16, 3, 3), op(1, 23, 30, 10, 0, 12, 3, 3))
CHUCK = (4, 6,
         op(3, 18, 31, 11, 0, 20, 6, 6), op(2, 15, 31, 10, 1, 17, 5, 6),
         op(1, 21, 31, 11, 0, 16, 5, 5), op(1, 14, 31, 10, 0, 15, 4, 6))
WIRE = (4, 5,
        op(3, 24, 31, 10, 0, 16, 5, 2), op(2, 13, 31, 9, 1, 11, 4, 4),
        op(1, 29, 31, 10, 0, 12, 4, 3), op(1, 11, 31, 9, 0, 10, 3, 4))
TINE = (4, 4,
        op(7, 30, 31, 8, 1, 17, 6, 5), op(2, 16, 31, 8, 1, 12, 4, 4),
        op(1, 34, 30, 7, 0, 11, 3, 2), op(1, 13, 28, 8, 0, 8, 3, 3))
FELT = (4, 3,
        op(3, 33, 25, 8, 1, 14, 5, 4), op(2, 19, 26, 7, 1, 11, 4, 4),
        op(1, 38, 26, 8, 0, 10, 3, 3), op(1, 14, 26, 6, 0, 8, 3, 2))
# Put the reed's nasal odd harmonics on a separate, slightly sharp pipe.
ALTO = (4, 5,
        op(2, 26, 25, 9, 1, 10, 2, 1), op(1, 11, 26, 8, 1, 8, 1, 1),
        op(1, 21, 19, 8, 0, 9, 1, 1), op(2, 14, 23, 7, 0, 8, 1, 1))
BRASS = (4, 6,
         op(1, 23, 24, 9, 0, 13, 3, 2), op(1, 11, 26, 8, 0, 9, 2, 2),
         op(2, 28, 21, 9, 1, 10, 2, 2), op(2, 13, 24, 8, 1, 9, 2, 2))
CROWN = (4, 5,
         op(1, 28, 22, 9, 5, 11, 2, 2), op(1, 14, 26, 8, 5, 8, 2, 2),
         op(3, 31, 20, 8, 1, 11, 2, 2), op(2, 19, 25, 8, 1, 8, 2, 2))
SILK = (4, 4,
        op(1, 32, 11, 7, 5, 7, 1, 0), op(1, 15, 10, 6, 5, 6, 1, 0),
        op(2, 38, 10, 6, 2, 7, 1, 0), op(2, 20, 9, 6, 2, 6, 1, 0))
BOW = (4, 5,
       op(1, 32, 18, 8, 5, 9, 2, 1), op(1, 13, 19, 7, 5, 8, 2, 1),
       op(2, 39, 17, 8, 1, 10, 2, 1), op(2, 20, 18, 7, 1, 8, 2, 1))
BELL = (4, 1,
        op(3, 36, 31, 9, 1, 19, 6, 6), op(2, 30, 31, 7, 1, 14, 6, 6),
        op(2, 40, 31, 8, 0, 15, 4, 4), op(1, 21, 31, 6, 0, 11, 5, 5))


def bowed_bell(ratio):
    """A glock attack above a bowed fundamental, with the MIDI's octave spacing."""
    return (4, 4,
            op(1, 33, 20, 9, 0, 10, 2, 1), op(1, 15, 20, 9, 0, 8, 2, 1),
            op(2 * ratio, 35, 31, 9, 1, 17, 5, 4), op(ratio, 20, 31, 8, 1, 12, 5, 5))


# FM3 remains in special mode with four direct carriers. The feedback loop
# only touches operator 1. Its lower piano note supplies a little bark.
KEY = op(1, 20, 30, 7, 0, 10, 3, 3)
PEDAL = op(2, 18, 29, 8, 0, 9, 3, 3)
PAD = op(1, 20, 10, 6, 0, 6, 1, 0)
CHORD = (7, 3, KEY, KEY, KEY, KEY)


@dataclass(frozen=True)
class Note:
    start: int
    stop: int
    key: int
    patch: tuple
    trim: int
    pan: int
    cents: float
    attack: float
    fall: float


class Band:
    """FM1, FM2, FM4-6, FM3's four lanes (6-9), two squares, noise, and PWM."""

    def __init__(self):
        self.lines = defaultdict(list)
        self.squares = [{}, {}]
        self.noise = {}
        self.hits = defaultdict(list)

    def add(self, lane, start, length, key, patch, trim=0, pan=C, cents=0, *, attack=0, fall=0):
        if start < END:
            self.lines[lane].append(Note(start, start + length, key, patch, trim, pan, cents, attack, fall))

    def tone(self, ch, start, length, key, level, decay, cents=0):
        """One square per lane. Let the louder articulation win a decaying echo."""
        for age in range(length):
            att = round(level + decay * age + max(0, age + 3 - length))
            if att >= 15:
                break
            f = start + age
            if att < self.squares[ch].get(f, (0, 15))[1]:
                wobble = min(1, age / 12) * 4 * sin(.52 * age)
                div = round(PSG / (32 * pitch(key + (cents + wobble) / 100)))
                _require(1 <= div <= 1023, "PSG pitch out of range")
                self.squares[ch][f] = div, att

    def air(self, start, period, curve):
        for age, att in enumerate(curve):
            f = start + age
            if att < self.noise.get(f, (0, 15))[1]:
                self.noise[f] = period + age // 3, att


def groups(notes):
    """Yield simultaneous keys from the bottom up, preserving their individual gates."""
    for t, chord in groupby(notes, key=lambda n: n[0]):
        f = frame(t)
        yield t, f, sorted((k, max(1, frame(e) - f), v) for _, e, k, v in chord)


def phrase_bar(bar):
    # Same orchestrations on both approaches to the splice.
    return 6 if bar == 46 else bar


def vamp(bar):
    return 0 <= bar < 8 or 42 <= bar <= 46


def guitar(b, f, length, k, v):
    """Funky rhythm-guitar countermelody tucked behind bass/Rhodes, with stereo FM echo."""
    ring = {57: 7, 62: 6, 66: 4, 74: 4}.get(k, 5)
    muted = v < 90
    lead = v >= 120 or (not muted and length >= 6)
    gate = 4 if muted else length
    # Authentic funk electric guitar leading melody out front, with crisp opposite-ear FM echo.
    trim = (9 + round((70 - v) / 5)) if muted else round((127 - v) / 9)
    bridge = (4, 6,
              op(1, 18, 31, 10, 2, 16, 4, 3), op(1, 13, 31, 8, 0, 12, 3, 3),
              op(ring - 1, 23, 31, 10, 3, 15, 3, 2), op(1, 10, 31, 8, 0, 10, 3, 3))
    neck = (4, 6,
            op(1, 19, 31, 11, 0, 17, 5, 4), op(2, 20, 31, 9, 0, 14, 3, 3),
            op(ring + 1, 26, 31, 11, 0, 14, 3, 2), op(1, 18, 31, 9, 1, 12, 3, 3))
    b.add(1, f, gate, k, bridge, trim, L)
    if muted:
        b.add(3, f, gate, k, neck, trim + 2, C)
    else:
        # Clean same-octave opposite-ear FM echo reflection on accented strokes for stereo depth.
        echo_lag = 3 if lead else 2
        b.add(3, f + echo_lag, gate, k, neck, trim + (3 if lead else 5), R, 4)


def pickup_fret(b, f, length, k, v, upper):
    """Pan each string between attacks, while the piano and bass lanes are free."""
    # Each YM2612 output is either on or off. Key a left/right pair per
    # string so the two strings travel together as the toms move left.
    left, right = (1, 5) if upper else (4, 3)
    gate = min(length, frame(PICKUP) - f)
    age = f - BEAT
    trim = 3 + round((87 - v) / 8) + max(0, 5 - age // 2)
    pan = round((age - 5) / 2)
    b.add(left, f, gate, k, FRET, trim + max(0, -pan), L)
    b.add(right, f, gate, k, FRET, trim + max(0, pan), R)
    # One quiet reflection of the upper string, clear of the bass downbeat.
    if upper and f + 3 < frame(PICKUP) - 1:
        b.add(0, f + 3, gate, k, FRET, trim + 18, R)


def rhythm(b, parts):
    for t, e, k, _ in parts[2]:
        bar, s = position(t)
        bar = phrase_bar(bar)
        f, length = frame(t), frame(e) - frame(t)
        # The MIDI bass has one fixed velocity. Play the two low-string
        # downstrokes, the popped octave, and its dead reply differently.
        bend = .35 if vamp(bar) else 1
        if k < 36:
            trim = (0, 2, 1, 2)[s // 4] + (k >= 31)
            attack = 29 if s in (0, 8) else 16
            choke = 4 if s == 12 and bar % 4 == 3 else 2
            b.add(0, f, length - choke, k, THUMB, trim, attack=attack * bend)
        elif s % 4 == 3:
            b.add(0, f, 4, k, POP, 4 + (bar % 2), attack=60 * bend, fall=65 * bend)
        else:
            up = s in (2, 10) or (s == 14 and bar % 4 == 3)
            choke = 5 if s in (6, 14) and bar % 4 == 1 else 2 if up else 3
            b.add(0, f, length - choke, k, POP if up else PICK, 0 if up else 1,
                  attack=(48 if up else 20) * bend, fall=42 if s == 14 and bar == 28 else 0)

    # Two overlapping strings climb in semitone steps. Each has at least
    # two VBlanks between frets, enough for a key-off and a fresh attack.
    high = -1
    for t, e, k, v in parts[8]:
        bar, s = position(t)
        f, length = frame(t), frame(e) - frame(t)
        if bar < 0:
            pickup_fret(b, f, length, k, v, k > high)
            high = max(high, k)
            continue
        if vamp(bar):
            guitar(b, f, length, k, v)
            continue
        if 29 <= bar < 38:
            # The guitar doubles the sax here. Give just the pick attack to
            # PSG 1 so the sustained reed can articulate independently.
            b.tone(0, frame(t) + 1, 5, k + 12, 6 if v > 110 else 8, 1.4, 7)
            continue
        muted = v < 90
        lead = v >= 120 or (s >= 10 and v >= 100)
        bare = 38 <= bar < 42
        clean = vamp(bar)
        if muted:
            trim, length, attack = (6 if clean else 4) + round((68 - v) / 9), 3, 31
        elif lead:
            trim, length, attack = 1 + round((112 - v) / 13), max(2, length - 1), -18
        elif clean:
            # Keep the short CHUCK strokes ahead of their more resonant echoes.
            trim, length, attack = round((112 - v) / 13) - 3, 5, 0
        else:
            trim, length, attack = round((112 - v) / 13), 4, 16
        if bare and not lead:
            trim += 1
        hand = R if bar in (39, 41) else L
        b.add(1, f, length, k, WIRE if lead else CHUCK, trim, hand,
              cents=0 if clean else -4, attack=0 if clean else attack)
        if muted:
            b.air(f + 1, 9, (6 if s % 4 else 7, 10, 13))
        elif clean:
            # A short opposite-ear reflection, then a quieter octave tail.
            # The last tail releases on frame 1019, leaving bar 8 to the piano.
            b.add(3, f + (3 if lead else 2), length, k, WIRE, trim + (8 if lead else 17), R, 4)
            if lead:
                b.tone(0, f + 1, length + 2, k + 12, 8, .55, -5)
                b.tone(1, f + 9, 5, k + 12, 9, .65, 5)
        elif bare:
            b.add(3, f + (2 if lead else 1), length + int(lead), k, WIRE,
                  6 if lead else 10, C if lead else R, 4, attack=12)
            if lead:
                b.tone(0, f + 1, length + 2, k + 12, 6, .55, -5)
                b.tone(1, f + 11, 6, k + 12, 6, .65, 5)
        elif lead:
            b.tone(1, f + 2, length, k + 12, 10, .46, -4)


def keys(b, parts):
    for t, f, chord in groups(parts[3]):
        bar, s = position(t)
        bar = phrase_bar(bar)
        bridge = 8 <= bar < 17 or 29 <= bar < 38
        bare = 38 <= bar < 42
        if not bridge or len(chord) == 4:
            # Root + three upper voices. Stagger key bits on the upstroke.
            hand = L if bar in (39, 41) else R
            for i, (k, length, v) in enumerate(chord):
                if bare and i == 0:
                    continue
                lag = (0, 1, 1, 2)[i] if s == 3 else (0, 0, 1, 1)[i]
                trim = round((103 - v) / 9) + (2 if 17 <= bar < 29 else 0)
                if bare:
                    trim += 3
                elif vamp(bar):
                    trim += 6 if i == 0 else 4
                b.add(6 + i, f + lag, length - lag + (-8 if bridge else 1), k, PEDAL if i == 0 else KEY,
                      trim, cents=(0, -5, 4, 2)[i])
            top, length, velocity = chord[-1]
            middle = chord[-2][0]
            if vamp(bar) or bare:
                soft = 3 if bare else 3
                b.add(5, f, length + 1, top, TINE, round((104 - velocity) / 9) + soft, hand, -3, attack=8)
                b.add(4, f + 2, length, middle, FELT, 3 + soft, C ^ hand, 5)
            elif 21 <= bar <= 24:
                b.add(5, f, length, top, TINE, 3, R, -4)
            elif bridge:
                b.add(5, f, length - 4, top, TINE, 1, R, -3)
                if bar == 16:
                    b.add(1, f + 1, length - 5, middle, FELT, 0, L, 5)
            b.tone(0, f + 2, min(12, length + 2), top + 12, 12 if vamp(bar) else 6, .45, 4)
            b.tone(1, f + 6, min(9, length + 2), middle + 12, 13 if vamp(bar) else 7, .45, -4)
            continue

        # The two halves of the broken-chord figure interleave on opposite
        # sides. At the reprise one hand frees up for the upper trumpet.
        high = [(k, d, v) for k, d, v in chord if k >= 48]
        for k, d, v in chord:
            if k < 48:
                b.add(9, f, d - 2, k, PEDAL, 1)
        for i, (k, length, v) in enumerate(reversed(high)):
            trim = round((103 - v) / 7) + (1 if s % 4 in (2, 3) else 0)
            if bar < 17:
                # The double stops use both hands. Assign the following
                # sixteenth to the shorter, upper note's channel.
                left = (s + i) % 2 == 0
                if s % 8 == 2:
                    left = False
                b.add(1 if left else 5, f, min(18, length + 2), k, TINE,
                      trim + 1, L if left else R, 4 if left else -4, attack=10)
            elif i == 0:
                b.add(5, f, min(13, length + 1), k, TINE, trim + 3, R, -3, attack=8)
            else:
                b.tone(1, f, min(22, length), k, 6, .22, -3)
            if not i:
                b.tone(0, f + 2, 7, k + 12, 7 if s % 4 else 6, .78, 3)

    for t, f, chord in groups(parts[4]):
        bar, s = position(t)
        for i, (k, length, v) in enumerate(chord):
            b.add(6 + i, f + 2 * i, length - 3 - 2 * i, k, PAD,
                  (1 if v < 100 else -1) + (bar >= 29), cents=(-6, 3, 6)[i])
        if bar < 17:
            lo, length, _ = chord[0]
            b.add(4, f + 1, length - 3, lo, SILK, 1, L, -3)
            if bar < 14:
                b.add(3, f + 3, length - 5, chord[-1][0], SILK, 1, R, 3)
            else:
                b.tone(1, f + 3, length - 5, chord[-1][0], 9, .04, -4)


def front_line(b, parts):
    # Keep the entire horn phrasing, including the two-frame grace note.
    brass = {t: chord for t, _, chord in groups(parts[7])}
    for t, e, k, v in parts[6]:
        bar, s = position(t)
        f, length = frame(t), frame(e) - frame(t)
        upper = brass[t][-1]
        short = length < 10
        reed = bar >= 29 or (bar >= 21 and len(brass[t]) == 1)
        attack = -49 if not short else -29 if s % 4 == 0 else -12
        fall = 0
        if (bar, s) in ((18, 12), (20, 13), (22, 12), (24, 14), (28, 14), (34, 14), (37, 12)):
            fall = 132 if length >= 10 else 83
        elif length >= 38:
            fall = 32
        trim = round((116 - v) / 10) + (1 if 29 <= bar < 35 else 0)
        b.add(3, f, length, k, ALTO if reed else BRASS, trim, C, attack=attack, fall=fall)
        if upper[0] != k:
            high, dur, vel = upper
            b.add(1 if bar >= 29 else 4, f + 1, dur, high, CROWN, -2 + round((105 - vel) / 11),
                  L if bar >= 29 else R, -5 if bar >= 29 else 5, attack=.65 * attack, fall=.8 * fall)
            b.tone(1, f + 3, min(20, dur), high, 6, .21, -5)
        else:
            b.tone(0, f + 1, length + 1, k, 5, .32, 4)

    strings = {t: (k, v) for t, _, k, v in parts[5]}
    for t, e, bell, _ in parts[9]:
        bar, s = position(t)
        f, length = frame(t), frame(e) - frame(t)
        if t not in strings:
            b.add(3, f, length - 2, bell, BELL, -4, C, 2, attack=7)
            b.tone(0, f + 7, 15, bell - 12, 8, .35, -4)
            continue
        k, velocity = strings[t]
        if bar < 21:
            # A second, late bow blooms from the left until FM4 is
            # needed for the horn reply, opposite the struck bell.
            trim = round((113 - velocity) / 10)
            b.add(4, f, length, k, BOW, trim, C, -3, attack=-10)
            if s < 8:
                b.add(3, f + 3, length - 2, k, BOW, trim + 3, L, 6, attack=-18)
            b.add(5, f + 1, length, bell, BELL, -4 if bell > 92 else -5, R, 4, attack=5)
            b.tone(1, f + 7, min(22, length), k, 6, .24, 4)
        else:
            # First a slow descending counterline, then a stream of 16ths.
            ratio = 1 << ((bell - k) // 12)
            running = 29 <= bar < 35
            trim = ((1, 4, 2, 4)[s % 4] if running else round((109 - velocity) / 11))
            b.add(5 if bar < 29 else 4, f, length, k, bowed_bell(ratio), trim,
                  R if bar < 29 or (running and s % 4 >= 2) else C, 3, attack=-8)
            if not running:
                b.tone(0, f + 5, min(length, 24), k, 8, .13, -5)


def percussion(b, notes, ids):
    """Voice the MIDI kit with unedited ROM hits and a variable-clock noise hat."""
    def hit(name, level, pan=128, lag=0):
        b.hits[f + lag].append((ids["DR" + name], round(level), pan))

    for t, _, k, v in notes:
        bar, s = position(t)
        bar = phrase_bar(bar)
        f = frame(t)
        fill = bar in (16, 37)
        build = bar in (14, 15, 35, 36)
        crash = s == 0 and bar in (0, 8, 17, 21, 29, 35, 42)
        if k in (48, 47, 45, 43) and bar in (-1, 41):
            # Same seven toms in opposite directions. Let the exposed fill
            # grow into the slide, and keep the full kit behind bar 41.
            step = s - 8
            name = ("TOM6", "TOM5", "TOM6", "TOM1", "TOM2", "TOM3", "TOM4")[step]
            if bar == -1:
                level = (17, 34, 17, 26, 53, 48, 38)[step]
                hit(name, level * (v / 100) ** 2, 184 - 16 * step)
                if s != 9:
                    b.air(f, 5, (max(1, round((99 - v) / 6)), 9))
                continue
            hit(name, (45 if s < 11 else 44) * (v / 100) ** .88, 52 + 23 * step)
            if s in (8, 11, 14):
                hit("SNARE1", 17 if s != 14 else 19, 166 - 11 * (s - 8))
            b.air(f, 5, (3, 5, 8, 11))
            if s in (8, 12):
                hit("TMBRN1", 9, 166 if s == 8 else 82)
        elif k == 35:
            # CYMCR1 already has a struck low drum in its first three frames.
            level = 30 if crash else (46, 26, 44, 27)[s // 4]
            if fill and s >= 8:
                level -= 8
            hit("KICK2", level + (2 if 21 <= bar < 38 else 0))
            if crash:
                hit("CYMCR1", 34 if bar != 8 else 26, 103 if bar in (17, 29) else 151)
                b.air(f, 3, [5 + age // 3 for age in range(27)])
        elif k == 39:
            front = s == 4
            hit("SNARE3" if fill or (bar in (20, 24, 28) and not front) else "SNARE2",
                36 if fill else 38, 123 if front else 132)
            hit("CLAP1", 23 if bar < 17 else 26, 196 if front else 59, 2)
            if not front and bar in (15, 20, 24, 28, 34, 36):
                hit("SNARE1", 12, 184, 8)
        elif k == 42:
            att = {127: 3, 100: 2, 61: 6, 55: 7}[v]
            if 38 <= bar < 42:
                att += 1
            b.air(f, (4, 7, 3, 6)[s % 4], (att, att + 2, att + 4, att + 7))
        elif k == 51:
            if s % 4 == 2:
                hit("TMBRN1", 15 if s in (2, 10) else 11, 188 if s < 8 else 68)
            elif not fill:
                b.air(f, 4, (6, 8, 10))
        elif k == 46:
            # DROHAT1 is MS ADPCM beyond the SH-2 header scan. Keep the
            # long offbeat entirely on white noise and tambourine.
            hit("TMBRN1", 16, 180 if s == 8 else 77)
            b.air(f, 3, (3, 4, 4, 5, 6, 7, 8, 9, 10, 12, 13, 14))
        elif k in (76, 77):
            if not fill:
                if k == 76:
                    hit("BONGO1", 20 if build else 16, 58 if s < 8 else 198)
                elif s % 4 == 3 or build:
                    hit("BONGO2", 29 if build else 26, 198 if s < 8 else 54)
                    # Lean into selected woodblock pickups. Let the kick
                    # answer on the last sixteenth before the backbeat.
                    if s == 11 and bar in (9, 12, 18, 22, 26, 29, 33):
                        hit("KICK2", 20)
                    if s == 3 and bar in (10, 19, 23, 27, 31, 34):
                        hit("SNARE1", 13, 86)
                    if build and s == 13:
                        hit("TIMB1", 16, 183)
                else:
                    hit("CONGA1", 12 if s % 8 == 2 else 9, 194 if s < 8 else 60)
        elif fill and k in (45, 47):
            if k == 47:
                hit("TOM6" if s < 8 else "TOM5", v * .39, 50 + s * 12)
            else:
                hit("CONGA2" if s < 8 else "TOM2", v * .33, 192 - s * 9)
        elif k == 47:
            hit("TOM5", 19 if build else 16, 69)
        elif k == 43:
            hit("CONGA2", 19 if build else 15, 186)
        else:
            raise ValueError(f"unmapped percussion key {k} in D__INTER")


def arrange(parts, ids):
    b = Band()
    rhythm(b, parts)
    keys(b, parts)
    front_line(b, parts)
    percussion(b, parts[1], ids)
    return b


def frequency(n, age, length):
    cents = n.cents + n.attack * exp(-age / (1.6 if n.attack < 0 else .86))
    if n.patch in (ALTO, BRASS, CROWN):
        depth = 12 if n.patch is ALTO else 6
        cents += depth * min(1, max(0, age - 6) / 13) * sin(2 * pi * age * 5.15 / 60)
    elif n.patch in (SILK, PAD, BOW):
        cents += 4.7 * sin(.081 * age + n.key) + 2.1 * sin(.49 * age)
    if n.fall:
        span = max(1, min(5, length // 2))
        cents -= n.fall * (max(0, age + span + 1 - length) / span) ** 2
    return n.key + cents / 100


def play(chip, lane, n, age, length):
    if age == length:
        chip.gate(lane, False)
        return
    if not age:
        if lane < 6:
            chip.patch(lane, n.patch, n.pan)
            # Pan the slide with carrier levels only. Both sides need the
            # same modulator levels to keep the fret attack intact in mono.
            mod = 0 if n.patch is FRET else max(0, n.trim // 2)
            for i, params in enumerate(n.patch[2:]):
                # Only set levels while this key is off. No software fades.
                trim = n.trim if i in (1, 3) else mod
                chip.level(lane, i, params[1] + trim)
        else:
            for row, v in enumerate(n.patch, 3):
                chip.ym(0, row * 16 + SLOTS[lane - 6] + 2, v + (n.trim if row == 4 else 0))
    chip.frequency(lane, frequency(n, age, length))
    if not age:
        chip.gate(lane, True)


def wrap(commands, split):
    fields = [s for title in CREDITS for s in (title, "")] + ["", "", ""]
    strings = ("\0".join(fields) + "\0").encode("utf-16le")
    tag = b"Gd3 " + struct.pack("<II", 0x100, len(strings)) + strings
    header = bytearray(128)
    struct.pack_into("<4sIII", header, 0, b"Vgm ", 125 + len(commands) + len(tag), 0x160, PSG)
    struct.pack_into("<IIII", header, 20, 109 + len(commands), END * FRAME,
                     split + 100, (END - LOOP) * FRAME)
    struct.pack_into("<IHBBI", header, 36, 60, 9, 16, 0, FM)
    struct.pack_into("<I", header, 52, 76)
    return bytes(header + commands + b"\x66" + tag)


def compile_vgm(b):
    events = defaultdict(list)
    for lane, line in b.lines.items():
        line.sort(key=lambda n: n.start)
        for i, n in enumerate(line):
            stop = n.stop if i + 1 == len(line) else min(n.stop, line[i + 1].start - 1)
            _require(stop > n.start, f"FM overlap on lane {lane} at frame {n.start}")
            # A gate that spans END also spans LOOP. The matching note-off
            # already sits in the loop body, so never truncate the last chord.
            for f in range(n.start, min(END, stop + 1)):
                events[f].append((f != stop, lane, n, stop - n.start))

    chip = Chip()
    chip.patch(2, CHORD, C)
    for ch, div in enumerate((60, 80, 5)):
        chip.divider(ch, div)
    out = bytearray()
    split = None
    pans = {frame(PICKUP) + bar * BAR: pan for bar, pan in ((17, R), (21, L), (38, C))}
    for f in range(END):
        # Slide the keys behind the bells, then behind the opposite
        # brass section. One stereo mask is shared by all four operators.
        if f in pans:
            _require(not chip.keys, "FM3 pan changed under a held chord")
            chip.ym(0, 0xb6, pans[f])
        if f == LOOP:
            split = len(out)
        for _, lane, n, length in sorted(events[f]):
            play(chip, lane, n, f - n.start, length)
        for ch in (0, 1):
            tone = b.squares[ch].get(f)
            if tone:
                chip.divider(ch, tone[0])
            chip.volume(ch, tone[1] if tone else 15)
        div, att = b.noise.get(f, (5, 15))
        chip.divider(2, div)
        chip.volume(3, att)
        for hit in b.hits[f]:
            chip.data.extend((0x95, 0, *hit))
        out.extend(chip.data)
        chip.data.clear()
        out.append(0x62)
    return wrap(out, split)


def verify(data, bank, parts=None, *, full=True):
    """Walk the actual bytecode, including all FM3 key bits and the PSG latch."""
    def word(off):
        return struct.unpack_from("<I", data, off)[0]

    _, ticks, loop, hits = audio.split_music(data)
    _require((word(8), word(12), word(36), word(44), word(52)) == (0x160, PSG, 60, FM, 76), "VGM clocks")
    _require(word(40) == 0x100009, "PSG flags")
    _require(loop == LOOP * FRAME and ticks == word(24) == END * FRAME, "VGM_INTER transport")
    _require(word(32) == ticks - loop == 4800 * FRAME, "VGM_INTER loop duration")
    _require(all(1 <= i <= 28 for i in bank) and audio.playable(hits, bank) == hits, "non-stock PWM slot")
    _require(audio.extend(hits, bank, ticks, loop)[:2] == (ticks, loop), "PWM loop overhang")
    tag, split = 20 + word(20), 28 + word(28)
    _require(data[tag:tag + 4] == b"Gd3 " and word(tag + 4) == 0x100, "invalid GD3")
    _require(word(tag + 8) + tag + 12 == len(data), "GD3 length")
    _require(tuple(data[tag + 12:].decode("utf-16le").split("\0")[:8:2]) == CREDITS, "GD3 credits")

    regs, offsets, ops, attacks = {}, {}, Counter(), {}
    changes = set()
    latch = snapshot = None
    for pos, code, clock in audio.commands(data):
        _require(code in recat.ALLOWED_OPS and clock % FRAME == 0, f"off-grid or unsupported opcode at {pos}")
        f = clock // FRAME
        offsets.setdefault(f, pos)
        ops[code] += 1
        if pos == split:
            snapshot = regs.copy(), latch
            _require(offsets[f] == pos, "VGM loop splits a VBlank")
        if code in (0x52, 0x53):
            r, v = data[pos + 1:pos + 3]
            if r == 0x28:
                pin, mask = v & 7, v & 240
                _require(code == 0x52 and pin in PINS and not v & 8, "invalid FM gate")
                old = regs.get(("key", pin), 0)
                if pin == 2:
                    _require(regs[0x52, 0x27] == 0x40, "FM3 extended mode disabled")
                    _require(not mask or regs[0x52, 0xb2] & 7 == 7, "FM3 routing")
                    diff = old ^ mask
                    _require(diff in (16, 32, 64, 128) or (not f and not mask), "non-independent FM3 gate")
                    lanes = [6 + i for i in range(4) if diff & (16 << i)]
                else:
                    _require(mask in (0, 240), "partial full-channel key")
                    lanes = [PINS.index(pin)]
                for lane in lanes:
                    _require((f, lane) not in changes, f"FM gate collision on lane {lane} at {f}")
                    changes.add((f, lane))
                    if mask & ~old:
                        port = 0x52 + pin // 4
                        rlo = SPECIAL[lane - 6] if lane >= 6 else 0xa0 + pin % 4
                        attacks[f, lane] = (regs[port, rlo + 4] << 8) | regs[port, rlo]
                regs["key", pin] = mask
            else:
                if 0x40 <= r <= 0x4f:
                    pin = 4 * (code - 0x52) + r % 4
                    bit = 16 << SLOTS.index(r & 12)
                    _require(pin in PINS and v < 128 and not regs.get(("key", pin), 0) & bit,
                             f"active or invalid TL write on pin {pin} at {f}")
                if r < 0x30:
                    _require(code == 0x52 and (r, v) in ((0x22, 0), (0x27, 0x40), (0x2b, 0)), "FM control")
                regs[code, r] = v
        elif code == 0x50:
            v = data[pos + 1]
            if v & 128:
                latch = v >> 4 & 7
                regs["psg", latch] = v & 15
                if latch == 6:
                    _require(v == 0xe7, "noise is not clocked by tone 3")
            else:
                _require(latch in (0, 2, 4) and v < 64, "PSG latch")
                regs["psg", latch] |= v << 4
        elif code == 0x95:
            stream, slot, volume = data[pos + 1:pos + 4]
            _require(not stream and volume and 1 <= slot <= 28 and slot not in (17, 21, 23), "unplayable PWM")
        elif code == 0x66:
            _require(pos + 1 == tag, "bytes after terminator")

    _require(ops[0x62] == END and ops[0x66] == 1 and ops[0x95] == len(hits), "VGM wait or event count")
    _require(len(regs) == 215 and (regs, latch) == snapshot, "VGM_INTER loop register or PSG latch mismatch")
    _require(regs.get(("psg", 6)) == 7 and regs.get(("psg", 5)) == 15, "PSG noise routing")
    if full:
        _require(data[offsets[LOOP - 45]:split] == data[offsets[END - 45]:offsets[END]], "splice lead-in")
        _require(regs["key", 2] == 240 and regs["key", 5] == regs["key", 6] == 240, "missing held chord")
        counts = Counter(lane for _, lane in attacks)
        _require(sum(lane == 0 and f >= frame(PICKUP) for f, lane in attacks) == 417, "bass articulation count")
        _require(tuple(counts[i] for i in range(6, 10)) == (99, 111, 111, 123), "FM3 articulation counts")
        # Every carried operator must release in the loop before the next chord.
        for lane in (4, 5, 6, 7, 8, 9):
            release = next((f for f in range(LOOP, LOOP + 2 * BEAT) if (f, lane) in changes), None)
            _require(release is not None and (release, lane) not in attacks, f"stuck key on lane {lane}")
        if parts is not None:
            # The pickup uses two outputs per fret. The dry strokes that
            # follow must start at the exact score pitch, even on accents.
            for t, _, k, _ in parts[8]:
                bar, _ = position(t)
                f = frame(t)
                if bar == -1:
                    _require(any(attacks.get((f, l)) == attacks.get((f, r)) == fnum(k)
                                 for l, r in ((1, 5), (4, 3))), f"unpaired pickup fret at {t}")
                elif vamp(bar):
                    _require(attacks.get((f, 1)) == fnum(k), f"wrong guitar attack at {t}")
            for track, lane in ((2, 0), (6, 3)):
                for t, _, k, _ in parts[track]:
                    value = attacks.get((frame(t), lane), 0)
                    hz = (value & 2047) * 2 ** (value >> 11) * FM / (144 * (1 << 21))
                    _require(.96 * pitch(k) < hz < 1.04 * pitch(k), f"wrong note on lane {lane} at tick {t}")
            for t, _, _, _ in parts[5]:
                bar, _ = position(t)
                _require((frame(t), 5 if 21 <= bar < 29 else 4) in attacks, f"string attack at {t}")
            for t, f, chord in groups(parts[7]):
                if len(chord) == 2:
                    _require((f + 1, 1 if position(t)[0] >= 29 else 4) in attacks, f"brass octave at {t}")

    peak, active = 0, []
    again = [(clock + ticks - loop, *hit) for clock, *hit in hits if clock >= loop]
    for clock, slot, _, _ in hits + again:
        active = [off for off in active if off > clock // 2]
        active.append(clock // 2 + len(bank[slot]))
        peak = max(peak, len(active))
        _require(peak <= 8, f"PWM limit exceeded at sample {clock}")
    return peak


def build(midi, lumps, base_drums=None):
    """Build the byte stream without modifying the shared cartridge bank."""
    bank = audio.drum_bank(lumps) if base_drums is None else base_drums
    parts = score(midi)
    vgm = compile_vgm(arrange(parts, drum_ids(lumps, bank)))
    verify(vgm, bank, parts, full=True)
    return vgm


def render_inter(gme, lumps, drums_bank, midi, tempo=1.0):
    """Return VGM_INTER and the game's loop-tagged Music/O_32INTR.ogg."""
    vgm = build(midi, lumps, base_drums=drums_bank)
    song = audio.render(gme, vgm, drums_bank, tempo, name="32INTR")
    for key in (b"LOOPPOINT=", b"LOOPSTART="):
        _require(key + str(LOOP * FRAME).encode() in song, "missing Vorbis loop marker")
    _require(struct.unpack_from("<Q", song, song.rindex(b"OggS") + 6)[0] == END * FRAME, "Vorbis duration")
    return vgm, song


def audition(song, output):
    """Decode once and copy the exact samples the engine will join, with no WAV fades."""
    import subprocess
    import wave

    pcm = subprocess.run(["ffmpeg", "-v", "error", "-i", "pipe:0", "-f", "s16le", "pipe:1"],
                         input=song, capture_output=True, check=True).stdout
    _require(len(pcm) == END * FRAME * 4, "unexpected decoded Ogg length")
    rate = 60 * FRAME
    loop = LOOP * FRAME
    splice = pcm[-6 * rate * 4:] + pcm[4 * loop:4 * (loop + 8 * rate)]
    for name, samples in (("O_32INTR_full.wav", pcm), ("loop_splice_check.wav", splice),
                          ("intro_check.wav", pcm[:21 * rate * 4])):
        with wave.open(str(output / name), "wb") as wav:
            wav.setparams((2, 2, rate, 0, "NONE", ""))
            wav.writeframes(samples)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="v0.2a ZIP, 32X ROM, or big-endian WAD")
    parser.add_argument("music", type=Path, help="SRB2 data directory, music.pk3, or D__INTER MIDI")
    parser.add_argument("-o", "--output", type=Path, default=Path("build/inter-32x"), metavar="DIR")
    args = parser.parse_args()
    audio.check_tools()
    lumps = source.load(args.source)
    bank = audio.drum_bank(lumps)
    gme = audio.load_gme()
    first = next(lump for lump in source.group(lumps, "68") if lump.name.startswith("VGM_"))
    tempo = audio.clock_ratio(gme, source.decompress(first.read()))
    vgm, song = render_inter(gme, lumps, bank, load_midi(args.music), tempo)
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "VGM_INTER.vgm").write_bytes(vgm)
    (args.output / "O_32INTR.ogg").write_bytes(song)
    audition(song, args.output)
    print(f"Wrote VGM_INTER, O_32INTR, and three audition WAVs to {args.output} (loop at {LOOP * FRAME})")


if __name__ == "__main__":
    main()
