"""The machinery of tools/check_game.py, run against a stand-in engine."""
import argparse
import importlib.util
import io
import os
from pathlib import Path
import signal
import struct
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("check_game", ROOT/"tools"/"check_game.py")
check_game = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_game)

# FAKE_MODE picks what the stand-in does. It records its PID in FAKE_PIDS.
ENGINE = f"""#!{sys.executable}
import os, sys, time
from pathlib import Path
Path(os.environ["FAKE_PIDS"], str(os.getpid())).touch()
print("Setting up SRB2...", flush=True)
mode = os.environ["FAKE_MODE"]
if mode == "error":
    print("\\nI_Error(): Lua/movement.lua: out of memory", flush=True)
    sys.exit(255)
if mode == "lua":
    print("WARNING: Lua/movement.lua:3: attempt to index a nil value (global 'p')")
    print("stack traceback:")
    print("32X movement failures = 0")
if mode == "pass":
    print("32X movement failures = 0")
if mode == "hang":
    print("WARNING: Lua/movement.lua:9: tick hook failed", flush=True)
    time.sleep(120)
"""


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


@unittest.skipIf(os.name == "nt", "the stand-in engine is a script with a shebang line")
class RunnerTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.pids = self.folder/"pids"
        self.pids.mkdir()
        self.logs = self.folder/"logs"
        self.logs.mkdir()
        self.engine = self.folder/"srb2"
        self.engine.write_text(ENGINE)
        self.engine.chmod(0o755)
        for name in ("srb2.pk3", "levels.pk3", "character.pk3"):
            (self.folder/name).write_bytes(b"")
        # Each case's home directory goes here.
        self.temp = self.folder/"tmp"
        self.temp.mkdir()
        for patch in (mock.patch.object(check_game.tempfile, "tempdir", str(self.temp)),
                      mock.patch.object(check_game, "stopping", False)):
            patch.start()
            self.addCleanup(patch.stop)
        for number in (signal.SIGINT, signal.SIGTERM):
            self.addCleanup(signal.signal, number, signal.getsignal(number))
        # A shell starts background jobs with SIGINT ignored, and Python
        # then installs no KeyboardInterrupt handler.
        signal.signal(signal.SIGINT, signal.default_int_handler)

    def args(self):
        return argparse.Namespace(engine=self.engine, data=self.folder, levels=self.folder/"levels.pk3",
                                  character=self.folder/"character.pk3", order="levels-first",
                                  logs=self.logs, seeds=1, speed=1)

    def attempt(self, mode, name="movement"):
        item = next((*case, 1) for case in check_game.all_cases() if case[0] == name)
        with mock.patch.dict(os.environ, FAKE_MODE=mode, FAKE_PIDS=str(self.pids)):
            errors, _seconds = check_game.attempt(self.args(), item, None)
        return errors

    def test_pass(self):
        self.assertEqual(self.attempt("pass"), [])

    def test_crashes_fail_with_their_cause(self):
        # I_Error exits with -1 after printing its message.
        self.assertEqual(self.attempt("error")[:3], ["I_Error(): Lua/movement.lua: out of memory",
                                                     "exit 255 (SRB2 error)",
                                                     "expected 1 result(s) starting with 32X movement failures = 0"])
        self.assertEqual(self.attempt("lua"), ["WARNING: Lua/movement.lua:3: attempt to index a nil value (global 'p')",
                                               "stack traceback:"])
        self.assertEqual(check_game.check_output("", [], -signal.SIGSEGV), ["killed by SIGSEGV"])

    def test_runner_error_fails_one_case(self):
        with mock.patch.object(check_game, "run", side_effect=struct.error("unpack_from requires a buffer")):
            errors = self.attempt("pass")
        self.assertEqual(len(errors), 1)
        self.assertRegex(errors[0], r"^runner error: error: unpack_from requires a buffer \(.*\)$")
        self.assertIn("struct.error", (self.logs/"movement.traceback.txt").read_text())
        # A broken pack fails only the cases that read it.
        (self.folder/"levels.pk3").write_bytes(b"PK\5\6 not a zip")
        self.assertRegex(self.attempt("pass", "demos")[0], r"^runner error: BadZipFile: ")
        self.assertEqual(self.attempt("pass"), [])

    def test_timeout_keeps_partial_output(self):
        with mock.patch.object(check_game, "TIMEOUT", 2):
            errors = self.attempt("hang")
        self.assertEqual(errors, ["movement: no exit after 2 seconds",
                                  "WARNING: Lua/movement.lua:9: tick hook failed"])
        log = (self.logs/"movement.log").read_text()
        self.assertIn("tick hook failed", log)
        self.assertIn("killed after 2 seconds", log)
        (pid,) = [int(p.name) for p in self.pids.iterdir()]
        self.assertFalse(alive(pid))
        self.assertEqual(list(self.temp.iterdir()), [])

    def run_main(self, mode, cases, after=None):
        argv = ["check_game.py", str(self.engine), "--levels", str(self.folder/"levels.pk3"),
                "--character", str(self.folder/"character.pk3"), "--logs", str(self.logs),
                "-j", "2", "--only", *cases]
        if after:
            threading.Thread(target=after, daemon=True).start()
        with (mock.patch.object(sys, "argv", argv), mock.patch.object(check_game.offscreen, "build_preload"),
              mock.patch.dict(os.environ, FAKE_MODE=mode, FAKE_PIDS=str(self.pids)),
              mock.patch("sys.stdout", new_callable=io.StringIO) as out,
              self.assertRaises(SystemExit) as exit):
            check_game.main()
        return exit.exception.code, out.getvalue()

    def test_failures_reported_in_order(self):
        def run(args, name, *rest):
            if name == "curl":
                raise ValueError("bad pack")
            return []
        with mock.patch.object(check_game, "run", side_effect=run):
            code, out = self.run_main("pass", ["movement", "curl", "objects"])
        self.assertEqual(code, True)
        lines = [line.rsplit(" (", 1)[0] if line.startswith("PASS") else line for line in out.splitlines()[1:]]
        self.assertEqual(lines[0], "PASS movement")
        self.assertRegex(lines[1], r"^FAIL curl \(\d+ s\) runner error: ValueError: bad pack")
        self.assertEqual(lines[2], "PASS objects")

    def test_interrupt_stops_sessions(self):
        def interrupt():
            # Wait for the first two sessions, then press Ctrl-C.
            for _ in range(600):
                if len(list(self.pids.iterdir())) >= 2:
                    break
                time.sleep(0.05)
            time.sleep(0.5)
            signal.pthread_kill(main, signal.SIGINT)
        main = threading.main_thread().ident
        began = time.monotonic()
        code, out = self.run_main("hang", ["movement", "curl", "objects", "pedal", "chain"], interrupt)
        self.assertLess(time.monotonic() - began, 30)
        self.assertEqual(code, 130)
        self.assertIn("interrupted: stopping the SRB2 sessions", out)
        pids = [int(p.name) for p in self.pids.iterdir()]
        # Only the running sessions started, and none survives.
        self.assertEqual(len(pids), 2)
        self.assertEqual([pid for pid in pids if alive(pid)], [])
        self.assertEqual(list(self.temp.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
