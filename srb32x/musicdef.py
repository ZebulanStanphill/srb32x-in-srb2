"""List the converted tracks in SRB2's Sound Test with a MUSICDEF lump.

SRB2 2.2.15 reads one MUSICDEF from each add-on (s_sound.c S_LoadMusicDefs)
and lists its entries after the earlier files' on the Sound Test page they
name. Every entry names a private O_32… lump, so SRB2's own entries keep
their titles and the list is unchanged without the level pack.
"""
from cmath import exp, pi
from struct import unpack_from

from .audio import commands, music_id
from .source import decompress, gameinfo, group, metadata

# DMAPINFO's gameinfo songs and what SRB2 plays them for, in Sound Test
# order after the level songs. endMus names the special-stage song, which
# the special stages already name, and nothing else plays it.
PURPOSES = {
    "victorymus": "Credits", "intermissionmus": "Act Clear", "xtlifemus": "1-Up",
    "invincmus": "Invincibility", "sneakermus": "Speed Shoes", "drowningmus": "Drowning",
    "emeraldmus": "Chaos Emerald", "gameovermus": "Game Over",
}
# Songs SRB2 or the pack plays once: SRB2's jingles (p_user.c jingleinfo)
# but the looping speed shoes, the act-clear tally (y_inter.c) and the
# emerald award (campaign.lua). Their entries stop at the end of the track,
# like SRB2's own jingles, instead of looping in the Sound Test.
ONCE = {"xtlifemus", "invincmus", "drowningmus", "gameovermus", "intermissionmus", "emeraldmus", "continuemus"}
# Tracks whose quarter-note pulse sits below bpm()'s 110-220 BPM octave
# window: Marathon Run runs at 83.72 BPM, matching SRB2's 84 BPM SPEC8 entry.
HALF_TIME = {"VGM_SPEC8"}
# The Sound Test page. The pack's Sound Test unlock has no Var, so it opens
# page 1 (m_menu.c M_SoundTest), where SRB2's own tracks are listed too.
PAGE = 1
# The VGM tags credit the arrangers of three tracks. One tag misspells
# NotQuiteHere. Another credits John Tay, whom the cartridge's tracking card
# lists as Joy Tay; the pack says John Tay in both (credits.py).
SPELLING = {"NotQutieHere": "NotQuiteHere"}
# The Ogg tracks play the VGM clock's 44.1 kHz ticks in real time: audio.py
# holds Game Music Emu to it and places the drums by it.
MINUTE = 60*44100
# GD3 strings, in order (VGM specification).
GD3_FIELDS = ("track", "track_jp", "game", "game_jp", "system", "system_jp",
              "author", "author_jp", "date", "ripper", "notes")
# MusicDefStrcpy truncates to these buffers (s_sound.h musicdef_t).
LIMITS = {"Title": 31, "AltTitle": 63, "Authors": 255}


def gd3(vgm):
    """The GD3 tag of a VGM file as a dict of its non-empty fields."""
    offset = unpack_from("<I", vgm, 0x14)[0]
    if not offset:
        return {}
    start = 0x14 + offset
    if vgm[start:start+4] != b"Gd3 ":
        raise ValueError("invalid GD3 tag")
    size = unpack_from("<I", vgm, start+8)[0]
    strings = vgm[start+12:start+12+size].decode("utf-16-le").split("\0")
    return {key: value.strip() for key, value in zip(GD3_FIELDS, strings) if value.strip()}


def ogg_seconds(song):
    """The length of an Ogg Vorbis file from its last granule position."""
    end = unpack_from("<q", song, song.rindex(b"OggS")+6)[0]
    if song[28:35] == b"\x01vorbis":
        return end / unpack_from("<I", song, 40)[0]
    raise ValueError("not an Ogg Vorbis file")


def onsets(vgm):
    """The ticks at which a VGM track starts notes: an FM key-on (YM2612
    register 0x28) on a channel that was off, or a 32X drum. Notes that
    start together count once."""
    keys, times = {}, set()
    for pos, op, ticks in commands(vgm):
        if op == 0x52 and vgm[pos+1] == 0x28:
            channel, slots = vgm[pos+2] & 7, vgm[pos+2] >> 4
            if slots and not keys.get(channel):
                times.add(ticks)
            keys[channel] = slots
        elif op == 0x95:
            times.add(ticks)
    return sorted(times)


def keeping(times, tempo):
    """How closely times keep to the beats, eighths and sixteenths of tempo:
    on each grid, the length of their mean phase, which is 1 with every
    time on the grid and near 0 with none."""
    beats = [exp(2j*pi*tempo*t/MINUTE) for t in times]
    eighths = [z*z for z in beats]
    return [abs(sum(zs)) / len(times) for zs in (beats, eighths, [z*z for z in eighths])]


def bpm(vgm):
    """The tempo of a VGM track in beats per minute, None without notes.

    The tracks were sequenced at 60 Hz on a fixed note grid that need not be
    a whole number of frames, such as 5 3/4 frames in Castle Eggman 1, so
    their notes keep to it within a frame. Every tempo from 110 to 220 BPM,
    in 0.1 % steps, scores how closely the notes of the first 16 seconds
    keep to its beats, eighths and sixteenths together. The range spans one
    octave, so it settles whether a pulse or its half is the beat. The
    sixteenths of the whole track then set the tempo to 0.005 %. The
    drowning jingle speeds up from 160 to 320 BPM as the countdown runs. Its
    opening tempo, the longest, scores highest.
    """
    times = onsets(vgm)
    if len(times) < 2:
        return None
    early = [t for t in times if t < 16*44100]
    if len(early) < 2:
        early = times
    tempo = max((110 * 2**(i/693) for i in range(693)), key=lambda b: sum(keeping(early, b)))
    return max((tempo * (1 + i/20000) for i in range(-100, 101)), key=lambda b: keeping(times, b)[2])


