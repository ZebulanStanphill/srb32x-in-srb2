"""Render chip music and external 32X percussion as seekable stereo Ogg tracks."""
from array import array
from struct import pack, pack_into, unpack_from
import ctypes
import ctypes.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from .source import decompress, group


# SRB2 special music slots. Level music has private six-character names.
SONGS = {"NTRO": "_TITLE", "ACLR": "_CLEAR", "1UP": "_1UP", "INVC": "_INV",
         "SHOE": "_SHOES", "DRWN": "_DROWN", "OVER": "_GOVER"}


def music_id(name):
    key = name.removeprefix("VGM_")
    return SONGS.get(key, "32" + key)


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


def split_music(data):
    """Keep all six YM2612 channels. Separate the 32X PWM events by sample."""
    if data[:4] != b"Vgm " or unpack_from("<I", data, 4)[0] + 4 != len(data):
        raise ValueError("invalid VGM header")
    pos = 52 + unpack_from("<I", data, 52)[0]
    old_loop = 28 + unpack_from("<I", data, 28)[0]
    music = bytearray(data[:pos])
    events = []
    ticks, loop = 0, None
    while pos < len(data):
        if pos == old_loop:
            loop = ticks
            pack_into("<I", music, 28, len(music)-28)
        op = data[pos]
        if op == 0x66:
            music.append(op)
            break
        if op == 0x95:
            _, index, volume, pan = data[pos+1:pos+5]
            events.append((ticks, index, volume, pan))
            pos += 5
            continue
        if op in (0x4f, 0x50, 0x52, 0x53):
            size = 2 if op < 0x52 else 3
        elif op == 0x61:
            ticks += unpack_from("<H", data, pos+1)[0]
            size = 3
        elif op in (0x62, 0x63) or 0x70 <= op <= 0x7f:
            ticks += {0x62: 735, 0x63: 882}.get(op, op-0x6f)
            size = 1
        else:
            raise ValueError(f"unknown VGM command 0x{op:02x}")
        music += data[pos:pos+size]
        pos += size
    if pos >= len(data) or (old_loop != 28 and loop is None) or loop == ticks:
        raise ValueError("missing VGM terminator or invalid loop")
    pack_into("<I", music, 4, len(music)-4)
    pack_into("<II", music, 20, 0, ticks)  # omit GD3, use the actual wait count
    return bytes(music), ticks, loop, events


def check_tools(music_codec):
    """Fail before the slow steps if an audio dependency is missing."""
    try:
        proc = subprocess.run(["ffmpeg", "-hide_banner", "-encoders"], capture_output=True,
                              text=True, check=True)
    except (OSError, subprocess.CalledProcessError):
        raise ValueError("FFmpeg is required: install it and put ffmpeg on PATH") from None
    # Effects always use Vorbis. See audio() below.
    for encoder in {"libvorbis", "lib"+music_codec}:
        if f" {encoder} " not in proc.stdout:
            raise ValueError(f"this FFmpeg build lacks the {encoder} encoder")
    load_gme()


def load_gme():
    """Use an installed Game Music Emu or a local build of its VGM module."""
    name = os.getenv("SRB32X_GME") or ctypes.util.find_library("gme")
    if not name:
        local = Path(__file__).resolve().parents[1]/"build"
        name = next((str(local/f) for f in ("libgme.dylib", "libgme.so", "gme.dll")
                     if (local/f).is_file()), None)
    if not name:
        raise ValueError("install libgme or set SRB32X_GME to its shared library")
    gme = ctypes.CDLL(name)
    for fn in (gme.gme_open_data, gme.gme_start_track, gme.gme_play):
        fn.restype = ctypes.c_char_p
    gme.gme_set_tempo.restype = None
    gme.gme_open_data.argtypes = (ctypes.c_char_p, ctypes.c_long, ctypes.POINTER(ctypes.c_void_p), ctypes.c_int)
    return gme


def synth(gme, music, ticks, tempo=1.0):
    emu = ctypes.c_void_p()

    def check(err):
        if err:
            raise ValueError("libgme: " + err.decode())

    check(gme.gme_open_data(music, len(music), ctypes.byref(emu), 44100))
    try:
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
ONCE = {"_DROWN", "_GOVER"}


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


