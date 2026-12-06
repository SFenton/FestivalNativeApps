#!/usr/bin/env python3
"""Repeatable CPU, main-thread stall and Instruments captures for the Apple apps.

One command launches the app on a page, lets it settle, then measures:

- **CPU**: the process's ``ps -o time`` delta over ``--duration`` seconds, split into
  ``--interval`` windows (one core = 100%). The Mac window must be visible: AppKit
  occlusion pauses every decoration, so a covered window reads ~0%.
- **Stalls** (``--stress``): the in-app Songs scroll stress pass
  (``FST_DEBUG_SONGS_SCROLL_STRESS=1``) with ``MainThreadStallMonitor``
  (``FST_DEBUG_STALL_LOG``); only units of main-thread work between the pass's start
  and end marks are counted, so launch work is excluded.
- **Frames** (``--fling``, iOS/iPadOS): the in-app fast-flick pass
  (``FST_DEBUG_FLING_STRESS=1``, ``ScrollFlingStress``) on the page's largest vertical
  scroll view, any tab or route; ``frames`` reports dropped frames, the hitch-time ratio
  and how many frames' main-thread work missed the 120 Hz (8.3 ms) and 60 Hz budgets.
  iPhone: ``ipad --device iphone27``.
- **Instruments** (``--trace TEMPLATE``, Mac only: xctrace cannot attach to
  simulator apps on this host): ``xcrun xctrace record --attach <pid>`` for
  the measuring window (e.g. ``'Time Profiler'``, ``'Animation Hitches'``,
  ``'SwiftUI'``); ``--top N`` prints the heaviest symbols of a Time Profiler trace.

Build flavours (``build``):

- ``Debug``: the normal developer build.
- ``Release``: optimized, ignores every ``FST_DEBUG_*`` override (opens on the
  persisted page and profile); CPU only.
- ``Release --probe``: Release optimization (``-O``, whole module) with the ``DEBUG``
  compilation condition, into its own DerivedData, so the Debug launch overrides,
  stall monitor and stress pass work on optimized code. Never ship it.

Targets: ``mac`` (``FestivalDesktop``; one instance per host, shares
``tools/mac_app.py``'s pid file) and ``ipad`` (the product ``ios_sim.py`` runs on the
FST iPad simulator, under ``tools/ios_sim.py``'s global simulator lock; the app process is a
host process, so ``ps`` samples it directly).

Examples::

    python3 tools/apple_perf.py build mac --configuration Release --probe
    python3 tools/apple_perf.py mac --tab songs --profile sfentonx
    python3 tools/apple_perf.py mac --configuration Release --probe --stress
    python3 tools/apple_perf.py mac --trace 'Time Profiler' --top 25
    python3 tools/apple_perf.py ipad --tab songs --stress
    python3 tools/apple_perf.py ipad --device iphone27 --probe --fling --tab leaderboards
    python3 tools/apple_perf.py frame-lifetimes lifetimes.xml --swaps swaps.xml --per-second 70
    python3 tools/apple_perf.py sealed-scroll CAPTURE --page song-paths --controller UKSongPathsViewController
"""

from __future__ import annotations

import argparse
import json
import math
import os
import re
import statistics
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from collections import Counter
from pathlib import Path
from typing import Iterator

sys.path.insert(0, str(Path(__file__).resolve().parent))

import ios_sim  # noqa: E402  (sibling tool)
import mac_app  # noqa: E402  (sibling tool)

# region Configuration

REPO_ROOT = Path(__file__).resolve().parent.parent
APPLE_DIR = REPO_ROOT / "apple"
DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer"
#: Where traces and stall logs go unless ``--out-dir`` says otherwise.
DEFAULT_OUT = APPLE_DIR / "DerivedData" / "perf"
#: Stalls at or above this many milliseconds count as failures.
STALL_THRESHOLD_MS = 100.0
#: One refresh period of the 120 Hz retail scroll target, in ms.
FRAME_BUDGET_120_MS = 1000 / 120
#: ``MainThreadStallMonitor`` counters written by ``SongsScrollStress``.
STRESS_START = "songs.stress.start"
STRESS_END = "songs.stress.end"
#: xcodebuild overrides for the probe flavour (Release code generation, Debug hooks).
PROBE_SETTINGS = ["SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG"]

# endregion

# region Pure helpers


def parse_cpu_time(text: str) -> float:
    """Parse ``ps -o time`` output (``[[dd-]hh:]mm:ss[.ss]``) into seconds.

    Args:
        text: One ``ps`` time field.

    Returns:
        Cumulative CPU seconds.

    Raises:
        ValueError: Unparseable text.
    """
    raw = text.strip()
    days = 0
    if "-" in raw:
        day_text, raw = raw.split("-", 1)
        days = int(day_text)
    parts = [float(p) for p in raw.split(":")]
    if not parts or len(parts) > 3:
        raise ValueError(f"unexpected cpu time {text!r}")
    seconds = 0.0
    for part in parts:
        seconds = seconds * 60 + part
    return days * 86400 + seconds


def cpu_percent(cpu_delta: float, wall_delta: float) -> float:
    """CPU use over a window, one core = 100%.

    Args:
        cpu_delta: CPU seconds consumed.
        wall_delta: Wall seconds elapsed.

    Returns:
        Percentage rounded to 0.1 (0 for an empty window).
    """
    if wall_delta <= 0:
        return 0.0
    return round(100.0 * cpu_delta / wall_delta, 1)


def summarize_cpu(windows: list[float]) -> dict:
    """Summarize per-window CPU percentages.

    Args:
        windows: One percentage per sampling window.

    Returns:
        ``mean``, ``median``, ``min``, ``max`` and the raw ``windows``.
    """
    if not windows:
        return {"mean": 0.0, "median": 0.0, "min": 0.0, "max": 0.0, "windows": []}
    return {
        "mean": round(statistics.fmean(windows), 1),
        "median": round(statistics.median(windows), 1),
        "min": min(windows),
        "max": max(windows),
        "windows": windows,
    }


