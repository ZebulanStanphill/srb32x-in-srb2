"""Build SRB2 2.2 add-ons from a local SRB32X v0.2a archive or build SRB32X Elemental Shield on its own."""
import argparse
import os
from pathlib import Path
import re
import struct
import sys
import tempfile
import zipfile

from . import art, chsel, conti, inter, nitat, recat, spec8, thumbnails
from .audio import audio, check_tools, music_id, sounds
from .credits import cards
from .demo import replays
from .geometry import LIGHT_LEVELS, chain_paths, convert_map, sky_lights
from .musicdef import musicdef
from .skies import build_skies, sky_id
from .source import load, maps, metadata

HERE = Path(__file__).parent
# SRB2's add-on prefixes: C for a character, S for single-player levels
# and L for Lua. SRB32X Elemental Shield works on its own.
CHARACTER_PACK = "CL_SRB32X-Sonic.pk3"
ELEMENTAL_PACK = "L_SRB32X-Elemental-Shield.pk3"
LEVEL_PACK = "SL_SRB32X.pk3"
# Lua files in load order. The level pack's 32X.lua runs the character
# pack's frame hooks where the single pack ran them (campaign.lua).
CHARACTER_LUA = {"Lua/player.lua": "player.lua", "Lua/camera.lua": "camera.lua",
                 "Lua/sonic.lua": "sonic.lua"}
COURSE = ["MAP01", "MAP02", "MAP03", "MAP04", "MAP05", "MAP06", "MAP10"]
SPECIAL = [f"MAP{i}" for i in range(60, 66)]
SLOTS = {**{name: f"X{i}" for i, name in enumerate(COURSE, 1)},
         **{name: f"Y{i}" for i, name in enumerate(SPECIAL)}, "MAP30": "XT"}
# 32X title turns 1/512 revolution per frame at 20 Hz. SRB2 uses
# 1/64 degree per tic at 35 Hz, rounded to the nearest integer.
MAINCFG = """MainCfg
GameData = srb32x.dat
NumDemos = 3
DemoDelayTime = 53
DemoIdleTime = 630
TitleMap = XT
TitleScrollXSpeed = 26
TitlePicsMode = User
TitlePicsName = X32IN
TitlePicsScale = 1
TitlePicsX = 0
TitlePicsY = 0
TitlePicsTics = 1
SPStage_Start = X1
SStage_Start = Y0
SMPStage_Start = Y0
"""

# m_menu.c M_CanShowLevelOnPlatter lists a map in a level select when its
# LevelSelect bits share one with the menu's. SRB2's own maps use 1 and 2
# (zones.pk3 SOC_HEAD), so the pack's Level Select lists only maps with 4.
# A completed save slot opens SRB2's fixed 1+2 select (M_LoadGameLevelSelect),
# so the pack's maps keep 1 to stay there too.
PLATTER = 4
# Maps the level select shows as "???" until srb32x.dat records a visit,
# with the unlockable each header names. Both of Castle Eggman's routes, the
# Greenflower 1 shortcut and a Techno Hill 3 clear with all six emeralds,
# lead there, and a special stage unlocks once entered. The level select
# can only lock a map by save data, never leave it out (m_menu.c
# M_LevelAvailableOnPlatter). As for SRB2's Dream Hill (zones.pk3), each
# lock is a Type None unlockable at height 0. Without a name, neither the
# Extras menu nor its checklist lists it, and NoCecho keeps it silent.
LOCKS = {"MAP10": 12, **{name: 13+i for i, name in enumerate(SPECIAL)}}
# SRB2's own unlockables (zones.pk3 SOC_SECR) are global and ask for its
# own zones. GameData moves all unlocks to srb32x.dat, so replace them for
# the session with the menu unlocks that suit the 32X campaign. Each keeps
# SRB2's slot number for the same kind of unlock. Fang, Amy and Metal
# Sonic need no unlock, and the warps, NiGHTS Mode, emblem extras and
# extra emblems that name SRB2's zones are gone.
UNLOCKS = f"""CLEAR UNLOCKABLES
CLEAR CONDITIONSETS
CLEAR EXTRAEMBLEMS

Unlockable 1
Name = Record Attack
Objective = Complete Greenflower Zone
Height = 0
ConditionSet = 1
Type = RecordAttack

Unlockable 28
Name = Level Select
Objective = Complete the game
Height = 20
ConditionSet = 2
Type = LevelSelect
Var = {PLATTER}

Unlockable 31
Name = Sound Test
Objective = Complete Techno Hill Zone
Height = 50
ConditionSet = 3
Type = SoundTest

Unlockable 32
Name = Play Credits
Objective = Complete the game
Height = 90
ConditionSet = 2
Type = Credits
NoCecho = true

ConditionSet 1
Condition1 = MapBeaten X3

ConditionSet 2
Condition1 = GameClear 1

ConditionSet 3
Condition1 = MapBeaten X6
""" + "".join(
    f"\nUnlockable {n}\nHeight = 0\nConditionSet = {n}\nType = None\nNoCecho = true\n"
    f"\nConditionSet {n}\nCondition1 = MapVisited {SLOTS[name]}\n" for name, n in LOCKS.items())

