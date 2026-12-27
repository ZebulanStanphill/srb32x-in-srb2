#!/usr/bin/env python3
"""Build, verify, and stage versioned SRB32X in SRB2 release add-ons."""
import argparse
import hashlib
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from srb32x.__main__ import (  # noqa: E402
    CHARACTER_PACK,
    COURSE,
    ELEMENTAL_PACK,
    LEVEL_PACKS,
    SLOTS,
    SPECIAL,
    pack_name,
    release_version,
)
from srb32x.offscreen import resolve_engine  # noqa: E402

CHECKSUMS_FILE = "SHA256SUMS.txt"
NOTES_FILE = "RELEASE_NOTES.md"
CAMPAIGN_THUMBS = tuple(f"Graphics/MAP{SLOTS[name]}P.png" for name in COURSE)
SPECIAL_THUMBS = tuple(f"Graphics/MAP{SLOTS[name]}P.png" for name in SPECIAL)
OPUS_CASES = (
    "music",
    "jingles",
    "titlemusic",
    "soundtest",
    "thumbnails",
    "elemental-combined",
    "rebound-combined",
)
CODEC_MARKERS = {"vorbis": b"\x01vorbis", "opus": b"OpusHead"}


def expected_packs(version, *, elemental_only=False):
    """Return the ordered PK3 filenames for a release."""
    if elemental_only:
        return [pack_name(ELEMENTAL_PACK, version)]
    return [
        pack_name(LEVEL_PACKS["vorbis"], version),
        pack_name(LEVEL_PACKS["opus"], version),
        pack_name(CHARACTER_PACK, version),
        pack_name(ELEMENTAL_PACK, version),
    ]


def git_status_dirty(root=ROOT):
    """Return porcelain status lines when the repository has uncommitted changes."""
    result = subprocess.run(
        ["git", "status", "--porcelain"],
        cwd=root,
        capture_output=True,
        text=True,
        check=True,
    )
    return [line for line in result.stdout.splitlines() if line.strip()]


def sha256_file(path):
    """Compute the lowercase hex SHA-256 digest of a file."""
    digest = hashlib.sha256()
    with Path(path).open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def format_checksums(folder, filenames):
    """Build standard sha256sum-compatible lines sorted by filename."""
    folder = Path(folder)
    lines = [f"{sha256_file(folder / name)}  {name}" for name in sorted(filenames)]
    return "\n".join(lines) + "\n"


def verify_checksums(folder, filenames):
    """Verify SHA256SUMS.txt matches the exact set of expected files and digests."""
    folder = Path(folder)
    sums_path = folder / CHECKSUMS_FILE
    if not sums_path.is_file():
        raise ValueError(f"missing {sums_path}")
    recorded = {}
    for lineno, raw in enumerate(sums_path.read_text(encoding="utf-8").splitlines(), 1):
        if not raw.strip():
            continue
        parts = raw.split("  ", 1)
        if len(parts) != 2 or len(parts[0]) != 64 or any(c not in "0123456789abcdef" for c in parts[0]):
            raise ValueError(f"{sums_path}:{lineno}: invalid SHA-256 entry")
        digest, name = parts
        if name in recorded:
            raise ValueError(f"{sums_path}:{lineno}: duplicate entry for {name}")
        recorded[name] = digest
    expected = set(filenames)
    if set(recorded) != expected:
        missing = sorted(expected - set(recorded))
        extra = sorted(set(recorded) - expected)
        details = []
        if missing:
            details.append("missing " + ", ".join(missing))
        if extra:
            details.append("unexpected " + ", ".join(extra))
        raise ValueError(f"{sums_path} does not match expected packs ({'; '.join(details)})")
    for name in sorted(expected):
        path = folder / name
        if not path.is_file():
            raise ValueError(f"missing {path}")
        actual = sha256_file(path)
        if actual != recorded[name]:
            raise ValueError(f"SHA-256 mismatch for {name}: expected {recorded[name]}, got {actual}")
    return recorded