def summarize_stalls(report: dict, threshold_ms: float = STALL_THRESHOLD_MS,
                     start: str = STRESS_START, end: str = STRESS_END) -> dict:
    """Count main-thread stalls inside a marked pass.

    Args:
        report: ``MainThreadStallReport`` JSON.
        threshold_ms: Minimum unit length that counts.
        start: Counter whose first mark opens the window.
        end: Counter whose first mark closes it (open-ended when missing).

    Returns:
        ``count``, ``worst_ms``, ``completed`` and the ``stalls`` inside the window.
        Without marks (an older report) every listed stall counts.
    """
    marks = report.get("marks") or {}
    lo = marks.get(start, float("-inf"))
    # A stall is stamped when it ends, so allow its own length past the end mark.
    hi = marks.get(end, float("inf"))
    stalls = [
        s for s in report.get("stalls", [])
        if s.get("ms", 0) >= threshold_ms and lo <= s.get("at", 0) <= hi + s.get("ms", 0) / 1000
    ]
    cpu = report.get("cpuMarks") or {}
    counters = report.get("counters") or {}
    main_cpu = round(cpu[end] - cpu[start], 3) if start in cpu and end in cpu else None
    return {
        "count": len(stalls),
        "worst_ms": max((s["ms"] for s in stalls), default=0.0),
        "completed": end in counters,
        # Main-thread CPU seconds inside the pass: robust to host load, unlike stalls.
        "main_cpu_s": main_cpu,
        "rows_built": counters.get("songs.row"),
        # The fling pass's per-frame tally (``ScrollFlingStress``), when it ran.
        "frames": fling_frames(report),
        "stalls": stalls,
    }


def fling_frames(report: dict) -> dict | None:
    """The fling pass's frame tally from a stall report's ``fling.*`` peaks.

    Args:
        report: ``MainThreadStallReport`` JSON.

    Returns:
        ``frames``, ``late`` (dropped frames), ``hitchMsPerS`` (Apple's hitch-time
        ratio), ``over8ms`` / ``over16ms`` (frames whose main-thread work missed the
        120 / 60 Hz budget), ``meanWorkMs``, ``worstWorkMs`` and ``worstIntervalMs``;
        None without a fling pass.
    """
    peaks = report.get("peaks") or {}
    frames = {key.removeprefix("fling."): value for key, value in peaks.items() if key.startswith("fling.")}
    return frames or None


def parse_launch_pid(text: str) -> int | None:
    """Pid from ``simctl launch`` output (``<bundle>: <pid>``).

    Args:
        text: Command output.

    Returns:
        The pid, or None when absent.
    """
    match = re.search(r":\s*(\d+)\s*$", text.strip())
    return int(match.group(1)) if match else None


def ipad_product() -> "ios_sim.AppProduct":
    """The app product ``ios_sim.py`` runs on the iPad simulator.

    Returns:
        ``ios_sim.PRODUCTS`` entry for the ``ipad`` device alias (the universal app
        once the iPad target is merged into it).
    """
    return ios_sim.PRODUCTS[ios_sim.DEVICE_PRODUCTS.get("ipad", "phone")]


def derived_data(target: str, probe: bool) -> Path:
    """DerivedData for a target and flavour (probe builds never overwrite normal ones).

    Args:
        target: ``mac`` or ``ipad``.
        probe: Release with Debug hooks.

    Returns:
        A worktree-local DerivedData folder.
    """
    base = {"mac": "mac", "ipad": "lane"}[target]
    return APPLE_DIR / "DerivedData" / (f"{base}-probe" if probe else base)


def app_bundle(target: str, configuration: str, probe: bool) -> Path:
    """Built app bundle for a target and flavour.

    Args:
        target: ``mac`` or ``ipad``.
        configuration: Xcode configuration.
        probe: Release with Debug hooks.

    Returns:
        The ``.app`` path.
    """
    products = derived_data(target, probe) / "Build" / "Products"
    if target == "mac":
        return products / configuration / "FestivalDesktop.app"
    return products / f"{configuration}-iphonesimulator" / f"{ipad_product().app_name}.app"


def build_argv(target: str, configuration: str, probe: bool) -> list[str]:
    """``xcodebuild`` invocation for a target and flavour.

    Args:
        target: ``mac`` or ``ipad``.
        configuration: Xcode configuration.
        probe: Add ``PROBE_SETTINGS``.

    Returns:
        Argument vector, run from ``apple/``.
    """
    scheme, destination = {
        "mac": ("FestivalDesktop", "platform=macOS"),
        "ipad": (ipad_product().scheme, "generic/platform=iOS Simulator"),
    }[target]
    argv = [
        "xcodebuild", "-project", "FestivalNativeApple.xcodeproj", "-scheme", scheme,
        "-configuration", configuration, "-destination", destination,
        "-derivedDataPath", str(derived_data(target, probe)), "build", "-quiet",
    ]
    return argv + (PROBE_SETTINGS if probe else [])


def _profile_rows(xml_text: str, *, one_table: bool = False) -> Iterator[tuple[dict[str, ET.Element], list[tuple[str, str]]]]:
    """Resolve the IDs of an Instruments CPU table; share decoded stacks across samples."""
    root = ET.fromstring(xml_text)
    if one_table and len(root.findall("node")) != 1:
        raise ValueError("Export one time-profile table from one trace run.")
    ids = {e.attrib["id"]: e for e in root.iter() if "id" in e.attrib}
    stacks: dict[ET.Element, list[tuple[str, str]]] = {}

    def resolve(e: ET.Element) -> ET.Element:
        ref = e.get("ref")
        if ref is None:
            return e
        if ref not in ids:
            raise ValueError(f"Unknown Instruments XML reference: {ref}")
        return ids[ref]

    for row in root.iter("row"):
        fields = {e.tag: resolve(e) for e in row}
        stack = fields.get("tagged-backtrace", fields.get("backtrace"))
        if stack is None:
            continue
        if stack not in stacks:
            frames = []
            for entry in stack.iter("frame"):
                frame = resolve(entry)
                binary = frame.find("binary")
                frames.append((frame.get("name") or frame.get("addr") or "?",
                               resolve(binary).get("name", "") if binary is not None else ""))
            stacks[stack] = frames
        process = fields.get("process")
        if process is not None:
            pid = process.find("pid")
            if pid is not None:
                fields["pid"] = resolve(pid)
        yield fields, stacks[stack]