CHARACTER = """Character
SkinName = sonic32x
PicName = X32CHAR
DisplayName = 32X Sonic
TagTextColor = SKINCOLOR_RED
TagOutlineColor = SKINCOLOR_YELLOW
OppositeColor = SKINCOLOR_YELLOW
PlayerText = ^532X Sonic^0 is slower, but easier to handle. He jumps higher than most characters and can lock onto targets.

^5Ability:^0 Homing Attack
Double jump near an enemy, monitor, or spring. Press Spin before impact to cancel lock-on but preserve momentum.

^5Tip:^0 Hold Custom 1 to drive forward. Hold Spin while standing still to charge a spindash.
#
"""


CREDITS = """Level XC
LevelName = SRB32X Credits
NoZone = true
NoTitleCard = true
Hidden = true
LevelSelect = 0
TypeOfLevel = Singleplayer,Co-op
Music = 32CRED
NextLevel = Credits
Lua.X32Map = credits
"""


def header(name, fields):
    slot = SLOTS[name]
    special = name in SPECIAL
    next_map = fields.get("next")
    title = fields["title"]
    if not re.fullmatch(r"[a-zA-Z0-9 .'-]{1,32}", title):
        raise ValueError(f"bad level title for {name}")
    values = {
        "LevelName": title, "TypeOfLevel": "Singleplayer,Co-op",
        "NextLevel": SLOTS[next_map] if next_map else "Title",
        "SkyNum": sky_id(name, fields),
        "Music": music_id(fields["music"]), "MusicInter": music_id("VGM_ACLR"),
        # NoVisitNeeded lists an unlocked act in Record Attack before its
        # first visit. The level select only asks for the unlock.
        "LevelSelect": 1 | PLATTER, "NoVisitNeeded": "true",
    }
    if name in LOCKS:
        values["Unlockable"] = LOCKS[name]
    # maps.lua recognizes the pack's maps by these keys, not by the
    # spstage_start and sstage_start ranges another MAINCFG could move.
    if special:
        values.update({"Lua.X32Map": "stage", "Lua.X32Number": SPECIAL.index(name)+1})
    elif name in COURSE:
        values.update({"Lua.X32Map": "act", "Lua.X32Number": COURSE.index(name)+1})
    else:
        values["Lua.X32Map"] = "title"
    if special:
        # m_menu.c M_PrepareLevelPlatter gives each heading its own rows,
        # three maps to a row in map order, as SRB2's "Special Stages"
        # heading (zones.pk3 SOC_HEAD) groups its own.
        values.update(NoZone="true", SpecialStageTime=int(fields["timelimit"]),
                      SpecialStageSpheres=int(fields["spheresneeded"]),
                      SelectHeading="32X Special Stages")
    elif name == "MAP30":
        # Keep the title backdrop out of the Create Server list.
        values.update(NoZone="true", LevelSelect=0, Hidden="true")
    else:
        # In Record Attack SRB2 treats no map as a special stage
        # (g_game.c:3712), so only the acts are listed. SRB2's own zones
        # have the same names, and the menus group maps by heading.
        # M_PrepareLevelPlatter labels a tile ACT n only if LevelName
        # matches SelectHeading exactly. LevelName sets both, whereas an
        # explicit SelectHeading is uppercased by deh_soc.c. NoZone keeps
        # SRB2 from adding another word to the heading.
        values.update(LevelName=f"32X {title}", NoZone="true",
                      Act=int(fields["act"]), SaveGame="true", RecordAttack="true",
                      FlickyList="MT_FLICKY_01,MT_FLICKY_02,MT_FLICKY_03,MT_FLICKY_12")
    if name in COURSE and not next_map:
        # g_game.c G_RunGame: Techno Hill 3 and Castle Eggman 1 have no next
        # map and end in the credits. credits.lua sends a Techno Hill 3 clear
        # with all six emeralds to Castle Eggman instead, as the cartridge does.
        # The cards are an ordinary level, which Marathon's timer would
        # count (g_game.c:2304-2305), so Marathon skips them for SRB2's
        # credits. Those, like SRB2's own ending, come after the timer stops.
        values.update(NextLevel="XC", MarathonNext="Credits")
    if "afterbossmusic" in fields:
        # Use the vanilla boss tally. Otherwise the ten starting rings
        # alone qualify for Perfect in these two ringless arenas.
        values.update(MusicPostBoss=music_id(fields["afterbossmusic"]),
                      WarningTitle="true", StartRings=10, BonusType="Boss")
    if "weather" in fields:
        if int(fields["weather"]) != 1:
            raise ValueError(f"{name}: unsupported weather {fields['weather']}")
        # p_tick.c weather 1 is lightning without rain. SRB2's storm adds
        # rain and its own thunder, so world.lua runs the cartridge version.
        values["Lua.X32Lightning"] = "true"
    return f"Level {slot}\n" + "".join(f"{k} = {v}\n" for k, v in values.items())


