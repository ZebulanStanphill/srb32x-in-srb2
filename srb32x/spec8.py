"""Generate a hardware-accurate 32X Marathon Run arrangement from SRB2's D_SPEC8 MIDI.

Builds a strict 60 Hz Sega Genesis + 32X VGM 1.60 stream using only the
cartridge's 60 Hz VBlank wait opcode (0x62, 735 samples/frame at 83.72093 BPM:
43 VBlanks/beat, 172 VBlanks/bar, 8,256 VBlanks per 48-bar loop), YM2612
(Algorithm 4 paired carriers, Channel 3 Extended Mode with four individually
keyed operators, and 100% hardware ADSR with zero active-operator TL writes),
SN76489 PSG (including Tone-3-clocked white noise), and the 22.05 kHz SH-2
stereo PWM mixer.

All pitched instruments use pure chip synthesis, and all percussion uses only
the cartridge's untouched stock ROM drum bank (slots 1-28, zero extra PWM
slots, <= 8 simultaneous PWM voices, exact loop register parity, byte-identical
Bars 4-5 and 52-53 transition streams, and zero loop-tail overhang).

The converter calls render_spec8() when SRB2's music.pk3 is available via
--engine or --engine-data. This module can also run standalone:

    python3 -m srb32x.spec8 SRB32X_v0.2a.zip /path/to/music.pk3 -o build/spec8
"""
import argparse
from bisect import bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass
from math import exp, pi, sin
from pathlib import Path
import struct
import zipfile

from . import audio, recat, source
from .chsel import ARRANGERS, C, FM, FRAME, L, PSG, R, SLOTS, SPECIAL, Chip, drum_ids, fnum, op, pitch

BEAT, BAR, PPQN = 43, 172, 960
MEASURE = 4 * PPQN
LOOP, END = 6 * BAR, 54 * BAR
# Frame offsets (in 60 Hz VBlanks relative to nearest-frame MIDI): rolls 0-12
# lock to nearest-frame MIDI (with roll 12 on Beat 3, frame 86), and the fast
# finish steps 3,3,3,2 into frame 97 (aligning with Bar 51's kick and hi-hat).
BAR3_NUDGE = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -1, -2, -3)
BAR51_NUDGE = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -1, -2, -3)
CREDITS = ("Marathon Run", "Sonic Robo Blast 2", "Sega Mega Drive / 32X", f"clairebun, {ARRANGERS}")
TRACKS = (
    "Transport", "Swell", "Percussion", "Bass", "Bass 2", "Strings 1",
    "Strings 2", "Pulse", "Square", "Sweep", "Sweep 3", "Concert Piano",
    "FX", "FX 2", "FX 3", "Angelic Choir",
)


def _require(ok, why):
    if not ok:
        raise ValueError(why)


def load_midi(path):
    """Read Music/D_SPEC8 from an SRB2 data folder, music.pk3, or raw MIDI file."""
    path = Path(path).expanduser().resolve()
    if path.is_dir():
        path = path / "music.pk3"
    if not path.is_file():
        raise ValueError(f"missing SRB2 music archive: {path}")
    if path.suffix.lower() == ".pk3":
        with zipfile.ZipFile(path) as archive:
            try:
                return archive.read("Music/D_SPEC8")
            except KeyError as exc:
                raise ValueError(f"{path} has no Music/D_SPEC8") from exc
    return path.read_bytes()


