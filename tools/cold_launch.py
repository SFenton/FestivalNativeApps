#!/usr/bin/env python3
"""Time cold launches of an already synced app on one simulator.

Primes a fresh install once (launch, let every sync domain settle), then relaunches the process ``--runs`` times per
scenario and reads the ``LaunchTimeline`` marks each launch writes. Unlike ``uikit_perf.py`` the install, its caches and
its synced stores survive between launches, which is the state a returning reader has. Uses the keyless public service
(read-only GETs, ``.agents/platforms/service-safety.md``); keep ``--runs`` small.

A page opened with ``<section>`` still loads Songs underneath; iPhone root tabs can also be entered mid-load with
``<section>@<ms>``.

Examples::

    python3 tools/cold_launch.py --build --app-copy /tmp/before.app
    python3 tools/cold_launch.py --app /tmp/before.app --label before --device promax --runs 5
    python3 tools/cold_launch.py --app /tmp/before.app --label before --scenario songs --scenario leaderboards@300
"""
from __future__ import annotations

import argparse
import json
import shutil
import statistics
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import ios_sim  # noqa: E402  (simulator and build locks, device aliases)
import uikit_perf  # noqa: E402  (optimized build with the Debug hooks)

DEFAULT_SCENARIOS = ["songs"]
QUIET_SECONDS = 12


def parse_timeline(text: str) -> list[tuple[float, str]]:
    """Parse ``<ms>\\t<name>`` lines, ignoring a line still being written."""
    marks = []
    for line in text.splitlines():
        ms, tab, name = line.partition("\t")
        if not tab:
            continue
        try:
            marks.append((float(ms), name))
        except ValueError:
            continue
    return marks


def first(marks: list[tuple[float, str]], prefix: str) -> float | None:
    """Milliseconds of the first mark whose name starts with ``prefix``."""
    return next((ms for ms, name in marks if name.startswith(prefix)), None)


def summarize(runs: list[list[tuple[float, str]]]) -> dict[str, dict[str, float]]:
    """Median, minimum and maximum of each mark's first occurrence across runs."""
    names: list[str] = []
    for marks in runs:
        for _, name in marks:
            # Slow-read marks carry their own duration; group them.
            key = "offline.read.slow" if name.startswith("offline.read.slow") else name
            if key not in names:
                names.append(key)
    table = {}
    for name in names:
        values = [v for v in (first(marks, name) for marks in runs) if v is not None]
        table[name] = {"n": len(values), "median": statistics.median(values), "min": min(values), "max": max(values)}
    return dict(sorted(table.items(), key=lambda item: item[1]["median"]))


def settled(timeline: Path) -> bool:
    """Whether the launch showed its front page and finished its first Songs sync."""
    marks = parse_timeline(timeline.read_text()) if timeline.exists() else []
    # After a mid-load switch, Songs' own reveal doesn't count.
    since = first(marks, "switch") or 0
    return first(marks, "songs.sync.settled") is not None and first(marks, "front.content") is not None \
        and any(name.startswith("reveal") and ms > since and not (since and "UKSongs" in name) for ms, name in marks)


def scenario_env(scenario: str) -> dict[str, str]:
    """``songs`` opens on Songs; ``<section>`` opens there; ``<section>@<ms>`` leaves Songs for it mid-load."""
    if "@" in scenario:
        return {"FST_DEBUG_TAB": "songs", "FST_DEBUG_LAUNCH_SWITCH": scenario}
    return {"FST_DEBUG_TAB": scenario}


def launch(udid: str, env: dict[str, str], timeline: Path) -> None:
    """Start a new process writing its marks to ``timeline``."""
    uikit_perf.simctl("terminate", udid, ios_sim.BUNDLE_ID, check=False)
    time.sleep(1.5)
    timeline.unlink(missing_ok=True)
    child = {f"SIMCTL_CHILD_{k}": v for k, v in {**env, "FST_DEBUG_LAUNCH_TIMELINE": str(timeline)}.items()}
    uikit_perf.simctl("launch", udid, ios_sim.BUNDLE_ID, env={**ios_sim._env(), **child})


