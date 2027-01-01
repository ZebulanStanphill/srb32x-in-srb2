"""Render chip music and external 32X percussion as seekable stereo Ogg tracks."""
from array import array
from concurrent.futures import ThreadPoolExecutor
from struct import pack, pack_into, unpack_from
import ctypes
import ctypes.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from .source import decompress, group


# The private names of the cartridge's own effects, DSX32 and three
# characters. Effects from Sonic 3 keep their number.
EFFECTS = {
    "ARMASG": "ARM", "ATTRSG": "ATT", "CANNON": "CAN", "DETON": "DET", "DWNIND": "DWN",
    "ELEMSG": "ELE", "FORCSG": "FOR", "FRCSSG": "FRS", "GHIT": "GHT", "GSPRAY": "GSP",
    "LITNG1": "LT1", "LITNG2": "LT2", "LVPASS": "LVP", "NGSKID": "NGS", "POGO": "POG",
    "RLAUNC": "RLA", "TELEPT": "TEL", "THOK": "THK", "STEAM1": "ST1", "STEAM2": "ST2",
    "TINK": "TNK", "TOKEN": "TOK", "TRFIRE": "TRF", "TRPOWR": "TRP", "TURHIT": "TUR",
    "WBREAK": "WBR", "WDJUMP": "WDJ", "WIRLSG": "WIR", "WSLAP": "WSL",
}
# Effects 32X Sonic plays himself (S_SKIN, player.lua). SRB2's sounds of
# these names stay SRB2's for everyone else, as do the three below.
CHARACTER_EFFECTS = {"S3K35", "S3K36", "S3K38", "S3K3B", "S3K3C", "S3K43", "S3K4A", "S3K62",
                     "S3KAB", "S3KB6", "S3KB9", "THOK", "NGSKID", "WDJUMP", "DWNIND"}
# The cartridge's effects for SRB2 events of another name: its springs,
# popped robots and monitors, starposts, ring pickups, boss hits, water
# entry/exit splashes (p_mobj.c:936), Armageddon bursts (p_inter.c:628),
# and cha-ching cues (in_main.c:305, st_inter.c:232, 245).
EVENTS = {"SPRING": "S3KB1", "SPRONG": "S3KB1", "POP": "S3K3D", "STRPST": "S3K63",
          "ITEMUP": "S3K33", "DMPAIN": "S3K6E", "SPLISH": "S3K6C", "BKPOOF": "S3K4E",
          "CHCHNG": "S3KB0"}
# Level-pack events backed by private COPIES so the two packs never share a
# freeslot: shield loss and the failed emerald bounce (p_inter.c:662,
# in_main.c:262), Elemental stomp (p_user.c:1593), Whirlwind jump
# (p_user.c:1574), Force stop (p_user.c:1580), and drowning countdown
# (p_user.c:1736).
LEVEL_EVENTS = {"SHLDLS": "X32SHL", "S3K43": "X32ELM", "WDJUMP": "X32WND",
                "NGSKID": "X32FRC", "DWNIND": "X32CNT"}


def private_effect(name):
    """The private sound slot, without sfx_, for a cartridge effect."""
    return "x32" + (name[3:] if name.startswith("S3K") else EFFECTS[name]).lower()


def sounds(lumps):
    """SRB2 sound to the private cartridge effect played in its place on the
    converted maps: every effect SRB2 also names, EVENTS, and LEVEL_EVENTS."""
    names = {l.name.replace("S3K_", "S3K").removeprefix("DS") for l in group(lumps, "DS")
             if not l.name.startswith("DR")}
    # The old pack also kept effects 33 and 6E under their own names.
    table = {n.lower(): private_effect(n) for n in names
             if n not in CHARACTER_EFFECTS and n not in ("S3KB1", "S3K3D", "S3K63", "S3K4E", "S3KB0")}
    table.update((event.lower(), private_effect(source)) for event, source in EVENTS.items())
    table.update((event.lower(), copy.lower()) for event, copy in LEVEL_EVENTS.items())
    return dict(sorted(table.items()))


def music_id(name):
    """Every track's private six-character name. SRB2's own jingles, such as
    _1UP, keep their names. The Lua hooks choose when to substitute a track."""
    return "32" + name.removeprefix("VGM_")