def map_script(layouts):
    """Include the final counts after conversion adds lines and sectors."""
    rows = [f"    {name}={{{lines},{sectors}}}," for name, (lines, sectors) in layouts.items()]
    return ("local layouts = {\n" + "\n".join(rows) + "\n}\n").encode() + (HERE/"maps.lua").read_bytes()


def build(lumps, *, palette_sky=True, chsel_midi=None, conti_midi=None, recat_midi=None, nitat_midi=None, spec8_midi=None, inter_midi=None):
    stages = maps(lumps)
    info = metadata(lumps)
    if set(stages) != SLOTS.keys() or info.keys() != SLOTS.keys():
        raise ValueError("expected the complete v0.2a map set, including MAP10, MAP30, and MAP60–65")
    lookup = {l.name: l for l in lumps}
    palette = lookup["PLAYPALS"].read()[:768]
    warnings = set()
    files = {}
    patches = dict(art.sprite_pairs(lumps))
    walls, flats = art.materials(lumps, files, palette, patches)
    layouts = {}
    triggers = []
    secrets = []
    platforms = []
    scrolling = []
    belts = []
    moving = []
    # PNG height in map units, for convert_map's hidden middle textures.
    heights = {i: struct.unpack(">I", files[f"Textures/{name.decode()}.png"][20:24])[0]
               for i, name in walls.items()}
    for name, slot in SLOTS.items():
        breaks, contacts, lifts, scrollers, carriers, movers = [], [], [], [], {}, []
        files[f"Maps/MAP{slot}.wad"] = convert_map(slot, stages[name], walls, flats, warnings,
                                                   breaks, contacts, lifts, scrollers, carriers,
                                                   movers, heights, layouts=layouts)
        if carriers:
            belts.append(f"MAP{slot}={{" + ",".join(
                f"[{n}]={{{x},{y}}}" for n, (x, y) in sorted(carriers.items())) + "}")
        if movers:
            moving.append(f"MAP{slot}={{" + ",".join(movers) + "}")
        if scrollers:
            scrolling.append(f"MAP{slot}={{" + ",".join(map(str, scrollers)) + "}")
        if lifts:
            platforms.append(f"MAP{slot}={{" + ",".join(lifts) + "}")
        if contacts:
            indices = ",".join(f"[{i}]=true" for i in contacts)
            secrets.append(f"MAP{slot}={{{indices}}}")
        if breaks:
            triggers.append(f"MAP{slot}={{" + ",".join(breaks) + "}")
    data = "local breakables = {\n" + ",\n".join(triggers) + "\n}\n"
    data += "local wallscrollers = {\n" + ",\n".join(scrolling) + "\n}\n"
    data += "local conveyors = {\n" + ",\n".join(belts) + "\n}\n"
    data += "local lightlevels = {" + ",".join(map(str, LIGHT_LEVELS)) + "}\n"
    # P_SpawnLightningSpawner keeps each sky sector's cartridge light.
    storms = [f"MAP{SLOTS[name]}={{" + ",".join(f"{{{n},{level}}}" for n, level in sky_lights(stages[name]))
              + "}" for name in SLOTS if "weather" in info[name]]
    data += "local stormlights = {\n" + ",\n".join(storms) + "\n}\n"
    # Reuse the title backdrop's empty play area behind the full-screen cards.
    files["Maps/MAPXC.wad"] = convert_map("XC", stages["MAP30"], walls, flats, warnings, [], layouts=layouts)
    # First, so every later script can use x32level.
    files["Lua/maps.lua"] = map_script(layouts)
    # Before every other HUD hook, which SRB2 would draw over its own HUD.
    files["Lua/hud.lua"] = (HERE/"hud.lua").read_bytes()
    files["Lua/world.lua"] = data.encode() + (HERE/"world.lua").read_bytes()
    files["Lua/objects.lua"] = (HERE/"objects.lua").read_bytes()
    data = "local contacts = {" + ",".join(secrets) + "}\n"
    files["Lua/secrets.lua"] = data.encode() + (HERE/"secrets.lua").read_bytes()
    data = "local platforms = {\n" + ",\n".join(platforms) + "\n}\n"
    data += "local movers = {\n" + ",\n".join(moving) + "\n}\n"
    files["Lua/lifts.lua"] = data.encode() + (HERE/"lifts.lua").read_bytes()
    paths = chain_paths(stages["MAP10"])
    data = "local paths = {\n" + "".join(
        f"    [{i}]={{" + ",".join(map(str, path)) + "},\n" for i, path in paths.items()) + "}\n"
    files["Lua/chains.lua"] = data.encode() + (HERE/"chains.lua").read_bytes()
    files["Lua/32X.lua"] = (HERE/"campaign.lua").read_bytes()
    files["Lua/enemies.lua"] = (HERE/"enemies.lua").read_bytes()
    files["Lua/stomp.lua"] = elemental_script(standalone=False)
    # After every script that moves 30 Hz objects (see smooth.lua).
    files["Lua/smooth.lua"] = (HERE/"smooth.lua").read_bytes()
    files["Lua/credits.lua"] = (HERE/"credits.lua").read_bytes()
    cards(lookup, files, palette)
    # The credits cover MAP30's geometry. Name its sky so no vanilla sky
    # can show during a wipe.
    credits = CREDITS + f"SkyNum = {sky_id('MAP30', info['MAP30'])}\n"
    files["SOC/32X.soc"] = "\n".join([MAINCFG, UNLOCKS] + [header(k, info[k]) for k in SLOTS] + [credits]).encode()
    files.update(replays(lookup, files, SLOTS))
    art.interface(lookup, files, palette, SLOTS)
    build_skies(lookup, palette, files, stages, info, SLOTS, palette_sky=palette_sky)
    tracks = audio(lumps, files, chsel_midi=chsel_midi, conti_midi=conti_midi,
                   recat_midi=recat_midi, nitat_midi=nitat_midi, spec8_midi=spec8_midi,
                   inter_midi=inter_midi)
    # Castle Eggman 1, reached only with six emeralds, keeps its song
    # hidden in the Sound Test until it is beaten.
    files["MUSICDEF"] = musicdef(lumps, files, COURSE, SPECIAL, {"MAP10": SLOTS["MAP10"]}, tracks)
    graphics = {}
    art.sprites(lumps, graphics, palette, patches)
    shared = art.shared_sprites(graphics)
    files.update((k, v) for k, v in graphics.items() if not k.startswith("Skins/"))
    # Last, after every script that sets a sprite or starts a sound.
    copies = sounds(lumps)
    effects = "local sounds = {" + ",".join(f"{k}={v!r}" for k, v in copies.items()) + "}\n"
    chsel_flag = f"local chsel = {'true' if 'Music/O_32CHSL.ogg' in files else 'false'}\n"
    conti_flag = f"local conti = {'true' if 'Music/O_32CONT.ogg' in files else 'false'}\n"
    recat_flag = f"local recat = {'true' if 'Music/O_32RECA.ogg' in files else 'false'}\n"
    nitat_flag = f"local nitat = {'true' if 'Music/O_32NITA.ogg' in files else 'false'}\n"
    spec8_flag = f"local spec8 = {'true' if 'Music/O_32SPC8.ogg' in files else 'false'}\n"
    inter_flag = f"local inter = {'true' if 'Music/O_32INTR.ogg' in files else 'false'}\n"
    files["Lua/separate.lua"] = (
        (shared + effects + chsel_flag + conti_flag + recat_flag + nitat_flag + spec8_flag + inter_flag).encode()
        + (HERE/"separate.lua").read_bytes()
    )
    character = split(files, graphics, copies.values())
    return files, character, warnings