def percussion(events, drums, ticks):
    # Accumulate at the native PWM sample rate. The mixer crossfades
    # linearly, (255-pan)*volume on the left and pan*volume on the right:
    # https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/sh2_mixer.s#L174-L192
    # A centered hit (pan 128) keeps the scale of earlier versions.
    count = (ticks+1)//2
    out = array("i", [0]) * (2*count)
    for tick, index, volume, pan in events:
        left, right = volume*(255-pan), volume*pan
        for j, sample in enumerate(drums[index], tick//2):
            if j >= count:
                break
            out[2*j] += (sample*left) >> 14
            out[2*j+1] += (sample*right) >> 14
    pcm = array("f", (v/32768 for v in out))
    if sys.byteorder == "big":
        pcm.byteswap()
    return pcm.tobytes()


def join_loop(chip, ticks, loop, total):
    """Blend the chip render into its loop and append the second pass.

    The last ~3 ms fade toward the samples just before the loop point, so
    the jump back is continuous. The beat and the song length are unchanged.
    Any extension repeats the loop's opening, where the drum tails land.
    """
    pcm = array("h", chip)
    if sys.byteorder == "big":
        pcm.byteswap()
    n = min(128, loop, ticks-loop)
    for i in range(n):
        weight = (i+1)/(n+1)
        for c in (0, 1):
            a, b = pcm[2*(ticks-n+i)+c], pcm[2*(loop-n+i)+c]
            pcm[2*(ticks-n+i)+c] = round(a + (b-a)*weight)
    pcm.extend(pcm[2*loop:2*(loop+total-ticks)])
    if sys.byteorder == "big":
        pcm.byteswap()
    return pcm.tobytes()


def playable(events, drums):
    """The drum hits the cartridge sounds. It skips samples it cannot decode."""
    return [event for event in events if event[1] in drums]


def render(gme, data, drums, codec, tempo, name=None):
    music, ticks, loop, events = split_music(data)
    events = playable(events, drums)
    if name in ONCE:
        loop = None
    total, extended, events = extend(events, drums, ticks, loop)
    chip = synth(gme, music, ticks, tempo)
    if loop is None:
        chip += bytes(4*(total-ticks))
    else:
        chip = join_loop(chip, ticks, loop, total)
    ticks, loop = total, extended
    with tempfile.TemporaryDirectory() as directory:
        pwm = Path(directory)/"pwm.pcm"
        pwm.write_bytes(percussion(events, drums, ticks))
        # The loudest decoded tracks, Techno Hill 2 and Castle Eggman, peak
        # near -1.5 dBFS with this gain, which leaves room for codec
        # overshoot without changing transient dynamics. The archive test
        # decodes every track and fails half a decibel below full scale.
        # Keep the FM bandwidth even when the second input is 22.05 kHz.
        mix = ("[1:a]aresample=44100[pwm];[0:a][pwm]"
               "amix=inputs=2:duration=first:normalize=0,volume=-4dB")
        cmd = ["ffmpeg", "-v", "error", "-f", "s16le", "-ar", "44100", "-ac", "2", "-i", "pipe:0",
               "-f", "f32le", "-ar", "22050", "-ac", "2", "-i", str(pwm), "-filter_complex",
               mix, "-fflags", "+bitexact"]
        if codec == "vorbis":
            cmd += ["-c:a", "libvorbis", "-q:a", "5"]
            if loop is not None:
                cmd += ["-metadata", f"LOOPPOINT={loop}", "-metadata", f"LOOPSTART={loop}"]
        elif codec == "opus":
            # Pin the resampled length, which SRB2 loops by sample count.
            end = round(ticks*48000/44100)
            cmd[cmd.index(mix)] = (mix + f",aresample=48000,atrim=end_sample={end},"
                                   f"apad=whole_len={end}")
            cmd += ["-c:a", "libopus", "-ar", "48000", "-b:a", "112k"]
            if loop is not None:
                # SRB2 assumes 44.1 kHz for LOOPPOINT. Give it milliseconds
                # and give other players the loop start in 48 kHz Opus samples.
                cmd += ["-metadata", f"LOOPMS={round(loop*1000/44100)}",
                        "-metadata", f"LOOPSTART={round(loop*48000/44100)}"]
        else:
            raise ValueError(f"unsupported music codec: {codec}")
        proc = subprocess.run(cmd+["-f", "ogg", "pipe:1"], input=chip, capture_output=True)
    if proc.returncode:
        raise ValueError("FFmpeg music render: " + proc.stderr.decode())
    return proc.stdout


def drum_bank(lumps):
    """The 32X percussion samples the cartridge plays, keyed by their VGM
    instrument number (drumsfxmap in sounds.c). DROHAT1, the THZ1 open
    hi-hat, is MS ADPCM, which the cartridge's mixer leaves silent."""
    return {i: decode_adpcm(lump.read(), 22050) for i, lump in enumerate(group(lumps, "DS"), 1)
            if lump.name.startswith("DR") and wav_format(lump.read()) in PLAYABLE}


def song_layout(data, drums, name):
    """The rendered length and loop point, in 44.1 kHz samples."""
    _, ticks, loop, events = split_music(data)
    events = playable(events, drums)
    total, loop, _ = extend(events, drums, ticks, None if name in ONCE else loop)
    return total, loop


# Private copies of cartridge effects that SRB2 starts without an origin,
# which Lua cannot stop or redirect. The scripts start these instead.
COPIES = {
    # 32X Sonic's air warning (p_user.c:1762-1766), player.lua
    "S3K_A9": "X32AIR",
    # The special-stage time-up (st_main.c:495-498), campaign.lua
    "S3K_B2": "X32TUP",
}


def audio(lumps, files, music_codec):
    gme = load_gme()
    drums = drum_bank(lumps)
    for lump in group(lumps, "DS"):
        data = lump.read()
        if not lump.name.startswith("DR"):
            name = lump.name.replace("S3K_", "DSS3K")
            # Some builds of SDL_mixer cannot load the cartridge's ADPCM.
            samples = decode_adpcm(data)
            if sys.byteorder == "big":
                samples.byteswap()
            pcm = samples.tobytes()
            header = pack("<4sI8sIHHIIHH4sI", b"RIFF", 36+len(pcm), b"WAVEfmt ", 16,
                          1, 1, 11025, 22050, 2, 16, b"data", len(pcm))
            files[f"Sounds/{name}.wav"] = header + pcm
            if lump.name in COPIES:
                files[f"Sounds/DS{COPIES[lump.name]}.wav"] = header + pcm
    # Character effects have private lumps. Naming these DSJUMP etc. would
    # replace the default samples for every character, including vanilla Sonic.
    for source in ("35", "36", "38", "3B", "3C", "43", "4A", "62", "AB", "B6", "B9"):
        files[f"Sounds/DSX32{source}.wav"] = files.pop(f"Sounds/DSS3K{source}.wav")
    for source, suffix in (("THOK", "THK"), ("NGSKID", "NGS"), ("WDJUMP", "WDJ"), ("DWNIND", "DWN")):
        files[f"Sounds/DSX32{suffix}.wav"] = files.pop(f"Sounds/DS{source}.wav")
    # Shared map objects use their original SRB2 event names for all players.
    for source, event in {"B1": "SPRING", "3D": "POP", "63": "STRPST"}.items():
        files[f"Sounds/DS{event}.wav"] = files.pop(f"Sounds/DSS3K{source}.wav")
    files["Sounds/DSSPRONG.wav"] = files["Sounds/DSSPRING.wav"]
    for alias, source in {"ITEMUP": "33", "DMPAIN": "6E"}.items():
        files[f"Sounds/DS{alias}.wav"] = files[f"Sounds/DSS3K{source}.wav"]
    tempo = None
    for lump in group(lumps, "68"):
        if lump.name.startswith("VGM_"):
            data = decompress(lump.read())
            if tempo is None:
                tempo = clock_ratio(gme, data)
            song = render(gme, data, drums, music_codec, tempo, music_id(lump.name))
            files[f"Music/O_{music_id(lump.name)}.ogg"] = song
            if lump.name == "VGM_1UP":
                # SRB2's Sound setting uses the effect decoder even for a jingle.
                files["Sounds/DSONEUP.ogg"] = (song if music_codec == "vorbis"
                                               else render(gme, data, drums, "vorbis", tempo, "_1UP"))
