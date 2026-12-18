"""List the converted tracks in SRB2's Sound Test with a MUSICDEF lump.

SRB2 2.2.15 reads one MUSICDEF from each add-on (s_sound.c S_LoadMusicDefs)
and lists its entries after the earlier files' on the Sound Test page they
name. Every entry names a private O_32… lump, so SRB2's own entries keep
their titles and the list is unchanged without the level pack.
"""
from struct import unpack_from

from .audio import music_id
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
ONCE = {"xtlifemus", "invincmus", "drowningmus", "gameovermus", "intermissionmus", "emeraldmus"}
# The Sound Test page. The pack's Sound Test unlock has no Var, so it opens
# page 1 (m_menu.c M_SoundTest), where SRB2's own tracks are listed too.
PAGE = 1
# The VGM tags credit the arrangers of three tracks. One tag misspells
# NotQuiteHere. Another credits John Tay, whom the cartridge's tracking card
# lists as Joy Tay; the pack says John Tay in both (credits.py).
SPELLING = {"NotQutieHere": "NotQuiteHere"}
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
    """The length of an Ogg Vorbis or Opus file from its last granule position."""
    end = unpack_from("<q", song, song.rindex(b"OggS")+6)[0]
    if song[28:36] == b"OpusHead":
        # Opus counts 48 kHz samples, its decoder delay included.
        return (end - unpack_from("<H", song, 38)[0]) / 48000
    if song[28:35] == b"\x01vorbis":
        return end / unpack_from("<I", song, 40)[0]
    raise ValueError("not an Ogg Vorbis or Opus file")


def titles(info, game, course, special):
    """Each track's Sound Test name and the gameinfo key that plays it, if
    any, from DMAPINFO, in Sound Test order: the title song, the level songs
    in campaign order, the special stages' and the gameinfo songs."""
    named = {}

    def name(song, title, key=None):
        if named.setdefault(song, (title, key)) != (title, key):
            raise ValueError(f"DMAPINFO gives {song} two purposes")

    name(game["titlemus"], "Title Screen", "titlemus")
    for source in course:
        fields = info[source]
        # Boss acts change to the zone's song once the boss is beaten.
        name(fields["music"], "Boss" if "afterbossmusic" in fields
             else f"{fields['title']} {fields['act']}")
    for source in special:
        name(info[source]["music"], "Special Stage")
    for key, title in PURPOSES.items():
        name(game[key], title, key)
    return named


def field(key, value):
    # SRB2 reads the 2.2.0 syntax of its own MUSICDEF: one word per value,
    # with underscores for spaces.
    if "_" in value or "=" in value or len(value) > LIMITS.get(key, 255):
        raise ValueError(f"MUSICDEF {key} cannot hold {value!r}")
    return f"{key} = {value.replace(' ', '_')}\n"


def musicdef(lumps, files, course, special, hidden):
    """The MUSICDEF lump for the converted tracks in files.

    course and special list the source maps in campaign order, and hidden
    maps a source map that only a secret route reaches to its SRB2 map
    number. Its song stays ??? until that map is beaten, as SRB2's zone
    songs do. Every other track is open once the Sound Test is.
    """
    info, game = metadata(lumps), gameinfo(lumps)
    songs = {lump.name: lump for lump in group(lumps, "68") if lump.name.startswith("VGM_")}
    named = titles(info, game, course, special)
    if set(named) != set(songs):
        raise ValueError(f"tracks without a Sound Test name: {sorted(set(songs) ^ set(named))}")
    locked = {info[source]["music"]: slot for source, slot in hidden.items()}
    entries = []
    for song, (title, key) in named.items():
        tags = gd3(decompress(songs[song].read()))
        text = f"Lump {music_id(song)}\n" + field("Title", f"32X {title}")
        if "track" in tags:
            text += field("AltTitle", tags["track"])
        if "author" in tags:
            authors = tags["author"]
            for wrong, right in SPELLING.items():
                authors = authors.replace(wrong, right)
            text += field("Authors", authors)
        text += f"Soundtestpage = {PAGE}\nSoundtestcond = {locked.get(song, 0)}\n"
        if key in ONCE:
            seconds = ogg_seconds(files[f"Music/O_{music_id(song)}.ogg"])
            text += f"Stoppingtime = {seconds:.3f}\n"
        entries.append(text)
    return "\n".join(entries).encode()
