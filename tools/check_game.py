"""Run the SRB2 Lua integration tests in disposable, offscreen sessions."""
import argparse
from collections import Counter
import os
from pathlib import Path
import random
import re
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CAMPAIGN = [f"X{i}" for i in range(1, 8)]
SPECIAL = [f"Y{i}" for i in range(6)]


def cases():
    # Require positive completion markers. SRB2 can return success even if
    # a Lua script fails to load or a +wait ends before the last assertion.
    for name, ticks in (("movement", 315), ("handling", 380), ("curl", 155),
                        ("chain", 95), ("objects", 125), ("pedal", 90)):
        yield name, [("X1", ticks)], [name + " failures = 0"]
    yield "poses", [("X1", 455)], ["poses 400 failures = 0"]
    yield "pedal-stock", [("X1", 90)], ["stock pedal failures = 0"]
    signs = ("X1", "X2", "X4", "X5", "X7")
    yield "sign", [(m, 88) for m in signs], [f"sign MAP{m} peak 150 final 3" for m in signs]
    yield "castle", [("X7", 144)], ["Castle failures = 0"]
    yield "steam", [("X4", 125)], ["steam failures = 0"]
    yield "greenflower", [("X1", 195), ("X2", 195)], ["GFZ1 failures = 0", "GFZ2 failures = 0"]
    yield "lifts", [("X2", 475), ("X4", 475)], [f"lift {i} " for i in (10, 12, 22, 86, 214, 215)]
    yield "belts", [("X4", 200), ("X5", 200)], ["belts MAPX4 failures = 0", "belts MAPX5 failures = 0"]
    yield "movers", [("X5", 700)], ["movers steps 590 failures = 0"]
    yield "lightning", [("X7", 1400)], ["lightning "]
    yield "secrets", [("X1", 30), ("X2", 52), ("XC", 12), ("X1", 235)], ["secrets failures = 0"]
    yield "credits", [("XC", 15)], ["emerald masks passed"]
    yield "title", [("XC", 15)], ["title animation passed"]
    yield "titlemusic", [], ["title music passed"]
    yield "demos", [], [f"demo MAP{m} 1050" for m in ("X1", "X4", "Y1")]
    yield "spheres", [(m, 28) for m in SPECIAL], [f"spheres {i} failures = 0" for i in range(1, 7)]
    yield "music", [("X2", 235)], ["loop true jingle true resume true"]
    yield "sounds", [("X1", 22)], ["sounds checked sonic32x"]
    yield "sounds-stock", [("X1", 22)], ["sounds checked sonic"]
    for mode, skin, view in (("auto", "sonic32x", "32X"), ("manual", "sonic32x", "stock"),
                             ("stock", "sonic", "stock")):
        maps = ("X1", "X2", "X5")
        yield "camera-"+mode, [(m, 112) for m in maps], [
            f"camera MAP{m} {skin} {view} failures = 0" for m in maps]
    for name, maps, ticks, marker in (
        ("animated", ("X1", "X4", "X7", "Y0"), 135, "animation"),
        ("graphics", CAMPAIGN+SPECIAL, 24, "art"),
        ("skies-stock", CAMPAIGN+SPECIAL, 21, "sky"),
        ("enemies", CAMPAIGN, 100, "census"),
    ):
        yield name, [(m, ticks) for m in maps], [
            f"{marker} MAP{m} {t}" for m in maps for t in ((8, 90) if name == "enemies" else ("",))]
    yield "actorcycles", [("X1", 170), ("X5", 265), ("X7", 245)], [
        "cycles MAPX1", "cycles MAPX5", "cycles MAPX7"]
    yield "rebound-stock", [("X1", 22)], ["stock rebound failures = 0"]
    yield "rebound", [("X1", 180), ("X3", 35), ("X6", 35), ("X7", 22)], [
        f"rebound MAP{m} failures = 0" for m in ("X1", "X3", "X6", "X7")]
    yield "bosses", [("X3", 595), ("X6", 595)], [
        "Eggmobile center beams 3", "Egg Slimer goop ", "capsule exit ", "capsule exit ",
        "capsule MAPX3 animals 16 explosions 16", "capsule MAPX6 animals 16 explosions 16"]


