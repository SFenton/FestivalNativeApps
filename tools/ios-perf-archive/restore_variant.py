#!/usr/bin/env python3
"""Verify archived source trees or materialize one in a new directory. No build, device or network access."""

import argparse
import json
import os
import subprocess
import tempfile
from pathlib import Path


ARCHIVE = Path(__file__).resolve().parent
ROOT = ARCHIVE.parents[1]


def git(*args: str, env: dict[str, str]) -> str:
    """Run Git from the repository root using only the supplied temporary index."""
    return subprocess.check_output(["git", *args], cwd=ROOT, env=env, text=True).strip()


def main() -> None:
    manifest = json.loads((ARCHIVE / "variants.json").read_text())
    variants = manifest["variants"]
    cli = argparse.ArgumentParser(description=__doc__)
    mode = cli.add_mutually_exclusive_group(required=True)
    mode.add_argument("--list", action="store_true", help="List named study variants")
    mode.add_argument("--verify", action="store_true", help="Reconstruct and check every recorded Git tree")
    mode.add_argument("--restore", choices=sorted(variants), metavar="VARIANT", help="Reconstruct a single study")
    cli.add_argument("--output", type=Path, help="New directory for --restore; must not already exist")
    args = cli.parse_args()
    if bool(args.restore) != bool(args.output):
        cli.error("--restore and --output must be used together")
    if args.list:
        print("\n".join(sorted(variants)))
        return
    with tempfile.TemporaryDirectory(prefix="ios-perf-index-") as tmp:
        env = os.environ | {"GIT_INDEX_FILE": str(Path(tmp) / "index")}
        verified = {"published": git("rev-parse", manifest["base"] + "^{tree}", env=env)}

        def verify(name: str, seen: tuple[str, ...] = ()) -> str:
            if name in verified:
                return verified[name]
            if name in seen:
                raise ValueError(f"Cycle in archive: {name}")
            entry = variants[name]
            git("read-tree", verify(entry["parent"], (*seen, name)), env=env)
            if entry["patch"]:
                path = (ARCHIVE / entry["patch"]).resolve()
                path.relative_to(ARCHIVE / "variants")
                git("apply", "--cached", "--whitespace=nowarn", str(path), env=env)
            tree = git("write-tree", env=env)
            if tree != entry["tree"]:
                raise ValueError(f"{name}: expected {entry['tree']}, got {tree}")
            verified[name] = tree
            return tree

        if args.verify:
            for name in variants:
                verify(name)
            print(f"Verified {len(variants)} source trees.")
            return
        out = args.output.resolve()
        if out.exists():
            cli.error(f"Output directory already exists: {out}")
        git("read-tree", verify(args.restore), env=env)
        out.mkdir(parents=True, exist_ok=False)
        git("checkout-index", "--all", f"--prefix={out}{os.sep}", env=env)
        print(f"Restored {args.restore} to {out}")


if __name__ == "__main__":
    main()
