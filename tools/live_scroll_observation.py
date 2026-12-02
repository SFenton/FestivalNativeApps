#!/usr/bin/env python3
"""Passively score marked page drags during ordinary use of one installed Release. No UI driver or service calls."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent))
import live_suggestions_capture as capture
from apple_perf import frame_presentations, read_trace_table
from live_suggestions_score import (MAX_FRESH_INPUT_GAP_NS, MIN_INTERVALS_PER_SWIPE, PRESENTATION_BUDGET_NS,
                                    TIMESTAMP_MATCH_TOLERANCE_NS, native_drag_metrics)

SUBSYSTEM = "com.sfenton.fst.page-scroll"
ROUTES = ("songs", "full-rankings", "full-combo-rankings", "compete", "song-detail", "song-leaderboard",
          "song-band-leaderboard", "band-rankings", "player-profile", "statistics", "rivals", "all-rivals",
          "rival-detail", "rivalry", "suggestions", "shop", "player-bands", "band-detail", "player-history",
          "settings", "global-search", "privacy-policy", "notifications", "song-paths", "leaderboards")


def decode_drags(raw, pid, image_uuid):
    """Pair interval signposts by their on-device identity; never export the identity or free text."""
    events = []
    for time_ns, fields, image in capture.scoped_signposts(raw, pid, {"NativePageDrag"}, subsystem=SUBSYSTEM):
        capture.require(image == image_uuid, "Observed page marker image does not match the signed executable.")
        event_type = fields["event-type"].text
        capture.require(event_type in {"Begin", "End"}, "Invalid page interval event.")
        token = fields["identifier"].text
        capture.require(token and token.isdecimal() and int(token) > 0, "Invalid page interval identity.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        pattern = (r"route=(\d+)" if event_type == "Begin" else
                   r"route=(\d+) completed=([01]) travel=(-?(?:\d{1,3}(?:,\d{3})+|\d+))")
        match = re.fullmatch(pattern, message)
        capture.require(match, "Unknown page measurement format.")
        route = int(match[1])
        capture.require(1 <= route <= len(ROUTES), "Unknown page measurement ID.")
        travel = int(match[3].replace(",", "")) if event_type == "End" else 0
        # Xcode can format a signed %d as its sign-extended UInt64 value, even in the XML's fmt attribute.
        if (1 << 64) - (1 << 31) <= travel < 1 << 64:
            travel -= 1 << 64
        capture.require(-(1 << 31) <= travel < 1 << 31, "Out-of-range movement.")
        events.append((time_ns, token, route, event_type, event_type == "End" and match[2] == "1", travel))
    return sorted(events, key=lambda e: e[0])


def grade(events, frames, swaps):
    """Keep all complete windows and explicitly disqualify lost boundaries or ambiguous motion."""
    active = {}
    pages = {}
    presentations = {str(f["swap_id"]): f["presented_ns"] for f in frames}
    input_times = set()
    for row in swaps:
        stamp = presentations.get(row.get("swap-id"))
        raw_hid, raw_swap = row.get("hid-time") or "", row.get("timestamp") or ""
        if stamp is None or not raw_hid.isdecimal() or not raw_swap.isdecimal():
            continue
        hid = int(raw_hid)
        if (hid > 0 and 0 <= stamp - hid < MAX_FRESH_INPUT_GAP_NS
                and abs(stamp - int(raw_swap)) <= TIMESTAMP_MATCH_TOLERANCE_NS):
            input_times.add(hid)
    def page(route):
        return pages.setdefault(route, {"windows": [], "issues": []})

    for time_ns, token, route, kind, completed, travel in events:
        entry = page(route)
        if kind == "Begin":
            if active:
                # Do not let simultaneous or overwritten markers accidentally certify two pages.
                for other, _ in active.values():
                    page(other)["issues"].append("overlapping-drags")
                entry["issues"].append("overlapping-drags")
            active[token] = (route, time_ns)
            continue
        prior = active.pop(token, None)
        if not prior or prior[0] != route or time_ns <= prior[1]:
            entry["issues"].append("unpaired-end")
            if prior:
                page(prior[0])["issues"].append("mismatched-end")
            continue
        if not completed or abs(travel) < 8:
            entry["issues"].append("cancelled-or-no-travel")
            continue
        lo = prior[1]
        if not frames or lo < frames[0]["presented_ns"] or time_ns > frames[-1]["presented_ns"]:
            entry["issues"].append("outside-presented-trace")
            continue
        metrics = native_drag_metrics(frames, swaps, lo, time_ns)
        # A long stationary hold plus a small net displacement is not a sustained scroll.
        ticks = [lo, *sorted(h for h in input_times if lo < h < time_ns), time_ns]
        if max(b - a for a, b in zip(ticks, ticks[1:])) > MAX_FRESH_INPUT_GAP_NS:
            metrics["eligible"] = False
            metrics["issues"].append("insufficient-input-coverage")
        entry["windows"].append({"direction": "forward" if travel > 0 else "reverse", **metrics})
    for route, _ in active.values():
        page(route)["issues"].append("unpaired-begin")

    for entry in pages.values():
        finish_page(entry)
    return pages


def finish_page(entry):
    """Assess independent windows; never combine frame intervals from different drags or pages."""
    windows = entry["windows"]
    if len(windows) < 3 or len({w["direction"] for w in windows}) < 2:
        entry["issues"].append("need-three-drags-including-reversal")
    entry["issues"] = sorted(set(entry["issues"]))
    if entry["issues"] or any(not w["eligible"] for w in windows):
        entry["status"] = "inconclusive"
    elif any(not w["sample_p99_within_budget"] for w in windows):
        entry["status"] = "miss"
    else:
        entry["status"] = "pass"


def recording_id(run, image_uuid, pid):
    """Identify a trace run without persisting its process or device identifiers."""
    date = run.findtext("info/summary/start-date")
    capture.require(date, "Missing trace start time.")
    return hashlib.sha256(f"{date}|{pid}|{image_uuid}".encode()).hexdigest()[:24]


def merge(reports, image_uuid):
    """Combine independent ordinary-use recordings of the same installed build without dropping failed evidence."""
    capture.require(reports, "No observations supplied.")
    seen, pages, sources = set(), {}, set()
    for report in reports:
        capture.require(isinstance(report, dict), "Expected an original passive report.")
        evidence = report.get("passive_page_evidence") if "passive_page_evidence" in report else report
        capture.require(isinstance(evidence, dict) and isinstance(evidence.get("pages"), dict),
                        "Expected an original passive recording, not an inventory or fixture result.")
        token = evidence.get("recording_id", "")
        capture.require(isinstance(token, str) and re.fullmatch(r"[a-f0-9]{24}", token) and token not in seen,
                        "Missing or duplicate recording identity.")
        actual = report.get("marker_image_uuid") or (
            image_uuid if report.get("marker_image_uuids") == [image_uuid] else None)
        capture.require(report.get("bundle") == capture.RETAIL and actual == image_uuid,
                        "Recording is unattributed or belongs to a different executable.")
        source = (report.get("version"), report.get("build"), report.get("os"))
        capture.require(all(isinstance(x, str) and x for x in source), "Missing product or OS version.")
        seen.add(token)
        sources.add(source)
        for name, result in evidence["pages"].items():
            capture.require(name in ROUTES and isinstance(result, dict) and isinstance(result.get("windows"), list)
                            and isinstance(result.get("issues"), list) and all(isinstance(i, str) for i in result["issues"]),
                            "Unknown or invalid page.")
            entry = pages.setdefault(ROUTES.index(name) + 1, {"windows": [], "issues": []})
            # Only the minimum independent window/direction count can be satisfied by a later recording.
            entry["issues"].extend(i for i in result["issues"] if i != "need-three-drags-including-reversal")
            for w in result["windows"]:
                capture.require(isinstance(w, dict) and w.get("direction") in ("forward", "reverse") and type(w.get("eligible")) is bool,
                                "Invalid input direction or window.")
                if w["eligible"]:
                    capture.require(type(w.get("interval_count")) is int and w["interval_count"] >= MIN_INTERVALS_PER_SWIPE
                                    and type(w.get("p99_ns")) is int and w["p99_ns"] > 0
                                    and w.get("sample_p99_within_budget") is (w["p99_ns"] <= PRESENTATION_BUDGET_NS)
                                    and w.get("issues") == [], "Inconsistent qualified window.")
                entry["windows"].append(w)
    capture.require(len(sources) == 1, "Do not combine different build or OS versions.")
    for entry in pages.values():
        finish_page(entry)
    version, build, os_version = sources.pop()
    return {"scope": "combined-ordinary-use-recordings", "session_count": len(seen), "bundle": capture.RETAIL,
            "version": version, "build": build, "os": os_version, "marker_image_uuid": image_uuid,
            "inventory": coverage(pages), "pages": {ROUTES[k - 1]: v for k, v in pages.items()}}


def coverage(pages):
    """Keep the per-page outcome distinct from coverage of the entire moving-route inventory."""
    unseen = [name for index, name in enumerate(ROUTES, 1) if index not in pages]
    states = {p["status"] for p in pages.values()}
    status = "miss" if "miss" in states else ("pass" if not unseen and states == {"pass"} else "incomplete")
    return {"status": status, "not_observed": unseen, "observed_count": len(pages), "expected_count": len(ROUTES)}


def observe(udid, image_uuid, seconds, private):
    """Record only FST: no XCTest, navigation, swipes, screen recording, traffic collection or profile headers."""
    capture.require_usb_pro(udid)
    app = capture.installed_app(udid)
    trace = private / "ordinary.trace"
    options = private / "instruments.json"
    options.write_text(json.dumps({"os_signpost": {"dynamicTracingEnabledSubsystems": [SUBSYSTEM],
                                                   "recordAllProcessesInSingleProcessMode": False}}))
    capture.checked(["xcrun", "xctrace", "record", "--device", udid, "--no-prompt", "--time-limit", f"{seconds}s",
                     "--output", trace, "--instrument", "Core Animation FPS", "--instrument", "Frame Lifetimes",
                     "--instrument", "os_signpost", "--recording-options", options, "--launch", "--", capture.RETAIL],
                    "Passive observation of the normal app", seconds + 90)
    xp = ["xcrun", "xctrace", "export", "--input", trace]
    toc = ET.fromstring(capture.checked([*xp, "--toc"], "Verify observed target", 90))
    proc = toc.find("./run/info/target/process")
    capture.require(proc is not None and proc.get("type") == "launched" and (proc.get("pid") or "").isdecimal(),
                    "No recorder-launched target.")
    pid = int(proc.get("pid"))
    run = capture.check_target(toc, udid, pid, app["url"])
    after = capture.installed_app(udid)
    capture.require(all(app[k] == after[k] for k in ("url", "version", "bundleVersion")), "Installation changed.")
    selector = ('/trace-toc/run[@number="1"]/data/table[@schema="os-signpost" and '
                f'@target-pid="SINGLE" and @dynamic-tracing-enabled-subsystems=\'"{SUBSYSTEM}"\']')
    raw = capture.checked([*xp, "--xpath", selector], "Export scoped event metadata", 180)
    events = decode_drags(raw, pid, image_uuid)
    def table(name):
        return read_trace_table(capture.checked([*xp, "--xpath", capture.job_table(run, name, pid)],
                                                "Export " + name, 180).decode())
    pages = grade(events, frame_presentations(table("coreanimation-lifetime-interval")),
                  table("display-surface-swap")) if events else {}
    return {"scope": "observed-pages-only", "bundle": capture.RETAIL, "version": app["version"],
            "build": app["bundleVersion"], "os": run.find("info/target/device").get("os-version"),
            "recording_id": recording_id(run, image_uuid, pid),
            "marker_image_uuid": image_uuid if events else None,
            "pages": {ROUTES[route-1]: value for route, value in pages.items()},
            "inventory": coverage(pages),
            "utc": datetime.now(timezone.utc).isoformat()}


def main():
    """Record one operator-approved, bounded passive session, retaining only an anonymous aggregate."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device")
    parser.add_argument("--image-uuid", required=True)
    parser.add_argument("--seconds", type=int)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--observe-normal-use", action="store_true")
    action.add_argument("--merge", type=Path, nargs="+", help="Merge original anonymous receipts offline")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    os.environ["DEVELOPER_DIR"] = capture.DEVELOPER
    try:
        capture.require(re.fullmatch(r"[A-F0-9]{8}(?:-[A-F0-9]{4}){3}-[A-F0-9]{12}", args.image_uuid),
                        "Supply the exact marked Mach-O UUID.")
        capture.require(not args.output.exists() and args.output.parent.is_dir(), "Output must be a new file.")
        if args.merge:
            capture.require(not args.device and args.seconds is None, "Offline merge takes no device options.")
            report = merge([json.loads(f.read_bytes()) for f in args.merge], args.image_uuid)
            capture.save_report(args.output, report)
        else:
            capture.require(args.device and args.seconds is not None and 15 <= args.seconds <= 240,
                            "Supply a device and choose a 15-240 second observation.")
            with tempfile.TemporaryDirectory(prefix="fst-passive-page-scroll-") as directory:
                report = observe(args.device, args.image_uuid, args.seconds, Path(directory))
                capture.save_report(args.output, report)
        print(f"Observed {len(report['pages'])} named pages. Unseen pages are unverified.")
        return {"miss": 1, "pass": 0, "incomplete": 2}[report["inventory"]["status"]]
    except (OSError, ValueError, KeyError, ET.ParseError, subprocess.TimeoutExpired) as exc:
        print(f"Unscored: {exc if isinstance(exc, capture.CaptureError) else type(exc).__name__}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
