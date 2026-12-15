"""Build a deterministic SRB2 2.2 add-on from a local SRB32X v0.2a archive."""
import argparse
from pathlib import Path
import re
from statistics import median
import struct
import sys
import zipfile

from . import art
from .audio import audio, music_id
from .credits import cards
from .demo import replays
from .geometry import chain_paths, convert_map, records
from .source import load, maps, metadata

HERE = Path(__file__).parent
COURSE = ["MAP01", "MAP02", "MAP03", "MAP04", "MAP05", "MAP06", "MAP10"]
SPECIAL = [f"MAP{i}" for i in range(60, 66)]
SLOTS = {**{name: f"X{i}" for i, name in enumerate(COURSE, 1)},
         **{name: f"Y{i}" for i, name in enumerate(SPECIAL)}, "MAP30": "XT"}
# 32X title turns 1/512 revolution per frame at 20 Hz. SRB2 uses
# 1/64 degree per tic at 35 Hz, rounded to the nearest integer.
MAINCFG = """MainCfg
GameData = srb32x.dat
ExtraLifeTics = 116
NumDemos = 3
DemoDelayTime = 0
DemoIdleTime = 630
TitleMap = XT
TitleScrollXSpeed = 26
TitlePicsMode = User
TitlePicsName = X32TITLE
TitlePicsScale = 1
TitlePicsX = 40
TitlePicsY = 8
SPStage_Start = X1
SStage_Start = Y0
SMPStage_Start = Y0

Character
SkinName = sonic32x
PicName = X32CHAR
DisplayName = 32X Sonic
TagTextColor = SKINCOLOR_BLUE
TagOutlineColor = SKINCOLOR_YELLOW
PlayerText = Jump twice to home in. Hold Spin to charge a dash.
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
"""


def sky_id(name, fields):
    # The title and special stages reuse layers at different elevations.
    if name == "MAP30" or name in SPECIAL:
        return 3200 + int(fields["mapnumber"])
    return 3200 + int(fields["sky"][3:])


def header(name, fields):
    slot = SLOTS[name]
    special = name in SPECIAL
    next_map = "MAP10" if name == "MAP06" else fields.get("next")
    title = fields["title"]
    if not re.fullmatch(r"[a-zA-Z0-9 .'-]{1,32}", title):
        raise ValueError(f"bad level title for {name}")
    values = {
        "LevelName": title, "TypeOfLevel": "Singleplayer,Co-op",
        "NextLevel": SLOTS[next_map] if next_map else "Title",
        "SkyNum": sky_id(name, fields),
        "Music": music_id(fields["music"]), "MusicInter": "_CLEAR",
        "LevelSelect": 1, "NoVisitNeeded": "true",
    }
    if special:
        values.update(NoZone="true", SpecialStageTime=int(fields["timelimit"]),
                      SpecialStageSpheres=int(fields["spheresneeded"]))
    elif name == "MAP30":
        values.update(NoZone="true", LevelSelect=0)
    else:
        values.update(Act=int(fields["act"]), SaveGame="true")
    if name == "MAP10":
        values["NextLevel"] = "XC"
    if "afterbossmusic" in fields:
        values.update(MusicPostBoss=music_id(fields["afterbossmusic"]), BonusType="Boss",
                      WarningTitle="true", StartRings=10)
    if "weather" in fields:
        values.update(Weather=int(fields["weather"]))
    return f"Level {slot}\n" + "".join(f"{k} = {v}\n" for k, v in values.items())


