#!/usr/bin/env python3
"""Validate staged release packs and create a GitHub release via gh."""
import argparse
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TOOLS = Path(__file__).resolve().parent
for path in (str(ROOT), str(TOOLS)):
    if path not in sys.path:
        sys.path.insert(0, path)

from build_release import (  # noqa: E402
    CAMPAIGN_THUMBS,
    CHECKSUMS_FILE,
    CHSEL_TRACK,
    CONTI_TRACK,
    INTER_TRACK,
    NITAT_TRACK,
    NOTES_FILE,
    RECAT_TRACK,
    SPEC8_TRACK,
    SPECIAL_THUMBS,
    check_no_stray_pk3s,
    expected_packs,
    git_status_dirty,
    verify_checksums,
    verify_pk3,
)
from srb32x.__main__ import CHARACTER_PACK, ELEMENTAL_PACK, LEVEL_PACK, pack_name, release_version  # noqa: E402


def git(*args, check=True):
    """Run git in the repository root and return CompletedProcess."""
    return subprocess.run(
        ["git", *args],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=check,
    )


def parse_github_repo(remote_url):
    """Parse a GitHub remote URL into OWNER/REPO or HOST/OWNER/REPO for gh -R."""
    url = remote_url.strip()
    patterns = (
        r"^https?://(?:[^/@]+@)?([^/]+)/([^/]+/[^/]+?)(?:\.git)?/?$",
        r"^ssh://(?:[^/@]+@)?([^/:]+)(?::\d+)?/([^/]+/[^/]+?)(?:\.git)?/?$",
        r"^[^/@]+@([^:]+):([^/]+/[^/]+?)(?:\.git)?/?$",
    )
    for pattern in patterns:
        match = re.match(pattern, url)
        if match:
            host, slug = match.group(1), match.group(2)
            return slug if host.lower() == "github.com" else f"{host}/{slug}"
    return None


def head_commit():
    return git("rev-parse", "HEAD").stdout.strip()


def current_branch():
    result = git("symbolic-ref", "--quiet", "--short", "HEAD", check=False)
    return result.stdout.strip() if result.returncode == 0 else None


def local_tag_commit(tag):
    result = git("rev-parse", "--verify", "--quiet", f"refs/tags/{tag}^{{commit}}", check=False)
    return result.stdout.strip() if result.returncode == 0 else None


def remote_tag_commit(remote, tag):
    """Return the commit SHA a remote tag points to (peeling annotated tags), or None."""
    result = git("ls-remote", "--tags", remote, f"refs/tags/{tag}", f"refs/tags/{tag}^{{}}")
    direct, peeled = None, None
    for line in result.stdout.splitlines():
        parts = line.split("\t", 1)
        if len(parts) != 2:
            continue
        sha, ref = parts
        if ref == f"refs/tags/{tag}^{{}}":
            peeled = sha
        elif ref == f"refs/tags/{tag}":
            direct = sha
    return peeled or direct


def remote_contains_commit(remote, commit):
    result = git("branch", "-r", "--contains", commit)
    prefix = f"{remote}/"
    for line in result.stdout.splitlines():
        name = line.strip().split(" -> ", 1)[0]
        if name.startswith(prefix):
            return True
    return False


def check_gh_ready():
    if not shutil.which("gh"):
        raise ValueError("GitHub CLI 'gh' is not installed or not on PATH")
    result = subprocess.run(["gh", "auth", "status"], cwd=ROOT, capture_output=True, text=True)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise ValueError(f"gh is not authenticated: {detail}")


def find_existing_release(version, *, repo=None):
    """Return the existing GitHub release dict for version (including drafts), or None."""
    cmd = ["gh", "release", "list", "--json", "tagName,isDraft", "--limit", "1000"]
    if repo:
        cmd.extend(["-R", repo])
    result = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise ValueError(f"failed to list GitHub releases: {detail}")
    releases = json.loads(result.stdout or "[]")
    for release in releases:
        if release.get("tagName") == version:
            return release
    return None


def verify_staged_release(version, folder, notes_path, *, elemental_only=False, allow_missing_thumbnails=False):
    """Verify all staged PK3s, codecs, thumbnails, checksums, and release notes."""
    folder = Path(folder)
    if not folder.is_dir():
        raise ValueError(f"release directory does not exist: {folder}")
    expected = expected_packs(version, elemental_only=elemental_only)
    check_no_stray_pk3s(folder, expected)

    if elemental_only:
        verify_pk3(folder / expected[0], required_entries=("Lua/elemental.lua",))
    else:
        required_entries = (
            CAMPAIGN_THUMBS if allow_missing_thumbnails
            else (CAMPAIGN_THUMBS + SPECIAL_THUMBS + (CHSEL_TRACK, CONTI_TRACK, RECAT_TRACK, NITAT_TRACK, SPEC8_TRACK, INTER_TRACK))
        )
        verify_pk3(
            folder / pack_name(LEVEL_PACK, version),
            required_entries=required_entries,
            require_vorbis=True,
        )
        verify_pk3(
            folder / pack_name(CHARACTER_PACK, version),
            required_entries=("SOC/32XSONIC.soc", "Skins/32X/S_SKIN", "Music/O_32LIFE.ogg"),
            require_vorbis=True,
        )
        verify_pk3(folder / pack_name(ELEMENTAL_PACK, version), required_entries=("Lua/elemental.lua",))

    verify_checksums(folder, expected)

    notes_path = Path(notes_path)
    if not notes_path.is_file() or not notes_path.read_text(encoding="utf-8").strip():
        raise ValueError(f"missing or empty release notes file: {notes_path}")

    return [folder / name for name in expected] + [folder / CHECKSUMS_FILE]