def decode_adpcm(wav, rate=11025):
    # The ROM holds IMA ADPCM, MS ADPCM and PCM samples. See wav_format().
    proc = subprocess.run(["ffmpeg", "-v", "error", "-f", "wav", "-i", "pipe:0",
                           "-ac", "1", "-ar", str(rate), "-f", "s16le", "pipe:1"],
                          input=wav, capture_output=True)
    if proc.returncode or not proc.stdout:
        raise ValueError("FFmpeg could not decode ADPCM: " + proc.stderr.decode())
    samples = array("h", proc.stdout)
    if sys.byteorder == "big":
        samples.byteswap()
    return samples


# The formats the cartridge's mixer plays. S_SetChannelData leaves any
# other channel silent: https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marssound.c#L1131-L1146
PLAYABLE = {0x1: "PCM", 0x11: "IMA ADPCM"}
# S_SetChannelData looks for the data chunk only among chunk headers that
# start in the first 60 bytes (0x40 - 4) and silences the sample if it is
# not there: https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marssound.c#L1088-L1129
REACH = 0x40 - 4


def wav_format(wav):
    """The format tag of a RIFF WAVE, read as S_SetChannelData reads it.

    WAVE_FORMAT_EXTENSIBLE gives way to its sub-format. None if the lump
    is not a RIFF file or has no format chunk before its data.
    """
    if wav[:4] != b"RIFF":
        return None
    pos = 12
    while pos+8 <= len(wav):
        tag, length = wav[pos:pos+4], unpack_from("<I", wav, pos+4)[0]
        if tag == b"data":
            break
        if tag == b"fmt ":
            fmt = unpack_from("<H", wav, pos+8)[0]
            if fmt == 0xfffe and length == 40:
                fmt = unpack_from("<I", wav, pos+32)[0]
            return fmt
        pos += 8 + length + (length & 1)
    return None


def cartridge_plays(wav):
    """Whether S_SetChannelData gives the sample data: a playable format and
    a data chunk whose header starts within REACH bytes."""
    if wav_format(wav) not in PLAYABLE:
        return False
    pos = 12
    while pos < REACH and pos+8 <= len(wav):
        tag, length = wav[pos:pos+4], unpack_from("<I", wav, pos+4)[0]
        if tag == b"data":
            return True
        pos += 8 + length + (length & 1)
    return False


# The length in bytes of each VGM command the tracks use (split_music).
COMMANDS = {0x4f: 2, 0x50: 2, 0x52: 3, 0x53: 3, 0x61: 3, 0x62: 1, 0x63: 1, 0x95: 5,
            **dict.fromkeys(range(0x70, 0x80), 1)}


def commands(data):
    """Yield each supported VGM command with its byte offset and sample clock."""
    if len(data) < 56 or data[:4] != b"Vgm ":
        raise ValueError("invalid VGM header")
    pos = 52 + unpack_from("<I", data, 52)[0]
    ticks = 0
    while pos < len(data):
        op = data[pos]
        if op == 0x66:
            yield pos, op, ticks
            return
        if op not in COMMANDS:
            raise ValueError(f"unknown VGM command 0x{op:02x}")
        if pos+COMMANDS[op] > len(data):
            raise ValueError("truncated VGM command")
        yield pos, op, ticks
        if op == 0x61:
            ticks += unpack_from("<H", data, pos+1)[0]
        elif op in (0x62, 0x63):
            ticks += 735 if op == 0x62 else 882
        elif 0x70 <= op <= 0x7f:
            ticks += op-0x6f
        pos += COMMANDS[op]
    raise ValueError("missing VGM terminator")