def verify_pk3(path, *, required_entries=(), music_codec=None):
    """Verify that a PK3 exists, is a valid ZIP archive, and contains required lumps."""
    path = Path(path)
    if not path.is_file():
        raise ValueError(f"missing {path}")
    if path.stat().st_size == 0:
        raise ValueError(f"empty archive {path}")
    try:
        with zipfile.ZipFile(path, "r") as archive:
            bad = archive.testzip()
            if bad is not None:
                raise ValueError(f"corrupt entry {bad} in {path}")
            names = set(archive.namelist())
            missing = [entry for entry in required_entries if entry not in names]
            if missing:
                raise ValueError(
                    f"{path.name} is missing {len(missing)} required entry(s): {', '.join(missing[:4])}"
                )
            if music_codec is not None:
                tracks = sorted(name for name in names if name.startswith("Music/") and name.endswith(".ogg"))
                if not tracks:
                    raise ValueError(f"{path.name} contains no Music/*.ogg tracks")
                marker = CODEC_MARKERS[music_codec]
                for track in tracks:
                    header = archive.read(track)[:64]
                    if not header.startswith(b"OggS") or marker not in header:
                        raise ValueError(f"{path.name}: {track} is not Ogg {music_codec}")
    except zipfile.BadZipFile as exc:
        raise ValueError(f"invalid PK3 {path}: {exc}") from exc


def check_no_stray_pk3s(folder, expected):
    """Fail if the release directory contains PK3s from another version or build."""
    folder = Path(folder)
    if not folder.exists():
        return
    stray = sorted(p.name for p in folder.glob("*.pk3") if p.name not in set(expected))
    if stray:
        raise ValueError(f"{folder} contains unexpected PK3 file(s): {', '.join(stray)}")


def atomic_copy(src, dest):
    dest = Path(dest)
    tmp = dest.with_name(f".{dest.name}.{os.getpid()}.tmp")
    try:
        shutil.copy2(src, tmp)
        os.replace(tmp, dest)
    finally:
        tmp.unlink(missing_ok=True)


def atomic_write_text(dest, text):
    dest = Path(dest)
    tmp = dest.with_name(f".{dest.name}.{os.getpid()}.tmp")
    try:
        tmp.write_text(text, encoding="utf-8")
        os.replace(tmp, dest)
    finally:
        tmp.unlink(missing_ok=True)


def format_size(num_bytes):
    """Format a byte count concisely for release notes."""
    if num_bytes >= 1024 * 1024:
        return f"{num_bytes / (1024 * 1024):.1f} MB"
    if num_bytes >= 1024:
        return f"{num_bytes / 1024:.1f} KB"
    return f"{num_bytes} B"


def render_release_notes(version, folder, filenames, *, elemental_only=False, missing_thumbnails=False):
    """Render draft GitHub release notes for the staged PK3 files."""
    folder = Path(folder)
    descriptions = {
        pack_name(LEVEL_PACKS["vorbis"], version): (
            "Campaign, enemies, graphics, Vorbis music (recommended for Windows and mixed-platform groups), "
            "title demos, and credits"
        ),
        pack_name(LEVEL_PACKS["opus"], version): (
            "Smaller campaign pack with Opus music (requires an SRB2 2.2.15 build with Opus support)"
        ),
        pack_name(CHARACTER_PACK, version): (
            "32X Sonic, his moves, sounds, 1-up jingle, and chase camera on any map"
        ),
        pack_name(ELEMENTAL_PACK, version): (
            "Optional add-on that changes SRB2’s vanilla Elemental Shield stomp outside 32X maps so you land on "
            "floors without a hop and bounce off enemies and monitors"
        ),
    }
    rows = [
        f"| `{name}` | {format_size((folder / name).stat().st_size)} | {descriptions[name]} |"
        for name in filenames
    ]
    checksums = format_checksums(folder, filenames).rstrip()
    lines = [
        f"# SRB32X in SRB2 {version}",
        "",
        "Play the **SRB32X v0.2a campaign** in **SRB2 2.2.15**.",
        "",
        "## Add-ons",
        "",
        "| File | Size | Description |",
        "| --- | ---: | --- |",
        *rows,
        "",
    ]
    if elemental_only:
        lines.extend([
            "Load this pack in SRB2’s **Addons** menu. It works on its own for characters that use SRB2’s "
            "standard shield abilities.",
            "",
        ])
    else:
        lines.extend([
            "## Quick start",
            "",
            "- Load **one** level pack (`SL_SRB32X` or `SL_SRB32X-Opus`) and the character pack "
            "(`CL_SRB32X-Sonic`) in either order for the full experience. Each pack also works on its own.",
            "- Load only one version of each pack.",
            "- Elemental Shields in 32X levels always use the 32X behavior. Load `L_SRB32X-Elemental-Shield` "
            "only if you also want the stomp changes on vanilla Elemental Shields outside 32X maps.",
            "- For the original OpenGL sky colors, enable **Shaders** and **Sky dome** with filtering set to "
            "**Nearest**. You can leave **Palette rendering** on.",
            "- For 32X Sonic’s chase camera, choose **Automatic** in the play style settings. Bind **Custom 1** "
            "for the gas pedal.",
            "",
        ])
        if missing_thumbnails:
            lines.extend([
                "> [!WARNING]",
                "> Built without `--engine`: special-stage level-select thumbnails are omitted.",
                "",
            ])
    lines.extend([
        "## SHA-256 checksums",
        "",
        "```text",
        checksums,
        "```",
        "",
    ])
    return "\n".join(lines)