def frame(t):
    return (t * BEAT + PPQN // 2) // PPQN


def score(data):
    """Parse D_SPEC8 MIDI and validate its 84 BPM, 48-bar loop, octaves, and sweeps."""
    marker = bytes.fromhex("ff51030ae62d")
    _require(data.count(marker) == data.count(b"\xff\x51\x03") == 1, "expected 84 BPM in D_SPEC8")
    tracks = list(recat.midi_tracks(data.replace(marker, bytes.fromhex("ff510307a120"))))
    _require(tuple(n.strip() for n, _, _ in tracks) == TRACKS, "unexpected D_SPEC8 track layout")
    parts = [[n for n in notes if n[0] < 54 * MEASURE] for _, notes, _ in tracks]
    for notes in parts:
        a = [n for n in notes if 4 * MEASURE <= n[0] < 6 * MEASURE]
        b = [(t - 48 * MEASURE, e - 48 * MEASURE, k, v)
             for t, e, k, v in notes if t >= 52 * MEASURE]
        _require(a == b, "bars 52-53 differ from bars 4-5 in D_SPEC8")
    _require([(t, e, k + 12, v) for t, e, k, v in parts[5]] == parts[6], "string octaves differ in D_SPEC8")
    bends = {}
    for i in (9, 10):
        cc = tracks[i][2]
        points = [(frame(t), v) for t, v in cc["bend"]]
        if points:
            _require(cc[6] and cc[6][0][1] == 12, "unexpected sweep RPN range in D_SPEC8")
            bends[i] = [points[bisect_right(points, (f, 8192)) - 1][1] * 12 / 8192
                        if f >= points[0][0] else 0 for f in range(END)]
            _require(bends[i][4 * BAR : LOOP] == bends[i][52 * BAR :], "sweep wheel mismatch")
        else:
            bends[i] = [0] * END
    return parts, bends


# Algorithm 4. Each pair has its own attack transient and carrier decay.
# The lower string fundamental and its octave share one gate. The sustained
# open fifth uses the ratio 2:3 with its base frequency one octave down.
HEART = (4, 6,
         op(1, 19, 31, 11, 1, 15, 5, 3), op(1, 10, 31, 10, 1, 12, 3, 2),
         op(2, 25, 31, 10, 0, 14, 4, 2), op(1, 3, 31, 10, 0, 9, 1, 2))
REFLECTION = (4, 5,
              op(1, 22, 31, 9, 1, 14, 5, 3), op(1, 12, 29, 9, 1, 11, 3, 4),
              op(3, 27, 30, 9, 5, 15, 4, 3), op(2, 19, 30, 9, 5, 12, 4, 4))
BOW = (4, 7,
       op(1, 15, 31, 10, 0, 13, 3, 2), op(1, 11, 29, 9, 0, 11, 1, 2),
       op(2, 17, 31, 10, 1, 13, 3, 2), op(2, 7, 28, 9, 1, 9, 1, 2))
CELESTA = (4, 2,
           op(3, 22, 31, 9, 0, 16, 6, 4), op(1, 10, 31, 6, 0, 11, 3, 4),
           op(7, 24, 31, 9, 2, 17, 6, 6), op(2, 13, 31, 6, 2, 14, 5, 5))
GLASS = (4, 1,
         op(3, 26, 28, 7, 0, 13, 4, 2), op(1, 15, 24, 5, 0, 10, 3, 3),
         op(6, 29, 28, 7, 2, 16, 4, 2), op(2, 19, 26, 6, 2, 13, 4, 4))
# The bass recedes as the pedal fills. A brighter left bell balances
# the four independent right-hand pad operators on channel 3.
VELVET = (4, 3,
          op(1, 35, 8, 8, 0, 5, 1, 0), op(1, 15, 8, 8, 0, 8, 4, 3),
          op(2, 38, 6, 8, 0, 5, 1, 0), op(2, 24, 7, 8, 0, 7, 4, 3))
# The FX root swells back into the sweep after the piano decays.
RETURN = (4, 1,
          op(2, 41, 9, 8, 0, 6, 1, 0), op(1, 5, 6, 7),
          op(4, 45, 8, 8, 0, 6, 1, 0), op(2, 27, 6, 7))
# Soft piano-pedal resonance for the major third (G4 / A4) and top-octave tail.
RESONANCE = (4, 1,
             op(2, 36, 18, 8, 0, 10, 2, 3), op(1, 12, 12, 8, 0, 8, 3, 6),
             op(4, 40, 20, 8, 0, 12, 3, 4), op(2, 24, 12, 8, 0, 11, 4, 5))
# The hammer's upper partials settle before the body. Keep the first
# carrier at the fundamental, without pitch sweeps or detuned unisons.
HARP = (4, 2,
        op(2, 27, 31, 9, 0, 15, 4, 5), op(1, 7, 31, 9, 0, 13, 3, 4),
        op(4, 32, 31, 9, 0, 16, 4, 6), op(2, 17, 31, 9, 0, 15, 4, 5))
PIANO_STRING = (4, 2,
                op(2, 28, 31, 9, 0, 16, 5, 6), op(1, 7, 31, 9, 0, 13, 3, 4),
                op(4, 33, 31, 9, 0, 17, 5, 6), op(2, 16, 31, 9, 0, 15, 4, 5))
TOP_RUN = (4, 2,
           op(2, 26, 31, 10, 0, 18, 5, 6), op(1, 6, 31, 9, 0, 14, 4, 5),
           op(4, 31, 31, 10, 0, 19, 6, 6), op(2, 16, 31, 9, 0, 17, 5, 5))
# Warm, velvety concert-hall piano sustain for Bar 3's final Eb6 landing note (smooth dissolve into Bar 4).
TOP_HOLD = (4, 1,
            op(2, 35, 27, 6, 0, 15, 4, 4), op(1, 8, 27, 5, 0, 10, 4, 5),
            op(4, 42, 27, 6, 0, 17, 5, 5), op(2, 26, 27, 5, 0, 12, 4, 5))
# Bar 3 bloom-and-fade pads: swell softly at Beat 3, then dissolve smoothly into quiet air before Bar 4.
B3_PAD = (7, 0, *(op(1, tl, 8, 7, 0, 7, 5, 5) for tl in (17, 17, 18, 19)))
B3_SWELL = (4, 1,
            op(2, 40, 9, 7, 0, 7, 4, 4), op(1, 16, 8, 7, 0, 7, 5, 5),
            op(4, 45, 9, 7, 1, 8, 4, 4), op(2, 27, 8, 7, 1, 8, 5, 5))
# Warm, sustaining concert-piano voice for Bar 3's arpeggio climb (soft attack, zero harsh upper zing).
B3_PIANO = (4, 1,
            op(2, 34, 27, 9, 0, 15, 4, 4), op(1, 8, 27, 8, 0, 10, 2, 4),
            op(4, 40, 27, 9, 0, 17, 5, 5), op(2, 24, 27, 8, 0, 12, 3, 4))
IVORY = (4, 5,
         op(3, 20, 31, 10, 0, 15, 5, 4), op(1, 9, 31, 7, 0, 10, 2, 4),
         op(8, 24, 31, 10, 1, 17, 6, 4), op(2, 12, 30, 7, 1, 12, 4, 4))
# Above F#4, reduce the hammer and bell partials to keep upper sidebands clean.
TREBLE = (4, 3,
          op(2, 26, 31, 10, 0, 16, 5, 4), op(1, 9, 31, 7, 0, 10, 2, 4),
          op(3, 30, 31, 10, 1, 17, 6, 4), op(2, 14, 30, 7, 1, 12, 4, 4))
STAR = (4, 1,
        op(2, 30, 31, 9, 0, 17, 6, 4), op(1, 13, 31, 6, 0, 11, 3, 4),
        op(4, 34, 31, 9, 0, 18, 6, 6), op(2, 20, 31, 6, 0, 14, 5, 5))
FELT = (4, 4,
        op(3, 21, 31, 9, 0, 14, 5, 3), op(1, 10, 30, 6, 0, 9, 3, 3),
        op(5, 23, 31, 8, 1, 15, 4, 4), op(2, 12, 30, 6, 1, 11, 3, 4))
REED = (4, 6,
        op(3, 20, 30, 8, 0, 11, 2, 1), op(1, 9, 29, 7, 0, 7, 1, 1),
        op(2, 23, 29, 8, 1, 11, 2, 2), op(2, 14, 27, 7, 1, 8, 2, 1))
BRASS = (4, 6,
         op(3, 18, 30, 8, 0, 10, 2, 1), op(1, 9, 28, 7, 0, 7, 1, 1),
         op(2, 20, 29, 8, 1, 10, 2, 1), op(2, 12, 28, 7, 1, 7, 1, 1))
# Same dark synth-brass lead attack as Bar 50, tapering naturally before Beat 3 so lane 4 hands off smoothly.
BRASS_FADE = (4, 6,
              op(3, 20, 30, 8, 0, 11, 4, 4), op(1, 10, 28, 7, 0, 9, 5, 5),
              op(2, 22, 29, 8, 1, 11, 4, 4), op(2, 13, 28, 7, 1, 9, 5, 5))
# Dual-voice Algorithm 4 patch for Bar 51 Beat 1 (keyed at G4):
# Pair 1 plays Bar 50's IVORY concert piano (G4, mult 3->1) while Pair 2 plays CELESTA (G5, mult 6->2).
IVORY_BELL = (4, 5,
              op(3, 21, 31, 10, 0, 15, 5, 4), op(1, 11, 31, 7, 0, 10, 3, 4),
              op(6, 23, 31, 9, 2, 16, 6, 4), op(2, 9, 31, 6, 2, 11, 3, 4))
HAZE = (4, 4,
        op(2, 25, 12, 6, 0, 7, 2, 1), op(1, 19, 11, 5, 0, 6, 1, 1),
        op(3, 27, 13, 6, 5, 8, 2, 1), op(2, 21, 10, 5, 5, 6, 2, 1))
GLIDE = (4, 4,
         op(1, 22, 4, 7, 0, 6, 2, 0), op(1, 16, 4, 6, 0, 6, 1, 0),
         op(3, 30, 4, 7, 1, 6, 2, 0), op(2, 22, 4, 6, 1, 6, 1, 0))
FIFTH = (4, 3,
         op(2, 25, 16, 7, 0, 9, 3, 1), op(2, 16, 14, 6, 0, 7, 1, 1),
         op(3, 27, 16, 7, 1, 9, 3, 1), op(3, 17, 14, 6, 1, 7, 1, 1))
# FM3 always stays in algorithm 7; each slot updates only while off.
CHOIR = (7, 0, *(op(1, tl, ar, 5, 0, 5, 1, 0)
                 for tl, ar in ((13, 11), (14, 10), (14, 11), (13, 10))))
VEIL = (7, 0, *(op(1, tl, ar, 9, 0, 4, 1, 1)
                for tl, ar in ((16, 7), (17, 7), (17, 7), (20, 7))))
SWELL_PAD = (7, 0, *(op(1, tl, 6, 6, 0, 4, 1, 2) for tl in (19, 19, 20, 21)))
SWELL_CHORD = (4, 1,
               op(2, 40, 8, 6, 0, 5, 1, 0), op(1, 18, 6, 6, 0, 5, 1, 2),
               op(4, 45, 8, 6, 1, 6, 1, 0), op(2, 29, 6, 6, 1, 6, 1, 2))
FOG = (7, 0, *(op(1, tl, ar, 6) for tl, ar in ((20, 5), (26, 5), (23, 5), (29, 5))))


@dataclass(frozen=True)
class Note:
    start: int
    end: int
    key: int
    patch: tuple
    pan: int = C
    trim: int = 0
    cents: float = 0
    wheel: int = 0


def arrange(parts):
    lines, tones = defaultdict(list), defaultdict(dict)

    def add(lane, patch, pan=C, trim=0, cents=0, *, lag=0, tail=0, shift=0, wheel=0):
        if patch == IVORY and k >= 66:
            patch = TREBLE
        if patch == CELESTA and k >= 76:
            patch = STAR
        start = max(1, frame(t) + lag)
        lines[lane].append(Note(start, frame(e) + lag + tail, k + shift, patch,
                                pan, trim, cents, wheel))

    def tone(ch, key, lag, length, level, decay, cents=0):
        for age in range(length):
            att = round(level + decay * age)
            if att >= 15:
                break
            vibrato = min(1, age / 16) * 4 * sin(2 * pi * age / 12)
            div = round(PSG / (32 * pitch(key + (cents + vibrato) / 100)))
            if 1 <= div <= 1023:
                tones[ch][frame(t) + lag + age] = div, att

    for track in (3, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15):
        slot = roll = 0
        for t, e, k, v in parts[track]:
            bar, pos = divmod(t, MEASURE)
            b = bar if bar < 52 else bar - 48
            length = frame(e) - frame(t)
            side = L if (b + pos // 1920) % 2 else R
            if track == 3:
                shade = 3 if b < 8 else 2 if b < 12 else 1 if b < 20 else 4 if 40 <= b < 44 else 1
                if b == 51:
                    shade = 2
                add(0, HEART, C, shade + (0 if v == 127 else 3), tail=-3)
            elif track == 4:
                if b < 20 or 40 <= b < 44:
                    add(1, REFLECTION, side, 3 + (v < 127) * 3, -4, tail=-6)
            elif track == 5:
                add(1, BOW, C, (1, 4, 2, 3)[pos // 240 % 4] - (b >= 28), -3, tail=1)
            elif track == 7:
                if b == 3:
                    trim = round((94 - v) / 9) - 1
                    add(4, CELESTA, L, trim, -2, tail=-78)
                    add(5, GLASS, R, round((94 - v) / 11) + 2, 2, lag=7, tail=-98)
                elif b == 51:
                    # Layer both Bar 50's left-ear IVORY piano (G4) and CELESTA bell (G5) simultaneously in Left.
                    add(5, IVORY_BELL, L, 1, -4, shift=-12, tail=-92)
                elif b < 44:
                    hand = L if b % 2 == 0 else R
                    trim = round((94 - v) / 9) - 1
                    add(4, CELESTA, hand, trim, -2, tail=4)
                    # Single subtle opposite-ear octave reflection; stop cleanly before Bar 3's chord shift.
                    g_tail = min(0, (3 * BAR - frame(e) - 7)) if b == 2 else 2
                    add(5, GLASS, C ^ hand, round((94 - v) / 11) + 2, 2, lag=7, tail=g_tail)
                else:
                    add(1, CELESTA, C, round((94 - v) / 10) + 2, 4, lag=2, tail=3)
            elif track == 8:
                if 32 <= b < 36:
                    tone(0, k, 0, length - 1, 8, .022, -4)
                else:
                    if b == 51:
                        # Right-ear brass lead balanced cleanly against Left bell-lead so Bar 51 stays even L/R.
                        add(4, BRASS_FADE, R, 3, 2, tail=-78)
                        tone(0, k, 1, 80, 9, .08, -6)
                        tone(1, k, 9, 16, 13, .12, 6)
                    else:
                        trim = 3 if b < 16 else 1 if b < 20 else -1 if b < 44 else round((85 - v) / 14)
                        add(4, REED if b < 28 else BRASS, R, trim - 1, 2, tail=2)
                        tone(0, k, 1, length - 1, 9 if b < 20 else 8, .037, -6)
                        tone(1, k, 9, min(length, 16), 13, .12, 6)
            elif track in (9, 10):
                if b == 4:
                    if k == 49:
                        if track == 9:
                            add(4, GLIDE, R, 5, 6, wheel=9)
                            add(5, GLIDE, L, 6, -6, wheel=9)
                    else:
                        add(6 + (k == 68) + 2 * (track == 10), FOG, wheel=track)
                elif k in (57, 64):
                    add(6 + (k == 64), CHOIR, C, 2, 3 if k == 64 else -4, tail=-3)
                elif k == 45:
                    add(5, FIFTH, side, 0, -4, shift=-12)
            elif track == 11:
                if e - t <= 160:
                    if pos == 0:
                        roll = 0
                    # Keep a single centered hammer per attack. Two lanes overlap
                    # until the next key on that lane. Sustain the third and the
                    # upper pad note independently through the fast finish.
                    if b == 3:
                        # Warm, smooth reference-matched crescendo peaking softly on Eb6.
                        trim = (12, 11, 10, 10, 9, 8, 7, 6, 5, 5, 4, 4, 4, 4, 4, 4, 3)[roll]
                        patch = TOP_HOLD if roll == 16 else B3_PIANO
                    else:
                        trim = (10, 9, 8, 7, 7, 6, 5, 5, 4, 4, 4, 4, 4, 4, 4, 4, 3)[roll]
                        patch = HARP if roll < 9 else PIANO_STRING if roll < 12 else TOP_RUN
                    lane, other = (3, 1) if roll % 2 == 0 else (1, 3)
                    nudge = (BAR51_NUDGE if b == 51 else BAR3_NUDGE)[roll]
                    add(lane, patch, C, trim, lag=nudge, tail=12 if roll < 16 else (38 if b == 3 else 38))
                    if roll == 9:
                        # Gentle slow fade-in major-third swell (G4 in Bar 3 / A4 in Bar 51) on left.
                        lag = 6 + nudge
                        add(5, B3_SWELL if b == 3 else SWELL_CHORD, L, 0, -2, lag=lag,
                            tail=bar * BAR + (138 if b == 3 else 160) - frame(e) - lag)
                    if roll == 12:
                        # Right on Beat 3 (frame 86), fade in a warm major accompaniment chord across
                        # FM3 (Eb4, G4, Bb4, F5 in Bar 3 / F4, A4, C5, F5 in Bar 51) plus a fifth on
                        # lane 4. In Bar 3, key off at frame 136 with RR=7 so FM3 settles before Bar 4.
                        end_f = bar * BAR + (136 if b == 3 else 160)
                        add(4, B3_SWELL if b == 3 else SWELL_CHORD, L if b == 3 else R, 1, 2,
                            lag=nudge, shift=-5, tail=end_f - frame(e) - nudge)
                        pad_trim = -1 if b == 3 else -2
                        if b == 3:
                            for idx, (sh, cents) in enumerate(((-12, -5), (-8, 4), (-5, -3), (2, 6))):
                                add(6 + idx, B3_PAD, R, pad_trim, cents, lag=nudge + idx * 2,
                                    shift=sh, tail=end_f - frame(e) - nudge - idx * 2)
                        else:
                            for idx, (sh, cents) in enumerate(((-12, -3), (-8, 2), (-5, -2), (0, 3))):
                                add(6 + idx, SWELL_PAD, C, 1, cents, lag=nudge,
                                    shift=sh, tail=end_f - frame(e) - nudge)
                    if roll in (14, 15, 16) and b == 51:
                        tone(1, k, nudge, 4 if roll < 16 else 18, 13, 0.28 if roll < 16 else 0.14, 0)
                    if roll == 16:
                        add(other, RESONANCE, C, 4 if b == 3 else 5,
                            lag=nudge, shift=-12, tail=40 if b == 3 else 47)
                    roll += 1
                elif e - t >= MEASURE:
                    if b < 12 or 36 <= b < 44:
                        add(3, FELT, C, 2 if b < 12 else 3, -2, tail=-4)
                    elif b != 51:
                        add(5, FELT, C, 1 if b < 20 else 0, -2, tail=-4)
                else:
                    add(3, IVORY, L, round((116 - v) / 9) + (1 if 28 <= b < 36 else -1), -4, tail=3)
                    if 28 <= b < 36:
                        add(4, BRASS, R, -1, 4, lag=2)
                        tone(1, k + 12, 4, length - 4, 11, .028, 5)
            elif track in (12, 13, 14):
                if e - t == 240:
                    if track == 12:
                        add(4 if b < 12 else 5, CELESTA, C, 2, 2, tail=-1)
                    elif track == 13:
                        add(5 if b < 12 else 4, GLASS, L, 1 if b < 12 else -1, -4, tail=-1)
                    else:
                        # Reuse Track 12's FM lane (free from rel 86 onward) panned Right for stock's
                        # true Center -> Left -> Right stereo echo response without touching Track 12.
                        add(4 if b < 12 else 5, GLASS, R, 2 if b < 12 else 0, 4, tail=-1)
                        tone(1, k, 0, length, 11 if b < 12 else 10, .40, 4)
                elif b == 3:
                    if k < 50:
                        add(0, VELVET, C, -1, tail=-32)
                        add(0, RETURN, C, 3, lag=144, tail=-145)
                    else:
                        lag = (2, 2, 4, 3)[slot]
                        add(6 + slot, VEIL, R, -2, lag=lag, tail=-lag - (96 if slot == 3 else 90))
                        slot = (slot + 1) % 4
                elif b < 4 or 36 <= b < 44:
                    if k < 50:
                        if b < 40:
                            add(0, HAZE, C, 1, 3, tail=-5)
                    else:
                        add(6 + slot, CHOIR, C, 5 if b < 40 else 4, (-5, 3, -3, 6)[slot], lag=slot, tail=-6)
                        slot = (slot + 1) % 4
                elif 12 <= b < 20 and k < 33:
                    tone(1, k + 24, 54, 100, 13, .014, -5)
            elif track == 15:
                shade = 3 if v == 68 else 1 if v == 91 else -1
                if b == 51:
                    lag = (1, 1, 2, 3)[slot]
                    add(6 + slot, VEIL, C, 0, lag=lag, tail=-lag - (107 if slot == 3 else 94))
                else:
                    add(6 + slot, CHOIR, C, shade, (-5, 3, -3, 6)[slot], lag=slot, tail=-6)
                slot = (slot + 1) % 4
    # Bar 50's lingering D5 on PSG 0 runs past bar 51 frame 83; trim its unused tail
    # after Bar 51's own G5 lead finishes (frames 51*BAR+1..82 already replaced it).
    for age in range(83, 120):
        tones[0].pop(51 * BAR + age, None)
    return lines, tones


def percussion(parts, ids):
    hits, noise, ticks = defaultdict(list), {}, {}

    def hit(name, level, pan=128, lag=0):
        hits[f + lag].append((ids["DR" + name], round(level), pan))

    def air(curve, div=5, step=4):
        for j, level in enumerate(curve):
            if level < noise.get(f + j, (15, 4))[0]:
                noise[f + j] = (level, div + j // step)

    for t, e, key, v in parts[2]:
        f = frame(t)
        bar, pos = divmod(t, MEASURE)
        b = bar if bar < 52 else bar - 48
        quiet = b < 12 or 36 <= b < 44
        soft = b < 4 or 36 <= b < 40
        accent = pos % 1920 == 0
        if key == 21:
            hit("TMBRN1", 6 if soft else 9, 76 if pos else 180)
            for j, att in enumerate((11, 13, 14, 15)):
                ticks[f + j] = (37 if pos else 31, att + quiet + soft)
        elif key == 27:
            hit("BONGO1", 8 if quiet else 11, 67 if pos < 1920 else 188)
            for j, att in enumerate((10, 13, 14)):
                ticks[f + j] = (49, att + 2 * quiet)
        elif key == 28:
            hit("TMBRN1", 8 if quiet else 12, 182 if pos < 1920 else 73)
        elif key == 35:
            hit("KICK1", 26 if accent else 32 if pos % 480 == 0 else 21)
        elif key == 36:
            hit("KICK2", 27 if soft else 37 if quiet else 44)
        elif key == 38:
            hit("SNARE2", 45, 118 if pos < 1920 else 137)
            hit("CLAP1", 14, 176 if pos < 1920 else 79, 1)
        elif key == 40:
            hit("SNARE1", 40 * (v / 100) ** 1.45, 110 + pos // 48)
        elif key == 42:
            level = (9 if v == 127 else 11) + 2 * quiet + soft
            air((level, level + 2, level + 4), 4 if v == 127 else 6)
    for t, e, key, v in parts[1]:
        f = frame(t)
        if t // MEASURE == 3:
            if v == 100:
                # Stereo crash + soft hall reflections blended into a silky post-crash fixed-pitch air tail
                # (zero pre-crash noise stutter).
                hit("CYMCR1", 21, 80)
                hit("CYMCR1", 19, 176, lag=1)
                hit("CYMCR1", 13, 64, lag=3)
                hit("CYMCR1", 10, 192, lag=5)
                b3 = 3 * BAR
                for rel in range(88, 160):
                    att = min(15, round(10 + 5.0 * ((rel - 88) / 72) ** 1.15))
                    if att < 15:
                        noise[b3 + rel] = (att, 1)
        elif t // MEASURE == 51:
            if v == 100:
                hit("CYMCR1", 25, 86)
                hit("CYMCR1", 22, 170, lag=1)
            lvl = round(15 - 8.0 * (v / 100) ** 2.1)
            tail = [min(15, lvl + 1 + j * j // 450) for j in range(64)] if v == 100 else []
            air([lvl] * (frame(e) - f) + tail, 3 if v >= 74 else 4, 28)
        else:
            if v in (21, 34, 48, 61, 74, 88, 100):
                hit("CYMCR1", 3 + 21 * (v / 100) ** 2.1, 96 if key == 49 else 160)
            lvl = round(15 - 8 * (v / 100) ** 1.6)
            tail = [min(15, lvl + 1 + j // 3) for j in range(21)] if v == 100 else []
            air([lvl] * (frame(e) - f) + tail, 12 - v // 12)
    for b in (12, 16, 20, 24, 32, 44, 48):
        f = b * BAR
        hit("CYMCR1", 25 if b in (12, 16, 24) else 32, 86 if b % 8 else 169)
    return hits, noise, ticks


def frequency(n, f, bends):
    age = f - n.start
    if n.wheel:
        return n.key + bends[n.wheel][f] + n.cents / 100
    cents = n.cents
    if n.patch is HEART:
        cents += 10 * exp(-age / 0.9)
    elif n.patch is BOW:
        cents -= 5 * exp(-age / 1.1)
    elif n.patch in (BRASS, BRASS_FADE, REED):
        cents += -4 * exp(-age / 1.1) + min(1, max(0, age - 10) / 18) * 3.0 * sin(2 * pi * age * 4.6 / 60)
    elif n.patch in (CHOIR, HAZE, FIFTH, B3_PAD, B3_SWELL):
        cents += 4.5 * sin(2 * pi * age * (.36 + n.key / 240) / 60) + 1.8 * sin(2 * pi * age * 4.3 / 60)
    elif n.patch in (IVORY, IVORY_BELL, FELT, CELESTA, TREBLE):
        cents += 9 * exp(-age / 1.12)
    return n.key + cents / 100


def compile_vgm(parts, bends, ids):
    lines, tones = arrange(parts)
    hits, noise, ticks = percussion(parts, ids)
    events = defaultdict(list)
    for lane, notes in lines.items():
        notes.sort(key=lambda n: n.start)
        for i, n in enumerate(notes):
            next_start = notes[i + 1].start if i + 1 < len(notes) else END + 1
            stop = min(n.end, next_start - 1, END)
            _require(n.start < stop, f"overlap on lane {lane} at {n.start}")
            for f in range(n.start, stop + 1):
                events[f].append((f != stop, lane, n))

    chip = Chip()
    chip.patch(2, CHOIR, C)
    for ch, div in enumerate((31, 43, 5)):
        chip.divider(ch, div)
    out = bytearray()
    split = None
    for f in range(END):
        if f == LOOP:
            split = len(out)
        if f in (4 * BAR, 52 * BAR):
            chip.state.clear()
            chip.pitches.clear()
            chip.period = [None] * 3
            chip.att = [None] * 4
            chip.patch(3, FELT, C)
            for i, params in enumerate(FELT[2:]):
                chip.level(3, i, params[1])
            chip.frequency(3, 33)
            for ch, div in enumerate((31, 43, 5)):
                chip.divider(ch, div)
        # FM3 extended mode shares one stereo mask for all four operators.
        # Restore it before the transition resets the cached registers.
        if f // BAR == 3:
            if f % BAR == 0:
                chip.ym(0, 0xb6, R)
            if f % BAR == BAR - 1:
                chip.ym(0, 0xb6, C)
        for on, lane, n in sorted(events[f]):
            if not on:
                chip.gate(lane, False)
                continue
            if f == n.start:
                if lane < 6:
                    chip.patch(lane, n.patch, n.pan)
                    for i, params in enumerate(n.patch[2:]):
                        chip.level(lane, i, params[1] + (n.trim if i in (1, 3) else 0))
                else:
                    index = lane - 6
                    params = n.patch[index + 2]
                    for row, val in enumerate(params, 3):
                        chip.ym(0, 16 * row + SLOTS[index] + 2, val + (n.trim if row == 4 else 0))
            chip.frequency(lane, frequency(n, f, bends))
            if f == n.start:
                chip.gate(lane, True)
        for ch in (0, 1):
            event = tones[ch].get(f)
            if ch == 1 and f in ticks and (event is None or event[1] >= 12):
                event = ticks[f]
            if event:
                chip.divider(ch, event[0])
            chip.volume(ch, event[1] if event else 15)
        att, period = noise.get(f, (15, 5))
        chip.divider(2, period)
        chip.volume(3, att)
        for hit in hits[f]:
            chip.data.extend((0x95, 0, *hit))
        out.extend(chip.data)
        chip.data.clear()
        out.append(0x62)

    fields = [x for title in CREDITS for x in (title, "")] + ["", "", ""]
    strings = ("\0".join(fields) + "\0").encode("utf-16le")
    tag = b"Gd3 " + struct.pack("<II", 0x100, len(strings)) + strings
    header = bytearray(128)
    struct.pack_into("<4sIII", header, 0, b"Vgm ", 125 + len(out) + len(tag), 0x160, PSG)
    struct.pack_into("<IIII", header, 20, 109 + len(out), END * FRAME, split + 100, (END - LOOP) * FRAME)
    struct.pack_into("<IHBBI", header, 36, 60, 9, 16, 0, FM)
    struct.pack_into("<I", header, 52, 76)
    return bytes(header + out + b"\x66" + tag)


def verify(data, bank, parts, bends, *, full=True):
    """Verify VGM 1.60 layout, strict 60 Hz 0x62 waits, untouched stock ROM drums,
    zero active-operator TL writes, exact loop register parity, and <= 8 PWM voices."""
    def word(offset):
        return struct.unpack_from("<I", data, offset)[0]

    _, ticks, loop, hits = audio.split_music(data)
    _require((word(8), word(12), word(36), word(44)) == (0x160, PSG, 60, FM), "VGM clocks")
    _require(loop == LOOP * FRAME and ticks == END * FRAME == word(24), "VGM_SPEC8 transport")
    _require(ticks - loop == word(32) == 8256 * FRAME, "VGM_SPEC8 loop length")
    _require(all(1 <= i <= 28 for i in bank) and hits == audio.playable(hits, bank), "VGM_SPEC8 PWM slots")
    _require(audio.extend(hits, bank, ticks, loop)[:2] == (ticks, loop), "VGM_SPEC8 PWM overhang")
    tag = 20 + word(20)
    _require(data[tag : tag + 4] == b"Gd3 " and word(tag + 8) == len(data) - tag - 12, "GD3 length")
    _require(tuple(data[tag + 12 :].decode("utf-16le").split("\0")[:8:2]) == CREDITS, "GD3 fields")

    split = 28 + word(28)
    regs, changes, ops, offsets = {}, set(), Counter(), {}
    latch = snapshot = None
    choir, attacks = set(), set()
    runs = [(frame(t), k) for t, e, k, _ in parts[11] if e - t <= 160]

    def tuned(port, reg, key):
        return (regs[port, reg + 4] << 8 | regs[port, reg]) == fnum(key)

    for pos, code, clock in audio.commands(data):
        f = clock // FRAME
        offsets.setdefault(f, pos)
        if pos == split:
            snapshot = regs.copy(), latch
        _require(clock % FRAME == 0, f"off-VBlank event at {clock}")
        _require(code in recat.ALLOWED_OPS, f"invalid opcode {code:#x}")
        ops[code] += 1
        if code in (0x52, 0x53):
            r, v = data[pos + 1 : pos + 3]
            if r == 0x28:
                pin = v & 7
                _require(code == 0x52 and pin in (0, 1, 2, 4, 5, 6), "key register")
                if pin != 2:
                    _require((f, pin) not in changes, f"key collision at {f} on {pin}")
                    changes.add((f, pin))
                    if v & 240 and pin in (1, 4):
                        attacks.add((f, pin))
                elif v & 240:
                    _require(regs[0x52, 0x27] == 0x40 and regs[0x52, 0xb2] & 7 == 7, "FM3 mode")
                    if v & 240 == 240:
                        choir.add(f)
                regs["key", pin] = v & 240
            else:
                if 0x40 <= r <= 0x4f:
                    pin = 4 * (code - 0x52) + r % 4
                    mask = 16 << SLOTS.index(r & 12)
                    _require(not regs.get(("key", pin), 0) & mask, f"active TL at {f} on {pin}")
                regs[code, r] = v
        elif code == 0x50:
            v = data[pos + 1]
            if v & 128:
                latch = (v >> 4) & 7
                regs["psg", latch] = v & 15
            else:
                _require(latch in (0, 2, 4), "invalid PSG latch")
                regs["psg", latch] |= v << 4
        elif code == 0x95:
            _require(data[pos + 1] == 0 and 1 <= data[pos + 2] <= 28, "PWM command")
        elif code == 0x62 and full:
            if 4 * BAR <= f < 10 * BAR - 1:
                delta9 = bends[9][f]
                for i, cents in enumerate((6, -6)):
                    _require(regs["key", 5 + i] == 240 and tuned(0x53, 0xa1 + i, 49 + delta9 + cents / 100),
                             f"stereo sweep at {f}")
            for i, lag in enumerate((0, BEAT)):
                if 4 * BAR + lag <= f < 10 * BAR + lag - 1:
                    delta = bends[9 + i][f]
                    for j, key in enumerate((34, 68)):
                        slot = 2 * i + j
                        _require(regs["key", 2] & (16 << slot)
                                 and tuned(0x52, SPECIAL[slot], key + delta), f"FM3 sweep at {f}")
        elif code == 0x66:
            _require(pos + 1 == tag, "data after terminator")
    _require(ops[0x62] == END and ops[0x66] == 1, "waits or terminator")
    _require((regs, latch) == snapshot, "VGM_SPEC8 loop register or PSG latch mismatch")
    _require(data[offsets[4 * BAR] : split] == data[offsets[52 * BAR] : offsets[END]], "transition mismatch")
    if full:
        _require(len(runs) == 34, "piano runs")
        for index, (f, key) in enumerate(runs):
            step = index % 17
            nudge = (BAR51_NUDGE if index >= 17 else BAR3_NUDGE)[step]
            _require((f + nudge, (4, 1)[step % 2]) in attacks, f"missing piano attack {key} at {f}")
        for b in (*range(12, 20), 20, 24, *range(28, 36), *range(44, 52)):
            _require(b * BAR + 3 in choir, f"missing four-part choir at bar {b}")
    active, peak = [], 0
    for t, slot, _, _ in hits + [(t + ticks - loop, *hit) for t, *hit in hits if t >= loop]:
        active = [end for end in active if end > t // 2]
        active.append(t // 2 + len(bank[slot]))
        peak = max(peak, len(active))
        _require(peak <= 8, f"VGM_SPEC8 PWM voice limit exceeded ({peak} at {t})")
    return peak


def build(midi, lumps, base_drums=None):
    """Build VGM_SPEC8 bytes from D_SPEC8 MIDI and ROM lumps without mutating base_drums."""
    bank = audio.drum_bank(lumps) if base_drums is None else base_drums
    parts, bends = score(midi)
    vgm = compile_vgm(parts, bends, drum_ids(lumps, bank))
    verify(vgm, bank, parts, bends, full=bool(parts[15] and parts[9]))
    return vgm


def render_spec8(gme, lumps, drums_bank, midi, tempo=1.0):
    """Build VGM_SPEC8 and render Music/O_32SPC8.ogg through audio.render()."""
    vgm = build(midi, lumps, base_drums=drums_bank)
    song = audio.render(gme, vgm, drums_bank, tempo, "32SPC8")
    return vgm, song


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="v0.2a ZIP, 32X ROM, or big-endian WAD")
    parser.add_argument("music", type=Path, help="SRB2 data directory, music.pk3, or D_SPEC8 MIDI")
    parser.add_argument("-o", "--output", type=Path, default=Path("build/spec8"), metavar="DIR",
                        help="directory for VGM_SPEC8.vgm and O_32SPC8.ogg (default: %(default)s)")
    args = parser.parse_args()
    audio.check_tools()
    lumps = source.load(args.source)
    drums_bank = audio.drum_bank(lumps)
    midi = load_midi(args.music)
    gme = audio.load_gme()
    first = next(l for l in source.group(lumps, "68") if l.name.startswith("VGM_"))
    tempo = audio.clock_ratio(gme, source.decompress(first.read()))
    vgm, song = render_spec8(gme, lumps, drums_bank, midi, tempo)
    args.output.mkdir(parents=True, exist_ok=True)
    vgm_path = args.output / "VGM_SPEC8.vgm"
    ogg_path = args.output / "O_32SPC8.ogg"
    vgm_path.write_bytes(vgm)
    ogg_path.write_bytes(song)
    print(f"Wrote {vgm_path} ({len(vgm):,} bytes) and {ogg_path} ({len(song):,} bytes)")


if __name__ == "__main__":
    main()