def split_music(data):
    """Keep all six YM2612 channels. Separate the 32X PWM events by sample."""
    if len(data) < 56 or data[:4] != b"Vgm " or unpack_from("<I", data, 4)[0] + 4 != len(data):
        raise ValueError("invalid VGM header")
    pos = 52 + unpack_from("<I", data, 52)[0]
    old_loop = 28 + unpack_from("<I", data, 28)[0]
    music = bytearray(data[:pos])
    events = []
    loop = None
    for pos, op, ticks in commands(data):
        if pos == old_loop:
            loop = ticks
            pack_into("<I", music, 28, len(music)-28)
        if op == 0x66:
            music.append(op)
        elif op == 0x95:
            _, index, volume, pan = data[pos+1:pos+5]
            events.append((ticks, index, volume, pan))
        else:
            music += data[pos:pos+COMMANDS[op]]
    if (old_loop != 28 and loop is None) or loop == ticks:
        raise ValueError("invalid VGM loop")
    pack_into("<I", music, 4, len(music)-4)
    pack_into("<II", music, 20, 0, ticks)  # omit GD3, use the actual wait count
    return bytes(music), ticks, loop, events


def check_tools():
    """Fail before the slow steps if an audio dependency is missing."""
    try:
        proc = subprocess.run(["ffmpeg", "-hide_banner", "-encoders"], capture_output=True,
                              text=True, check=True)
    except (OSError, subprocess.CalledProcessError):
        raise ValueError("FFmpeg is required: install it and put ffmpeg on PATH") from None
    if " libvorbis " not in proc.stdout:
        raise ValueError("this FFmpeg build lacks the libvorbis encoder")
    load_gme()


def _configure_gme(gme):
    for fn in (gme.gme_open_data, gme.gme_start_track, gme.gme_play):
        fn.restype = ctypes.c_char_p
    for fn in (gme.gme_set_tempo, gme.gme_ignore_silence, gme.gme_set_equalizer, gme.gme_delete):
        fn.restype = None
    gme.gme_delete.argtypes = (ctypes.c_void_p,)
    gme.gme_set_tempo.argtypes = (ctypes.c_void_p, ctypes.c_double)
    gme.gme_ignore_silence.argtypes = (ctypes.c_void_p, ctypes.c_int)
    gme.gme_set_equalizer.argtypes = (ctypes.c_void_p, ctypes.POINTER(_Equalizer))
    gme.gme_start_track.argtypes = (ctypes.c_void_p, ctypes.c_int)
    gme.gme_play.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_short))
    gme.gme_open_data.argtypes = (ctypes.c_char_p, ctypes.c_long, ctypes.POINTER(ctypes.c_void_p), ctypes.c_int)
    return gme


class _Equalizer(ctypes.Structure):
    _fields_ = [("treble", ctypes.c_double), ("bass", ctypes.c_double), ("reserved", ctypes.c_double * 8)]


# Flat SN76489 PSG frequency response with Blip_Buffer's minimal 16 Hz DC
# high-pass. libgme's Vgm_Emu otherwise applies a -14 dB / 80 Hz treble cut
# to the PSG alone while leaving YM2612 FM unfiltered.
PSG_EQUALIZER = (0.0, 16.0)


def _ssg_eg_probe(ssg_eg):
    """A 2048-sample single-channel YM2612 VGM that decays immediately unless
    SSG-EG repeats the envelope."""
    header = bytearray(0x40)
    header[:4] = b"Vgm "
    pack_into("<I", header, 0x08, 0x160)
    pack_into("<I", header, 0x0c, 3579545)
    pack_into("<I", header, 0x2c, 7670453)
    pack_into("<I", header, 0x34, 0x40 - 0x34)
    # Channel 1, Algorithm 7 (all carriers), operator 1 full level with max
    # attack/decay/sustain rates so it reaches silence within ~2 ms unless
    # SSG-EG (0x08) retriggers the cycle.
    writes = [
        (0x28, 0x00), (0xb0, 0x07), (0xb4, 0xc0),
        (0x30, 0x01), (0x40, 0x00), (0x50, 0x1f), (0x60, 0x1f),
        (0x70, 0x1f), (0x80, 0xff), (0x90, ssg_eg),
        (0x44, 0x7f), (0x48, 0x7f), (0x4c, 0x7f),
        (0xa4, 0x22), (0xa0, 0x69), (0x28, 0x10),
    ]
    body = bytearray()
    for reg, val in writes:
        body += bytes((0x52, reg, val))
    body += pack("<BH", 0x61, 2048) + b"\x66"
    pack_into("<I", header, 4, len(header) + len(body) - 4)
    pack_into("<I", header, 0x18, 2048)
    return bytes(header + body)


