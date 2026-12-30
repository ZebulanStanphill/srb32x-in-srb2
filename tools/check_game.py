"""Run the SRB2 Lua integration tests in disposable, offscreen sessions."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor, wait
import itertools
import os
from pathlib import Path
import random
import re
import signal
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from srb32x import offscreen  # noqa: E402
CAMPAIGN = [f"X{i}" for i in range(1, 8)]
SPECIAL = [f"Y{i}" for i in range(6)]
# Case name suffixes that change the loaded packs. Other cases load the
# level pack and the character pack in the --order given.
VARIANTS = {
    # The character pack alone on SRB2's own maps.
    "vanilla": "character",
    # The level pack alone, with stock characters.
    "levels": "levels",
    # Both packs, the character pack first.
    "reversed": "reversed",
    # Both core packs and SRB32X Elemental Shield.
    "combined": "combined",
}
# MAP01 starts on the same open ground as MAPX1. These tests spawn their
# own enemies, monitors, rings, springs and grab chains there. The launch
# case uses Arid Canyon 1 with either loadout.
VANILLA = ("handling", "curl", "chain", "pedal", "poses", "pedal-stock", "sounds", "lives", "lifesound",
           "lifesound-stock", "lifejingle", "lifejingle-stock", "shields", "shieldfallback", "homing", "lockon",
           "afterimages", "effects", "dash", "charge", "pickups", "ringplane", "springlock", "launch", "chaincap", "chaincap-stock")
REVERSED = ("damage", "rebound", "drown", "chain", "physics", "momentum", "airborne", "camera-auto", "springs",
            "bosses", "progress", "lifesound", "lifejingle")


def cases():
    # Require positive completion markers. SRB2 can return success even if
    # a Lua script fails to load or a +wait ends before the last assertion.
    for name, ticks in (("movement", 315), ("handling", 520), ("curl", 235),
                        ("chain", 220), ("objects", 125), ("pedal", 90)):
        yield name, [("X1", ticks)], [name + " failures = 0"]
    yield "poses", [("X1", 455)], ["poses 400 failures = 0"]
    yield "tally", [("X1", 180)], ["tally start checked", "tally cap checked"]
    yield "zero", [("X1", 50)], ["zero checks complete"]
    yield "starposts", [("X1", 600)], ["starposts spun "]
    yield "pedal-stock", [("X1", 90)], ["stock pedal failures = 0"]
    signs = ("X1", "X2", "X4", "X5", "X7")
    yield "sign", [(m, 88) for m in signs], [f"sign MAP{m} peak 150 final 4" for m in signs]
    yield "sign-stock", [("X1", 88), ("X2", 88)], [
        "sign MAPX1 peak 150 final 5 sonic", "sign MAPX2 peak 150 final 5 tails"]
    yield "sign-missing", [("X1", 88)], ["sign MAPX1 peak 150 final 3 nosign"]
    yield "vanillasign-vanilla", [("01", 23)], ["vanilla sign frame B"]
    yield "castle", [("X7", 144)], ["Castle failures = 0"]
    yield "steam", [("X4", 220)], ["steam failures = 0"]
    yield "greenflower", [("X1", 195), ("X2", 195)], ["GFZ1 failures = 0", "GFZ2 failures = 0"]
    walls = ["X1"]*7 + ["X4"] + ["X1"]*2 + ["X4"] + ["X1"]*3
    yield "walls", [(m, 115) for m in walls], [f"walls {skin} " for skin in (
        ["sonic"]*3 + ["tails"] + ["knuckles"]*4 + ["amy"] + ["fang"]*2 + ["sonic32x"]*3)] + ["walls failures = 0"]
    yield "lifts", [("X2", 475), ("X4", 475), ("Y5", 475)], [f"lift {i} " for i in (10, 12, 22, 86, 214, 215, 2)] + ["lift jump "]
    yield "drop", [("X5", 120)], ["drop ticks 30 "]
    yield "scrollers", [("X6", 150), ("X7", 150)], [
        "scrollers MAPX6 moves ", "scrollers MAPX7 moves "]
    yield "belts", [("X4", 200), ("X5", 200)], ["belts MAPX4 failures = 0", "belts MAPX5 failures = 0"]
    yield "movers", [("X5", 700)] + [("X5", 300)]*3, [
        "movers steps 590 failures = 0"] + [f"movers crush {kind} " for kind in (61, 53, 54)]
    yield "lightning", [("X7", 1400)], ["lightning "]
    slots = ("XC", "X5", "X2", "Y5", "XT")
    yield "replacements", [(m, 15) for m in slots] + [("X1", 25)], [
        f"replacement MAP{m}" for m in slots] + ["replacement secret checked"]
    yield "replacements-bare", [("X5", 15), ("X2", 15), ("XC", 15)], [
        "replacement MAPX5", "replacement MAPX2", "replacement MAPXC"]
    yield "replacements-seventh", [("01", 15)], ["replacement MAP01"]
    yield "secrets", [("X1", 30), ("X2", 52), ("XC", 12), ("X1", 235)], ["secrets failures = 0"]
    yield "credits", [("XC", 15)], ["emerald masks passed"]
    yield "creditskip", [("XC", 3900)], ["creditskip passed"]
    yield "route", [("X6", 4000)], ["route failures = 0"]
    yield "tokens", [("01", 4000)], ["tokens failures = 0"]
    yield "title", [("XC", 15)], ["title animation passed"]
    yield "titlemusic", [], ["title music passed"]
    yield "chselmusic", [], ["chselmusic loop ", "chselmusic failures = 0"]
    yield "contimusic", [], ["contimusic x1_pos ", "contimusic failures = 0"]
    yield "demos", [], [f"demo MAP{m} 1050 sonic32x" for m in ("X1", "X4", "Y1")]
    yield "spheres", [(m, 28) for m in SPECIAL], [f"spheres {i} failures = 0" for i in range(1, 7)]
    yield "music", [("X2", 260)], ["loop true jingle true resume true", "music failures = 0"]
    yield "jingles", [("X1", 300), ("XC", 15)], ["jingles failures = 0"]
    yield "sounds", [("X1", 30)], ["sounds checked sonic32x"]
    yield "sounds-stock", [("X1", 30)], ["sounds checked sonic"]
    yield "sstimeout", [("Y0", 60), ("Y5", 60)], ["sstimeout MAPY0 failures = 0", "sstimeout MAPY5 failures = 0"]
    for mode, skin, view in (("auto", "sonic32x", "32X"), ("manual", "sonic32x", "stock"),
                             ("stock", "sonic", "stock")):
        maps = ("X1", "X2", "X5")
        yield "camera-"+mode, [(m, 112) for m in maps], [
            f"camera MAP{m} {skin} {view} failures = 0" for m in maps]
    # The character pack is added during the level (see the script).
    yield "bosscamera", [("X3", 200)], ["bosscamera off "]
    for name, maps, ticks, marker in (
        ("animated", ("X1", "X4", "X7", "Y0"), 135, "animation"),
        ("graphics", CAMPAIGN+SPECIAL, 24, "art"),
        ("skies-stock", CAMPAIGN+SPECIAL, 21, "sky"),
        ("enemies", CAMPAIGN, 100, "census"),
    ):
        yield name, [(m, ticks) for m in maps], [
            f"{marker} MAP{m} {t}" for m in maps for t in ((8, 90) if name == "enemies" else ("",))]
    shapes = ("X1", "X2", "X4", "X5", "X7", "Y0", "Y5")
    yield "geometry", [(m, 155) for m in shapes], [f"geometry MAP{m} failures = 0" for m in shapes]
    every = CAMPAIGN + SPECIAL + ["XT", "XC"]
    yield "provenance", [(m, 64) for m in every], [f"provenance MAP{m} " for m in every]
    # SRB2's OpenGL renderer, offscreen (tools/preload.c, CONTRIBUTING.md).
    yield "opengl", [(m, 40) for m in every], [f"opengl polygons MAP{m}" for m in every]
    yield "actorcycles", [("X1", 170), ("X5", 265), ("X7", 540)], [
        "cycles MAPX1", "cycles MAPX5", "cycles MAPX7"]
    yield "rebound-stock", [("01", 90)], ["stock rebound failures = 0"]
    yield "rebound", [("X1", 560), ("X3", 70), ("X6", 70), ("X7", 200)], [
        f"rebound MAP{m} failures = 0" for m in ("X1", "X3", "X6", "X7")]
    # Behavior checks driven by real input (see CONTRIBUTING.md).
    yield "east", [("X1", 60)], ["east checks complete"]
    yield "ringplane", [("X1", 85)], ["ringplane failures = 0", "ring sparkle failures = 0"]
    yield "damage", [("X1", 620)], ["damage failures = 0"]
    yield "death", [("X1", 260), ("X7", 150)], [
        "death MAPX1 deaths 2", "death MAPX7 deaths 3", "death failures = 0"]
    yield "breath", [("X1", 425)], ["breath failures = 0"]
    yield "drown", [("X1", 560)], ["drown failures = 0"]
    yield "drownmusic", [("X1", 90)], ["drownmusic failures = 0"]
    yield "lifesound", [("X1", 285)], ["score sound checked", "tally jingle checked"]
    for case in ("lifesound-stock", "lifesound-levels"):
        yield case, [("X1", 190)], ["score sound checked"]
    for case in ("lifejingle", "lifejingle-stock", "lifejingle-levels"):
        yield case, [("X1", 170)], ["life jingle checked"]
    # Both packs loaded on SRB2's own Greenflower. The level pack must
    # leave stock Sonic's audio alone, even in Sound mode.
    yield "lifesound-base-stock", [("01", 190)], ["score sound checked"]
    yield "lifejingle-base-stock", [("01", 170)], ["life jingle checked"]
    yield "lifejingle-base", [("01", 170)], ["life jingle checked"]
    yield "lives", [("X1", 150)], ["lives failures = 0"]
    yield "shieldfallback", [("X1", 330)], ["shieldfallback failures = 0"]
    yield "shields", [("X1", 330)], ["shields failures = 0"]
    skins = ("sonic", "tails", "knuckles", "amy", "fang", "metalsonic")
    # A fresh SRB2 home has the first three skins. The campaign unlocks all six.
    for name, slot, roster in (("elemental", "01", skins[:3]),
                               ("elemental-levels", "X1", skins),
                               ("elemental-combined", "X1", skins),
                               ("elemental-first-combined", "X1", skins),
                               ("elemental-base-combined", "01", skins[:3])):
        yield name, [(slot, 200)]*len(roster), [f"elemental {skin} failures = 0" for skin in roster]
    yield "homing", [("X1", 280)], ["homing failures = 0"]
    yield "targets", [("X1", 1260)], ["targets failures = 0"]
    yield "lockon", [("X1", 175)], ["lockon failures = 0"]
    yield "effects", [("X1", 45)], ["effects failures = 0"]
    yield "afterimages", [("X1", 130)], ["afterimages failures = 0"]
    yield "charge", [("X1", 75)], ["charge failures = 0"]
    yield "dash", [("X1", 640)], ["dash failures = 0"]
    yield "airborne", [("X1", 475)], ["airborne failures = 0"]
    yield "pickups", [("X1", 120)], ["pickups lockout "]
    yield "chaincap", [("X1", 40)], ["chaincap sonic32x paid 13800 failures = 0"]
    yield "chaincap-stock", [("X1", 40)], ["chaincap sonic paid 31800 failures = 0"]
    for name, skin in (("respawn", "sonic32x"), ("respawn-stock", "sonic")):
        yield name, [("X1", 700)], [
            "respawn MAPX5 after ", "respawn MAPX4 after ", "respawn MAPX4 after ",
            f"respawn {skin} failures = 0"]
    yield "splash", [("X1", 235)], ["splash checked "]
    yield "springlock", [("X1", 140)], ["springlock failures = 0"]
    yield "launch", [("13", 300)], ["launch failures = 0"]
    yield "springs", [("X7", 120)], ["springs failures = 0"]
    yield "momentum", [("X1", 150)], ["momentum failures = 0"]
    yield "progress", [("X1", 2300)], ["progress failures = 0"]
    yield "savedata", [], []
    yield "records", [], []
    yield "soundtest", [], []
    for route in ("house", "emeralds"):
        yield "levelselect-"+route, [], []
    yield "stock", [], []
    yield "isolation", [], []
    # Needs a pack built with --engine for the special stages (README).
    yield "thumbnails", [("X1", 35)], ["thumbnails 13 failures = 0"]
    yield "bosses", [("X3", 595), ("X6", 595)], [
        "Eggmobile center beams 3", "Egg Slimer goop ", "capsule exit ", "capsule exit ",
        "boss music MAPX3 32BOSS then 32GFZ1", "boss music MAPX6 32BOSS then 32THZ1",
        "capsule MAPX3 animals 16 explosions 16", "capsule MAPX6 animals 16 explosions 16"]
    yield "deton", [("X1", 88)], ["deton failures = 0"]
    foes = [("X1", 200), ("X5", 500), ("X5", 60), ("X7", 400), ("X3", 420), ("X6", 720)]
    yield "foes", foes, [f"foes {kind} MAP{m} failures = 0" for kind, m in (
        ("sight", "X1"), ("turret", "X5"), ("deton", "X5"), ("hood", "X7"),
        ("bosses", "X3"), ("bosses", "X6"))]
    yield "glass", [("X5", 300), ("X7", 40)], [
        "glass line ", "glass turret MAPX5 ", "glass lines MAPX5 ", "glass lines MAPX7 "]
    fences = ("X1", "X5", "X7")
    yield "fences", [(m, 20) for m in fences], [f"fences MAP{m} " for m in fences]
    yield "capsule", [("X3", 1500)], ["capsule bot failures = 0"]
    physics = [("X1", 205), ("X3", 155), ("X6", 440), ("X7", 50)]
    yield "physics", physics, [f"physics MAP{m} failures = 0" for m, _ in physics]
    # Without the character pack SRB2 plays the title demos with Sonic.
    yield "demos-levels", [], [f"demo MAP{m} 1050 sonic" for m in ("X1", "X4", "Y1")]
    # Tokens on SRB2's own maps without the character pack.
    yield "tokens-levels", [("01", 4000)], ["tokens failures = 0"]


def all_cases():
    """The cases above, then their vanilla-map and reversed-order variants."""
    found = list(cases())
    yield from found
    for name, maps, markers in found:
        if name in VANILLA:
            yield (name+"-vanilla", [("01" if m == "X1" else m, t) for m, t in maps],
                   [marker.replace("MAPX1", "MAP01") for marker in markers])
    for name, maps, markers in found:
        if name in REVERSED:
            yield name+"-reversed", maps, markers
        if name == "rebound":
            yield name+"-combined", maps, markers


def split_name(name):
    """The test script's name, the case without its variant, and the variant."""
    base, _, variant = name.rpartition("-")
    if variant not in VARIANTS:
        base, variant = name, None
    return base.split("-")[0], base, variant