def titles(info, game, course, special, *, include_chsel=False, include_recat=False,
           include_nitat=False, include_spec8=False, include_conti=False, include_inter=False):
    """Each track's Sound Test name and the gameinfo key that plays it, if
    any, from DMAPINFO, in Sound Test order: the title song, the optional 32X
    Character Select, Record Attack, NiGHTS Mode, and Marathon Run tracks, the
    level songs in campaign order, the special stages', the gameinfo songs,
    and the optional 32X Continue and Intermission tracks."""
    named = {}

    def name(song, title, key=None):
        if named.setdefault(song, (title, key)) != (title, key):
            raise ValueError(f"DMAPINFO gives {song} two purposes")

    name(game["titlemus"], "Title Screen", "titlemus")
    if include_chsel:
        name("VGM_CHSEL", "Character Select")
    if include_recat:
        name("VGM_RECAT", "Record Attack")
    if include_nitat:
        name("VGM_NITA", "NiGHTS Mode")
    if include_spec8:
        name("VGM_SPEC8", "Marathon Run")
    for source in course:
        fields = info[source]
        # Boss acts change to the zone's song once the boss is beaten.
        name(fields["music"], "Boss" if "afterbossmusic" in fields
             else f"{fields['title']} {fields['act']}")
    for source in special:
        name(info[source]["music"], "Special Stage")
    for key, title in PURPOSES.items():
        name(game[key], title, key)
    if include_conti:
        name("VGM_CONT", "Continue", "continuemus")
    if include_inter:
        name("VGM_INTER", "Intermission")
    return named


def field(key, value):
    # SRB2 reads the 2.2.0 syntax of its own MUSICDEF: one word per value,
    # with underscores for spaces.
    if "_" in value or "=" in value or len(value) > LIMITS.get(key, 255):
        raise ValueError(f"MUSICDEF {key} cannot hold {value!r}")
    return f"{key} = {value.replace(' ', '_')}\n"


def musicdef(lumps, files, course, special, hidden, tracks=None):
    """The MUSICDEF lump for the converted tracks in files.

    course and special list the source maps in campaign order, and hidden
    maps a source map that only a secret route reaches to its SRB2 map
    number. Its song stays ??? until that map is beaten, as SRB2's zone
    songs do. Every other track is open once the Sound Test is.
    """
    info, game = metadata(lumps), gameinfo(lumps)
    songs = {lump.name: lump for lump in group(lumps, "68") if lump.name.startswith("VGM_")}
    has_chsel = tracks is not None and "VGM_CHSEL" in tracks
    has_recat = tracks is not None and "VGM_RECAT" in tracks
    has_nitat = tracks is not None and "VGM_NITA" in tracks
    has_spec8 = tracks is not None and "VGM_SPEC8" in tracks
    has_conti = tracks is not None and "VGM_CONT" in tracks
    has_inter = tracks is not None and "VGM_INTER" in tracks
    named = titles(info, game, course, special, include_chsel=has_chsel,
                   include_recat=has_recat, include_nitat=has_nitat,
                   include_spec8=has_spec8, include_conti=has_conti,
                   include_inter=has_inter)
    extra = (
        ({"VGM_CHSEL"} if has_chsel else set())
        | ({"VGM_RECAT"} if has_recat else set())
        | ({"VGM_NITA"} if has_nitat else set())
        | ({"VGM_SPEC8"} if has_spec8 else set())
        | ({"VGM_CONT"} if has_conti else set())
        | ({"VGM_INTER"} if has_inter else set())
    )
    expected_songs = set(songs) | extra
    if set(named) != expected_songs:
        raise ValueError(f"tracks without a Sound Test name: {sorted(expected_songs ^ set(named))}")
    locked = {info[source]["music"]: slot for source, slot in hidden.items()}
    entries = []
    lump_ids = {"VGM_CHSEL": "32CHSL", "VGM_RECAT": "32RECA", "VGM_SPEC8": "32SPC8", "VGM_INTER": "32INTR"}
    for song, (title, key) in named.items():
        vgm = tracks[song] if tracks is not None else decompress(songs[song].read())
        tags = gd3(vgm)
        lump_id = lump_ids.get(song, music_id(song))
        text = f"Lump {lump_id}\n" + field("Title", f"32X {title}")
        if "track" in tags:
            text += field("AltTitle", tags["track"])
        if "author" in tags:
            authors = tags["author"]
            for wrong, right in SPELLING.items():
                authors = authors.replace(wrong, right)
            text += field("Authors", authors)
        text += f"Soundtestpage = {PAGE}\nSoundtestcond = {locked.get(song, 0)}\n"
        if key in ONCE:
            seconds = ogg_seconds(files[f"Music/O_{lump_id}.ogg"])
            text += f"Stoppingtime = {seconds:.3f}\n"
        # The Sound Test's radio bounces once a beat from the start of the
        # song, 120 times a minute without a tempo (m_menu.c M_DrawSoundTest).
        tempo = bpm(vgm)
        if tempo and song in HALF_TIME:
            tempo /= 2
        if tempo:
            text += f"BPM = {tempo:.2f}\n"
        entries.append(text)
    return "\n".join(entries).encode()