def run_step(cmd, *, env=None, label=None):
    """Run a subprocess command, streaming output directly."""
    if label:
        print(f"==> {label}", flush=True)
    subprocess.run(cmd, cwd=ROOT, env=env, check=True)


def stage_packs(version, stage_root, *, source=None, engine=None, engine_data=None,
                elemental_only=False, allow_missing_thumbnails=False):
    """Build and verify versioned PK3s into a ready directory inside stage_root."""
    expected = expected_packs(version, elemental_only=elemental_only)
    ready = Path(stage_root) / "ready"
    ready.mkdir(parents=True, exist_ok=True)
    required_level_thumbs = CAMPAIGN_THUMBS if allow_missing_thumbnails else (CAMPAIGN_THUMBS + SPECIAL_THUMBS)

    if elemental_only:
        stage = Path(stage_root) / "elemental"
        stage.mkdir()
        run_step(
            [sys.executable, "-m", "srb32x", "--elemental-only",
             "--release-version", version, "-o", str(stage)],
            label=f"Building {expected[0]}",
        )
        elem_name = expected[0]
        verify_pk3(stage / elem_name, required_entries=("Lua/elemental.lua",))
        staged_files = {elem_name: stage / elem_name}
    else:
        vorbis_stage = Path(stage_root) / "vorbis"
        opus_stage = Path(stage_root) / "opus"
        vorbis_stage.mkdir()
        opus_stage.mkdir()
        engine_args = []
        if engine:
            engine_args.extend(["--engine", str(engine)])
        if engine_data:
            engine_args.extend(["--engine-data", str(engine_data)])

        run_step(
            [sys.executable, "-m", "srb32x", str(source), "--release-version", version,
             "--music-codec", "vorbis", "-o", str(vorbis_stage), *engine_args],
            label=f"Building Vorbis release packs ({version})",
        )
        run_step(
            [sys.executable, "-m", "srb32x", str(source), "--release-version", version,
             "--music-codec", "opus", "-o", str(opus_stage), *engine_args],
            label=f"Building Opus release pack ({version})",
        )

        vorbis_name = pack_name(LEVEL_PACKS["vorbis"], version)
        opus_name = pack_name(LEVEL_PACKS["opus"], version)
        char_name = pack_name(CHARACTER_PACK, version)
        elem_name = pack_name(ELEMENTAL_PACK, version)

        for shared in (char_name, elem_name):
            if sha256_file(vorbis_stage / shared) != sha256_file(opus_stage / shared):
                raise ValueError(f"{shared} differed between Vorbis and Opus builds")

        verify_pk3(vorbis_stage / vorbis_name, required_entries=required_level_thumbs, music_codec="vorbis")
        verify_pk3(opus_stage / opus_name, required_entries=required_level_thumbs, music_codec="opus")
        verify_pk3(
            vorbis_stage / char_name,
            required_entries=("SOC/32XSONIC.soc", "Skins/32X/S_SKIN", "Music/O_32LIFE.ogg"),
            music_codec="vorbis",
        )
        verify_pk3(vorbis_stage / elem_name, required_entries=("Lua/elemental.lua",))

        staged_files = {
            vorbis_name: vorbis_stage / vorbis_name,
            opus_name: opus_stage / opus_name,
            char_name: vorbis_stage / char_name,
            elem_name: vorbis_stage / elem_name,
        }

    for name in expected:
        shutil.copy2(staged_files[name], ready / name)
    return ready, expected


