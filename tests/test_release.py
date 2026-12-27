"""Unit tests for tools/build_release.py and tools/publish_release.py."""
import importlib.util
import io
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VORBIS_OGG = b"OggS" + b"\x00" * 24 + b"\x01vorbis"
OPUS_OGG = b"OggS" + b"\x00" * 24 + b"OpusHead"


def load_tool(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "tools" / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


build_release = load_tool("build_release")
publish_release = load_tool("publish_release")


def write_zip(path, entries):
    with zipfile.ZipFile(path, "w") as archive:
        for name, data in entries.items():
            archive.writestr(name, data)


def stage_full_release(folder, version="v1.0.0", *, include_special_thumbs=True, swap_codecs=False):
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    thumbs = list(build_release.CAMPAIGN_THUMBS)
    if include_special_thumbs:
        thumbs.extend(build_release.SPECIAL_THUMBS)
    level_entries = {name: b"PNG" for name in thumbs}
    packs = build_release.expected_packs(version)
    vorbis_data, opus_data = (OPUS_OGG, VORBIS_OGG) if swap_codecs else (VORBIS_OGG, OPUS_OGG)
    write_zip(folder / packs[0], {**level_entries, "Music/O_32GFZ1.ogg": vorbis_data})
    write_zip(folder / packs[1], {**level_entries, "Music/O_32GFZ1.ogg": opus_data})
    write_zip(folder / packs[2], {
        "SOC/32XSONIC.soc": b"Character\n",
        "Skins/32X/S_SKIN": b"name = sonic32x\n",
        "Music/O_32LIFE.ogg": VORBIS_OGG,
    })
    write_zip(folder / packs[3], {"Lua/elemental.lua": b"local standalone = true\n"})
    (folder / build_release.CHECKSUMS_FILE).write_text(
        build_release.format_checksums(folder, packs),
        encoding="utf-8",
    )
    (folder / build_release.NOTES_FILE).write_text(
        build_release.render_release_notes(version, folder, packs),
        encoding="utf-8",
    )
    return packs


class BuildReleaseTests(unittest.TestCase):
    def test_expected_packs_and_checksums(self):
        packs = build_release.expected_packs("v1.0.0")
        self.assertEqual(packs, [
            "SL_SRB32X_v1.0.0.pk3",
            "SL_SRB32X-Opus_v1.0.0.pk3",
            "CL_SRB32X-Sonic_v1.0.0.pk3",
            "L_SRB32X-Elemental-Shield_v1.0.0.pk3",
        ])
        self.assertEqual(
            build_release.expected_packs("v1.0.0", elemental_only=True),
            ["L_SRB32X-Elemental-Shield_v1.0.0.pk3"],
        )

        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            stage_full_release(folder, "v1.0.0")
            recorded = build_release.verify_checksums(folder, packs)
            self.assertEqual(set(recorded), set(packs))

            # Tampering with a pack fails verification.
            (folder / packs[3]).write_bytes(b"tampered")
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                build_release.verify_checksums(folder, packs)

    def test_elemental_only_end_to_end(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "release"
            buf = io.StringIO()
            with (
                mock.patch.object(build_release, "git_status_dirty", return_value=[]),
                mock.patch("sys.stdout", buf),
            ):
                rc = build_release.main(["1.0.0", "--elemental-only", "--skip-tests", "-o", str(out)])
            self.assertEqual(rc, 0, buf.getvalue())
            pack = out / "L_SRB32X-Elemental-Shield_v1.0.0.pk3"
            self.assertTrue(pack.is_file())
            self.assertTrue((out / build_release.CHECKSUMS_FILE).is_file())
            notes = (out / build_release.NOTES_FILE).read_text(encoding="utf-8")
            self.assertIn("L_SRB32X-Elemental-Shield_v1.0.0.pk3", notes)
            self.assertIn("SRB32X in SRB2 v1.0.0", notes)
            build_release.verify_checksums(out, [pack.name])

    def test_full_build_checks_cross_codec_consistency_and_thumbnails(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            out = tmp_path / "release"
            source = tmp_path / "SRB32X_v0.2a.zip"
            source.write_bytes(b"PK")
            engine = tmp_path / "srb2"
            engine.write_bytes(b"")

            def fake_converter(cmd, *, env=None, label=None):
                codec = cmd[cmd.index("--music-codec") + 1]
                stage = Path(cmd[cmd.index("-o") + 1])
                thumbs = {name: b"PNG" for name in build_release.CAMPAIGN_THUMBS + build_release.SPECIAL_THUMBS}
                level_name = "SL_SRB32X_v1.0.0.pk3" if codec == "vorbis" else "SL_SRB32X-Opus_v1.0.0.pk3"
                ogg = VORBIS_OGG if codec == "vorbis" else OPUS_OGG
                write_zip(stage / level_name, {**thumbs, "Music/O_32GFZ1.ogg": ogg})
                write_zip(stage / "CL_SRB32X-Sonic_v1.0.0.pk3", {
                    "SOC/32XSONIC.soc": b"Character\n",
                    "Skins/32X/S_SKIN": b"name = sonic32x\n",
                    "Music/O_32LIFE.ogg": VORBIS_OGG,
                })
                write_zip(stage / "L_SRB32X-Elemental-Shield_v1.0.0.pk3", {
                    "Lua/elemental.lua": b"local standalone = true\n",
                })

            with (
                mock.patch.object(build_release, "resolve_engine", return_value=(engine, tmp_path)),
                mock.patch.object(build_release, "git_status_dirty", return_value=[]),
                mock.patch.object(build_release, "run_step", side_effect=fake_converter),
                mock.patch("sys.stdout", io.StringIO()),
            ):
                rc = build_release.main([
                    "v1.0.0", "--source", str(source), "--engine", str(engine),
                    "--skip-tests", "-o", str(out),
                ])
            self.assertEqual(rc, 0)
            packs = build_release.expected_packs("v1.0.0")
            build_release.verify_checksums(out, packs)

    def test_failed_tests_leave_output_untouched(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "release"
            err = io.StringIO()
            with (
                mock.patch.object(build_release, "git_status_dirty", return_value=[]),
                mock.patch.object(
                    build_release,
                    "run_tests",
                    side_effect=subprocess.CalledProcessError(1, ["unittest"]),
                ),
                mock.patch("sys.stderr", err),
            ):
                rc = build_release.main(["v1.0.0", "--elemental-only", "-o", str(out)])
            self.assertEqual(rc, 1)
            self.assertFalse(out.exists())

    def test_cross_codec_character_mismatch_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            out = tmp_path / "release"
            source = tmp_path / "SRB32X_v0.2a.zip"
            source.write_bytes(b"PK")

            def fake_mismatch(cmd, *, env=None, label=None):
                codec = cmd[cmd.index("--music-codec") + 1]
                stage = Path(cmd[cmd.index("-o") + 1])
                thumbs = {name: b"PNG" for name in build_release.CAMPAIGN_THUMBS}
                level_name = "SL_SRB32X_v1.0.0.pk3" if codec == "vorbis" else "SL_SRB32X-Opus_v1.0.0.pk3"
                ogg = VORBIS_OGG if codec == "vorbis" else OPUS_OGG
                write_zip(stage / level_name, {**thumbs, "Music/O_32GFZ1.ogg": ogg})
                write_zip(stage / "CL_SRB32X-Sonic_v1.0.0.pk3", {"SOC/32XSONIC.soc": codec.encode()})
                write_zip(stage / "L_SRB32X-Elemental-Shield_v1.0.0.pk3", {"Lua/elemental.lua": b"x"})

            err = io.StringIO()
            with (
                mock.patch.object(build_release, "git_status_dirty", return_value=[]),
                mock.patch.object(build_release, "run_step", side_effect=fake_mismatch),
                mock.patch("sys.stderr", err),
            ):
                rc = build_release.main([
                    "v1.0.0", "--source", str(source), "--allow-missing-thumbnails",
                    "--skip-tests", "-o", str(out),
                ])
            self.assertEqual(rc, 1)
            self.assertIn("differed between Vorbis and Opus builds", err.getvalue())
            self.assertFalse(out.exists())

    def test_stray_pk3_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "SL_SRB32X_v0.9.0.pk3").write_bytes(b"old")
            with self.assertRaisesRegex(ValueError, "unexpected PK3"):
                build_release.check_no_stray_pk3s(folder, build_release.expected_packs("v1.0.0"))


class PublishReleaseTests(unittest.TestCase):
    def _mock_git(self, *, commit="a" * 40, branch="master", remote_url="https://github.com/user/repo.git",
                  local_tag=None, remote_tag="", remote_contains=True):
        def fake_git(*args, check=True):
            if args[:2] == ("remote", "get-url"):
                return subprocess.CompletedProcess(args, 0, stdout=remote_url + "\n", stderr="")
            if args == ("rev-parse", "HEAD"):
                return subprocess.CompletedProcess(args, 0, stdout=commit + "\n", stderr="")
            if args[:3] == ("symbolic-ref", "--quiet", "--short"):
                return subprocess.CompletedProcess(args, 0, stdout=branch + "\n", stderr="")
            if args[:3] == ("rev-parse", "--verify", "--quiet"):
                if local_tag:
                    return subprocess.CompletedProcess(args, 0, stdout=local_tag + "\n", stderr="")
                return subprocess.CompletedProcess(args, 1, stdout="", stderr="")
            if args[:2] == ("branch", "-r"):
                out = "  origin/master\n" if remote_contains else ""
                return subprocess.CompletedProcess(args, 0, stdout=out, stderr="")
            if args[:2] == ("ls-remote", "--tags"):
                return subprocess.CompletedProcess(args, 0, stdout=remote_tag, stderr="")
            raise AssertionError(f"unexpected git call: {args}")
        return fake_git

    def test_parse_github_repo(self):
        self.assertEqual(publish_release.parse_github_repo("https://github.com/alice/srb32x-in-srb2.git"),
                         "alice/srb32x-in-srb2")
        self.assertEqual(publish_release.parse_github_repo("git@github.com:alice/srb32x-in-srb2.git"),
                         "alice/srb32x-in-srb2")
        self.assertEqual(publish_release.parse_github_repo("ssh://git@github.com/alice/srb32x-in-srb2"),
                         "alice/srb32x-in-srb2")
        self.assertEqual(publish_release.parse_github_repo("https://ghe.example.com/alice/repo.git"),
                         "ghe.example.com/alice/repo")
        self.assertIsNone(publish_release.parse_github_repo("/tmp/local-bare-repo"))

    def test_dry_run_draft_and_publish_commands(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            stage_full_release(folder, "v1.0.0")
            commit = "1234567890abcdef" + "0" * 24

            draft_out = io.StringIO()
            with (
                mock.patch.object(publish_release, "git_status_dirty", return_value=[]),
                mock.patch.object(publish_release, "git", side_effect=self._mock_git(commit=commit)),
                mock.patch("sys.stdout", draft_out),
            ):
                rc = publish_release.main(["1.0.0", "--dir", str(folder), "--dry-run"])
            self.assertEqual(rc, 0)
            text = draft_out.getvalue()
            self.assertIn("gh release create v1.0.0 -R user/repo", text)
            self.assertIn("--draft", text)
            self.assertIn(f"--target {commit}", text)
            self.assertIn("SHA256SUMS.txt", text)
            self.assertNotIn("git tag", text)

            pub_out = io.StringIO()
            with (
                mock.patch.object(publish_release, "git_status_dirty", return_value=[]),
                mock.patch.object(publish_release, "git", side_effect=self._mock_git(commit=commit)),
                mock.patch("sys.stdout", pub_out),
            ):
                rc = publish_release.main(["v1.0.0", "--dir", str(folder), "--publish", "--dry-run"])
            self.assertEqual(rc, 0)
            text = pub_out.getvalue()
            self.assertIn("git tag -a v1.0.0", text)
            self.assertIn("git push origin v1.0.0", text)
            self.assertIn("-R user/repo", text)
            self.assertIn("--verify-tag", text)
            self.assertNotIn("--draft", text)

    def test_swapped_codecs_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            stage_full_release(folder, "v1.0.0", swap_codecs=True)
            err = io.StringIO()
            with (
                mock.patch.object(publish_release, "git_status_dirty", return_value=[]),
                mock.patch.object(publish_release, "git", side_effect=self._mock_git()),
                mock.patch("sys.stderr", err),
            ):
                rc = publish_release.main(["v1.0.0", "--dir", str(folder), "--dry-run"])
            self.assertEqual(rc, 1)
            self.assertIn("is not Ogg vorbis", err.getvalue())

    def test_missing_special_thumbnails_rejected_by_default(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            stage_full_release(folder, "v1.0.0", include_special_thumbs=False)
            err = io.StringIO()
            with (
                mock.patch.object(publish_release, "git_status_dirty", return_value=[]),
                mock.patch.object(publish_release, "git", side_effect=self._mock_git()),
                mock.patch("sys.stderr", err),
            ):
                rc = publish_release.main(["v1.0.0", "--dir", str(folder), "--dry-run"])
            self.assertEqual(rc, 1)
            self.assertIn("missing 6 required entry", err.getvalue())

    def test_existing_draft_release_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            stage_full_release(folder, "v1.0.0")
            err = io.StringIO()
            with (
                mock.patch.object(publish_release, "git_status_dirty", return_value=[]),
                mock.patch.object(publish_release, "git", side_effect=self._mock_git()),
                mock.patch.object(publish_release, "check_gh_ready"),
                mock.patch.object(
                    publish_release,
                    "find_existing_release",
                    return_value={"tagName": "v1.0.0", "isDraft": True},
                ),
                mock.patch("sys.stderr", err),
            ):
                rc = publish_release.main(["v1.0.0", "--dir", str(folder)])
            self.assertEqual(rc, 1)
            self.assertIn("a draft GitHub release for v1.0.0 already exists", err.getvalue())

    def test_mismatched_local_tag_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            stage_full_release(folder, "v1.0.0")
            err = io.StringIO()
            with (
                mock.patch.object(publish_release, "git_status_dirty", return_value=[]),
                mock.patch.object(
                    publish_release,
                    "git",
                    side_effect=self._mock_git(commit="a" * 40, local_tag="b" * 40),
                ),
                mock.patch("sys.stderr", err),
            ):
                rc = publish_release.main(["v1.0.0", "--dir", str(folder), "--dry-run"])
            self.assertEqual(rc, 1)
            self.assertIn("local tag v1.0.0 already points to bbbbbbb", err.getvalue())

    def test_unpushed_head_rejected_without_push_flag(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            stage_full_release(folder, "v1.0.0")
            err = io.StringIO()
            with (
                mock.patch.object(publish_release, "git_status_dirty", return_value=[]),
                mock.patch.object(publish_release, "git", side_effect=self._mock_git(remote_contains=False)),
                mock.patch("sys.stderr", err),
            ):
                rc = publish_release.main(["v1.0.0", "--dir", str(folder)])
            self.assertEqual(rc, 1)
            self.assertIn("is not on origin", err.getvalue())


if __name__ == "__main__":
    unittest.main()