def supports_ssg_eg(gme):
    """Whether the loaded libgme YM2612 core emulates SSG-EG (Nuked OPN2 or
    MAME, not GENS). Techno Hill 2 and Castle Eggman 1 rely on SSG-EG."""
    off = array("h", synth(gme, _ssg_eg_probe(0x00), 2048))
    on = array("h", synth(gme, _ssg_eg_probe(0x08), 2048))
    if sys.byteorder == "big":
        off.byteswap()
        on.byteswap()
    # After the first 1024 samples (~23 ms), the non-SSG note is silent while
    # SSG-EG=0x08 keeps cycling strongly.
    return max((abs(a - b) for a, b in zip(on[2048:], off[2048:])), default=0) > 500


def load_gme():
    """Use an installed Game Music Emu or a local build of its VGM module
    compiled with a hardware-accurate YM2612 core (GME_YM2612_EMU=Nuked)."""
    explicit = os.getenv("SRB32X_GME")
    if explicit:
        candidates = [explicit]
    else:
        candidates = []
        system = ctypes.util.find_library("gme")
        if system:
            candidates.append(system)
        local = Path(__file__).resolve().parents[1]/"build"
        candidates.extend(str(local/f) for f in ("libgme.dylib", "libgme.so", "gme.dll")
                          if (local/f).is_file())
    if not candidates:
        raise ValueError("install libgme (built with GME_YM2612_EMU=Nuked) or set SRB32X_GME to its shared library")
    lacks_ssg = None
    for name in candidates:
        gme = _configure_gme(ctypes.CDLL(name))
        if supports_ssg_eg(gme):
            return gme
        lacks_ssg = name
    raise ValueError(
        f"libgme at {lacks_ssg} lacks YM2612 SSG-EG support (GENS core); "
        "build game-music-emu with -DGME_YM2612_EMU=Nuked and place it in build/ or set SRB32X_GME"
    )


def synth(gme, music, ticks, tempo=1.0, equalizer=PSG_EQUALIZER):
    emu = ctypes.c_void_p()

    def check(err):
        if err:
            raise ValueError("libgme: " + err.decode())

    check(gme.gme_open_data(music, len(music), ctypes.byref(emu), 44100))
    try:
        if equalizer is not None:
            eq = _Equalizer(equalizer[0], equalizer[1])
            gme.gme_set_equalizer(emu, ctypes.byref(eq))
        gme.gme_ignore_silence(emu, 1)
        gme.gme_set_tempo(emu, ctypes.c_double(tempo))
        check(gme.gme_start_track(emu, 0))
        pcm = (ctypes.c_short * (ticks*2))()
        check(gme.gme_play(emu, len(pcm), pcm))
        return bytes(pcm)
    finally:
        gme.gme_delete(emu)


def clock_ratio(gme, data, tempo=1.0):
    """Measure the installed VGM renderer against two PSG pulses ten seconds apart."""
    # Use the cartridge's clocks and FM configuration. Some libgme builds
    # otherwise render ~21 extra samples per second relative to the PWM bank.
    header = bytearray(data[:52 + unpack_from("<I", data, 52)[0]])
    pulse = b"\x50\x84\x50\x12\x50\x90" + b"\x62"*6 + b"\x50\x9f"
    commands = b"\x62"*6 + pulse + b"\x62"*594 + pulse + b"\x66"
    ticks = 612*735
    pack_into("<I", header, 4, len(header)+len(commands)-4)
    pack_into("<4I", header, 20, 0, ticks, 0, 0)
    pcm = array("h", synth(gme, bytes(header)+commands, ticks, tempo))

    def onset(start):
        for i in range(start, start+8820):
            if abs(pcm[2*i]) > 500:
                return i
        raise ValueError("libgme did not render the VGM clock probe")

    return (onset(441000)-onset(0))/441000


# SRB2 plays these jingles once, although their VGM loops from the start.
ONCE = {"32DRWN", "32OVER"}


def overhang(events, drums, ticks):
    """How far the drums hit before a point ring past it, in 44.1 kHz samples."""
    count = (ticks+1)//2
    return 2*max([tick//2 + len(drums[index]) - count for tick, index, _, _ in events
                  if tick < ticks] + [0])