def format_cmd(cmd):
    return " ".join(shlex.quote(str(part)) for part in cmd)


def build_parser():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", type=release_version,
                        help="semantic release version / git tag, e.g. 1.0.0 or v1.0.0")
    parser.add_argument("-d", "--dir", type=Path, metavar="DIR",
                        help="staged release directory (default: build/release/<version>)")
    parser.add_argument("--notes", type=Path, metavar="FILE",
                        help=f"release notes Markdown file (default: <dir>/{NOTES_FILE})")
    parser.add_argument("--elemental-only", action="store_true",
                        help="expect only L_SRB32X-Elemental-Shield_<version>.pk3 and SHA256SUMS.txt")
    parser.add_argument("--allow-missing-thumbnails", action="store_true",
                        help="allow publishing a full release without special-stage thumbnails")
    parser.add_argument("--remote", default="origin",
                        help="git remote name (default: %(default)s)")
    parser.add_argument("--title",
                        help="GitHub release title (default: 'SRB32X in SRB2 <version>')")
    parser.add_argument("--publish", action="store_true",
                        help="create and push the git tag and publish immediately instead of saving a draft")
    parser.add_argument("--prerelease", action="store_true",
                        help="mark the GitHub release as a prerelease")
    parser.add_argument("--push", action="store_true",
                        help="push the current branch to --remote if HEAD is not yet on the remote")
    parser.add_argument("--dry-run", action="store_true",
                        help="validate staged artifacts and print the git/gh commands without executing them")
    parser.add_argument("--allow-dirty", action="store_true",
                        help="only with --dry-run: skip the clean working tree check")
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.allow_dirty and not args.dry_run:
        parser.error("--allow-dirty is only allowed with --dry-run")

    folder = (args.dir.expanduser() if args.dir else (ROOT / "build" / "release" / args.version)).resolve()
    notes_path = (args.notes.expanduser() if args.notes else (folder / NOTES_FILE)).resolve()
    title = args.title or f"SRB32X in SRB2 {args.version}"

    try:
        if not args.allow_dirty:
            dirty = git_status_dirty()
            if dirty:
                raise ValueError("working tree has uncommitted changes; commit or stash them first")

        remote_check = git("remote", "get-url", args.remote, check=False)
        if remote_check.returncode != 0:
            raise ValueError(f"git remote '{args.remote}' is not configured")
        repo_slug = parse_github_repo(remote_check.stdout)

        assets = verify_staged_release(
            args.version,
            folder,
            notes_path,
            elemental_only=args.elemental_only,
            allow_missing_thumbnails=args.allow_missing_thumbnails,
        )

        commit = head_commit()
        branch = current_branch()
        existing_local = local_tag_commit(args.version)
        if existing_local and existing_local != commit:
            raise ValueError(
                f"local tag {args.version} already points to {existing_local[:7]}, not HEAD ({commit[:7]})"
            )

        commands = []
        need_branch_push = not remote_contains_commit(args.remote, commit)
        if need_branch_push:
            if args.push:
                if not branch:
                    raise ValueError("HEAD is detached; check out a branch before using --push")
                commands.append(["git", "push", args.remote, branch])
            elif not args.dry_run:
                hint = f"git push {args.remote} {branch}" if branch else f"git push {args.remote} HEAD:<branch>"
                raise ValueError(
                    f"HEAD ({commit[:7]}) is not on {args.remote}; run '{hint}' "
                    f"(or 'git fetch {args.remote}' if already pushed), or pass --push"
                )

        existing_remote = None
        if not args.dry_run:
            check_gh_ready()
            existing_remote = remote_tag_commit(args.remote, args.version)
            if existing_remote:
                if not args.publish:
                    raise ValueError(f"tag {args.version} already exists on {args.remote}")
                if existing_remote != commit:
                    raise ValueError(
                        f"remote tag {args.version} on {args.remote} points to {existing_remote[:7]}, "
                        f"not HEAD ({commit[:7]})"
                    )
            existing_release = find_existing_release(args.version, repo=repo_slug)
            if existing_release is not None:
                kind = "draft GitHub release" if existing_release.get("isDraft") else "GitHub release"
                raise ValueError(f"a {kind} for {args.version} already exists")

        repo_args = ["-R", repo_slug] if repo_slug else []
        if args.publish:
            if not existing_local:
                commands.append(["git", "tag", "-a", args.version, "-m", title])
            if args.dry_run or not existing_remote:
                commands.append(["git", "push", args.remote, args.version])
            gh_cmd = [
                "gh", "release", "create", args.version,
                *repo_args,
                *[str(asset) for asset in assets],
                "--verify-tag",
                "--title", title,
                "--notes-file", str(notes_path),
            ]
        else:
            # A draft release targets HEAD's commit without creating a public tag until published.
            gh_cmd = [
                "gh", "release", "create", args.version,
                *repo_args,
                *[str(asset) for asset in assets],
                "--draft",
                "--target", commit,
                "--title", title,
                "--notes-file", str(notes_path),
            ]
        if args.prerelease:
            gh_cmd.append("--prerelease")
        commands.append(gh_cmd)

        if args.dry_run:
            print(f"Dry run passed for {args.version} ({commit[:7]}):")
            if need_branch_push and not args.push:
                hint = f"git push {args.remote} {branch}" if branch else f"git push {args.remote} HEAD:<branch>"
                print(f"  note: HEAD is not yet on {args.remote}; push with '{hint}' or pass --push")
            for cmd in commands:
                print(f"  {format_cmd(cmd)}")
            return 0

        for cmd in commands:
            print(f"==> {format_cmd(cmd)}", flush=True)
            subprocess.run(cmd, cwd=ROOT, check=True)
    except KeyboardInterrupt:
        print("\ninterrupted", file=sys.stderr)
        return 130
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
