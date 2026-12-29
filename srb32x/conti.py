"""Generate a hardware-accurate 32X Continue theme from SRB2's D__CONTI MIDI.

Builds a Sega Genesis + 32X VGM 1.60 one-shot stream (YM2612 including Channel 3
Extended Mode with Algorithm 4 split into two 2-operator Rhodes voices, SN76489
PSG, and 22.05 kHz 11-bit SH-2 stereo PWM percussion and resonators) using a
copy of the cartridge's drum bank without modifying the 16 cartridge tracks.

The converter calls render_conti() when SRB2's music.pk3 is available via
--engine or --engine-data. This module can also run standalone:

    python3 -m srb32x.conti SRB32X_v0.2a.zip /path/to/music.pk3 -o build/conti
"""
import argparse
from array import array
from bisect import bisect_right
from collections import defaultdict, deque
from functools import partial
from math import cos, exp, log2, pi, sin, tanh
from pathlib import Path
import struct
import zipfile

from . import audio, source
from .chsel import FM, PSG, RATE, C, Chip, L, R, drum_ids, op, pitch

PWM = RATE // 2
END = 517346  # exact final granule in SRB2's Music/O__CONTI (11.731202 s)
RESOLUTION = 17040
TREE = 23  # SRB32X's stubbed DRCHIME1 slot -> Fmaj9 Open Triangle + Bell Tree
TICK, TOCK, KICK, SNAP, PEDAL, SWISH, LIFT = 29, 30, 31, 32, 33, 34, 35
MALLET = 37 - 60
SOUNDBOARD = 54 - 69


def load_midi(path):
    """Read Music/D__CONTI from an SRB2 data folder, music.pk3, or raw MIDI file."""
    path = Path(path).expanduser().resolve()
    if path.is_dir():
        path = path / "music.pk3"
    if not path.is_file():
        raise ValueError(f"missing SRB2 music archive: {path}")
    if path.suffix.lower() == ".pk3":
        with zipfile.ZipFile(path) as archive:
            try:
                return archive.read("Music/D__CONTI")
            except KeyError as exc:
                raise ValueError(f"{path} has no Music/D__CONTI") from exc
    return path.read_bytes()


def read_score(data):
    """Read D__CONTI SMF, preserving the full accelerando tempo map."""
    def vlq():
        nonlocal i
        v = 0
        while True:
            b = data[i]
            i += 1
            v = 128 * v + (b & 127)
            if b < 128:
                return v

    if len(data) < 14 or data[:4] != b"MThd":
        raise ValueError("D__CONTI is not a standard MIDI file")
    sig, n, fmt, count, q = struct.unpack_from(">4sIHHH", data)
    if (sig, fmt) != (b"MThd", 1) or q <= 0:
        raise ValueError("expected format-1 MIDI in D__CONTI")
    i = 8 + n
    tracks, tempos = {}, []
    for _ in range(count):
        tag, size = struct.unpack_from(">4sI", data, i)
        i += 8
        end = i + size
        if tag != b"MTrk" or end > len(data):
            raise ValueError("invalid MIDI track header in D__CONTI")
        tick, status, name = 0, 0, ""
        notes, active = [], defaultdict(deque)
        while i < end:
            tick += vlq()
            if data[i] >= 128:
                status = data[i]
                i += 1
            if status == 255:
                kind = data[i]
                i += 1
                size = vlq()
                value = data[i : i + size]
                if kind == 3:
                    name = value.decode("latin1")
                if kind == 81:
                    tempos.append((tick, int.from_bytes(value, "big")))
                i += size
            elif status in (240, 247):
                size = vlq()
                i += size
            elif status >> 4 in (12, 13):
                i += 1
            else:
                key, vel = data[i : i + 2]
                i += 2
                queue = active[status & 15, key]
                if status >> 4 == 9 and vel:
                    queue.append((tick, vel))
                elif status >> 4 in (8, 9):
                    t, v = queue.popleft()
                    notes.append((t, tick, key, v))
        if i != end or any(active.values()):
            raise ValueError("unterminated MIDI notes in D__CONTI")
        tracks[name] = sorted(notes)

    if not tempos:
        tempos = [(0, 500000)]
    ticks, us = zip(*tempos)
    integral = [0]
    for j, t in enumerate(ticks[1:]):
        integral.append(integral[-1] + (t - ticks[j]) * us[j])

    def clock(t):
        j = bisect_right(ticks, t) - 1
        return round((integral[j] + (t - ticks[j]) * us[j]) * RATE / (q * 1000000))

    return tracks, clock, tuple(map(clock, ticks)), q


