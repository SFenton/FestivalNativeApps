#!/usr/bin/env python3
"""Validate a Mac version-bump tag against immutable trusted Git refs (no credentials)."""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

if __package__:
    from . import versioning
else:
    import versioning

ROOT = Path(__file__).resolve().parents[2]
TAG_RE = re.compile(r"^macos/v[0-9]{4}\.[0-9]{2}\.[0-9]{2}$")
SHA_RE = re.compile(r"^[0-9a-f]{40}$")


def git(repo: Path, *args: str) -> str:
    """Run Git without shell interpolation; return stdout or raise a useful error."""
    result = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True, check=False)
    if result.returncode:
        raise ValueError((result.stderr or "").strip()[-500:] or "git failed")
    return result.stdout.strip()


def valid_tag(tag: str) -> bool:
    """Return whether a tag is exactly one version-bump Mac tag."""
    if not isinstance(tag, str) or not TAG_RE.fullmatch(tag):
        return False
    try:
        return versioning.parse_tag(tag)[0] == "macos"
    except ValueError:
        return False


def validate(repo: Path, tag: str, trusted: str = "origin") -> dict:
    """Resolve and authorize an annotated tag reachable from trusted master or releases/**."""
    if not valid_tag(tag):
        raise ValueError("invalid macos version tag (expected macos/vYYMM.DD.NN)")
    ref = "refs/tags/" + tag
    sha = git(repo, "rev-parse", "--verify", ref + "^{commit}")
    if not SHA_RE.fullmatch(sha):
        raise ValueError("invalid tag commit SHA")
    kind = git(repo, "cat-file", "-t", ref)
    if kind != "tag":
        raise ValueError("macos version tag must be annotated by version-bump")
    tagger = git(repo, "for-each-ref", "--format=%(taggername)", ref)
    if not tagger:
        raise ValueError("macos version tag has no tagger")
    trusted_master = "refs/remotes/%s/master" % trusted
    branches = [trusted_master]
    branches.extend(git(repo, "for-each-ref", "--format=%(refname)",
                        "refs/remotes/%s/releases/" % trusted).splitlines())
    for branch in branches:
        if not branch:
            continue
        result = subprocess.run(["git", "-C", str(repo), "merge-base", "--is-ancestor", sha, branch],
                                capture_output=True, text=True, check=False)
        if result.returncode == 0:
            return {"tag": tag, "sha": sha, "trusted_ref": branch, "version": versioning.parse_tag(tag)[1]}
        if result.returncode != 1:
            # Missing master is allowed when a fetched authorized release branch exists.
            if branch == trusted_master and "Not a valid object name" in result.stderr:
                continue
            if result.returncode == 128 and not branch.startswith("refs/remotes/%s/releases/" % trusted):
                continue
            raise ValueError("cannot verify trusted ancestry: %s" % result.stderr.strip()[-300:])
    raise ValueError("macos tag is not reachable from trusted master or releases/**")


def main(argv=None) -> int:
    """Validate and emit tag and immutable commit to stdout."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=ROOT)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--trusted", default="origin")
    args = parser.parse_args(argv)
    try:
        print(json.dumps(validate(args.repo, args.tag, args.trusted)))
        return 0
    except (ValueError, OSError) as error:
        print(json.dumps({"blocked": "invalid_macos_tag", "error": str(error)}))
        return 2


if __name__ == "__main__":
    sys.exit(main())