def extend(events, drums, ticks, loop):
    """Make room for drum tails that ring past the end of the song.

    The cartridge mixer keeps playing a sample when the song loops, so a
    tail overlaps the next pass. Render that pass's opening until the
    longest tail ends and move the loop point forward by the same amount.
    The jump back then lands where the same drums ring as before it. Drums
    hit before the source loop point can ring past it too, and only the
    first pass has them, so the loop point also moves past their tails.
    A song played once simply ends after its last tail. Returns the
    length, loop and events.
    """
    extra = overhang(events, drums, ticks)
    if loop is None:
        return ticks+extra, None, events
    extra = max(extra, overhang(events, drums, loop))
    if not extra:
        return ticks, loop, events
    extra = min(extra, ticks-loop)
    again = [(tick+ticks-loop, *rest) for tick, *rest in events
             if loop <= tick < loop+extra]
    return ticks+extra, loop+extra, events+again


# Hardware 32X SH-2 PWM mixer limits (marssound.c): 8 concurrent voices and
# a 10-bit PWM duty cycle clamped to [SAMPLE_MIN, SAMPLE_MAX] around center.
PWM_CHANNELS = 8
PWM_MIN = 2
PWM_MAX = 1032
PWM_CENTER = (PWM_MAX - PWM_MIN) // 2  # 515


def percussion(events, drums, ticks):
    """Mix 32X PWM percussion using the cartridge's exact SH-2 mixer rules.

    Emulates S_AllocateChannel (8 voices, rejecting same-instant duplicates
    unless louder, and stealing slot 0 when all 8 equal-priority drum voices
    are busy), S_PaintChannel4IMA's linear stereo crossfade and fixed-point
    shifts (>> 10 volume, >> 16 product), and S_Update's 10-bit PWM clamp
    [2..1032] centered at 515:
    https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/sh2_mixer.s#L174-L245
    https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marssound.c#L950-L1085
    """
    count = (ticks+1)//2
    out = array("i", [0]) * (2*count)
    slots = [None] * PWM_CHANNELS
    spans = []

    def finish(slot, stop_at):
        s0, s1, idx, vol, pan = slot
        end = min(s1, stop_at, count)
        if end > s0:
            spans.append((s0, end, idx, vol, pan))

    for tick, index, volume, pan in sorted(events, key=lambda e: e[0]):
        start = tick // 2
        if start >= count:
            continue
        for i in range(PWM_CHANNELS):
            slot = slots[i]
            if slot is not None and slot[1] <= start:
                finish(slot, slot[1])
                slots[i] = None
        target = None
        skip = False
        for i in range(PWM_CHANNELS):
            slot = slots[i]
            if slot is not None and slot[2] == index and slot[0] == start:
                if slot[3] < volume:
                    target = i
                else:
                    skip = True
                break
            if slot is None:
                target = i
        if skip:
            continue
        if target is None:
            target = 0
            finish(slots[0], start)
        elif slots[target] is not None:
            finish(slots[target], start)
        slots[target] = (start, start + len(drums[index]), index, volume, pan)

    for slot in slots:
        if slot is not None:
            finish(slot, slot[1])

    for start, end, index, volume, pan in spans:
        left = ((255 - pan) * volume * 64) >> 10
        right = (pan * volume * 64) >> 10
        for j, sample in enumerate(drums[index][:end - start], start):
            out[2*j] += (sample * left) >> 16
            out[2*j+1] += (sample * right) >> 16

    inv = 1.0 / PWM_CENTER
    lo, hi = PWM_MIN - PWM_CENTER, PWM_MAX - PWM_CENTER
    pcm = array("f", ((lo if v < lo else hi if v > hi else v) * inv for v in out))
    if sys.byteorder == "big":
        pcm.byteswap()
    return pcm.tobytes()


def join_loop(chip, loop, total):
    """Smooth the Ogg loop wrap on a continuously rendered looping chip stream.

    The VGM renderer runs continuously through the loop boundary so YM2612
    envelopes, LFO, SSG-EG, and PSG state carry naturally into the drum-tail
    extension. This blends only the last ~2.9 ms of the file toward the
    samples immediately preceding the final Ogg loop point so the wrap back
    is clickless without changing the beat or length.
    """
    pcm = array("h", chip)
    if sys.byteorder == "big":
        pcm.byteswap()
    n = min(128, loop, total-loop)
    for i in range(n):
        weight = (i+1)/(n+1)
        for c in (0, 1):
            a, b = pcm[2*(total-n+i)+c], pcm[2*(loop-n+i)+c]
            pcm[2*(total-n+i)+c] = round(a + (b-a)*weight)
    if sys.byteorder == "big":
        pcm.byteswap()
    return pcm.tobytes()