def split(files, graphics, level_effects=()):
    """Move 32X Sonic out of the level files into the character pack's.

    The character takes his skin, portrait, 1-up music, Lua and sounds that S_SKIN
    or his Lua names. A sound the level Lua also names stays in both packs,
    so each works alone."""
    character = {"SOC/32XSONIC.soc": CHARACTER.encode()}
    lua = {path: (HERE/name).read_bytes() for path, name in CHARACTER_LUA.items()}
    skin = (HERE/"S_SKIN").read_bytes()

    def sounds(text):
        names = re.findall(r"""["']sfx_(\w+)["']""", text) + re.findall(r"^DS\w+ = DS(\w+)$", text, re.M)
        return {f"Sounds/DS{name.upper()}.wav" for name in names} & files.keys()
    own = sounds(b"".join([skin, *lua.values()]).decode())
    shared = sounds(b"".join(v for k, v in files.items() if k.startswith("Lua/")).decode())
    shared.update(f"Sounds/DS{name.upper()}.wav" for name in level_effects)
    for key in sorted(own):
        character[key] = files[key] if key in shared else files.pop(key)
    character["Graphics/X32CHAR.png"] = files.pop("Graphics/X32CHAR.png")
    character["Music/O_32LIFE.ogg"] = files.pop("Music/O_32LIFE.ogg")
    character.update(lua)
    # S_SKIN must precede its animation lumps.
    character["Skins/32X/S_SKIN"] = skin
    character.update((k, v) for k, v in graphics.items() if k.startswith("Skins/"))
    return character