def packs(args, name):
    kind, _, variant = split_name(name)
    if kind == "elemental" and not variant:
        return [args.elemental]
    if variant == "vanilla":
        return [args.character]
    if variant == "levels":
        return [args.levels]
    pair = [args.levels, args.character]
    if variant == "reversed" or args.order == "character-first":
        pair.reverse()
    if name == "elemental-first-combined":
        return [args.elemental, *pair]
    if variant == "combined":
        pair.append(args.elemental)
    return pair


DRIVER = """-- Generated by tools/check_game.py. Change maps and quit by game tics.
local steps = {STEPS}
local step,tics,pending = 1,0,false
local function tick()
    if pending or not consoleplayer then return end
    tics = $+1
    if tics < steps[step][2] then return end
    step,pending = $+1,true
    COM_BufInsertText(consoleplayer,steps[step] and "map "..steps[step][1] or "quit")
end
addHook("MapLoad",function()
    if pending and steps[step] then pending,tics = false,0 end
end)
addHook("ThinkFrame",tick)
addHook("IntermissionThinker",tick)
"""


def run(args, name, maps, markers, home, env, log_name):
    kind, base, variant = split_name(name)
    loaded = packs(args, name)
    if kind == "savedata":
        return run_saves(args, log_name, home, env, loaded)
    if kind == "stock":
        return run_stock(args, log_name, home, env, loaded)
    if kind == "isolation":
        return run_isolation(args, log_name, home, env, loaded)
    if kind == "records":
        return run_records(args, log_name, home, env, loaded)
    if kind == "soundtest":
        return run_soundtest(args, log_name, home, env, loaded)
    if kind == "levelselect":
        return run_levelselect(args, log_name, home, env, loaded, base.split("-")[1])
    if kind == "bosscamera":
        loaded = [args.levels]
    if kind in ("creditskip", "chselmusic"):
        # tools/preload.c types the menu keys the script asks for.
        if not any(v in env for v in ("DYLD_INSERT_LIBRARIES", "LD_PRELOAD")):
            return [f"the {kind} case needs macOS or Linux"]
        env = dict(env, SRB32X_KEYS=str(home / "srb2" / "luafiles" / "keys.txt"))
    renderer = "software"
    if kind == "opengl":
        # tools/preload.c keeps the window off screen and dumps the polygons.
        if sys.platform != "darwin" or "DYLD_INSERT_LIBRARIES" not in env:
            return ["the opengl case needs macOS"]
        renderer = "opengl"
        env = dict(env, SDL_VIDEODRIVER="cocoa", SRB32X_OPENGL="1",
                   SRB32X_POLYGONS=str(home / "srb2" / "luafiles" / "polygons.txt"))
    script = ROOT / "tests" / (kind+".lua")
    if kind == "demos":
        with zipfile.ZipFile(args.levels) as archive:
            source = archive.read("Lua/demo.lua")
        routes = source[:source.index(b"-- The converter prepends")]
        data = routes + script.read_bytes()
        script = home / "democheck.lua"
        script.write_bytes(data)
    if kind in ("credits", "title"):
        with zipfile.ZipFile(args.levels) as archive:
            if kind == "credits":
                source = archive.read("Lua/credits.lua")
            else:
                source = archive.read("Lua/world.lua")
                source = source[source.index(b"-- The 32X title"):]
        data = script.read_bytes() + b"\n" + source
        script = home / (kind+"check.lua")
        script.write_bytes(data)
    if kind == "bosscamera":
        # addfile only reads from SRB2's own folders (d_main.c D_IsPathAllowed).
        addon = home / "srb2" / "addons" / args.character.name
        addon.parent.mkdir(parents=True)
        shutil.copyfile(args.character, addon)
        data = f"local CHARACTER = {str(addon)!r}\n".encode() + script.read_bytes()
        script = home / "bosscameracheck.lua"
        script.write_bytes(data)
    if kind == "provenance":
        names, errors = art_names(args)
        if errors:
            return errors
        tables = [f"local {key} = {{{','.join(f'[{n!r}]=true' for n in sorted(v))}}}"
                  for key, v in names.items()]
        walls = map_walls(args.levels)
        tables.append(f"local SIDES = {{{','.join(f'{k}={v!r}' for k, v in sorted(walls.items()))}}}")
        data = "\n".join(tables).encode() + b"\n" + script.read_bytes()
        script = home / "provenancecheck.lua"
        script.write_bytes(data)
    files = [*loaded, script]
    if base == "sign-missing":
        # A playable add-on with no SPR2_SIGN frames.
        addon = home / "nosign.pk3"
        with zipfile.ZipFile(args.character) as src, zipfile.ZipFile(addon, "w") as dst:
            dst.writestr("Skins/NoSign/S_SKIN", "name = nosign\nprefcolor = Blue\n")
            for entry in src.namelist():
                if entry.startswith("Skins/32X/") and not Path(entry).name.startswith(("S_SKIN", "SIGN")):
                    dst.writestr("Skins/NoSign/" + Path(entry).name, src.read(entry))
        files.insert(-1, addon)
    if kind == "replacements":
        # Reuse the small credits room so the old maps' sector indices are invalid.
        addon = home / "rooms.pk3"
        seventh = base == "replacements-seventh"
        headers = [] if seventh else ["MainCfg\nSStage_Start = 50\nSMPStage_Start = 50"]
        with zipfile.ZipFile(args.levels) as src, zipfile.ZipFile(addon, "w") as dst:
            bare = base == "replacements-bare"
            room = src.read("Maps/MAPX1.wad" if bare else "Maps/MAPXC.wad")
            slots = ["Y6"] if seventh else [slot for slot, _ in maps if slot != "X1"]
            for slot in slots:
                dst.writestr(f"Maps/MAP{slot}.wad", room)
                if bare:
                    continue
                headers.append(f"Level {slot}\nLevelName = Room\nMusic = 32CRED\nTypeOfLevel = Singleplayer,Co-op")
            dst.writestr("SOC/ROOMS.soc", "\n\n".join(headers)+"\n")
        files.insert(-1, addon)
    if kind == "tally":
        # Inspect the private tally without exporting test hooks in the add-on.
        instrumented = home / args.levels.name
        with zipfile.ZipFile(args.levels) as src, zipfile.ZipFile(instrumented, "w") as dst:
            for entry in src.infolist():
                data = src.read(entry)
                if entry.filename == "Lua/hud.lua":
                    data += b"\n" + script.read_bytes()
                dst.writestr(entry, data)
        files = [instrumented if pack == args.levels else pack for pack in loaded]
    if maps:
        # Count game tics, not console frames: under load SRB2 runs several
        # tics per frame, so a +wait could let a level end and send the next
        # +map into the intermission. The driver loads last, so each test's
        # hooks see a tic before the driver changes the map.
        steps = ",".join(f'{{"MAP{slot}",{wait}}}' for slot, wait in maps)
        driver = home / "driver.lua"
        driver.write_text(DRIVER.replace("STEPS", steps))
        files.append(driver)
    # These scripts set p.cmd before the packs' own PreThinkFrame hooks.
    if kind in ("skies", "pedal", "spheres", "damage", "death", "lives", "shields", "dash", "airborne",
                "progress", "springlock", "launch", "springs", "chain", "handling", "rebound", "splash", "creditskip",
                "walls"):
        files = files[len(loaded):][::-1] + loaded
    stock = base.endswith("-stock") or variant == "levels" or kind in ("bosscamera", "elemental")
    skin = "sonic" if stock else "sonic32x"
    if base == "sign-missing":
        skin = "nosign"
    cmd = ["+tutorialprompt", "off"] if kind == "chselmusic" else [
        "+skin", skin, "+cheats", "on"]
    # S_SoundPlaying only reports sounds when sound is enabled.
    if kind == "lifesound":
        cmd += ["+1upsound", "Sound"]
    if kind not in ("lifesound", "lifejingle", "music", "titlemusic", "chselmusic", "contimusic", "demos", "sounds", "bosses", "spheres", "sstimeout",
                    "jingles", "drown", "drownmusic", "dash", "actorcycles", "deton", "foes", "drop"):
        cmd += ["-nosound"]
    if kind == "titlemusic":
        cmd += ["+wait", "105"]
    if kind == "contimusic":
        cmd += ["+usecontinues", "on", "+map", "MAPX1", "+wait", "320", "+x32checkconti",
                "+map", "MAP01", "+wait", "320", "+x32checkconti", "+quit"]
    if kind == "demos":
        cmd += ["+rollingdemos", "on", "+wait", "5450"]
    if base.endswith("-manual"):
        cmd += ["+configanalog", "Off"]
    if kind == "opengl":
        cmd += ["-nomouse"]
    if maps:
        cmd += ["+map", "MAP"+maps[0][0]]
    elif kind not in ("chselmusic", "contimusic"):
        cmd += ["+quit"]
    log, code = launch(args, log_name, home, files, cmd, env, renderer)
    if kind == "opengl":
        return check_output(log, markers + ["opengl renderer OpenGL"], code) + check_polygons(args, log, home)
    # Without the character pack, SRB2 names the recordings' missing skin.
    allowed = ["WARNING: Skin 'sonic32x' not found."] if variant == "levels" and kind == "demos" else []
    return check_output(log, markers, code, allowed)