def run_tests(version, pack_dir, *, source=None, engine=None, engine_data=None,
              elemental_only=False, skip_game_tests=False, jobs=None, check_logs=None):
    """Run Python unit tests and SRB2 offscreen integration tests on the built release packs."""
    env = dict(os.environ)
    if source and not elemental_only:
        env["SRB32X_INPUT"] = str(Path(source).expanduser().resolve())
    run_step([sys.executable, "-m", "unittest", "-v"], env=env, label="Running Python unit tests")

    if skip_game_tests or not engine:
        return

    base_cmd = [sys.executable, str(ROOT / "tools" / "check_game.py"), str(engine)]
    if engine_data:
        base_cmd.extend(["--data", str(engine_data)])
    if jobs:
        base_cmd.extend(["-j", str(jobs)])

    elem_path = pack_dir / pack_name(ELEMENTAL_PACK, version)
    if elemental_only:
        cmd = [*base_cmd, "--elemental", str(elem_path), "--only", "elemental"]
        if check_logs:
            cmd.extend(["--logs", str(Path(check_logs) / "elemental")])
        run_step(cmd, label="Running SRB2 Elemental Shield check")
        return

    vorbis_path = pack_dir / pack_name(LEVEL_PACKS["vorbis"], version)
    opus_path = pack_dir / pack_name(LEVEL_PACKS["opus"], version)
    char_path = pack_dir / pack_name(CHARACTER_PACK, version)

    vorbis_cmd = [
        *base_cmd,
        "--levels", str(vorbis_path),
        "--character", str(char_path),
        "--elemental", str(elem_path),
    ]
    if check_logs:
        vorbis_cmd.extend(["--logs", str(Path(check_logs) / "vorbis")])
    run_step(vorbis_cmd, label="Running full SRB2 check suite on Vorbis release packs")

    opus_cmd = [
        *base_cmd,
        "--levels", str(opus_path),
        "--character", str(char_path),
        "--elemental", str(elem_path),
        "--only", *OPUS_CASES,
    ]
    if check_logs:
        opus_cmd.extend(["--logs", str(Path(check_logs) / "opus")])
    run_step(opus_cmd, label="Running SRB2 Opus verification checks")