def ms(t):
    return round(t * RATE / 1000)


def sample(wave, peak=0.70):
    """Quantize mono instruments to signed 11-bit PWM, left justified."""
    gain = peak * 1023 / max(map(abs, wave))
    return array("h", (round(gain * x) << 5 for x in wave))


def strike(target, src, gain, delay=0, speed=1, decay=0, offset=0):
    start = round(delay * PWM)
    for i in range(len(target) - start):
        pos = offset + i * speed
        j = int(pos)
        if j + 1 >= len(src):
            break
        a = src[j] + (pos - j) * (src[j + 1] - src[j])
        target[i + start] += gain * a * (exp(-i / (PWM * decay)) if decay else 1)


def finish(wave, fade=0.02, drive=1.2, peak=0.70):
    m = drive / max(map(abs, wave))
    return sample(
        [tanh(x * m) * min(1, (len(wave) - 1 - i) / (PWM * fade)) for i, x in enumerate(wave)], peak
    )


def resonate(wave, impulse, hz, life, gain, start=0):
    """Strike a damped mode with a short recorded stick or metal transient."""
    r = exp(-1 / (PWM * life))
    w = 2 * pi * hz / PWM
    a, b = 2 * r * cos(w), -r * r
    y1 = y2 = 0.0
    out = []
    for i in range(min(len(wave) - start, round(6 * life * PWM))):
        y = a * y1 + b * y2 + (impulse[i] if i < len(impulse) else 0)
        out.append(y)
        y2, y1 = y1, y
    peak = max(map(abs, out)) or 1.0
    level = gain / peak
    for i, x in enumerate(out):
        wave[i + start] += x * level


def room(w, mix, damp=0.69, fb=0.75):
    """Short diffuse concert-hall response printed into individual PWM instruments."""
    lines = [[0.0] * d for d in (571, 757, 907, 1213)]
    tone = [0.0] * 4
    for i, dry in enumerate(w):
        a, b, c, d = [r[i % len(r)] for r in lines]
        echo = (a + b + c + d) * 0.5
        for j, tap in enumerate((echo - a, echo - b, echo - c, echo - d)):
            tone[j] += damp * (tap - tone[j])
            r = lines[j]
            r[i % len(r)] = dry * 0.5 + fb * tone[j]
        w[i] += echo * mix


