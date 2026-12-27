"""Start SRB2 with nothing on screen, for the thumbnails and tools/check_game.py.

Each session gets SDL's dummy video and audio drivers, a disposable home
directory and, on macOS and Linux, tools/preload.c. That library keeps
SRB2's error message box off the screen on macOS, so a failed start ends
with the error in the log instead of waiting for a click.
"""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
from xml.parsers.expat import ExpatError

PRELOAD = Path(__file__).resolve().parents[1] / "tools" / "preload.c"
# The library prints this when it has replaced -[NSAlert runModal].
ALERTS_HIDDEN = "preload: message boxes stay off screen"


class PreloadUnavailable(Exception):
    """tools/preload.c could not be built on a system that supports it."""


def engine_data(engine):
    """SRB2's data directory: Resources inside a macOS app, else the executable's."""
    engine = Path(engine)
    if engine.parent.name == "MacOS":
        return engine.parent.parent / "Resources"
    return engine.parent


def resolve_engine(engine, data=None, option="--engine-data"):
    """The SRB2 executable and the directory with srb2.pk3, checked up front.

    A macOS .app bundle resolves to the executable inside it. `option`
    names the command-line option that sets the data directory."""
    path = Path(engine).expanduser()
    if path.suffix.lower() == ".app" or (path / "Contents" / "MacOS").is_dir():
        if not path.is_dir():
            raise ValueError(f"no SRB2 app at {path}")
        try:
            info = plistlib.loads((path / "Contents" / "Info.plist").read_bytes())
        except (OSError, ValueError, plistlib.InvalidFileException, ExpatError):
            info = {}
        # CFBundleExecutable is a filename inside MacOS. Use the same
        # fallback for damaged metadata as for a missing Info.plist.
        name = info.get("CFBundleExecutable") if isinstance(info, dict) else None
        if not isinstance(name, str) or not name or Path(name).name != name or name == ".." or "\0" in name:
            name = "srb2"
        inner = path / "Contents" / "MacOS" / name
        if not inner.is_file():
            raise ValueError(f"{path} is an app without Contents/MacOS/{name}; "
                             "pass the SRB2 executable inside it")
        path = inner
    if not path.exists():
        raise ValueError(f"no SRB2 executable at {path}")
    if path.is_dir():
        raise ValueError(f"{path} is a directory; pass the SRB2 executable, such as "
                         "Sonic Robo Blast 2.app/Contents/MacOS/srb2 on macOS")
    if not os.access(path, os.X_OK):
        raise ValueError(f"{path} is not executable")
    path = path.resolve()
    folder = Path(data).expanduser().resolve() if data else engine_data(path)
    if not (folder / "srb2.pk3").is_file():
        hint = "" if data else f"; pass {option} with the directory that has it"
        raise ValueError(f"no srb2.pk3 in {folder}{hint}")
    return path, folder


def compiler():
    """The command that builds tools/preload.c, its variable and suffix.

    Returns None on systems without library injection. Raises
    PreloadUnavailable if this system needs a compiler it lacks."""
    if sys.platform == "darwin":
        # Without Xcode or the Command Line Tools, /usr/bin/clang and xcrun
        # open a dialog that offers to install them. xcode-select -p only
        # prints the developer directory.
        try:
            found = subprocess.run(["/usr/bin/xcode-select", "-p"], capture_output=True, text=True,
                                   stdin=subprocess.DEVNULL, timeout=30)
            folder = Path(found.stdout.strip()) if found.returncode == 0 else None
        except (OSError, subprocess.SubprocessError):
            folder = None
        if not folder or not any((folder / p).is_file() for p in (
                "usr/bin/clang", "Toolchains/XcodeDefault.xctoolchain/usr/bin/clang")):
            raise PreloadUnavailable("no C compiler: install the Xcode Command Line Tools "
                                     "with xcode-select --install")
        return (["/usr/bin/xcrun", "clang", "-arch", "arm64", "-arch", "x86_64", "-dynamiclib", "-lobjc"],
                "DYLD_INSERT_LIBRARIES", ".dylib")
    if sys.platform.startswith("linux"):
        cc = next(filter(None, map(shutil.which, (os.getenv("CC", "cc"), "gcc", "clang"))), None)
        if not cc:
            raise PreloadUnavailable("no C compiler: install cc, gcc, or clang")
        return [cc, "-shared", "-fPIC", "-pthread"], "LD_PRELOAD", ".so"
    return None


def build_preload(folder):
    """Compile tools/preload.c into `folder` and return the variables that load it.

    Returns None on other systems. Raises PreloadUnavailable when the
    source or a working compiler is missing."""
    found = compiler()
    if found is None:
        return None
    if not PRELOAD.is_file():
        raise PreloadUnavailable(f"missing {PRELOAD}")
    cmd, variable, suffix = found
    lib = Path(folder) / ("preload" + suffix)
    # A universal macOS build leaves empty folders in TMPDIR. Keep them in
    # the caller's temporary folder.
    work = Path(folder) / "cc"
    work.mkdir(exist_ok=True)
    try:
        subprocess.run([*cmd, "-O2", "-o", lib, PRELOAD, "-ldl"], check=True, capture_output=True,
                       text=True, stdin=subprocess.DEVNULL, timeout=120,
                       env=dict(os.environ, TMPDIR=str(work)))
    except subprocess.CalledProcessError as exc:
        tail = "\n".join(exc.stderr.strip().splitlines()[-4:])
        raise PreloadUnavailable(f"could not compile {PRELOAD.name}:\n{tail}") from None
    except (OSError, subprocess.SubprocessError) as exc:
        raise PreloadUnavailable(f"could not compile {PRELOAD.name}: {exc}") from None
    return {variable: str(lib)}


def environment(home, extra=None):
    """The process environment for an offscreen SRB2 session."""
    # No X11 or Wayland display for an SDL message box on Linux, and no
    # test settings inherited from the caller.
    env = {k: v for k, v in os.environ.items() if k not in ("DISPLAY", "WAYLAND_DISPLAY")
           and not k.startswith("SRB32X_")}
    env.update(HOME=str(home), SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy",
               SDL_MAC_BACKGROUND_APP="1")
    env.update(extra or {})
    return env