def build(lumps):
    stages = maps(lumps)
    info = metadata(lumps)
    if set(stages) != SLOTS.keys() or info.keys() != SLOTS.keys():
        raise ValueError("expected the complete v0.2a map set, including MAP10, MAP30 and MAP60–65")
    lookup = {l.name: l for l in lumps}
    palette = lookup["PLAYPALS"].read()[:768]
    warnings = set()
    files = {}
    patches = dict(art.sprite_pairs(lumps))
    walls, flats = art.materials(lumps, files, palette, patches)
    triggers = []
    secrets = []
    for name, slot in SLOTS.items():
        fields = info[name]
        sky = fields["sky"].upper()
        path = f"Textures/SKY{sky_id(name, fields)}.png"
        if path not in files:
            # Freeze the independent parallax layers at a representative
            # outdoor camera height, using the 32X chase view's eye offset.
            floors = [s[0] for s in records(stages[name], "SECTORS", "<hh5Bx") if s[3] == 255]
            eye_z = int(median(floors)) + 81 if floors else 0
            files[path] = art.sky(lookup, sky, palette, fields, eye_z)
        breaks, contacts = [], []
        files[f"Maps/MAP{slot}.wad"] = convert_map(slot, stages[name], walls, flats, warnings, breaks, contacts)
        if contacts:
            indices = ",".join(f"[{i}]=true" for i in contacts)
            secrets.append(f"MAP{slot}={{{indices}}}")
        if breaks:
            triggers.append(f"MAP{slot}={{" + ",".join(breaks) + "}")
    data = "local breakables = {\n" + ",\n".join(triggers) + "\n}\n"
    files["Lua/world.lua"] = data.encode() + (HERE/"world.lua").read_bytes()
    data = "local contacts = {" + ",".join(secrets) + "}\n"
    files["Lua/secrets.lua"] = data.encode() + (HERE/"secrets.lua").read_bytes()
    paths = chain_paths(stages["MAP10"])
    data = "local paths = {\n" + "".join(
        f"    [{i}]={{" + ",".join(map(str, path)) + "},\n" for i, path in paths.items()) + "}\n"
    files["Lua/chains.lua"] = data.encode() + (HERE/"chains.lua").read_bytes()
    files["Lua/32X.lua"] = (HERE/"player.lua").read_bytes()
    files["Lua/camera.lua"] = (HERE/"camera.lua").read_bytes()
    files["Lua/enemies.lua"] = (HERE/"enemies.lua").read_bytes()
    # Reuse the title backdrop's empty play area behind the full-screen cards.
    files["Maps/MAPXC.wad"] = convert_map("XC", stages["MAP30"], walls, flats, warnings, [])
    files["Lua/credits.lua"] = (HERE/"credits.lua").read_bytes()
    cards(lookup, files, palette)
    files["SOC/32X.soc"] = "\n".join([MAINCFG] + [header(k, info[k]) for k in SLOTS] + [CREDITS]).encode()
    files.update(replays(lookup, files, SLOTS))
    art.interface(lookup, files, palette, SLOTS)
    audio(lumps, files)
    # S_SKIN must precede its animation lumps and follow the global sprites.
    graphics = {}
    art.sprites(lumps, graphics, palette, patches)
    files.update((k, v) for k, v in graphics.items() if not k.startswith("Skins/"))
    files["Skins/32X/S_SKIN"] = (HERE/"S_SKIN").read_bytes()
    files.update((k, v) for k, v in graphics.items() if k.startswith("Skins/"))
    return files, warnings


def write_pk3(files, output):
    output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(output, "w") as z:
        # SRB2 scans only the first contiguous range for each PK3 folder.
        for path, data in sorted(files.items(), key=lambda entry: entry[0].rsplit("/", 1)[0]):
            z.writestr(zipfile.ZipInfo(path), data, compress_type=zipfile.ZIP_DEFLATED)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="v0.2a ZIP, 32X ROM or big-endian WAD")
    parser.add_argument("-o", "--output", type=Path, default=Path("build/SCL_SRB32X.pk3"))
    parser.add_argument("--inspect", action="store_true", help="list maps without writing files")
    args = parser.parse_args()
    try:
        lumps = load(args.source)
        if args.inspect:
            for name, fields in metadata(lumps).items():
                print(name, "-> MAP" + SLOTS.get(name, "??"), fields["title"], fields["music"])
            return
        if args.output.resolve() == args.source.resolve() or args.output.suffix.lower() != ".pk3":
            parser.error("choose a separate .pk3 output file")
        files, warnings = build(lumps)
        write_pk3(files, args.output)
        for warning in sorted(warnings):
            print(warning, file=sys.stderr)
        print(f"Built {args.output} ({len(files)} files, {len(SLOTS)} source maps + credits)")
    except (OSError, ValueError, KeyError, IndexError, struct.error, zipfile.BadZipFile) as exc:
        parser.error(f"conversion failed: {exc}")


if __name__ == "__main__":
    main()