def playable(events, drums):
    """The drum hits the cartridge sounds. It skips samples it cannot decode."""
    return [event for event in events if event[1] in drums]


def render(gme, data, drums, tempo, name=None):
    music, ticks, loop, events = split_music(data)
    events = playable(events, drums)
    if name in ONCE:
        loop = None
    total, extended, events = extend(events, drums, ticks, loop)
    if loop is None:
        chip = synth(gme, music, ticks, tempo) + bytes(4*(total-ticks))
    else:
        chip = join_loop(synth(gme, music, total, tempo), extended, total)
    ticks, loop = total, extended
    with tempfile.TemporaryDirectory() as directory:
        pwm = Path(directory)/"pwm.pcm"
        pwm.write_bytes(percussion(events, drums, ticks))
        # Match SRB2's music loudness (~-14 to -11 LUFS) without altering the
        # balance between tracks. A zero-latency lookahead limiter at -2.16 dBFS
        # catches only isolated drum+FM transient spikes (under 0.1% of samples)
        # while leaving enough headroom for Vorbis codec overshoot so every
        # decoded track stays below the archive test's -0.5 dBFS ceiling.
        # Keep the FM bandwidth even when the second input is 22.05 kHz.
        mix = ("[1:a]aresample=44100[pwm];[0:a][pwm]"
               "amix=inputs=2:duration=first:normalize=0,volume=1.5dB,"
               "alimiter=limit=0.78:level=disabled:attack=5:release=50:latency=true")
        cmd = ["ffmpeg", "-v", "error", "-f", "s16le", "-ar", "44100", "-ac", "2", "-i", "pipe:0",
               "-f", "f32le", "-ar", "22050", "-ac", "2", "-i", str(pwm), "-filter_complex",
               mix, "-fflags", "+bitexact", "-c:a", "libvorbis", "-q:a", "5"]
        if loop is not None:
            cmd += ["-metadata", f"LOOPPOINT={loop}", "-metadata", f"LOOPSTART={loop}"]
        proc = subprocess.run(cmd+["-f", "ogg", "pipe:1"], input=chip, capture_output=True)
    if proc.returncode:
        raise ValueError("FFmpeg music render: " + proc.stderr.decode())
    return proc.stdout


# Drums the cartridge's mixer leaves silent that the pack plays anyway.
# DROHAT1, the open hi-hat that only Techno Hill 1 calls, is MS ADPCM, and
# its 50-byte format chunk puts the data chunk at byte 70, so the mixer
# drops it twice over. Every other drum is IMA ADPCM, so this looks like an
# export slip rather than a choice, and the song has a gap on every
# off-beat without it. FFmpeg decodes it like the rest.
RESTORED = {"DROHAT1"}


def drum_bank(lumps):
    """The 32X percussion samples the pack plays, keyed by their VGM
    instrument number (drumsfxmap in sounds.c): those the cartridge plays,
    and RESTORED."""
    bank = {}
    for i, lump in enumerate(group(lumps, "DS"), 1):
        if lump.name.startswith("DR"):
            raw = lump.read()
            if cartridge_plays(raw) or lump.name in RESTORED:
                bank[i] = decode_adpcm(raw, 22050)
    return bank


def song_layout(data, drums, name):
    """The rendered length and loop point, in 44.1 kHz samples."""
    _, ticks, loop, events = split_music(data)
    events = playable(events, drums)
    total, loop, _ = extend(events, drums, ticks, None if name in ONCE else loop)
    return total, loop