def write_pk3(files, output):
    output.parent.mkdir(parents=True, exist_ok=True)
    # Never leave a partial pack at the destination.
    temp = output.with_name(f".{output.name}.{os.getpid()}.tmp")
    try:
        _write_zip(files, temp)
        os.replace(temp, output)
    finally:
        temp.unlink(missing_ok=True)


def _write_zip(files, output):
    with zipfile.ZipFile(output, "w") as z:
        # SRB2 scans only the first contiguous range for each PK3 folder.
        for path, data in sorted(files.items(), key=lambda entry: entry[0].rsplit("/", 1)[0]):
            method = zipfile.ZIP_DEFLATED
            if path.endswith(".png") and art.png_size(data) == len(data):
                method = zipfile.ZIP_STORED
            z.writestr(zipfile.ZipInfo(path), data, compress_type=method)


def release_version(value):
    """Accept a semantic version (MAJOR.MINOR.PATCH, with optional v prefix and prerelease)."""
    match = re.fullmatch(
        r"[vV]?((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
        r"(?:-(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][A-Za-z0-9-]*)"
        r"(?:\.(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][A-Za-z0-9-]*))*)?)",
        value,
    )
    if not match:
        raise argparse.ArgumentTypeError("expected a semantic version such as 1.0.0, v1.0.0, or v1.0.0-rc.1")
    return "v" + match[1]


def pack_name(filename, version):
    if not version:
        return filename
    return f"{filename.removesuffix('.pk3')}_{version}.pk3"


def elemental_script(*, standalone):
    mode = "true" if standalone else "false"
    return f"local standalone = {mode}\n".encode() + (HERE/"elemental.lua").read_bytes()