def check_polygons(args, log, home):
    """Compare the floor polygons the opengl case dumped with each map."""
    for line in ("preload: OpenGL windows stay off screen", "preload: OpenGL draws offscreen at 1920x1200"):
        if line not in log.splitlines():
            return [f"no line {line!r}: the window may have shown"]
    errors = []
    for name, lumps in sorted(map_lumps(args.levels).items()):
        dump = home / "srb2" / "luafiles" / f"polygons-{name}.txt"
        if not dump.is_file():
            errors.append(f"{name}: no polygons")
            continue
        if args.logs:
            shutil.copyfile(dump, args.logs / dump.name)
        found = plane_coverage(lumps, dump.read_text())
        errors += [f"{name} {e}" for e in found]
        if not found:
            print(f"opengl {name}: every sector's floor covered", flush=True)
    return errors


def art_names(args):
    """Texture, flat and patch names of the pack and srb2.pk3, and the pack's sprite frames.

    A converted name must never also exist in srb2.pk3, so SRB2 can only
    resolve it to the cartridge art and the pack never alters vanilla maps."""
    def names(path):
        found = {"Textures": set(), "Flats": set(), "Patches": set(), "TEXTURES": set()}
        frames = set()
        with zipfile.ZipFile(path) as archive:
            for entry in archive.namelist():
                folder, base = entry.split("/")[0], entry.rpartition("/")[2]
                stem = base.split(".")[0].upper()
                if "/" not in entry:
                    if stem == "TEXTURES":
                        text = archive.read(entry).decode("latin-1")
                        found["TEXTURES"].update(n.upper() for n in re.findall(
                            r'^\s*(?:WallTexture|Texture|Flat)\s+"?([^",\s]+)', text, re.M | re.I))
                elif folder in ("Textures", "Flats", "Patches"):
                    found[folder].add(stem)
                elif folder == "Sprites" and len(stem) >= 6:
                    # Frame letters past Z are case-sensitive.
                    lump = base.split(".")[0]
                    frames.add(lump[:5])
                    if len(lump) >= 8:
                        frames.add(lump[:4] + lump[6])
        return found, frames
    pack, frames = names(args.levels)
    vanilla, _ = names(args.data / "srb2.pk3")
    errors = [f"{folder} {name} also in srb2.pk3" for folder in pack
              for name in sorted(pack[folder] & set().union(*vanilla.values()))]
    textures = pack["Textures"] | pack["Flats"] | pack["TEXTURES"]
    return {"PACK": textures, "VANILLA": set().union(*vanilla.values()), "FRAMES": frames}, errors