# Private copies of cartridge effects so the two packs never share a
# freeslot, and for effects SRB2 starts without an origin.
COPIES = {
    # 32X Sonic's air warning (p_user.c:1762-1766), player.lua
    "S3K_A9": "X32AIR",
    # The special-stage time-up (st_main.c:495-498), campaign.lua
    "S3K_B2": "X32TUP",
    # Level-pack copies of effects 32X Sonic also freeslots in player.lua.
    "S3K_35": "X32SHL",
    "S3K_43": "X32ELM",
    "DSWDJUMP": "X32WND",
    "DSNGSKID": "X32FRC",
    "DSDWNIND": "X32CNT",
}


def audio(lumps, files, *, chsel_midi=None, conti_midi=None, recat_midi=None, nitat_midi=None, spec8_midi=None, inter_midi=None):
    gme = load_gme()
    drums = drum_bank(lumps)
    effects = [l for l in group(lumps, "DS") if not l.name.startswith("DR")]
    # Preserve archive order even when FFmpeg finishes out of order.
    with ThreadPoolExecutor(max_workers=min(4, os.cpu_count() or 1)) as pool:
        for lump, samples in zip(effects, pool.map(decode_adpcm, (l.read() for l in effects))):
            name = lump.name.replace("S3K_", "DSS3K")
            if sys.byteorder == "big":
                samples.byteswap()
            pcm = samples.tobytes()
            header = pack("<4sI8sIHHIIHH4sI", b"RIFF", 36+len(pcm), b"WAVEfmt ", 16,
                          1, 1, 11025, 22050, 2, 16, b"data", len(pcm))
            files[f"Sounds/{name}.wav"] = header + pcm
            if lump.name in COPIES:
                files[f"Sounds/DS{COPIES[lump.name]}.wav"] = header + pcm
    # Every effect has a private lump. Under its SRB2 name it would replace
    # SRB2's own sound on every map. separate.lua plays these where SRB2
    # starts its own on the converted maps (sounds()).
    for key in [k for k in files if k.startswith("Sounds/DS") and not k.startswith("Sounds/DSX32")]:
        name = key[9:-4]
        source = name[3:] if name.startswith("S3K") else EFFECTS[name]
        files[f"Sounds/DSX32{source}.wav"] = files.pop(key)
    tempo = None
    tracks = {}
    vgm_lumps = []
    for lump in group(lumps, "68"):
        if lump.name.startswith("VGM_"):
            data = tracks[lump.name] = decompress(lump.read())
            if tempo is None:
                tempo = clock_ratio(gme, data)
            vgm_lumps.append((lump.name, data))

    # Render FM/PSG/PWM tracks in parallel (libgme VGM instances are
    # independent and release the GIL), then insert in archive order.
    jobs = [(lambda n=name, d=data: (n, d, render(gme, d, drums, tempo, music_id(n))))
            for name, data in vgm_lumps]
    custom_specs = [
        ("VGM_CHSEL", "32CHSL", chsel_midi, ".chsel", "render_chsel"),
        ("VGM_CONT", "32CONT", conti_midi, ".conti", "render_conti"),
        ("VGM_RECAT", "32RECA", recat_midi, ".recat", "render_recat"),
        ("VGM_NITA", "32NITA", nitat_midi, ".nitat", "render_nitat"),
        ("VGM_SPEC8", "32SPC8", spec8_midi, ".spec8", "render_spec8"),
        ("VGM_INTER", "32INTR", inter_midi, ".inter", "render_inter"),
    ]
    from importlib import import_module
    for vgm_name, mid, midi_bytes, mod_name, fn_name in custom_specs:
        if midi_bytes is not None:
            fn = getattr(import_module(mod_name, __package__), fn_name)
            jobs.append((lambda vn=vgm_name, m=mid, mb=midi_bytes, f=fn: (vn, *f(gme, lumps, drums, mb, tempo), m)))

    with ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        futures = [pool.submit(job) for job in jobs]
        results = [fut.result() for fut in futures]

    for res in results:
        if len(res) == 3:
            name, _, song = res
            files[f"Music/O_{music_id(name)}.ogg"] = song
            if name == "VGM_1UP":
                # Give the character pack its own private 1-up copy. Neither
                # pack replaces SRB2's DSONEUP.
                files["Music/O_32LIFE.ogg"] = song
        else:
            vgm_name, vgm, song, mid = res
            tracks[vgm_name] = vgm
            files[f"Music/O_{mid}.ogg"] = song
    return tracks