def build_parser():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", type=release_version,
                        help="semantic release version, e.g. 1.0.0 or v1.0.0")
    parser.add_argument("--source", type=Path,
                        help="v0.2a ZIP, 32X ROM, or big-endian WAD (required unless --elemental-only)")
    parser.add_argument("--engine", type=Path,
                        help="SRB2 2.2.15 executable or macOS app for special-stage thumbnails and checks")
    parser.add_argument("--engine-data", type=Path,
                        help="directory with srb2.pk3 (default: the executable's, or Resources in a macOS app)")
    parser.add_argument("-o", "--output", type=Path, metavar="DIR",
                        help="release output directory (default: build/release/<version>)")
    parser.add_argument("--elemental-only", action="store_true",
                        help="stage only L_SRB32X-Elemental-Shield_<version>.pk3 without a ROM")
    parser.add_argument("--allow-missing-thumbnails", action="store_true",
                        help="allow building a full release without --engine (omits special-stage thumbnails)")
    parser.add_argument("--skip-tests", action="store_true",
                        help="skip Python unit tests and SRB2 integration checks")
    parser.add_argument("--skip-game-tests", action="store_true",
                        help="run Python unit tests but skip tools/check_game.py")
    parser.add_argument("--allow-dirty", action="store_true",
                        help="allow building from a working tree with uncommitted changes")
    parser.add_argument("-j", "--jobs", type=int,
                        help="parallel SRB2 sessions for tools/check_game.py")
    parser.add_argument("--check-logs", type=Path, metavar="DIR",
                        help="directory for tools/check_game.py logs (default: build/release-checks/<version>)")
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.jobs is not None and args.jobs < 1:
        parser.error("--jobs must be at least 1")
    if args.elemental_only and args.source:
        parser.error("--source cannot be combined with --elemental-only")
    if not args.elemental_only and not args.source:
        parser.error("--source is required unless --elemental-only is set")
    if not args.elemental_only and not args.engine and not args.allow_missing_thumbnails:
        parser.error("--engine is required for full release builds so special-stage thumbnails are included "
                     "(or pass --allow-missing-thumbnails)")
    source = args.source.expanduser().resolve() if args.source else None
    if source and not source.is_file():
        parser.error(f"no source archive at {source}")
    if args.engine:
        try:
            args.engine, args.engine_data = resolve_engine(args.engine, args.engine_data)
        except ValueError as exc:
            parser.error(f"--engine: {exc}")

    if not args.allow_dirty:
        dirty = git_status_dirty()
        if dirty:
            parser.error("working tree has uncommitted changes; commit or stash them, or pass --allow-dirty")

    default_output = (ROOT / "build" / "release" / args.version).resolve()
    output = args.output.expanduser().resolve() if args.output else default_output
    check_logs = (
        args.check_logs.expanduser().resolve()
        if args.check_logs
        else (ROOT / "build" / "release-checks" / args.version).resolve()
    )

    try:
        expected = expected_packs(args.version, elemental_only=args.elemental_only)
        check_no_stray_pk3s(output, expected)
        if output.exists() and not output.is_dir():
            raise ValueError(f"{output} is not a directory")

        with tempfile.TemporaryDirectory(prefix="srb32x-release-stage-") as temp:
            ready, filenames = stage_packs(
                args.version,
                Path(temp),
                source=source,
                engine=args.engine,
                engine_data=args.engine_data,
                elemental_only=args.elemental_only,
                allow_missing_thumbnails=args.allow_missing_thumbnails,
            )
            if not args.skip_tests:
                run_tests(
                    args.version,
                    ready,
                    source=source,
                    engine=args.engine,
                    engine_data=args.engine_data,
                    elemental_only=args.elemental_only,
                    skip_game_tests=args.skip_game_tests,
                    jobs=args.jobs,
                    check_logs=check_logs,
                )
            # Only populate output after all builds and tests succeed.
            output.mkdir(parents=True, exist_ok=True)
            for name in filenames:
                atomic_copy(ready / name, output / name)
            atomic_write_text(output / CHECKSUMS_FILE, format_checksums(output, filenames))
            verify_checksums(output, filenames)
            notes = render_release_notes(
                args.version,
                output,
                filenames,
                elemental_only=args.elemental_only,
                missing_thumbnails=args.allow_missing_thumbnails and not args.engine,
            )
            atomic_write_text(output / NOTES_FILE, notes)
    except KeyboardInterrupt:
        print("\ninterrupted", file=sys.stderr)
        return 130
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    print(f"\nStaged release {args.version} in {output}:")
    for name in filenames:
        print(f"  {name} ({format_size((output / name).stat().st_size)})")
    print(f"  {CHECKSUMS_FILE}")
    print(f"  {NOTES_FILE}")
    extra = " --elemental-only" if args.elemental_only else ""
    dir_flag = "" if output == default_output else f" --dir {shlex.quote(str(output))}"
    print("\nNext step (review RELEASE_NOTES.md, then create a draft GitHub release):")
    print(f"  python3 tools/publish_release.py {args.version}{extra}{dir_flag}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