def map_lumps(pack):
    """Each converted map of the pack, by name, as a dict of its lumps."""
    maps = {}
    with zipfile.ZipFile(pack) as archive:
        for entry in archive.namelist():
            found = re.fullmatch(r"Maps/(MAP\w\w)\.wad", entry)
            if not found:
                continue
            data = archive.read(entry)
            count, offset = struct.unpack_from("<II", data, 4)
            lumps = {}
            for i in range(count):
                start, size, name = struct.unpack_from("<II8s", data, offset + 16*i)
                lumps[name.rstrip(b"\0")] = data[start:start+size]
            maps[found[1]] = lumps
    return maps


def map_walls(pack):
    """The wall texture each sidedef of each converted map names, three
    digits per name, or --- for none and for text such as a colormap."""
    walls = {}
    for name, lumps in map_lumps(pack).items():
        codes = []
        for i in range(0, len(lumps[b"SIDEDEFS"]), 30):
            for texture in struct.unpack_from("<8s8s8s", lumps[b"SIDEDEFS"], i+4):
                texture = texture.rstrip(b"\0")
                codes.append(texture[2:].decode() if re.fullmatch(rb"XW\d{3}", texture) else "---")
        walls[name] = "".join(codes)
    return walls


def plane_coverage(lumps, dump):
    """Sectors whose OpenGL floor polygons do not cover them.

    `dump` is what tools/preload.c wrote for SRB32X_POLYGONS: each
    subsector's number and points, or NULL. SRB2's OpenGL renderer builds
    those polygons by cutting the map along the node lines and then the
    subsector's segs (hw_bsp.c). A subsector left without one shows no
    floor or ceiling, and one that a node line failed to cut spreads its
    floor over its neighbors. A sector's own area is the area its sides
    enclose. The cartridge leaves out some of a sector's segs where no
    wall shows, so the area its segs enclose, in the ZDoom extended nodes
    the converter writes, also counts. Allow a unit along the edges for
    slivers the renderer drops. A percentage of the sector area would
    hide a 34,632 square unit gap in Greenflower 1 sector 151. Keep the
    extra allowance for excess coverage (Castle Eggman 1 sector 83).
    Returns a list of errors."""
    nodes = lumps[b"NODES"]
    if nodes[:4] != b"XNOD":
        return ["NODES is not in ZDoom's extended format"]
    points = list(struct.iter_unpack("<hh", lumps[b"VERTEXES"]))
    vertices = [(x << 16, y << 16) for x, y in points]
    lines = list(struct.iter_unpack("<7H", lumps[b"LINEDEFS"]))
    sides = [s[0] for s in struct.iter_unpack("<28xH", lumps[b"SIDEDEFS"])]
    _, extra = struct.unpack_from("<II", nodes, 4)
    vertices += struct.iter_unpack("<ii", nodes[12:12+8*extra])
    at = 12 + 8*extra
    count, = struct.unpack_from("<I", nodes, at)
    sizes = struct.unpack_from(f"<{count}I", nodes, at+4)
    at += 4 + 4*count
    total, = struct.unpack_from("<I", nodes, at)
    segs = [struct.unpack_from("<IIHB", nodes, at+4+11*i) for i in range(total)]
    by_sides, by_segs, edges = Counter(), Counter(), Counter()
    for a, b, _flags, _special, _tag, front, back in lines:
        (x1, y1), (x2, y2) = points[a], points[b]
        for side, sign in ((front, -1), (back, 1)):
            if side != 0xFFFF:
                by_sides[sides[side]] += sign * (x1*y2 - x2*y1) / 2
                edges[sides[side]] += ((x2-x1)**2 + (y2-y1)**2) ** 0.5
    owner, first = [], 0
    for size in sizes:
        # SRB2 gives a subsector the sector of its first seg's side.
        _, _, line, side = segs[first]
        owner.append(sides[lines[line][5+side]])
        first += size
    for a, b, line, side in segs:
        (x1, y1), (x2, y2) = vertices[a], vertices[b]
        by_segs[sides[lines[line][5+side]]] -= (x1*y2 - x2*y1) / 2**33
    rows = dump.split("\n")
    if "end" not in rows:
        return ["the polygon dump has no end"]
    rows = rows[:rows.index("end")]
    if rows == ["missing"]:
        return ["the engine exports no polygons: not the OpenGL renderer?"]
    if len(rows) != count:
        return [f"{len(rows)} polygons for {count} subsectors"]
    drawn, empty = Counter(), Counter()
    for row in rows:
        number, *corners = row.split()
        sector = owner[int(number)]
        if corners == ["NULL"]:
            empty[sector] += 1
            continue
        corners = [tuple(map(float, p.split(","))) for p in corners]
        drawn[sector] += abs(sum(x1*y2 - x2*y1 for (x1, y1), (x2, y2)
                                 in zip(corners, corners[1:]+corners[:1]))) / 2
    errors = []
    for sector in sorted(set(by_sides) | set(by_segs) | set(drawn)):
        slack = max(64, edges[sector])
        excess = max(slack, by_sides[sector]/100)
        if not any(-slack <= drawn[sector] - area <= excess for area in (by_sides[sector], by_segs[sector])):
            holes = f", {empty[sector]} subsector(s) without one" if empty[sector] else ""
            errors.append(f"sector {sector}: polygons cover {drawn[sector]:.0f} map units, "
                          f"not {by_sides[sector]:.0f}{holes}")
    return errors