def parse_time_profile(xml_text: str) -> list[tuple[str, list[tuple[str, str]]]]:
    """Return ``(thread, [(symbol, binary), ...])`` per sample, frames leaf first."""
    return [(fields["thread"].get("fmt", "") if "thread" in fields else "", stack)
            for fields, stack in _profile_rows(xml_text)]


def profile_window(xml_text: str, pid: int, start_ns: int, end_ns: int,
                   main_only: bool, limit: int) -> dict:
    """Rank self and inclusive on-CPU sample weights for one trace-relative interval."""
    if pid <= 0 or not 0 <= start_ns < end_ns or limit < 1:
        raise ValueError("Require a positive PID and limit, and 0 <= start-ns < end-ns.")
    leaf: Counter = Counter()
    inclusive: Counter = Counter()
    samples = 0
    for fields, stack in _profile_rows(xml_text, one_table=True):
        required = {"pid", "sample-time", "weight", "thread-state", "thread"}
        if not required.issubset(fields):
            raise ValueError(f"Missing Time Profiler fields: {sorted(required - fields.keys())}")
        if (int(fields["pid"].text) != pid or fields["thread-state"].text != "Running"
                or not start_ns <= int(fields["sample-time"].text) < end_ns
                or (main_only and not fields["thread"].get("fmt", "").startswith("Main Thread"))):
            continue
        weight = int(fields["weight"].text)
        if weight <= 0 or not stack:
            raise ValueError("Running sample has no measurable weight or stack.")
        samples += 1
        leaf[stack[0]] += weight
        for frame in set(stack):
            inclusive[frame] += weight
    if not samples:
        raise ValueError("No running samples in that PID, thread scope and time window.")

    def ranking(counter: Counter) -> list[dict]:
        entries = sorted(counter.items(), key=lambda item: (-item[1], item[0]))
        return [{"symbol": symbol, "binary": binary, "sampled_ms": ns / 1e6}
                for (symbol, binary), ns in entries[:limit]]

    return {"pid": pid, "start_ns": start_ns, "end_ns": end_ns, "main_only": main_only,
            "samples": samples, "sampled_cpu_ms": sum(leaf.values()) / 1e6,
            "self": ranking(leaf), "inclusive": ranking(inclusive)}


def cmd_profile_window(args: argparse.Namespace) -> int:
    """Read one exported CPU table and print phase-specific weighted rankings as JSON."""
    print(json.dumps(profile_window(args.xml.read_text(), args.pid, args.start_ns,
                                    args.end_ns, args.main_only, args.top), indent=2))
    return 0


def read_trace_table(xml_text: str) -> list[dict[str, str | None]]:
    """Rows of one exported Instruments table as ``{column mnemonic: value}``.

    Instruments writes a value once and refers to it afterwards (``id`` / ``ref``); an empty column is a
    ``sentinel``. A value is the element's text, or its ``fmt`` attribute for a formatted label.

    Args:
        xml_text: ``xctrace export --xpath`` output holding one table.

    Returns:
        One dict per row; an empty column is None.

    Raises:
        ValueError: No schema, or a reference to an unknown id.
    """
    root = ET.fromstring(xml_text)
    columns = [node.text for node in root.findall(".//schema/col/mnemonic")]
    if not columns:
        raise ValueError("No Instruments table schema in the export.")
    ids = {e.attrib["id"]: e for e in root.iter() if "id" in e.attrib}

    def value(e: ET.Element) -> str | None:
        ref = e.get("ref")
        if ref is not None:
            if ref not in ids:
                raise ValueError(f"Unknown Instruments XML reference: {ref}")
            e = ids[ref]
        if e.tag == "sentinel":
            return None
        return (e.text or "").strip() or e.get("fmt")

    return [dict(zip(columns, (value(e) for e in row))) for row in root.iter("row")]


def frame_presentations(lifetimes: list[dict[str, str | None]]) -> list[dict]:
    """Displayed app frames of a ``coreanimation-lifetime-interval`` table, in presentation order.

    A frame's lifetime ends when it reaches the display, so ``start + duration`` is its presentation time.
    Use this instead of joining ``display-surface-swap`` by swap ID: that export drops rows in bursts (about
    2% of frames on the physical Duo captures), and each dropped burst reads as a 33-108 ms gap that never
    happened.

    Args:
        lifetimes: ``read_trace_table`` rows of the lifetime table.

    Returns:
        ``{"presented_ns", "lifetime_start_ns", "render_start_ns", "swap_id", "render_ms", "hitch_ms",
        "hitch_type", "note"}`` per frame that has a swap ID, one per distinct presentation time, sorted by it.
        ``render_start_ns`` and ``render_ms`` are None where the render server reported none.
    """
    frames = {}
    for row in lifetimes:
        if not row.get("swap-id") or row.get("start") is None or row.get("duration") is None:
            continue
        lifetime_start = int(row["start"])
        presented = lifetime_start + int(row["duration"])
        frames[presented] = {
            "presented_ns": presented,
            "lifetime_start_ns": lifetime_start,
            "render_start_ns": int(row["render-start"]) if row.get("render-start") else None,
            "swap_id": row["swap-id"],
            "render_ms": int(row["render-duration"]) / 1e6 if row.get("render-duration") else None,
            "hitch_ms": int(row["hitch-duration"]) / 1e6 if row.get("hitch-duration") else 0.0,
            "hitch_type": row.get("type-label"), "note": row.get("narrative"),
        }
    return [frames[key] for key in sorted(frames)]


def mach_window_ns(time_info: list[dict[str, str | None]], start: int, end: int) -> tuple[int, int]:
    """Convert device mach_absolute_time bounds to nanoseconds from the same trace's epoch.

    Requires a single run-start calibration and a nonempty window. Do not mix the
    continuous and absolute clock epochs, or round either through a wall clock.
    """
    if len(time_info) != 1 or time_info[0].get("update-time") != "0":
        raise ValueError("Expected one run-start time-info calibration.")
    clock = time_info[0]
    ratio = (clock.get("timebase-info") or "").split("/")
    epoch = clock.get("mabs-epoch") or ""
    if not epoch.isdecimal() or len(ratio) != 2 or not all(v.isdecimal() and int(v) > 0 for v in ratio):
        raise ValueError("Invalid absolute epoch or Mach timebase in time-info.")
    origin = int(epoch)
    if not origin <= start < end:
        raise ValueError("Mach window must start inside the trace and end after its start.")
    num, den = map(int, ratio)
    return (start - origin) * num // den, (end - origin) * num // den