def run(args, name, maps, markers, home):
    kind = name.split("-")[0]
    script = ROOT / "tests" / (kind+".lua")
    if kind == "demos":
        with zipfile.ZipFile(args.pack) as archive:
            source = archive.read("Lua/demo.lua")
        routes = source[:source.index(b"-- The converter prepends")]
        data = routes + script.read_bytes()
        script = home / "democheck.lua"
        script.write_bytes(data)
    if kind in ("credits", "title"):
        with zipfile.ZipFile(args.pack) as archive:
            if kind == "credits":
                source = archive.read("Lua/credits.lua")
            else:
                source = archive.read("Lua/world.lua")
                source = source[source.index(b"-- The 32X title"):]
        data = script.read_bytes() + b"\n" + source
        script = home / (kind+"check.lua")
        script.write_bytes(data)
    files = [args.pack, script]
    if kind in ("skies", "pedal", "spheres"):
        files.reverse()
    cmd = [args.engine, "-home", home, "-nomasterserver", "-port", str(random.randrange(16000, 32000)),
           "-file", *files, "-window", "-width", "320", "-height", "200", "-software",
           "-nosplash", "-skipintro", "+fpscap", "35", "+cheats", "on", "+skin",
           "sonic" if name.endswith("-stock") else "sonic32x"]
    if kind not in ("music", "titlemusic", "sounds", "bosses", "spheres"):
        cmd += ["-nosound"]
    if kind == "titlemusic":
        cmd += ["+wait", "105"]
    if kind == "demos":
        cmd += ["+rollingdemos", "on", "+wait", "5450"]
    if name.endswith("-manual"):
        cmd += ["+configanalog", "Off"]
    for slot, wait in maps:
        cmd += ["+map", "MAP"+slot, "+wait", str(wait)]
    env = dict(os.environ, HOME=str(home), SDL_MAC_BACKGROUND_APP="1",
               SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    result = subprocess.run(cmd+["+quit"], cwd=args.data, env=env, stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=360)
    log = result.stdout.decode(errors="replace")
    if args.logs:
        (args.logs / (name+".log")).write_text(log)
    return check_output(log, markers, result.returncode)


def check_output(log, markers, returncode):
    lines = log.splitlines()
    errors = [line for line in lines if re.search(
        r"32X FAIL|failures = [1-9]|WARNING:|ERROR:|Unknown command|stack traceback", line)]
    if returncode:
        errors.append(f"exit {returncode}")
    for marker, count in Counter(markers).items():
        prefix = "32X " + marker.rstrip()
        if sum(line == prefix or line.startswith(prefix+" ") for line in lines) != count:
            errors.append(f"expected {count} result(s) starting with 32X {marker}")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("engine", type=Path, help="path to the SRB2 executable")
    parser.add_argument("--data", type=Path, help="working directory containing srb2.pk3")
    parser.add_argument("--pack", type=Path, default=ROOT/"build/SCL_SRB32X.pk3")
    parser.add_argument("--logs", type=Path, help="save one log per test")
    parser.add_argument("--only", nargs="+", choices=[c[0] for c in cases()])
    args = parser.parse_args()
    args.engine = args.engine.resolve(strict=True)
    args.pack = args.pack.resolve(strict=True)
    if not args.data:
        args.data = args.engine.parent
        if args.data.name == "MacOS":
            args.data = args.data.parent / "Resources"
    if args.logs:
        args.logs.mkdir(exist_ok=True, parents=True)
    failed = 0
    for name, maps, markers in cases():
        if args.only and name not in args.only:
            continue
        with tempfile.TemporaryDirectory(prefix="srb32x-") as temp:
            try:
                errors = run(args, name, maps, markers, Path(temp))
            except subprocess.TimeoutExpired:
                errors = ["timed out"]
        print("FAIL" if errors else "PASS", name, *errors[:6], flush=True)
        failed += bool(errors)
    raise SystemExit(bool(failed))


if __name__ == "__main__":
    main()