PORTS = itertools.count(random.randrange(16000, 30000, 1000))
# Seconds one SRB2 session may run.
TIMEOUT = 360
# The SRB2 processes this runner has started and not yet reaped. After an
# interrupt, `stopping` keeps new ones from starting.
SESSIONS = set()
SESSIONS_LOCK = threading.Lock()
stopping = False


class Interrupted(Exception):
    """The run was interrupted, so no new session starts."""


class TimedOut(Exception):
    def __init__(self, name, log):
        super().__init__(name)
        self.name, self.log = name, log


def launch(args, name, home, files, options, env, renderer="software"):
    # Give concurrent sessions different ports.
    cmd = [args.engine, "-home", home, "-nomasterserver", "-port", str(next(PORTS)),
           "-file", *files, "-window", "-width", "320", "-height", "200", "-"+renderer,
           "-nosplash", "-skipintro", "+fpscap", "35", *options]
    with SESSIONS_LOCK:
        if stopping:
            raise Interrupted
        # Its own session, so a Ctrl-C in the terminal reaches only the
        # runner, which then kills the sessions it started (stop_sessions).
        proc = subprocess.Popen(cmd, cwd=args.data, env=offscreen.environment(home, env),
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, start_new_session=True)
        SESSIONS.add(proc)
    timed_out = False
    try:
        try:
            output, _ = proc.communicate(timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            timed_out = True
            proc.kill()
            # The output read so far, and the rest up to the kill.
            output, _ = proc.communicate()
    except BaseException:
        proc.kill()
        proc.wait()
        raise
    finally:
        with SESSIONS_LOCK:
            SESSIONS.discard(proc)
    log = output.decode(errors="replace")
    if timed_out:
        log += f"\n[tools/check_game.py: killed after {TIMEOUT} seconds]\n"
    if args.logs:
        (args.logs / (name+".log")).write_text(log)
    if timed_out:
        raise TimedOut(name, log)
    return log, proc.returncode


def stop_sessions():
    """Start no more sessions and kill the running ones, by their PIDs."""
    global stopping
    with SESSIONS_LOCK:
        stopping = True
        for proc in SESSIONS:
            proc.kill()  # does nothing once the process is reaped


def map_name(number):
    if number < 100:
        return f"MAP{number:02d}"
    high, low = divmod(number-100, 36)
    return "MAP" + chr(ord("A")+high) + "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"[low]


def read_save(path):
    """Decode the single-player save written by p_saveg.c P_SaveGame."""
    data, pos = path.read_bytes(), 16
    if not data.startswith(b"version "):
        raise ValueError("no version header")

    def string(size):
        nonlocal pos
        end = data.find(b"\0", pos, pos+size)
        text = data[pos:end if end >= 0 else pos+size].decode()
        pos += len(text) + (end >= 0)
        return text
    number, emeralds = struct.unpack_from("<hH", data, pos)
    pos += 4
    folder = string(64)
    pos += 2  # NEWSKINSAVES marker
    skin, _bot = string(16), string(16)
    _gameovers, lives, score = struct.unpack_from("<BbI", data, pos)
    return dict(map=map_name(number & 8191), emeralds=emeralds-357, folder=folder,
                skin=skin, lives=lives, score=score)


def run_saves(args, log_name, home, env, loaded):
    """Start a new game in save slot 3 through the real menus, then load it."""
    if not any(v in env for v in ("DYLD_INSERT_LIBRARIES", "LD_PRELOAD")):
        return ["the savedata case needs macOS or Linux"]
    data = home / "srb2"
    env = dict(env, SRB32X_KEYS=str(data / "luafiles" / "keys.txt"))
    pattern = re.compile(r"32X savedata (\w+) (MAP\w+)(?: \w+)? lives (-?\d+) score (\d+) emeralds (\d+)$")
    errors, saves = [], []
    for phase, markers in (
        ("new", ["savedata new MAPX1 sonic32x", "savedata saved MAPX1", "savedata saved MAPY0",
                 "savedata reached MAPX2", "savedata failures = 0"]),
        ("load", ["savedata loaded MAPX2 sonic32x", "savedata saved MAPX2",
                  "savedata reached MAPX3", "savedata failures = 0"]),
    ):
        script = home / f"savedata-{phase}.lua"
        script.write_text(f'local phase = "{phase}"\n' + (ROOT/"tests"/"savedata.lua").read_text())
        log, code = launch(args, f"{log_name}-{phase}", home, [*loaded, script],
                           ["+tutorialprompt", "off", "-nosound"], env)
        errors += [f"{phase}: {e}" for e in check_output(log, markers, code)]
        lines = {(m[1], m[2]): dict(lives=int(m[3]), score=int(m[4]), emeralds=int(m[5]))
                 for m in map(pattern.match, log.splitlines()) if m}
        files = sorted(p.name for p in data.glob("*") if p.suffix in (".dat", ".ssg"))
        if files != ["srb32x.dat", "srb32x3.ssg"]:
            errors.append(f"{phase}: expected srb32x.dat and srb32x3.ssg, found {files}")
            break
        save = read_save(data / "srb32x3.ssg")
        saves.append(save)
        if save["folder"] != "srb32x" or save["skin"] != "sonic32x" or save["emeralds"] != 1:
            errors.append(f"{phase}: save {save}")
        if phase == "new":
            # Each clear saves Act 2 as the next act, the special stage
            # with its emerald. The tally's 50,000 can add a life.
            first = lines.get(("saved", "MAPX1"), {})
            if first.get("lives", 0) < 6 or first.get("score", 0) < 4560 or first.get("emeralds") != 0:
                errors.append(f"new: Greenflower 1 cleared with {first}")
            expected = dict(map="MAPX2", **lines.get(("saved", "MAPY0"), {}))
        else:
            resumed = lines.get(("loaded", "MAPX2"))
            old = {k: saves[0][k] for k in ("lives", "score", "emeralds")}
            if resumed != old:
                errors.append(f"load: resumed with {resumed}, saved {old}")
            expected = dict(map="MAPX3", **lines.get(("saved", "MAPX2"), {}))
            if expected.get("lives", 0) <= old["lives"] or expected.get("score", 0) <= old["score"]:
                errors.append(f"load: Greenflower 2 cleared with {expected}")
        actual = {k: save[k] for k in expected}
        if actual != expected:
            errors.append(f"{phase}: save records {actual}, expected {expected}")
    return errors


def run_records(args, log_name, home, env, loaded):
    """Unlock Record Attack through the real menus and a new game, then
    start Greenflower 1 in it with 32X Sonic and with stock Sonic."""
    if not any(v in env for v in ("DYLD_INSERT_LIBRARIES", "LD_PRELOAD")):
        return ["the records case needs macOS or Linux"]
    data = home / "srb2"
    env = dict(env, SRB32X_KEYS=str(data / "luafiles" / "keys.txt"))
    errors = []
    for phase, markers in (
        ("locked", ["records locked map ", "records locked failures = 0"]),
        ("unlock", ["records unlock map MAPX1 ", "records unlock map MAPX3 ",
                    "records unlock map MAPX4 ", "records unlock failures = 0"]),
        ("music", ["records music loop ", "records music failures = 0"]),
        ("marathon", ["records marathon loop ", "records marathon failures = 0"]),
        ("sonic32x", ["records sonic32x map MAPX1 sonic32x attacking true", "records sonic32x failures = 0"]),
        ("sonic", ["records sonic map MAPX1 sonic attacking true", "records sonic failures = 0"]),
    ):
        script = home / f"records-{phase}.lua"
        script.write_text(f'local phase = "{phase}"\n' + (ROOT/"tests"/"recordattack.lua").read_text())
        options = ["+tutorialprompt", "off"] + ([] if phase in ("music", "marathon") else ["-nosound"])
        log, code = launch(args, f"{log_name}-{phase}", home, [*loaded, script],
                           options, env)
        errors += [f"{phase}: {e}" for e in check_output(log, markers, code)]
        if errors:
            break
        if phase in ("sonic32x", "sonic"):
            # M_ChooseTimeAttack records every run.
            replays = [p.name for p in data.glob(f"replay/*/MAPX1-{phase}-last.lmp")]
            if not replays:
                errors.append(f"{phase}: no Record Attack replay of MAPX1")
    return errors


def sound_test(pack):
    """The pack's Sound Test entries in MUSICDEF order, and the names of
    those with a condition."""
    with zipfile.ZipFile(pack) as archive:
        text = archive.read("MUSICDEF").decode()
    entries, locked = [], set()
    for key, value in re.findall(r"^(\w+)(?: = | )(\S+)$", text, re.M):
        if key == "Lump":
            entries.append(value.lower())
        elif key.lower() == "soundtestcond" and value != "0":
            locked.add(entries[-1])
    return entries, locked


def run_soundtest(args, log_name, home, env, loaded):
    """Unlock the Sound Test through the real menus and a new game, then
    play every entry of the pack's from the last, before and after Castle
    Eggman 1 is beaten, and require the songs the pack's MUSICDEF names."""
    if not any(v in env for v in ("DYLD_INSERT_LIBRARIES", "LD_PRELOAD")):
        return ["the soundtest case needs macOS or Linux"]
    data = home / "srb2"
    env = dict(env, SRB32X_KEYS=str(data / "luafiles" / "keys.txt"))
    entries, locked = sound_test(args.levels)
    if locked != {"32cez1"}:
        return [f"MUSICDEF conditions on {sorted(locked)}, expected 32cez1"]
    # SRB2's own entries keep their titles: the pack names none of its songs.
    with zipfile.ZipFile(args.data / "music.pk3") as archive:
        vanilla = re.findall(r"^Lump (\w+)", archive.read("Music/MUSICDEF").decode(), re.M)
    if not vanilla or set(entries) & {name.lower() for name in vanilla}:
        return [f"MUSICDEF redefines {sorted(set(entries) & {n.lower() for n in vanilla})} of SRB2's"]
    # One more entry than the pack's, SRB2's last, which must not be a 32X song.
    count = len(entries) + 1
    errors = []
    for phase, markers in (
        ("unlock", ["soundtest unlock map MAPX1", "soundtest unlock map MAPX6",
                    "soundtest unlock map MAPXC", "soundtest unlock failures = 0"]),
        ("locked", ["soundtest locked played ", "soundtest locked failures = 0"]),
        ("castle", ["soundtest castle map MAPX1", "soundtest castle map MAPX7",
                    "soundtest castle map MAPXC", "soundtest castle failures = 0"]),
        ("open", ["soundtest open played ", "soundtest open failures = 0"]),
    ):
        script = home / f"soundtest-{phase}.lua"
        script.write_text(f'local phase, count = "{phase}", {count}\n' + (ROOT/"tests"/"soundtest.lua").read_text())
        options = ["+tutorialprompt", "off"] + (["-nosound"] if phase in ("unlock", "castle") else [])
        log, code = launch(args, f"{log_name}-{phase}", home, [*loaded, script], options, env)
        errors += [f"{phase}: {e}" for e in check_output(log, markers, code)]
        if errors:
            break
        if phase in ("locked", "open"):
            line = next(l for l in log.splitlines() if l.startswith(f"32X soundtest {phase} played "))
            played = line.split()[4:]
            # The Sound Test stops the title song when it opens.
            expected = ["-"] + [("-" if phase == "locked" and name in locked else name)
                                for name in reversed(entries)]
            if played[:-1] != expected or played[-1].startswith("32"):
                errors.append(f"{phase}: played {' '.join(played)}, expected {' '.join(expected)} "
                              "and then one of SRB2's")
            else:
                print(f"soundtest {phase} played {len(entries)} entries", flush=True)
    return errors


def run_levelselect(args, log_name, home, env, loaded, route):
    """Clear the game through the real menus and walk the Level Select,
    with Castle Eggman and the special stages locked. Then reach Castle
    Eggman by one route and walk it again (see the script)."""
    if not any(v in env for v in ("DYLD_INSERT_LIBRARIES", "LD_PRELOAD")):
        return ["the levelselect case needs macOS or Linux"]
    data = home / "srb2"
    env = dict(env, SRB32X_KEYS=str(data / "luafiles" / "keys.txt"))
    # What each walk must find for every map it reaches: the first acts of
    # Greenflower and Techno Hill open, Castle Eggman once reached and only
    # the special stage the route entered.
    acts = ["MAPX1", "MAPX4"]
    stages = [f"MAPY{i}" for i in range(6)]
    entered = ["MAPY0"] if route == "emeralds" else []

    def walk(phase, opened):
        return [f"levelselect {phase} walk ",
                *(f"levelselect {phase} {'open' if name in opened else 'closed'} {name}"
                  for name in [*acts, "MAPX7", *stages])]
    stage = ["levelselect after stage led to MAPX1"] if entered else []
    errors = []
    for phase, markers in (
        ("locked", ["levelselect locked map MAPX1", "levelselect locked map MAPX6",
                    "levelselect locked map MAPXC", *walk("locked", acts),
                    "levelselect locked failures = 0"]),
        ("route", ["levelselect route reached MAPX7", "levelselect route failures = 0"]),
        ("after", [*walk("after", [*acts, "MAPX7", *entered]), *stage,
                   "levelselect after failures = 0"]),
    ):
        script = home / f"levelselect-{phase}.lua"
        script.write_text(f'local phase, route = "{phase}", "{route}"\n'
                          + (ROOT/"tests"/"levelselect.lua").read_text())
        log, code = launch(args, f"{log_name}-{phase}", home, [*loaded, script],
                           ["+tutorialprompt", "off", "-nosound"], env)
        errors += [f"{phase}: {e}" for e in check_output(log, markers, code)]
        # The unlocks live in the pack's own game data, never SRB2's.
        files = sorted(p.name for p in data.glob("*.dat"))
        if files != ["srb32x.dat"]:
            errors.append(f"{phase}: expected only srb32x.dat, found {files}")
        if errors:
            break
    return errors


STOCK_SKINS = ("sonic", "tails", "knuckles")
STOCK_TICS = 300


def run_stock(args, log_name, home, env, loaded):
    """Replay tests/stock.lua's input for each stock character with both
    packs, with the level pack alone, with only its maps and SOC, with the
    character pack alone, and on Greenflower 1 without any, and require the
    same player on every tic (see the script)."""
    bare = home / "maps-only.pk3"
    with zipfile.ZipFile(args.levels) as source, zipfile.ZipFile(bare, "w") as target:
        for info in source.infolist():
            if not info.filename.startswith("Lua/"):
                target.writestr(info, source.read(info))
    script = ROOT / "tests" / "stock.lua"
    sessions = {"packs": (loaded, ("01", "X1")), "levels": ([args.levels], ("01", "X1")),
                "maps only": ([bare], ("01", "X1")), "character": ([args.character], ("01",)),
                "no pack": ([], ("01",))}
    errors = []
    for skin in STOCK_SKINS:
        traces = {}
        for label, (packs, maps) in sessions.items():
            folder = home / f"{skin}-{label.replace(' ', '-')}"
            folder.mkdir()
            steps = ",".join(f'{{"MAP{m}",{STOCK_TICS+20}}}' for m in maps)
            driver = folder / "driver.lua"
            driver.write_text(DRIVER.replace("STEPS", steps))
            options = ["+skin", skin, "+cheats", "on", "-nosound", "+map", "MAP"+maps[0]]
            log, code = launch(args, f"{log_name}-{skin}-{label.replace(' ', '-')}", folder,
                               [script, *packs, driver], options, env)
            markers = [f"stock MAP{m} {skin} traced {STOCK_TICS}" for m in maps]
            errors += [f"{skin} {label}: {e}" for e in check_output(log, markers, code)]
            for line in log.splitlines():
                if line.startswith("32X stock trace "):
                    _, _, _, name, _rest = line.split(" ", 4)
                    traces.setdefault((label, name), []).append(line)
        for name, left, right in (("MAP01", "packs", "no pack"), ("MAP01", "levels", "no pack"),
                                  ("MAP01", "maps only", "no pack"), ("MAP01", "character", "no pack"),
                                  ("MAPX1", "packs", "maps only"), ("MAPX1", "levels", "maps only")):
            a, b = traces.get((left, name), []), traces.get((right, name), [])
            if len(a) != STOCK_TICS or len(b) != STOCK_TICS:
                errors.append(f"{skin} {name}: {len(a)} tics {left}, {len(b)} {right}")
            elif a != b:
                n = next(i for i, (x, y) in enumerate(zip(a, b)) if x != y)
                errors.append(f"{skin} {name} {left} differs from {right}: {a[n]} / {b[n]}")
    if not errors:
        print(f"stock trajectories match for {', '.join(STOCK_SKINS)}", flush=True)
    return errors


def run_isolation(args, log_name, home, env, loaded):
    """Run tests/isolation.lua on SRB2's own maps with both packs, each pack
    alone and none, and require each session's checksums, tables, sounds,
    music, HUD items and screenshots to match the session without packs."""
    if not any(v in env for v in ("DYLD_INSERT_LIBRARIES", "LD_PRELOAD")):
        return ["the isolation case needs macOS or Linux"]
    sessions = {"no pack": [], "packs": loaded, "levels": [args.levels], "character": [args.character]}
    script = ROOT / "tests" / "isolation.lua"
    results, errors = {}, []
    for label, packs in sessions.items():
        folder = home / label.replace(" ", "-")
        shots = folder / "shots"
        shots.mkdir(parents=True)
        # tools/preload.c presses Enter in the credits for the script.
        keys = dict(env, SRB32X_KEYS=str(folder / "srb2" / "luafiles" / "keys.txt"))
        # Enough channels that no sound waits on another's real-time end.
        options = ["+skin", "sonic", "+cheats", "on", "+snd_channels", "128",
                   "+con_hudtime", "0", "+screenshot_option", "Custom",
                   "+screenshot_folder", str(shots), "+map", "MAP01"]
        log, code = launch(args, f"{log_name}-{label.replace(' ', '-')}", folder, [script, *packs], options, keys)
        errors += [f"{label}: {e}" for e in check_output(log, ["isolation finished"], code)]
        lines = [line for line in log.splitlines() if line.startswith("32X isolation ")]
        results[label] = lines, [path.read_bytes() for path in sorted(shots.glob("*.png"))]
    reference, pictures = results["no pack"]
    # One in each map and in each of the two results screens.
    if len(pictures) != 5:
        errors.append(f"no pack: {len(pictures)} screenshots, not 5")
    for label, (lines, shots) in results.items():
        if lines != reference:
            n = next((i for i, (x, y) in enumerate(zip(lines, reference)) if x != y), min(len(lines), len(reference)))
            errors.append(f"{label} differs from no pack at line {n}: "
                          f"{lines[n] if n < len(lines) else 'end'} / {reference[n] if n < len(reference) else 'end'}")
        for n, (shot, base) in enumerate(zip(shots, pictures)):
            if shot != base:
                errors.append(f"{label} screenshot {n+1} differs from no pack")
        if len(shots) != len(pictures):
            errors.append(f"{label}: {len(shots)} screenshots, {len(pictures)} without packs")
    if not errors:
        print(f"isolation matches on {len(reference)} lines and {len(pictures)} screenshots", flush=True)
    return errors


def exit_status(returncode):
    if returncode < 0:
        try:
            return f"killed by {signal.Signals(-returncode).name}"
        except ValueError:
            return f"killed by signal {-returncode}"
    # I_Error and a failed start exit with -1.
    return f"exit {returncode}" + (" (SRB2 error)" if returncode == 255 else "")


def check_output(log, markers, returncode, allowed=()):
    lines = log.splitlines()
    # SRB2 reports Lua errors as warnings with a traceback, and a fatal
    # error as I_Error(), then exits with -1. Report those first.
    fatal = [line for line in lines if line.startswith("I_Error(): ")]
    if returncode:
        fatal.append(exit_status(returncode))
    errors = fatal + [line for line in lines if line.strip() not in allowed and re.search(
        r"32X FAIL|failures = [1-9]|WARNING:|ERROR:|Unknown command|stack traceback", line)]
    for marker, count in Counter(markers).items():
        prefix = "32X " + marker.rstrip()
        if sum(line == prefix or line.startswith(prefix+" ") for line in lines) != count:
            errors.append(f"expected {count} result(s) starting with 32X {marker}")
    return errors


# The title music check compares the song position with the game clock
# while the game is still loading, so it needs real time and an idle CPU.
# It runs alone at real speed after the others. See CONTRIBUTING.md.
REAL_TIME = {"titlemusic"}
ALONE = {"titlemusic"}
# Cases whose checks meet P_Random: lightning, boss and enemy decisions,
# ring spill, debris, goop and Flicky releases. Title demos replay their
# own seeds, so the seed does not change them.
RANDOM = {"lightning", "bosses", "physics", "enemies", "actorcycles", "rebound", "damage",
          "momentum", "ringplane", "death", "movers", "lives", "shields", "homing", "lockon", "afterimages", "springs", "objects",
          "chain", "greenflower", "progress", "breath", "drown", "glass"}
SPEED = 3
SEED = 1


def cost(item):
    """Rough game tics, so the longest cases start first."""
    name, maps, _markers, _seed = item
    kind = split_name(name)[0]
    tics = sum(t for _, t in maps) + 70*len(maps) + {
        "demos": 5450, "savedata": 4000, "records": 4000, "soundtest": 4000, "levelselect": 5000, "stock": 10000}.get(kind, 105)
    return tics * (SPEED if name in REAL_TIME else 1)


def attempt(args, item, preload):
    name, maps, markers, seed = item
    env = {}
    if preload:
        env = dict(preload, SRB32X_SEED=str(seed),
                   SRB32X_SPEED=str(1 if name in REAL_TIME else args.speed))
    label = name if args.seeds == 1 else f"{name}.{seed}"
    began = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="srb32x-") as temp:
        try:
            errors = run(args, name, maps, markers, Path(temp), env, label)
        except TimedOut as exc:
            # The partial log is saved. Show what went wrong before the hang.
            lines = [line for line in exc.log.splitlines() if line.strip()]
            found = check_output(exc.log, [], 0)
            errors = [f"{exc.name}: no exit after {TIMEOUT} seconds", *found[:4],
                      *(["last output: " + lines[-2]] if len(lines) > 1 and not found else [])]
        except Interrupted:
            errors = ["interrupted"]
        except Exception as exc:
            # A bad pack or save, or a runner bug: fail this case only.
            frame = traceback.extract_tb(exc.__traceback__)[-1]
            errors = [f"runner error: {exc.__class__.__name__}: {exc} "
                      f"({Path(frame.filename).name}:{frame.lineno} in {frame.name})"]
            if args.logs:
                (args.logs / (label+".traceback.txt")).write_text(traceback.format_exc())
    return errors, time.monotonic() - began


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("engine", type=Path, help="path to the SRB2 executable or macOS app")
    parser.add_argument("--data", type=Path, help="working directory containing srb2.pk3")
    parser.add_argument("--levels", type=Path, default=ROOT/"build/SL_SRB32X.pk3",
                        help="level pack (default: %(default)s)")
    parser.add_argument("--character", type=Path, default=ROOT/"build/CL_SRB32X-Sonic.pk3",
                        help="character pack (default: %(default)s)")
    parser.add_argument("--elemental", type=Path, default=ROOT/"build/L_SRB32X-Elemental-Shield.pk3",
                        help="SRB32X Elemental Shield (default: %(default)s)")
    parser.add_argument("--order", choices=("levels-first", "character-first"), default="levels-first",
                        help="load order of the two packs (default: %(default)s); "
                             "the -reversed cases always load the character first")
    parser.add_argument("--logs", type=Path, help="save one log per test")
    parser.add_argument("--only", nargs="+", choices=[c[0] for c in all_cases()])
    parser.add_argument("-j", "--jobs", type=int, default=max(1, (os.cpu_count() or 1)*3//4),
                        help="sessions to run at once (default: three quarters of the CPU threads)")
    parser.add_argument("--speed", type=float, default=SPEED,
                        help=f"game clock factor for cases that allow it (default {SPEED})")
    parser.add_argument("--seed", type=int, default=SEED,
                        help=f"seed for SRB2's random numbers (default {SEED})")
    parser.add_argument("--seeds", type=int, default=1, metavar="K",
                        help="run the random-sensitive cases, or --only, with K seeds from --seed")
    args = parser.parse_args()
    if args.jobs < 1 or args.seeds < 1 or args.speed < 1:
        parser.error("--jobs, --seeds, and --speed must be at least 1")
    try:
        args.engine, args.data = offscreen.resolve_engine(args.engine, args.data, "--data")
    except ValueError as exc:
        parser.error(exc)
    if args.logs:
        args.logs.mkdir(exist_ok=True, parents=True)
    chosen = [c for c in all_cases() if c[0] in args.only] if args.only else list(all_cases())
    if args.seeds > 1 and not args.only:
        chosen = [c for c in chosen if split_name(c[0])[1] in RANDOM]
    required = {path for name, _, _ in chosen for path in packs(args, name)}
    for pack in ("levels", "character", "elemental"):
        path = getattr(args, pack)
        if path in required and not path.is_file():
            parser.error(f"no {pack} pack at {path}: build it or pass --{pack}")
        setattr(args, pack, path.resolve())
    items = [(*case, seed) for case in chosen for seed in range(args.seed, args.seed+args.seeds)]
    # A kill from another process stops the run like Ctrl-C.
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    failed, interrupted = [], False
    with tempfile.TemporaryDirectory(prefix="srb32x-preload-") as temp:
        try:
            preload = offscreen.build_preload(Path(temp))
            reason = "on this system"
        except offscreen.PreloadUnavailable as exc:
            # On macOS the library also keeps SRB2's error box off screen.
            if sys.platform == "darwin":
                parser.exit(2, f"{parser.prog}: error: {exc}\n")
            preload, reason = None, f"({exc})"
        if preload:
            print(f"seed {args.seed}" + (f" to {args.seed+args.seeds-1}" if args.seeds > 1 else "")
                  + f", speed {args.speed:g}, {args.jobs} jobs", flush=True)
        else:
            print(f"no preload library {reason}: real speed, unseeded", flush=True)
        pool, solo = ThreadPoolExecutor(args.jobs), ThreadPoolExecutor(1)
        try:
            order = sorted(range(len(items)), key=lambda n: cost(items[n]), reverse=True)
            futures = {n: pool.submit(attempt, args, items[n], preload)
                       for n in order if items[n][0] not in ALONE}
            others = list(futures.values())

            def after_others(item):
                wait(others)
                return attempt(args, item, preload)
            for n in order:
                if items[n][0] in ALONE:
                    futures[n] = solo.submit(after_others, items[n])
            # Report in case order as results arrive.
            for n, item in enumerate(items):
                errors, seconds = futures[n].result()
                name, seed = item[0], item[3]
                label = name if args.seeds == 1 else f"{name} seed {seed}"
                print("FAIL" if errors else "PASS", label, f"({seconds:.0f} s)", *errors[:6], flush=True)
                if errors:
                    failed.append(item)
        except KeyboardInterrupt:
            # Leaving the executors would wait for every queued case.
            signal.signal(signal.SIGINT, signal.SIG_IGN)
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            interrupted = True
            print("interrupted: stopping the SRB2 sessions", flush=True)
            stop_sessions()
        finally:
            for executor in (pool, solo):
                executor.shutdown(wait=False, cancel_futures=True)
            # The running cases end as soon as their sessions die, and
            # remove their home directories.
            pool.shutdown()
            solo.shutdown()
    if interrupted:
        print(f"stopped after {len(failed)} failure(s) reported", flush=True)
        raise SystemExit(130)
    if failed and preload:
        print("Reproduce a failure alone with:")
        for name, _maps, _markers, seed in failed:
            speed = "" if args.speed == SPEED or name in REAL_TIME else f" --speed {args.speed:g}"
            print(f"  python3 tools/check_game.py ENGINE --only {name} --seed {seed} -j 1{speed}")
    raise SystemExit(bool(failed))


if __name__ == "__main__":
    main()