def write_elemental(path):
    write_pk3({"Lua/elemental.lua": elemental_script(standalone=True)}, path)
    print(f"Built {path} (SRB32X Elemental Shield)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    inputs = parser.add_mutually_exclusive_group(required=True)
    inputs.add_argument("source", nargs="?", type=Path, help="v0.2a ZIP, 32X ROM, or big-endian WAD")
    inputs.add_argument("--elemental-only", action="store_true",
                        help=f"build only {ELEMENTAL_PACK} without a ROM or audio tools")
    parser.add_argument("-o", "--output", type=Path, default=Path("build"), metavar="DIR",
                        help="directory for the generated add-ons (default: %(default)s)")
    parser.add_argument("--release-version", type=release_version, metavar="VERSION",
                        help="append a semantic version to each PK3 filename, e.g. 1.0.0 adds _v1.0.0")
    parser.add_argument("--no-palette-sky", action="store_true",
                        help="leave PalettePostprocess free for other add-ons and use dithered skies in palette mode")
    parser.add_argument("--engine", type=Path,
                        help="SRB2 2.2.15 executable to photograph special stages and read music.pk3 for 32X menu and Continue music")
    parser.add_argument("--engine-data", type=Path,
                        help="directory with srb2.pk3 and music.pk3 (default: the executable's, or Resources in a macOS app)")
    parser.add_argument("--inspect", action="store_true", help="list maps without writing files")
    args = parser.parse_args()
    if args.elemental_only and (args.inspect or args.engine or args.engine_data):
        parser.error("--inspect, --engine, and --engine-data require a source archive")
    if not args.inspect:
        character_path = args.output / pack_name(CHARACTER_PACK, args.release_version)
        levels_path = args.output / pack_name(LEVEL_PACK, args.release_version)
        elemental_path = args.output / pack_name(ELEMENTAL_PACK, args.release_version)
        if args.output.suffix.lower() == ".pk3":
            names = elemental_path.name if args.elemental_only else (
                f"{character_path.name}, {levels_path.name}, and {elemental_path.name}")
            parser.error(f"-o names a directory: the converter writes {names} there")
        if args.output.exists() and not args.output.is_dir():
            parser.error(f"{args.output} is not a directory")
        if args.engine:
            # Before the slow build. A macOS app resolves to its executable.
            try:
                args.engine, args.engine_data = thumbnails.resolve_engine(args.engine, args.engine_data)
            except ValueError as exc:
                parser.error(f"--engine: {exc}")
        elif args.engine_data:
            args.engine_data = args.engine_data.expanduser().resolve()
            if not (args.engine_data / "music.pk3").is_file():
                parser.error(f"--engine-data: no music.pk3 in {args.engine_data}")
    try:
        if args.elemental_only:
            write_elemental(elemental_path)
            return
        lumps = load(args.source)
        if args.inspect:
            for name, fields in metadata(lumps).items():
                print(name, "-> MAP" + SLOTS.get(name, "??"), fields["title"], fields["music"])
            return
        check_tools()
        chsel_midi = chsel.load_midi(args.engine_data) if args.engine_data else None
        conti_midi = conti.load_midi(args.engine_data) if args.engine_data else None
        recat_midi = recat.load_midi(args.engine_data) if args.engine_data else None
        nitat_midi = nitat.load_midi(args.engine_data) if args.engine_data else None
        spec8_midi = spec8.load_midi(args.engine_data) if args.engine_data else None
        inter_midi = inter.load_midi(args.engine_data) if args.engine_data else None
        files, character, warnings = build(lumps, palette_sky=not args.no_palette_sky,
                                           chsel_midi=chsel_midi, conti_midi=conti_midi,
                                           recat_midi=recat_midi, nitat_midi=nitat_midi,
                                           spec8_midi=spec8_midi, inter_midi=inter_midi)
        if args.engine:
            # The ROM has no special-stage pictures. Photograph a draft of
            # the level pack with stock Sonic.
            palette = next(l for l in lumps if l.name == "PLAYPALS").read()[:768]
            with tempfile.TemporaryDirectory() as temp:
                draft = Path(temp) / "draft.pk3"
                write_pk3(files, draft)
                files.update(thumbnails.render(args.engine, draft, palette, SLOTS, args.engine_data))
        write_pk3(character, character_path)
        write_pk3(files, levels_path)
        write_elemental(elemental_path)
        for warning in sorted(warnings):
            print(warning, file=sys.stderr)
        print(f"Built {character_path} ({len(character)} files, 32X Sonic)")
        print(f"Built {levels_path} ({len(files)} files, {len(SLOTS)} source maps + credits)")
    except (OSError, ValueError, KeyError, IndexError, struct.error, zipfile.BadZipFile) as exc:
        parser.error(f"conversion failed: {exc}")
    except Exception as exc:
        # An unexpected ROM layout, or a converter bug. Keep the traceback
        # available for reports without showing it to everyone.
        if os.getenv("SRB32X_DEBUG"):
            raise
        parser.error(f"conversion failed ({exc.__class__.__name__}: {exc}); "
                     "set SRB32X_DEBUG=1 for details")


if __name__ == "__main__":
    main()