def sync_size(udid: str) -> int:
    """Bytes under the app's synced stores."""
    data = uikit_perf.simctl("get_app_container", udid, ios_sim.BUNDLE_ID, "data").stdout.strip()
    return sum(f.stat().st_size for f in Path(data).glob("Library/Caches/**/Sync/**/*") if f.is_file())


def prime(udid: str, app: Path, env: dict[str, str], out: Path, timeout: float) -> int:
    """Fresh install, then run until the synced stores stop growing."""
    uikit_perf.simctl("uninstall", udid, ios_sim.BUNDLE_ID, check=False)
    uikit_perf.simctl("install", udid, str(app))
    launch(udid, env, out / "prime.tsv")
    deadline, size, quiet = time.time() + timeout, -1, time.time()
    while time.time() < deadline and time.time() - quiet < QUIET_SECONDS:
        time.sleep(2)
        try:
            now = sync_size(udid)
        except FileNotFoundError:
            continue
        if now != size:
            size, quiet = now, time.time()
    return size


def main() -> int:
    """Command line entry point."""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--build", action="store_true", help="build the optimized app with Debug hooks first")
    parser.add_argument("--app-copy", type=Path, help="with --build: copy the .app here and stop")
    parser.add_argument("--app", type=Path, default=uikit_perf.app_bundle(uikit_perf.APPS["uikit"]))
    parser.add_argument("--device", default="iphone", help="ios_sim.py alias or UDID")
    parser.add_argument("--scenario", action="append", help="section, or section@ms to switch there from Songs")
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--seconds", type=float, default=14, help="how long each launch is watched")
    parser.add_argument("--prime-timeout", type=float, default=420)
    parser.add_argument("--prime-only", action="store_true", help="sync a fresh install and stop")
    parser.add_argument("--no-prime", action="store_true", help="install over the existing data instead of a fresh sync")
    parser.add_argument("--env", action="append", default=[], help="extra KEY=VALUE launch environment")
    parser.add_argument("--label", default="cold")
    parser.add_argument("--out", type=Path, default=uikit_perf.RESULTS_DIR)
    args = parser.parse_args()
    if args.build:
        code = uikit_perf.build_apps(["uikit"], None)
        if code or not args.app_copy:
            return code
        shutil.rmtree(args.app_copy, ignore_errors=True)
        shutil.copytree(uikit_perf.app_bundle(uikit_perf.APPS["uikit"]), args.app_copy, symlinks=True)
        return 0
    out = args.out / f"cold-{args.label}"
    out.mkdir(parents=True, exist_ok=True)
    env = dict(pair.split("=", 1) for pair in args.env)
    udid = ios_sim.resolve_device(args.device)
    report = {}
    with ios_sim.sim_lock(udid, f"cold launch {args.label}"):
        # Not boot_exclusive: it shuts down every aliased device, and on a shared Mac another repository may hold those.
        uikit_perf.simctl("boot", udid, check=False)
        uikit_perf.simctl("bootstatus", udid, "-b")
        if args.no_prime:
            uikit_perf.simctl("install", udid, str(args.app))
        else:
            print(f"primed: {prime(udid, args.app, env, out, args.prime_timeout) / 1e6:.1f} MB synced", flush=True)
        for scenario in [] if args.prime_only else args.scenario or DEFAULT_SCENARIOS:
            runs = []
            for index in range(args.runs):
                timeline = out / f"{scenario.replace('@', '-at-')}-{index + 1}.tsv"
                launch(udid, {**env, **scenario_env(scenario)}, timeline)
                deadline = time.time() + args.seconds
                while time.time() < deadline and not settled(timeline):
                    time.sleep(0.25)
                runs.append(parse_timeline(timeline.read_text()) if timeline.exists() else [])
            report[scenario] = summarize(runs)
            print(f"\n## {args.label}: {scenario} ({args.runs} cold launches, ms since process start)")
            for name, row in report[scenario].items():
                print(f"{row['median']:9.0f}  {row['min']:7.0f}–{row['max']:<7.0f} n={row['n']}  {name}", flush=True)
        uikit_perf.simctl("terminate", udid, ios_sim.BUNDLE_ID, check=False)
    (out / "report.json").write_text(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