def missing_swap_rows(lifetimes: list[dict[str, str | None]], swaps: list[dict[str, str | None]]) -> dict:
    """How many frame lifetimes have no row in the ``display-surface-swap`` export.

    Args:
        lifetimes: Lifetime table rows.
        swaps: Swap table rows.

    Returns:
        ``{"frames", "missing", "longest_burst"}``; bursts are runs of consecutive swap IDs.
    """
    known = {row.get("swap-id") for row in swaps}
    ordered = sorted((int(row["swap-id"]) for row in lifetimes if row.get("swap-id")))
    missing = longest = run = 0
    for swap_id in ordered:
        if str(swap_id) in known:
            run = 0
        else:
            missing += 1
            run += 1
            longest = max(longest, run)
    return {"frames": len(ordered), "missing": missing, "longest_burst": longest}


def _nearest_rank(values: list[float], fraction: float) -> float:
    """Nearest-rank percentile of a non-empty sorted list."""
    return values[max(0, -(-int(fraction * len(values) * 1000) // 1000) - 1)]


def summarize_frames(frames: list[dict], start_ns: int | None = None, end_ns: int | None = None,
                     budget_ms: float = FRAME_BUDGET_120_MS) -> dict:
    """Presentation cadence, render-server cost and hitches of the frames in one window.

    Intervals are between consecutive presented frames inside the window, never across its edges. The
    cadence histogram keys each interval by the nearest multiple of a 240 Hz tick, so 8.3 / 12.5 / 16.7 ms
    read as the panel's 120 / 80 / 60 Hz modes. A slower cadence is the system's choice unless frames also
    carry hitch time; render time over the budget says the render server could not finish a 120 Hz frame.

    Args:
        frames: ``frame_presentations`` output.
        start_ns: Inclusive trace-relative start; None is the first frame.
        end_ns: Exclusive trace-relative end; None is after the last frame.
        budget_ms: One refresh period of the target rate.

    Returns:
        Counts, interval and render percentiles in ms, the cadence histogram and every hitch row.
    """
    window = [f for f in frames if (start_ns is None or f["presented_ns"] >= start_ns)
              and (end_ns is None or f["presented_ns"] < end_ns)]
    gaps = sorted((b["presented_ns"] - a["presented_ns"]) / 1e6 for a, b in zip(window, window[1:]))
    render = sorted(f["render_ms"] for f in window if f["render_ms"] is not None)
    tick = 1000 / 240
    cadence = Counter(f"{round(gap / tick) * tick:.1f}" for gap in gaps)
    result: dict = {"frames": len(window), "intervals": len(gaps), "budget_ms": round(budget_ms, 3)}
    if gaps:
        seconds = (window[-1]["presented_ns"] - window[0]["presented_ns"]) / 1e9
        result.update({
            "frames_per_s": round(len(gaps) / seconds, 1) if seconds else None,
            "interval_p50_ms": round(_nearest_rank(gaps, 0.5), 2),
            "interval_p95_ms": round(_nearest_rank(gaps, 0.95), 2),
            "interval_p99_ms": round(_nearest_rank(gaps, 0.99), 2), "interval_max_ms": round(gaps[-1], 2),
            "intervals_over_budget": sum(gap > budget_ms + 0.05 for gap in gaps),
            "cadence_ms": dict(sorted(cadence.items(), key=lambda item: float(item[0]))),
        })
    if render:
        result.update({
            "render_p50_ms": round(_nearest_rank(render, 0.5), 2),
            "render_p95_ms": round(_nearest_rank(render, 0.95), 2), "render_max_ms": round(render[-1], 2),
            "render_over_budget": sum(value > budget_ms for value in render), "render_frames": len(render),
        })
    hitches = [f for f in window if f["hitch_ms"] > 0 or f["hitch_type"]]
    result["hitch_ms"] = round(sum(f["hitch_ms"] for f in hitches), 2)
    result["hitches"] = [{"at_ns": f["presented_ns"], "hitch_ms": round(f["hitch_ms"], 2), "type": f["hitch_type"],
                          "render_ms": None if f["render_ms"] is None else round(f["render_ms"], 2)}
                         for f in hitches]
    return result


def cmd_frame_lifetimes(args: argparse.Namespace) -> int:
    """Print presentation, render and hitch summaries of an exported frame-lifetime table as JSON."""
    lifetimes = read_trace_table(args.xml.read_text())
    frames = frame_presentations(lifetimes)
    if not frames:
        raise ValueError("No displayed frames (rows with a swap ID) in that table.")
    report: dict = {}
    if args.swaps:
        report["swap_export"] = missing_swap_rows(lifetimes, read_trace_table(args.swaps.read_text()))
    if args.time_info and not args.window:
        raise ValueError("--time-info requires --window LABEL MACH_T0 MACH_T1.")
    if args.window:
        clock = read_trace_table(args.time_info.read_text()) if args.time_info else None
        report["windows"] = {}
        for label, start, end in args.window:
            bounds = int(start), int(end)
            if clock is not None:
                bounds = mach_window_ns(clock, *bounds)
            report["windows"][label] = summarize_frames(frames, *bounds)
    else:
        report["trace"] = summarize_frames(frames)
    if args.per_second:
        first, last = frames[0]["presented_ns"] // 10**9, frames[-1]["presented_ns"] // 10**9
        report["seconds"] = {}
        for second in range(first, last + 1):
            summary = summarize_frames(frames, second * 10**9, (second + 1) * 10**9)
            if summary["frames"] >= args.per_second:
                summary.pop("hitches")
                report["seconds"][str(second)] = summary
    print(json.dumps(report, indent=2))
    return 0


def sealed_scroll_passes(receipt: str, clock: list[dict], frames: list[dict], page: str,
                         controller: str, expected_counters: dict[str, int]) -> list[dict]:
    """Grade both complete Pro journey scrolls from the same run's receipt, Mach clock and displayed frames.

    An admission counter counts attempted upstream work, not successful replies. Extra scope-specific
    counters must be present at the seal and unchanged in motion. This offline check does not attest
    to the executable's pre-seal transport policy or replace verification of the signed app and PID.
    """
    records = [line.split("\t") for line in receipt.splitlines()]

    def boundary(tag: str) -> tuple[int, int, list[str]]:
        hits = [(i, row) for i, row in enumerate(records) if row[0] == tag]
        if len(hits) != 1 or len(hits[0][1]) < 2 or not hits[0][1][1].isdecimal():
            raise ValueError(f"Expected one timestamped {tag} receipt.")
        i, row = hits[0]
        return i, int(row[1]), row

    def fields(parts: list[str]) -> dict[str, str]:
        values = {}
        for field in parts:
            name, sep, value = field.partition("=")
            if not sep or name in values:
                raise ValueError("Malformed or duplicate journey receipt field.")
            values[name] = value
        return values

    def counter(values: dict[str, str], key: str) -> int:
        value = values.get(key, "")
        if not value.isascii() or not value.isdecimal():
            raise ValueError(f"Missing or invalid counter: {key}")
        return int(value)

    if any(row[0] == "render-invalid" for row in records):
        raise ValueError("The recorder marked the journey invalid.")
    seal_index, previous_end, raw_seal = boundary("render-sealed")
    end_index, ended, _ = boundary("journey-end")
    seal = fields(raw_seal[2:])
    if seal.get("sealed") != "true" or counter(seal, "inflight") or counter(seal, "policy_denials"):
        raise ValueError("The transport did not drain and seal without policy denials.")
    counts = {key: counter(seal, key) for key in ("admitted", "service_reads", "image_reads", "service_bytes", "image_bytes")}
    if not all(counts.values()):
        raise ValueError("Missing real service data or artwork.")
    counts.update(inflight=0, policy_denials=0)
    if page in ("global-search", "global-search-songs"):
        searches = 0 if page == "global-search-songs" else 2
        counts.update(search_admissions=searches, search_replies=searches)
    for key, value in expected_counters.items():
        if value < 0 or value != counts.get(key, value):
            raise ValueError(f"Conflicting counter expectation: {key}")
        counts[key] = value
    if any(counter(seal, key) != value for key, value in counts.items()):
        raise ValueError("Seal does not prove the requested read scope.")
    report = []
    for index, row in enumerate(records):
        if row[0] != "journey-motion":
            continue
        motion = fields(row[1:])
        if motion.get("page") != page:
            continue
        if not seal_index < index < end_index or motion.get("sealed") != "true" or any(
            counter(motion, key) != value for key, value in counts.items()
        ):
            raise ValueError("Motion occurred outside the seal or upstream counters changed.")
        travel, distance = (float(motion.get(key, "0")) for key in ("travelled", "range_y"))
        if (motion.get("controller") != controller or motion.get("qualified_art") != "true"
                or not counter(motion, "rows") or motion.get("no_op") != "0"
                or not math.isfinite(distance) or distance <= 0 or not math.isfinite(travel) or travel < 2500):
            raise ValueError("Missing loaded viewport, real artwork or sufficient motion.")
        start, end = counter(motion, "mach_t0"), counter(motion, "mach_t1")
        if not previous_end <= start < end <= ended or counter(motion, "pass") != len(report) + 1:
            raise ValueError("Overlapping, repeated or out-of-order motion windows.")
        previous_end = end
        left, right = mach_window_ns(clock, start, end)
        if not 5 * 10**9 <= right - left <= 7 * 10**9:
            raise ValueError("Expected a complete nominal six-second journey scroll.")
        displayed = [f for f in frames if left <= f["presented_ns"] < right]
        gaps = sorted(b["presented_ns"] - a["presented_ns"] for a, b in zip(displayed, displayed[1:]))
        if len(gaps) < 300 or gaps[0] <= 0:
            raise ValueError("Insufficient ordered frame presentations.")
        p99 = gaps[(99 * len(gaps) + 99) // 100 - 1]
        limit = 10**9 // 120 + 50_000
        report.append({"pass": len(report) + 1, "intervals": len(gaps), "p99_ns": p99,
                       "within_budget": p99 <= limit, "late": sum(g > limit for g in gaps),
                       "max_gap_ms": gaps[-1] / 1e6, "max_hitch_ms": max(f["hitch_ms"] for f in displayed),
                       "range_pt": distance, "travel_pt": travel})
    if len(report) != 2:
        raise ValueError("Expected two complete scrolls of the requested page.")
    return report


def cmd_sealed_scroll(args: argparse.Namespace) -> int:
    """Verify an exported public journey without a device or network; return 1 for a measured miss."""
    expected = {}
    for item in args.expect_counter:
        key, sep, value = item.partition("=")
        if not sep or not key or key in expected or not value.isdecimal():
            raise ValueError("--expect-counter requires unique NAME=COUNT arguments.")
        expected[key] = int(value)
    try:
        clock = read_trace_table((args.directory / "time-info.xml").read_text())
        frames = frame_presentations(read_trace_table((args.directory / "coreanimation-lifetime-interval.xml").read_text()))
        receipt = (args.directory / "app.tsv").read_text()
    except OSError as error:
        raise ValueError(f"Cannot read the exported journey: {error}") from error
    results = sealed_scroll_passes(receipt, clock, frames, args.page, args.controller, expected)
    print(json.dumps(results, indent=2))
    return 0 if all(p["within_budget"] for p in results) else 1


def top_symbols(samples: list[tuple[str, list[tuple[str, str]]]], limit: int = 25,
                app_only: bool = False, main_only: bool = False) -> list[tuple[str, int]]:
    """Heaviest symbols of parsed time-profile samples.

    Args:
        samples: ``parse_time_profile`` output.
        limit: Symbols to return.
        app_only: Attribute each sample to its first frame from the app's own
            modules (``Festival*``) instead of the leaf; samples without one are skipped.
        main_only: Only main-thread samples.

    Returns:
        ``(symbol, samples)`` pairs, heaviest first.
    """
    counts: Counter[str] = Counter()
    for thread, stack in samples:
        if main_only and not thread.startswith("Main Thread"):
            continue
        for name, binary in stack:
            if not app_only or binary.startswith("Festival"):
                counts[name] += 1
                break
    return counts.most_common(limit)

# endregion

# region Process helpers


def _env() -> dict[str, str]:
    env = dict(os.environ)
    env["DEVELOPER_DIR"] = DEVELOPER_DIR
    return env


def _run(cmd: list[str], check: bool = True, **kw) -> subprocess.CompletedProcess:
    print("+", " ".join(cmd), file=sys.stderr)
    return subprocess.run(cmd, check=check, env=kw.pop("env", _env()), **kw)


def cpu_seconds(pid: int) -> float | None:
    """Cumulative CPU seconds of a live process.

    Args:
        pid: Process id.

    Returns:
        Seconds, or None when the process is gone.
    """
    result = subprocess.run(["ps", "-o", "time=", "-p", str(pid)], capture_output=True, text=True)
    if result.returncode != 0 or not result.stdout.strip():
        return None
    return parse_cpu_time(result.stdout)


def rss_mb(pid: int) -> float | None:
    """Resident memory of a live process in MB."""
    result = subprocess.run(["ps", "-o", "rss=", "-p", str(pid)], capture_output=True, text=True)
    try:
        return round(int(result.stdout.strip()) / 1024, 1)
    except ValueError:
        return None


def sample_cpu(pid: int, duration: float, interval: float) -> dict:
    """Sample a process's CPU in consecutive windows.

    Args:
        pid: Process id.
        duration: Total seconds.
        interval: Window length.

    Returns:
        ``summarize_cpu`` output plus ``rss_mb``.
    """
    windows: list[float] = []
    last_cpu = cpu_seconds(pid)
    last_wall = time.monotonic()
    end = last_wall + duration
    while last_cpu is not None and time.monotonic() < end:
        time.sleep(interval)
        cpu, wall = cpu_seconds(pid), time.monotonic()
        if cpu is None:
            break
        windows.append(cpu_percent(cpu - last_cpu, wall - last_wall))
        last_cpu, last_wall = cpu, wall
    summary = summarize_cpu(windows)
    summary["rss_mb"] = rss_mb(pid)
    return summary


def wait_for_mark(log: Path, mark: str, timeout: float) -> None:
    """Poll a stall log until a counter's first mark appears (or the timeout passes).

    Args:
        log: ``FST_DEBUG_STALL_LOG`` path.
        mark: Counter name.
        timeout: Seconds before giving up.
    """
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            if mark in (json.loads(log.read_text()).get("counters") or {}):
                return
        except (OSError, json.JSONDecodeError):
            pass
        time.sleep(0.2)


def wait_for_stress(log: Path, timeout: float) -> dict:
    """Poll a stall log until the stress pass's end mark appears.

    Args:
        log: ``FST_DEBUG_STALL_LOG`` path.
        timeout: Seconds before giving up (the partial report is returned).

    Returns:
        The last report read (empty when none was written).
    """
    deadline = time.monotonic() + timeout
    report: dict = {}
    while time.monotonic() < deadline:
        try:
            report = json.loads(log.read_text())
        except (OSError, json.JSONDecodeError):
            pass
        if STRESS_END in (report.get("counters") or {}):
            time.sleep(1.0)  # let the final units land
            try:
                report = json.loads(log.read_text())
            except (OSError, json.JSONDecodeError):
                pass
            break
        time.sleep(0.5)
    return report


def trace_argv(pid: int | str, template: str, seconds: float, out: Path, device: str | None) -> list[str]:
    """``xctrace record`` invocation attached to a process.

    Args:
        pid: Process id (or name).
        template: xctrace template name.
        seconds: Time limit.
        out: ``.trace`` destination.
        device: Simulator UDID for an iPad process, or None for this Mac.

    Returns:
        Argument vector.
    """
    argv = ["xcrun", "xctrace", "record", "--template", template, "--attach", str(pid),
            "--time-limit", f"{int(seconds)}s", "--output", str(out), "--no-prompt"]
    if device:
        argv[3:3] = ["--device", device]
    return argv


def start_trace(pid: int | str, template: str, seconds: float, out: Path, device: str | None) -> subprocess.Popen:
    """Attach Instruments to a running process in the background.

    Args:
        pid: Process id.
        template: xctrace template name.
        seconds: Time limit.
        out: ``.trace`` destination (replaced).
        device: Simulator UDID for an iPad process, or None for this Mac.

    Returns:
        The running ``xctrace`` process; ``wait()`` for the trace to be written.
    """
    if out.exists():
        subprocess.run(["rm", "-rf", str(out)], check=False)
    out.parent.mkdir(parents=True, exist_ok=True)
    argv = trace_argv(pid, template, seconds, out, device)
    print("+", " ".join(argv), file=sys.stderr)
    log = open(out.with_suffix(".log"), "w")
    return subprocess.Popen(argv, env=_env(), stdout=log, stderr=subprocess.STDOUT)


def print_top(trace: Path, limit: int) -> dict:
    """Export a Time Profiler trace and list its heaviest leaf and app symbols."""
    result = subprocess.run(
        ["xcrun", "xctrace", "export", "--input", str(trace), "--xpath",
         '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]'],
        capture_output=True, text=True, env=_env(),
    )
    if result.returncode != 0 or "<row" not in result.stdout:
        print(f"no time-profile table in {trace}", file=sys.stderr)
        return {}
    samples = parse_time_profile(result.stdout)
    leaf = top_symbols(samples, limit)
    app = top_symbols(samples, limit, app_only=True)
    total = len(samples)
    main = sum(1 for thread, _ in samples if thread.startswith("Main Thread"))
    print(f"\n{total} samples ({main} main thread). Heaviest leaf symbols:")
    for name, count in leaf:
        print(f"  {count:6d}  {100 * count / total:5.1f}%  {name}")
    print("Heaviest first app frame:")
    for name, count in app:
        print(f"  {count:6d}  {100 * count / total:5.1f}%  {name}")
    return {"samples": total, "leaf": leaf, "app": app}

# endregion

# region Commands


def cmd_build(args: argparse.Namespace) -> int:
    configuration = "Release" if args.probe else args.configuration
    _run(["xcodegen", "generate", "-q"], cwd=APPLE_DIR)
    mac_app.BUILD_LOCK_PATH.touch(exist_ok=True)
    import fcntl
    with open(mac_app.BUILD_LOCK_PATH, "w") as lock:
        print(f"waiting for build lock {mac_app.BUILD_LOCK_PATH} ...", file=sys.stderr)
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            result = _run(build_argv(args.target, configuration, args.probe), cwd=APPLE_DIR, check=False)
        finally:
            fcntl.flock(lock, fcntl.LOCK_UN)
    return result.returncode


def _measure(args: argparse.Namespace, pid: int, stall_log: Path | None, device: str | None) -> dict:
    """Settle, then CPU (or stress) and an optional trace; shared by both targets."""
    result: dict = {"pid": pid}
    out = Path(args.out_dir).expanduser() / f"{args.label or args.target}-{(args.trace or '').replace(' ', '')}.trace"
    tracer = None
    if args.stress and stall_log:
        # With --trace the recording covers the stress pass itself (--duration long
        # enough for the pass; it starts ~3 s after the list loads).
        if args.trace:
            tracer = start_trace(pid, args.trace, args.duration, out, device)
        sampler = None
        if getattr(args, "sample", 0):
            # macOS `sample` reads the simulator app (a host process), where xctrace can't.
            wait_for_mark(stall_log, STRESS_START, args.stress_timeout)
            sample_out = Path(args.out_dir).expanduser() / f"{args.label or args.target}-sample.txt"
            sampler = subprocess.Popen(["sample", str(pid), str(args.sample), "1", "-mayDie",
                                        "-file", str(sample_out)],
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            result["sample"] = str(sample_out)
        report = wait_for_stress(stall_log, args.stress_timeout)
        if sampler is not None:
            sampler.wait()
        result["stress"] = summarize_stalls(report)
        result["stress"]["max_awake_ms"] = report.get("maxAwakeMs")
    else:
        time.sleep(args.settle)
        if args.trace:
            tracer = start_trace(pid, args.trace, args.duration, out, device)
        else:
            result["cpu"] = sample_cpu(pid, args.duration, args.interval)
    if tracer is not None:
        tracer.wait()
        result["trace"] = str(out)
        if args.top and args.trace == "Time Profiler":
            result["top"] = print_top(out, args.top)
    return result


def _report(args: argparse.Namespace, result: dict) -> int:
    result.update({"target": args.target, "configuration": args.configuration, "probe": args.probe,
                   "tab": args.tab, "route": args.route, "label": args.label})
    text = json.dumps(result, indent=2, default=str)
    print(text)
    if args.json:
        Path(args.json).expanduser().write_text(text + "\n")
    return 0


def cmd_mac(args: argparse.Namespace) -> int:
    configuration = "Release" if args.probe else args.configuration
    bundle = app_bundle("mac", configuration, args.probe)
    if not bundle.exists():
        print(f"No build at {bundle}; run `apple_perf.py build mac` first.", file=sys.stderr)
        return 1
    mac_app.cmd_quit(argparse.Namespace(timeout=5.0))
    extra: list[str] = []
    stall_log = None
    if args.fling:
        print("--fling drives a UIScrollView: iOS/iPadOS only (use `ipad --device iphone27`).",
              file=sys.stderr)
        return 2
    if args.stress:
        stall_log = Path(args.out_dir).expanduser() / f"{args.label or 'mac'}-stalls.json"
        stall_log.parent.mkdir(parents=True, exist_ok=True)
        stall_log.unlink(missing_ok=True)
        extra += ["FST_DEBUG_SONGS_SCROLL_STRESS=1", f"FST_DEBUG_STALL_LOG={stall_log}"]
    # Last, so `--env` can override the stress defaults (e.g.
    # `FST_DEBUG_SONGS_SCROLL_STRESS=animated` for the pre-`ListJump` A/B).
    extra += list(args.env or [])
    env = mac_app.launch_environment(
        mac_app._env(), tab=args.tab, route=args.route, profile=mac_app.resolve_profile(args.profile),
        size=mac_app.parse_size(args.size) if args.size else None, extra=extra,
    )
    log_path = DEFAULT_OUT / "mac-app.log"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    with open(log_path, "w") as log:
        process = subprocess.Popen(mac_app.launch_argv(bundle), env=env, stdout=log,
                                   stderr=subprocess.STDOUT, start_new_session=True)
    mac_app.PID_PATH.write_text(f"{process.pid} {REPO_ROOT}\n")
    if mac_app.wait_for_window(process.pid, 30) is None:
        print(f"no window (log: {log_path})", file=sys.stderr)
        return 1
    try:
        result = _measure(args, process.pid, stall_log, None)
    finally:
        if not args.keep:
            mac_app.cmd_quit(argparse.Namespace(timeout=5.0))
    return _report(args, result)


def cmd_ipad(args: argparse.Namespace) -> int:
    if args.trace:
        # Xcode 27.1: `xctrace record --attach` finds no simulator app, by host pid
        # ("Cannot find process for provided pid") or by name with `--device`.
        print("--trace is Mac-only: xctrace cannot attach to simulator apps on this host; "
              "profile the shared SwiftUI code with `apple_perf.py mac --trace`.", file=sys.stderr)
        return 2

    configuration = "Release" if args.probe else args.configuration
    bundle = app_bundle("ipad", configuration, args.probe)
    if not bundle.exists():
        print(f"No build at {bundle}; run `apple_perf.py build ipad` first.", file=sys.stderr)
        return 1
    udid = ios_sim.resolve_device(args.device)
    bundle_id = ipad_product().bundle_id
    stall_log = None
    launch_env = _env()
    if args.tab:
        launch_env["SIMCTL_CHILD_FST_DEBUG_TAB"] = args.tab
    if args.route:
        launch_env["SIMCTL_CHILD_FST_DEBUG_ROUTE"] = args.route
    if args.profile:
        launch_env["SIMCTL_CHILD_FST_DEBUG_PROFILE"] = mac_app.resolve_profile(args.profile)
    if args.fling:
        args.stress = True
    if args.stress:
        stall_log = Path(args.out_dir).expanduser() / f"{args.label or 'ipad'}-stalls.json"
        stall_log.parent.mkdir(parents=True, exist_ok=True)
        stall_log.unlink(missing_ok=True)
        if args.fling:
            launch_env["SIMCTL_CHILD_FST_DEBUG_FLING_STRESS"] = "1"
        else:
            launch_env["SIMCTL_CHILD_FST_DEBUG_SONGS_SCROLL_STRESS"] = "1"
        launch_env["SIMCTL_CHILD_FST_DEBUG_STALL_LOG"] = str(stall_log)
    # After the stress defaults, so `--env` can override them.
    for pair in args.env or []:
        key, _, value = pair.partition("=")
        launch_env[f"SIMCTL_CHILD_{key}"] = value
    # The FST simulator lock plus the devcap hold that boot_exclusive's slim step requires.
    with ios_sim.sim_lock(udid, "perf ipad"):
        ios_sim.boot_exclusive(udid)
        _run(["xcrun", "simctl", "install", udid, str(bundle)])
        _run(["xcrun", "simctl", "terminate", udid, bundle_id], check=False, capture_output=True)
        launched = _run(["xcrun", "simctl", "launch", udid, bundle_id], env=launch_env,
                        capture_output=True, text=True)
        pid = parse_launch_pid(launched.stdout)
        if pid is None:
            print(f"could not read the app pid from {launched.stdout!r}", file=sys.stderr)
            return 1
        try:
            result = _measure(args, pid, stall_log, udid)
        finally:
            _run(["xcrun", "simctl", "terminate", udid, bundle_id], check=False, capture_output=True)
    return _report(args, result)


def _add_measure_args(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--configuration", default="Debug", choices=["Debug", "Release"])
    parser.add_argument("--probe", action="store_true", help="Release optimization with Debug hooks")
    parser.add_argument("--tab", help="FST_DEBUG_TAB (Debug/probe only)")
    parser.add_argument("--route", help="FST_DEBUG_ROUTE (Debug/probe only)")
    parser.add_argument("--profile", default="sfentonx", help="'sfentonx', accountId:name, or '' for none")
    parser.add_argument("--env", action="append", help="Extra KEY=VALUE launch environment")
    parser.add_argument("--settle", type=float, default=20.0, help="Seconds before measuring")
    parser.add_argument("--duration", type=float, default=20.0, help="Seconds of CPU sampling / tracing")
    parser.add_argument("--interval", type=float, default=2.0, help="CPU window length")
    parser.add_argument("--stress", action="store_true", help="Run the Songs scroll stress pass and count stalls")
    parser.add_argument("--fling", action="store_true",
                        help="iOS: fast-flick the page's main scroll view (ScrollFlingStress) and "
                             "tally each frame's main-thread work against the 120/60 Hz budgets")
    parser.add_argument("--sample", type=int, default=0, metavar="SECONDS",
                        help="With --stress/--fling: run macOS `sample` on the app for SECONDS "
                             "from the pass's start mark (call trees; works on simulator apps)")
    parser.add_argument("--stress-timeout", type=float, default=150.0)
    parser.add_argument("--trace", help="xctrace template, e.g. 'Time Profiler', 'Animation Hitches', 'SwiftUI'")
    parser.add_argument("--top", type=int, default=0, help="With 'Time Profiler': print the N heaviest symbols")
    parser.add_argument("--out-dir", default=str(DEFAULT_OUT))
    parser.add_argument("--label", help="Name for output files and the JSON record")
    parser.add_argument("--json", help="Also write the result JSON here")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    window = sub.add_parser("profile-window", help="Rank sampled CPU in a single run's exported time-profile XML")
    window.add_argument("xml", type=Path)
    window.add_argument("--pid", type=int, required=True)
    window.add_argument("--start-ns", type=int, required=True, help="Inclusive trace-relative start")
    window.add_argument("--end-ns", type=int, required=True, help="Exclusive trace-relative end")
    window.add_argument("--main-only", action="store_true")
    window.add_argument("--top", type=int, default=20)
    window.set_defaults(func=cmd_profile_window)

    lifetimes = sub.add_parser(
        "frame-lifetimes",
        help="Presentation cadence, render-server time and hitches from an exported coreanimation-lifetime-interval XML")
    lifetimes.add_argument("xml", type=Path)
    lifetimes.add_argument("--swaps", type=Path, help="display-surface-swap XML: report rows the export dropped")
    lifetimes.add_argument("--time-info", type=Path,
                           help="same-run time-info XML; interpret --window bounds as device mach_absolute_time ticks")
    lifetimes.add_argument("--window", nargs=3, action="append", metavar=("LABEL", "START", "END"),
                           help="Trace-relative nanoseconds, or raw Mach ticks with --time-info (repeatable)")
    lifetimes.add_argument("--per-second", type=int, metavar="MIN_FRAMES",
                           help="Also summarize each second that presented at least this many frames")
    lifetimes.set_defaults(func=cmd_frame_lifetimes)

    sealed = sub.add_parser("sealed-scroll", help="Grade two post-seal device scrolls from exported journey evidence")
    sealed.add_argument("directory", type=Path, help="Contains app.tsv, time-info.xml and coreanimation-lifetime-interval.xml")
    sealed.add_argument("--page", required=True, help="Expected journey-motion page")
    sealed.add_argument("--controller", required=True, help="Expected native controller")
    sealed.add_argument("--expect-counter", action="append", default=[], metavar="NAME=COUNT",
                        help="Require a scope-specific admission or response receipt (repeatable)")
    sealed.set_defaults(func=cmd_sealed_scroll)

    build = sub.add_parser("build", help="Build a target in a flavour")
    build.add_argument("target", choices=["mac", "ipad"])
    build.add_argument("--configuration", default="Debug", choices=["Debug", "Release"])
    build.add_argument("--probe", action="store_true", help="Release optimization with Debug hooks")
    build.set_defaults(func=cmd_build)

    mac = sub.add_parser("mac", help="Measure the Mac app")
    _add_measure_args(mac)
    mac.add_argument("--size", default="1280x820", help="Window content size (Debug/probe only)")
    mac.add_argument("--keep", action="store_true", help="Leave the app running")
    mac.set_defaults(func=cmd_mac, target="mac")

    ipad = sub.add_parser("ipad", help="Measure the iPad app in the simulator")
    _add_measure_args(ipad)
    ipad.add_argument("--device", default="ipad")
    ipad.set_defaults(func=cmd_ipad, target="ipad")

    args = parser.parse_args(argv)
    if getattr(args, "profile", None) == "":
        args.profile = None
    try:
        return args.func(args)
    except ValueError as error:
        print(error, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())

# endregion