def instruments(lumps, drums, pitches, hammers):
    """Build a private copy of the 32X drum bank for Continue? without mutating drums."""
    ids = drum_ids(lumps, drums)
    bank = drums.copy()
    if pitches and hammers and max(pitches) + MALLET >= min(hammers) + SOUNDBOARD:
        raise ValueError("overlapping MALLET and SOUNDBOARD PWM slot ranges")

    def rom(name):
        slot = ids.get("DR" + name)
        return drums[slot] if slot in drums else array("h", [0] * 1024)

    def blank(duration):
        return [0.0] * round(PWM * duration)

    # Organic wood-clock ticks from two cartridge conga/bongo heads + warm room.
    for slot, head, rate, gain in [(TICK, "CONGA1", 1.12, 0.49), (TOCK, "CONGA2", 0.91, 0.58)]:
        w = blank(0.125)
        strike(w, rom(head), 1, speed=rate, decay=0.048)
        strike(w, rom("BONGO1"), gain, 0.0014, rate * 0.80, 0.024)
        strike(w, rom("BONGO2"), 0.72, 0.003, rate, 0.046)
        strike(w, w[:1000], 0.16, 0.018, 1.013)
        room(w, 0.42)
        bank[slot] = finish(w, drive=1.50)

    # Warm, tight kick beater and head; crisp jazz-house snare/clap backbeat with room.
    w = blank(0.155)
    strike(w, rom("KICK2"), 0.85, speed=1.16, decay=0.107)
    strike(w, rom("KICK1"), 0.60, speed=1.04, decay=0.028)
    bank[KICK] = finish(w, 0.045, 1.45)

    w = blank(0.215)
    strike(w, rom("SNARE1"), 0.67, speed=1.04, decay=0.091)
    strike(w, rom("CLAP1"), 0.97, 0.005, 0.97)
    strike(w, rom("SNARE2"), 0.34, 0.009, 0.96, 0.096)
    strike(w, rom("CLAP1"), 0.24, 0.031, 1.065)
    room(w, 0.52, fb=0.77)
    bank[SNAP] = finish(w, 0.045, 1.60)

    # Three sculpted hi-hat articulations from DROHAT1 + DRTMBRN1.
    for slot, length, life, rate in [
        (PEDAL, 0.068, 0.023, 1.19),
        (SWISH, 0.112, 0.044, 1.06),
        (LIFT, 0.197, 0.102, 0.98),
    ]:
        w = blank(length)
        strike(w, rom("OHAT1"), 1, speed=rate, decay=life)
        strike(w, rom("TMBRN1"), 0.16, 0.0007, rate * 0.96, life * 0.66)
        bank[slot] = finish(w, 0.021, 1.5)

    # Felt mallet and resonant vibraphone bar body excited by cartridge bongo transient.
    stick = rom("BONGO2")[:81]
    if not any(stick):
        stick = array("h", [16000] + [0] * 80)
    for key in sorted(pitches):
        w = blank(0.49)
        f = pitch(key + 0.047)
        for ratio, tau, gain in [
            (1, 0.175, 0.84),
            (1.994, 0.160, 1.0),
            (4.012, 0.062, 0.28),
            (6.31, 0.025, 0.08),
            (9.17, 0.015, 0.05),
        ]:
            resonate(w, stick, f * ratio, tau, gain)
        strike(w, rom("BONGO1"), 0.000023, speed=0.85, decay=0.014)
        room(w, 0.72, fb=0.79)
        bank[MALLET + key] = finish(w, 0.085, 0.78)

    # Concert-hall soundboard resonance off the top string of each rolled piano chord.
    for key in sorted(hammers):
        f = pitch(key - 0.064)
        w = blank(1.62)
        for ratio, amp, tau in [
            (1, 0.92, 0.58),
            (1.005, 0.38, 0.56),
            (2.002, 0.68, 0.34),
            (3.009, 0.36, 0.26),
            (4.03, 0.22, 0.22),
            (5.053, 0.12, 0.13),
        ]:
            resonate(w, stick, f * ratio, tau, amp)
        room(w, 0.88, fb=0.81)
        bank[SOUNDBOARD + key] = finish(w, 0.32, 0.92)

    # Clean, restrained Fmaj9 Open Triangle + Bell Tree sweep in stubbed slot 23 (DRCHIME1).
    chime_notes = (89, 91, 93, 96, 98, 100, 101, 105, 108, 105, 100, 96)
    w = blank(2.06)
    n = len(w)
    for f, amp, dec in (
        (2793.8, 0.50, 2.3),
        (4186.0, 0.30, 3.1),
        (5587.7, 0.16, 4.1),
    ):
        for i in range(n):
            t = i / PWM
            atk = min(1.0, t / 0.0022)
            w[i] += 0.22 * amp * sin(2 * pi * f * t) * exp(-t * dec) * atk
    for k, note in enumerate(chime_notes):
        t0 = 0.024 + k * 0.044 + 0.0014 * (k * k)
        i0 = round(t0 * PWM)
        f0 = pitch(note)
        amp_k = 0.19 * (0.72 + 0.30 * sin(pi * k / (len(chime_notes) - 1)))
        for i in range(i0, n):
            t = (i - i0) / PWM
            atk = min(1.0, t / 0.0025)
            s = (
                sin(2 * pi * f0 * t) * exp(-t * 2.5)
                + 0.22 * sin(2 * pi * min(9600.0, f0 * 2.0) * t + 0.4) * exp(-t * 5.0)
                + 0.10 * sin(2 * pi * min(9900.0, f0 * 2.756) * t + 1.1) * exp(-t * 8.0)
            )
            w[i] += amp_k * s * atk
    room(w, 0.42, fb=0.74)
    bank[TREE] = finish(w, 0.34, 0.88, peak=0.70)

    return bank


# YM2612 patches (Algorithm 4 — dynamically shaped at 120 Hz).
# Sonic-style rubbery Genesis FM slap/synth-funk bass (MUL 3->2 slap + MUL 2->1 sub).
BASS = (4, 5, op(3, 0, 31, 10), op(2, 0, 31, 10, 1), op(2, 0, 31, 10), op(1, 0, 31, 9))
VIBE = (4, 2, op(1, 0, 30), op(1, 0, 27, 7), op(6, 0, 31), op(2, 0, 29, 7, 1))
WALL = (4, 2, op(2, 0), op(1, 0, 23, 5), op(6, 0), op(2, 0, 24, 5, 5))
SILK = (4, 5, op(1, 0, 21, 4), op(1, 0, 20, 3), op(2, 0, 22, 4, 1), op(2, 0, 20, 3, 2))
TINES = (4, 4, op(1, 0), op(1, 0, 26, 5), op(5, 0, dt=1), op(1, 0, 29, 5, 2))
INNER = (4, 4, op(1, 0), op(1, 0, 28, 5), op(3, 0), op(1, 0, 27, 5))


class Band:
    def __init__(self, clock, marks, end_sample=END):
        self.time = clock
        self.end = end_sample
        self.events = defaultdict(list)
        self.free_at = defaultdict(int)
        for pos in (0, *(m for m in marks if m < end_sample), end_sample):
            self.events[pos]
        self.chip = Chip()
        for ch, patch, pan in [
            (0, BASS, C),
            (1, VIBE, C),
            (2, INNER, C),
            (3, TINES, L),
            (4, TINES, R),
            (5, WALL, R),
        ]:
            self.chip.patch(ch, patch, pan)
            for slot in range(4):
                self.chip.level(ch, slot, 127)

    def at(self, t, func, *args):
        assert 0 <= t < self.end
        self.events[t].append((func, args))

    def hit(self, t, slot, vol, pan=128):
        if 0 <= t < self.end:
            self.at(t, self.chip.data.extend, (0x95, 0, slot, vol, pan))

    def note(self, lane, t, off, key, envelope, pan=None, patch=None):
        off = min(off, self.end - 1)
        if t >= off or t < self.free_at[lane]:
            return
        assert lane in (0, 1, 3, 4, 5, 6, 8)
        self.free_at[lane] = off
        chip = self.chip
        pair = lane - 6 if lane >= 6 else 0
        ch = 2 if lane >= 6 else lane
        if patch is not None:
            self.at(t, chip.patch, ch, patch, pan if pan is not None else C)
        elif pan is not None:
            self.at(t, chip.ym, ch // 3, 0xB4 + ch % 3, pan)
        for frame in range((off - t) * 120 // RATE + 1):
            i = t + round(frame * RATE / 120)
            if i >= off:
                break
            age, left = (i - t) / RATE, (off - i) / RATE
            cents, levels = envelope(age, left)
            self.at(i, chip.frequency, lane, key + cents / 100)
            if lane >= 6:
                self.at(i, chip.frequency, lane + 1, key + cents / 100)
            for slot, level in enumerate(levels, pair):
                if i > self.end - ms(260) and slot in (1, 3):
                    level += 38 * ((i - self.end + ms(260)) / ms(160)) ** 2
                self.at(i, chip.level, ch, slot, level)
        for pin in [lane, lane + 1] if lane >= 6 else [lane]:
            self.at(t, chip.gate, pin, True)
            self.at(off, chip.gate, pin, False)

    def air(self, t, tone, key, curve):
        if t >= self.end:
            return
        if tone == 2:
            self.at(t, self.chip.divider, 2, key)
            tone = 3
        else:
            self.at(t, self.chip.divider, tone, round(PSG / (32 * pitch(key))))
        for j, att in enumerate((*curve, 15)):
            if t + j * 735 < self.end:
                self.at(t + j * 735, self.chip.volume, tone, att)

    def vgm(self):
        data = bytearray(128)
        prev = 0
        for t, calls in sorted(self.events.items()):
            if t != prev:
                while t - prev > 65535:
                    data.extend(b"\x61\xff\xff")
                    prev += 65535
                data.extend(struct.pack("<BH", 0x61, t - prev))
                prev = t
            for fn, args in calls:
                fn(*args)
            data.extend(self.chip.data)
            self.chip.data.clear()
        data.append(0x66)
        gd3 = len(data)
        fields = (
            "Continue?",
            "",
            "Sonic Robo Blast 2",
            "",
            "Sega Mega Drive / 32X",
            "",
            "clairebun",
            "",
            "",
            "",
            "",
        )
        strings = "".join(s + "\0" for s in fields).encode("utf-16-le")
        data.extend(struct.pack("<4sII", b"Gd3 ", 0x100, len(strings)) + strings)
        struct.pack_into("<4sIII", data, 0, b"Vgm ", len(data) - 4, 0x160, PSG)
        struct.pack_into("<II", data, 20, gd3 - 20, self.end)
        struct.pack_into("<IHBBI4xI", data, 36, 60, 9, 16, 0, FM, 128 - 52)
        return bytes(data)


def bass_envelope(velocity, step, bar, last, lift, a, left):
    key_hit = step == 0 or last
    cents = (26 + velocity - 98) * exp(-a / 0.014) - 4 * exp(-a / 0.065)
    if step in (4, 12):
        cents += 42 * exp(-left / 0.018)
    punch = -2.4 * exp(-a / 0.080) if key_hit else 0.0
    slap = exp(-a / 0.068)
    sub_snap = exp(-a / 0.055)
    if last:
        amp = 10.0 * log2(1 + 1.45 * a) + 35 * max(0, 0.48 - left) / 0.48 + punch
        cents += 3.5 * sin(2 * pi * 4.3 * a)
        c1_decay = min(14.0, 22.0 * a)
    else:
        amp = 20 * a + 14 * max(0, 1 - left / 0.036) ** 2 + punch
        c1_decay = min(10.0, 34.0 * a)
    return cents, (
        40 - (22 if key_hit else 19) * slap,
        10.5 + lift + amp + c1_decay,
        42 - (18 if key_hit else 15) * sub_snap,
        4.2 + lift + amp,
    )


def bass(b, notes, ppqn):
    bar_ticks = 4 * ppqn
    step_ticks = ppqn // 4
    res_tick = notes[-1][0] if notes else RESOLUTION
    for n, (start, stop, key, velocity) in enumerate(notes):
        bar, step = start // bar_ticks, (start % bar_ticks) // step_ticks
        last = n == len(notes) - 1 and start == res_tick
        t = b.time(start) + ms(4 if step % 2 else 0)
        off = (
            min(b.time(stop) + ms(44), b.time(notes[n + 1][0]) - ms(16))
            if n + 1 < len(notes)
            else b.end - ms(95)
        )
        lift = (110 - velocity) * 0.22 + (1 if step == 9 else 0) - (1.0 if step == 0 else 0.0)
        b.note(0, t, off, key, partial(bass_envelope, velocity, step, bar, last, lift))


def piano_envelope(finger, velocity, chord, final, lane, a, left):
    cents = (-5.2, 2.4, -2.0, 5.2)[finger] + 6.0 * exp(-a / 0.035)
    cents += 2.6 * sin(2 * pi * (1.6 + finger * 0.18) * a)
    strike_pop = (-3.2 if final else -2.6) * exp(-a / 0.095)
    amp = (102 - velocity) * 0.14 - 0.55 * chord + 5.1 * log2(1 + 1.75 * a) + strike_pop
    amp += (
        24 * max(0, 1 - left / 0.78) ** 2 + max(0, a - 1.15) * 5.8
        if final
        else 12 * max(0, 1 - left / 0.14)
    )
    edge = exp(-a / 0.15)
    bite = exp(-a / 0.048)
    warm = -1.8 if final else -1.1
    if lane >= 6:
        return cents, (47 - 15 * edge - 7 * bite, 15.2 + warm + amp)
    return cents, (
        43 - 14 * edge - 8 * bite,
        14.5 + warm + amp,
        46 - 17 * edge - 8 * bite,
        16.2 + warm + amp + 3.5 * (1 - edge),
    )


def piano(b, notes):
    chords_total = max(1, len(notes) // 4)
    for j, (start, stop, key, velocity) in enumerate(notes):
        chord, finger = divmod(j, 4)
        final = chord == chords_total - 1
        lane = (3, 6, 8, 4)[finger]
        off = (
            b.end - ms(105)
            if j + 4 >= len(notes)
            else min(b.time(stop) + ms(30), b.time(notes[j + 4][0]) - ms(55))
        )
        b.note(lane, b.time(start), off, key, partial(piano_envelope, finger, velocity, chord, final, lane))
        if finger == 3:
            b.hit(b.time(start) + ms(32), SOUNDBOARD + key, 23 if final else 20, 48)
        if finger in (1, 3):
            b.air(b.time(start) + ms(14), 1, key + 0.06, [10, 12, 13, 14, 14])


def vibes_envelope(bar, k, phase, lift, final, key, a, left):
    key_hit = k == 0
    bloom = sin(2 * pi * (4.9 + 0.11 * bar) * a + phase)
    cents = (13 + bar * 2 if key_hit else 10 + bar) * exp(-a / 0.014) + (1 - exp(-a / 0.070)) * 7.8 * bloom
    pop = -2.2 * exp(-a / 0.070) if key_hit else 0.0
    amp = lift + pop + 7.5 * log2(1 + 3.8 * a) + 2.4 * bloom * (1 - exp(-a / 0.10))
    amp += 17 * max(0, 1 - left / 0.65) if final else 16 * max(0, 1 - left / 0.036) ** 2
    return cents, (
        44 - (18 if key_hit else 14) * exp(-a / 0.065),
        7.5 + amp,
        52 - (23 if key_hit else 19) * exp(-a / 0.038) + lift + max(0, key - 68) * 0.58,
        6.0 + amp + max(0, key - 67) * 0.36,
    )


def vibes_wall(lift, phase, a, left):
    amp = lift * 0.58 + 7.4 * log2(1 + 4.2 * a) + 10 * max(0, 1 - left / 0.050)
    cents = -6.5 + 3.8 * sin(2 * pi * 3.3 * a + phase)
    return cents, (43, 15.8 + amp, 50, 14.8 + amp)


def silk_bloom(a, left):
    """Warm swelling silk pad bloom over the final Fmaj7 cadence."""
    dur = a + left
    frac = min(1.0, a / max(0.01, dur))
    move = sin(pi * frac)
    shimmer = sin(2 * pi * 4.9 * a) * (1.0 - exp(-max(0.0, a - 0.12) / 0.25))
    cents = 4.0 - 14.0 * exp(-a / 0.055) + 6.0 * shimmer
    fade_tail = max(0.0, frac - 0.42) * 20.0
    m1 = 30.0 - 5.5 * move + fade_tail * 0.35
    m2 = 34.0 - 4.5 * move + fade_tail * 0.35
    a1 = 21.5 - 6.0 * move + fade_tail
    a2 = 23.5 - 5.5 * move + fade_tail
    return cents, (m1, a1, m2, a2)


def vibes(b, notes, res_time):
    pairs = defaultdict(list)
    for start, stop, key, _ in notes:
        pairs[start].append((key, stop))
    times = sorted(pairs)
    for n, start in enumerate(times):
        grp = sorted(pairs[start])
        key, stop = grp[0]
        upper = grp[-1][0]
        bar, k = divmod(n, 9)
        bar_clamped = min(bar, 4)
        final = n == len(times) - 1
        t = b.time(start) + ms((0, 5, 4, 7, 2, 5, 6, 5, 2)[k])
        gap = b.time(times[n + 1]) - t if not final else ms(2350)
        count = b.time(stop) - t
        lift = (1, 2, 1, 3, 1, 0, 2, 2, -0.5)[k] + (0.5, 0.65, 0, -0.4, -0.8)[bar_clamped]
        if k == 0:
            lift -= 2.2
        hold = min(gap - ms(12), round(count * 1.18) + ms(68))
        if final:
            hold = min(ms(2100), b.end - t - ms(95))
        phase = n * 1.23

        b.note(1, t, t + hold, key, partial(vibes_envelope, bar_clamped, k, phase, lift, final, key))
        right = bar % 2 == 0
        mallet_vol = round((30 if k == 0 else 24) - lift * 1.4)
        b.hit(t + ms(14 + bar_clamped), MALLET + key, mallet_vol, 34 if right else 222)

        if not final:
            delay = ms(81 + bar_clamped * 2)
            wall_end = min(t + delay + min(hold + ms(65), gap - ms(14)), res_time + ms(18))
            if wall_end > t + delay + ms(30):
                b.note(5, t + delay, wall_end, key, partial(vibes_wall, lift, phase), R if right else L)
        else:
            silk_start = res_time + ms(42)
            b.note(5, silk_start, b.end - ms(105), 81, silk_bloom, pan=C, patch=SILK)

        if k in (0, 4, 5, 8) or final:
            curve = [9, 11, 13, 14] if k == 0 else [11, 12, 13, 14]
            b.air(t + ms(9), 0, upper - 0.05, curve)


def percussion(b, notes, ppqn, clap_slot=20):
    step_ticks = ppqn // 4
    for start, _, key, vel in notes:
        t = b.time(start)
        bar, step = divmod(start // step_ticks, 16)
        bar_i = min(bar, 4)
        if key == 36:
            downbeat_boost = 9 if step == 0 else 0
            b.hit(t, KICK, (48, 46, 47, 49, 51)[bar_i] + downbeat_boost - (8 if step == 3 else 0))
        elif key == 39:
            b.hit(t + ms(7 if step == 2 else 4), SNAP, (29, 37, 31, 39)[step // 4] + (bar % 2) * 3, 123)
            b.hit(t + ms(27 if bar % 2 else 34), clap_slot, 12 if bar % 2 else 8, 177 if step < 8 else 78)
            b.air(t + ms(6), 2, 5, [10, 12, 14])
        elif key == 44:
            b.hit(t + ms(1), PEDAL, 13 + (step == 14) * 3, 88)
        elif key == 46:
            loose = step in (4, 12) or (step == 0 and bar in (0, 2, 4)) or (step == 7 and bar == 4)
            strength = (11 if vel < 90 else 19) + (bar % 2) * 2
            b.hit(t + ms(7 if step % 2 else 0), LIFT if loose else SWISH, strength, 166 if loose else 151)
            if loose:
                b.air(t, 2, 3, [11, 12, 13, 14])
        elif key in (76, 77):
            b.hit(
                t + ms(2),
                TICK if key == 76 else TOCK,
                round(vel * (0.22 if bar == 4 else 0.17)),
                87 if key == 76 else 169,
            )
        elif key == 81:
            b.hit(t, TREE, 21, 96)
        elif key == 84:
            b.hit(t + ms(26), TREE, 10, 160)
            for k, note in enumerate((89, 93, 96, 100, 101, 105)):
                ta = t + ms(28 + k * 58)
                b.air(ta, 1, note + (0.03 if k % 2 else -0.03), [12, 13, 14])
        else:
            raise ValueError(f"unsupported percussion key {key} in D__CONTI")


def verify(data, bank, end_sample=END):
    """Verify VGM 1.60 structure, one-shot layout, GD3 tags, and <= 8 PWM voices."""
    _, duration, loop, hits = audio.split_music(data)
    if duration != end_sample or loop is not None:
        raise ValueError(f"unexpected VGM_CONT layout: duration={duration}, loop={loop}")
    if audio.song_layout(data, bank, "32CONT") != (end_sample, None):
        raise ValueError("PWM tail overhangs end of VGM_CONT")
    if hits != audio.playable(hits, bank):
        raise ValueError("VGM_CONT references missing PWM slots")
    if struct.unpack_from("<I", data, 8)[0] != 0x160:
        raise ValueError("VGM_CONT is not VGM 1.60")
    gd3 = 20 + struct.unpack_from("<I", data, 20)[0]
    fields = data[gd3 + 12 :].decode("utf-16-le").split("\0")
    if (fields[0], fields[6]) != ("Continue?", "clairebun"):
        raise ValueError(f"unexpected GD3 tags in VGM_CONT: {fields[0]!r}, {fields[6]!r}")
    edges = []
    for t, slot, _, _ in hits:
        edges.extend([(t // 2, 1), (t // 2 + len(bank[slot]), -1)])
    active = peak = 0
    for t, change in sorted(edges):
        active += change
        peak = max(active, peak)
        if active > 8:
            raise ValueError(f"VGM_CONT exceeds 8 simultaneous 32X PWM voices ({active} at {t})")
    return peak


def build(midi, lumps, base_drums=None):
    """Build (vgm_bytes, private_drum_bank) from D__CONTI MIDI and ROM lumps."""
    tracks, clock, marks, ppqn = read_score(midi)
    base = audio.drum_bank(lumps) if base_drums is None else base_drums
    vibe_notes = tracks.get("Protection Vibe", [])
    piano_notes = tracks.get("Upright in a Hall", [])
    bass_notes = tracks.get("Acoustic Bass Rig", [])
    perc_notes = tracks.get("!Percussion", [])

    # Collect lower octave pitch keys for MALLET and top chord keys for SOUNDBOARD.
    vibe_pairs = defaultdict(list)
    for start, _, key, _ in vibe_notes:
        vibe_pairs[start].append(key)
    lower = {min(ks) for ks in vibe_pairs.values()}
    hammers = {k for _, _, k, _ in piano_notes[3::4]}
    bank = instruments(lumps, base, lower, hammers)

    is_srb2 = len(marks) == 509 and bool(bass_notes) and bass_notes[-1][0] == RESOLUTION
    if is_srb2:
        end_sample = END
        res_time = clock(RESOLUTION)
    else:
        last_tick = max((e for tr in tracks.values() for _, e, _, _ in tr), default=ppqn * 4)
        end_sample = max(RATE * 2, clock(last_tick) + round(2.2 * RATE))
        res_time = clock(bass_notes[-1][0]) if bass_notes else end_sample // 2

    band = Band(clock, marks, end_sample=end_sample)
    if bass_notes:
        bass(band, bass_notes, ppqn)
    if piano_notes:
        piano(band, piano_notes)
    if vibe_notes:
        vibes(band, vibe_notes, res_time)
    if perc_notes:
        ids = drum_ids(lumps, base)
        percussion(band, perc_notes, ppqn, clap_slot=ids.get("DRCLAP1", 20))
    data = band.vgm()
    verify(data, bank, end_sample=end_sample)
    return data, bank


def render_conti(gme, lumps, drums, midi, tempo=1.0):
    """Build VGM_CONT and render Music/O_32CONT.ogg through audio.render()."""
    vgm, bank = build(midi, lumps, base_drums=drums)
    song = audio.render(gme, vgm, bank, tempo, "32CONT")
    return vgm, song


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="v0.2a ZIP, 32X ROM, or big-endian WAD")
    parser.add_argument("music", type=Path, help="SRB2 data directory, music.pk3, or D__CONTI MIDI")
    parser.add_argument("-o", "--output", type=Path, default=Path("build/conti"), metavar="DIR",
                        help="directory for VGM_CONT.vgm and O_32CONT.ogg (default: %(default)s)")
    args = parser.parse_args()
    audio.check_tools()
    lumps = source.load(args.source)
    drums = audio.drum_bank(lumps)
    midi = load_midi(args.music)
    gme = audio.load_gme()
    first = next(l for l in source.group(lumps, "68") if l.name.startswith("VGM_"))
    tempo = audio.clock_ratio(gme, source.decompress(first.read()))
    vgm, song = render_conti(gme, lumps, drums, midi, tempo)
    args.output.mkdir(parents=True, exist_ok=True)
    vgm_path = args.output / "VGM_CONT.vgm"
    ogg_path = args.output / "O_32CONT.ogg"
    vgm_path.write_bytes(vgm)
    ogg_path.write_bytes(song)
    print(f"Wrote {vgm_path} ({len(vgm):,} bytes) and {ogg_path} ({len(song):,} bytes)")


if __name__ == "__main__":
    main()
