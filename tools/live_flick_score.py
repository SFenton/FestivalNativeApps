#!/usr/bin/env python3
"""Grade variable-length native page flick captures from target-scoped Instruments exports."""

from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path
from typing import Any
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent))

from apple_perf import frame_presentations, mach_window_ns, read_trace_table  # noqa: E402


FORMAT_VERSION = 2
PRESENTATION_BUDGET_NS = 8_383_300
PREFERRED_CONTACT_INTERVALS = 300
FAST_COAST_THRESHOLD_PT_S = 300
FIXED_COAST_CROSSCHECK_NS = 400_000_000
MARKER_KINDS = ("artwork", "publication", "notice")
MAX_BOUNDARY_MATCH_NS = 100_000_000
MAX_FRAME_FREE_NS = 100_000_000
PAGES = (
    "songs",
    "full-rankings",
    "full-combo-rankings",
    "compete",
    "song-detail",
    "song-leaderboard",
    "song-band-leaderboard",
    "band-rankings",
    "player-profile",
    "statistics",
    "rivals",
    "all-rivals",
    "rival-detail",
    "rivalry",
    "suggestions",
    "shop",
    "player-bands",
    "band-detail",
    "player-history",
    "settings",
    "global-search",
    "privacy-policy",
    "notifications",
    "song-paths",
    "leaderboards",
)


class EvidenceError(Exception):
    """A sanitized, fail-closed scoring error."""

    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


def _read_json(directory: Path, name: str) -> Any:
    """Read one private JSON sidecar without exposing its path."""
    try:
        return json.loads((directory / name).read_text(encoding="utf-8"))
    except FileNotFoundError as error:
        raise EvidenceError(f"missing-{name}") from error
    except json.JSONDecodeError as error:
        raise EvidenceError(f"invalid-{name}") from error
    except (OSError, UnicodeError) as error:
        raise EvidenceError(f"unreadable-{name}") from error


def _read_trace(directory: Path, name: str) -> list[dict[str, str | None]]:
    """Read one Instruments export with a sanitized failure."""
    try:
        return read_trace_table((directory / name).read_text(encoding="utf-8"))
    except FileNotFoundError as error:
        raise EvidenceError(f"missing-{name}") from error
    except (ET.ParseError, ValueError) as error:
        raise EvidenceError(f"invalid-{name}") from error
    except (OSError, UnicodeError) as error:
        raise EvidenceError(f"unreadable-{name}") from error


def _integer(value: Any) -> bool:
    """Return whether a JSON value is an integer coordinate rather than a boolean."""
    return isinstance(value, int) and not isinstance(value, bool)


def _gestures(directory: Path) -> dict[str, Any]:
    """Validate the variable-length XCTest receipt."""
    document = _read_json(directory, "gestures.json")
    if (
        not isinstance(document, dict)
        or set(document) != {"version", "page", "gestures"}
        or document.get("version") != FORMAT_VERSION
        or document.get("page") not in PAGES
        or not isinstance(document.get("gestures"), list)
        or not document["gestures"]
    ):
        raise EvidenceError("invalid-gestures")
    for index, gesture in enumerate(document["gestures"], 1):
        if (
            not isinstance(gesture, dict)
            or set(gesture) != {"index", "direction", "start_mach", "end_mach", "moved"}
            or gesture.get("index") != index
            or gesture.get("direction") not in ("forward", "reverse")
            or not _integer(gesture.get("start_mach"))
            or not _integer(gesture.get("end_mach"))
            or gesture["start_mach"] < 0
            or gesture["start_mach"] >= gesture["end_mach"]
            or gesture.get("moved") is not True
        ):
            raise EvidenceError("invalid-gestures")
    return document


def _interval(document: dict, kind: str, index: int) -> dict:
    """Validate one native signpost-derived interval."""
    common = {
        "index",
        "route",
        "start_ns",
        "end_ns",
        "completed",
        "travel",
    }
    expected = common | (
        {
            "direction",
            "release_velocity_pt_s",
            "deceleration_rate_ppm",
        }
        if kind == "coast"
        else set()
    )
    actual = document.get(f"{kind}s")
    if not isinstance(actual, list) or index > len(actual):
        raise EvidenceError(f"invalid-{kind}-markers")
    value = actual[index - 1]
    if (
        not isinstance(value, dict)
        or set(value) != expected
        or value.get("index") != index
        or not _integer(value.get("route"))
        or value["route"] < 1
        or value["route"] > len(PAGES)
        or not _integer(value.get("start_ns"))
        or not _integer(value.get("end_ns"))
        or value["start_ns"] < 0
        or value["start_ns"] >= value["end_ns"]
        or not isinstance(value.get("completed"), bool)
        or not _integer(value.get("travel"))
        or abs(value["travel"]) >= 1 << 31
        or (kind == "coast" and (
            value.get("direction") not in (-1, 1)
            or not _integer(value.get("release_velocity_pt_s"))
            or abs(value["release_velocity_pt_s"]) >= 1 << 31
            or not _integer(value.get("deceleration_rate_ppm"))
            or not 0 < value["deceleration_rate_ppm"] < 1_000_000
        ))
    ):
        raise EvidenceError(f"invalid-{kind}-markers")
    return value


def _markers(directory: Path, gesture_count: int, page_code: int) -> tuple[list[dict], list[dict]]:
    """Validate exactly N shared contact and coast intervals for the named page."""
    document = _read_json(directory, "page-markers.json")
    if (
        not isinstance(document, dict)
        or set(document) != {"version", "contacts", "coasts"}
        or document.get("version") != FORMAT_VERSION
        or not isinstance(document.get("contacts"), list)
        or not isinstance(document.get("coasts"), list)
        or len(document["contacts"]) != gesture_count
        or len(document["coasts"]) != gesture_count
    ):
        raise EvidenceError("invalid-page-marker-count")
    contacts = [_interval(document, "contact", index) for index in range(1, gesture_count + 1)]
    coasts = [_interval(document, "coast", index) for index in range(1, gesture_count + 1)]
    if any(item["route"] != page_code for item in [*contacts, *coasts]):
        raise EvidenceError("page-marker-route-mismatch")
    return contacts, coasts


def _events(directory: Path) -> list[dict]:
    """Validate fixed event names on the target timeline."""
    events = _read_json(directory, "live-markers.json")
    if (
        not isinstance(events, list)
        or any(
            not isinstance(event, dict)
            or set(event) != {"time_ns", "kind"}
            or not _integer(event.get("time_ns"))
            or event["time_ns"] < 0
            or event.get("kind") not in (*MARKER_KINDS, "began", "ended")
            for event in events
        )
        or any(left["time_ns"] > right["time_ns"] for left, right in zip(events, events[1:]))
    ):
        raise EvidenceError("invalid-live-markers")
    return events


def _frames(directory: Path) -> list[dict]:
    """Resolve unique target presentations from lifetime start plus duration."""
    rows = _read_trace(directory, "coreanimation-lifetime-interval.xml")
    ids = [row.get("swap-id") for row in rows if row.get("swap-id") is not None]
    frames = frame_presentations(rows)
    if not frames:
        raise EvidenceError("no-presented-target-frames")
    if len(ids) != len(set(ids)) or len(ids) != len(frames):
        raise EvidenceError("ambiguous-frame-lifetimes")
    return frames


def _nearest_rank_ns(values: list[int], numerator: int, denominator: int = 100) -> int:
    """Return an unrounded nearest-rank percentile from sorted integers."""
    rank = (numerator * len(values) + denominator - 1) // denominator
    return values[max(0, rank - 1)]


def _window(
    name: str,
    start_ns: int,
    end_ns: int,
    frames: list[dict],
    events: list[dict],
    travel: int | None,
    travel_scope: str,
    *,
    gate_role: str,
    allow_empty: bool = False,
) -> dict:
    """Score one marker-bounded interval against consecutive presented frames."""
    if start_ns >= end_ns:
        return {
            "window": name,
            "duration_ns": 0,
            "frame_count": 0,
            "interval_count": 0,
            "p95_ns": None,
            "p99_ns": None,
            "max_ns": None,
            "over_budget_count": 0,
            "travel_pt": travel,
            "travel_scope": travel_scope,
            "marker_counts": {kind: 0 for kind in MARKER_KINDS},
            "eligible": allow_empty,
            "gated": gate_role != "report-only",
            "gate_role": gate_role,
            "measurement_status": "not-applicable" if allow_empty else "inconclusive",
            "issues": [] if allow_empty else ["empty-window"],
        }
    selected = [
        frame for frame in frames if start_ns <= frame["presented_ns"] < end_ns
    ]
    gaps = [
        later["presented_ns"] - earlier["presented_ns"]
        for earlier, later in zip(selected, selected[1:])
    ]
    sorted_gaps = sorted(gaps)
    issues = []
    if not selected and not allow_empty:
        issues.append("no-presented-target-frames")
    else:
        leading = selected[0]["presented_ns"] - start_ns
        trailing = end_ns - selected[-1]["presented_ns"]
        if max(leading, trailing) > MAX_FRAME_FREE_NS:
            issues.append("window-edge-frame-gap")
    if not sorted_gaps and not allow_empty:
        issues.append("no-presentation-intervals")
    p95 = _nearest_rank_ns(sorted_gaps, 95) if sorted_gaps else None
    p99 = _nearest_rank_ns(sorted_gaps, 99) if sorted_gaps else None
    counts = {
        kind: sum(
            start_ns <= event["time_ns"] < end_ns and event["kind"] == kind
            for event in events
        )
        for kind in MARKER_KINDS
    }
    over_budget = sum(gap > PRESENTATION_BUDGET_NS for gap in gaps)
    sample_within = p99 is not None and p99 <= PRESENTATION_BUDGET_NS
    if issues:
        measurement_status = "inconclusive"
    elif allow_empty and not gaps:
        measurement_status = "not-applicable"
    elif gate_role == "contact" and len(gaps) < PREFERRED_CONTACT_INTERVALS:
        measurement_status = "descriptive"
    elif gate_role in {"contact", "fast-coast"}:
        measurement_status = "pass" if sample_within else "miss"
    else:
        measurement_status = "report-only"
    return {
        "window": name,
        "duration_ns": end_ns - start_ns,
        "frame_count": len(selected),
        "interval_count": len(gaps),
        "p95_ns": p95,
        "p99_ns": p99,
        "max_ns": max(gaps, default=None),
        "over_budget_count": over_budget,
        "travel_pt": travel,
        "travel_scope": travel_scope,
        "marker_counts": counts,
        "eligible": not issues,
        "gated": gate_role != "report-only",
        "gate_role": gate_role,
        "measurement_status": measurement_status,
        "sample_p99_within_budget": sample_within,
        "issues": issues,
    }


def _fast_coast_end(coast: dict[str, Any]) -> int | None:
    """Find the modeled 300 pt/s cutoff, clamped to native settlement."""
    speed = abs(coast["release_velocity_pt_s"])
    if speed <= FAST_COAST_THRESHOLD_PT_S:
        return None
    rate = coast["deceleration_rate_ppm"] / 1_000_000
    cutoff_ms = math.log(FAST_COAST_THRESHOLD_PT_S / speed) / math.log(rate)
    cutoff_ns = int(round(cutoff_ms * 1_000_000))
    if not math.isfinite(cutoff_ms) or cutoff_ns < 0:
        raise EvidenceError("invalid-fast-coast-model")
    return min(coast["end_ns"], coast["start_ns"] + cutoff_ns)


def _score(directory: Path) -> dict:
    """Grade one fully exported variable-length native flick trace."""
    receipt = _gestures(directory)
    page = receipt["page"]
    page_code = PAGES.index(page) + 1
    gestures = receipt["gestures"]
    contacts, coasts = _markers(directory, len(gestures), page_code)
    frames = _frames(directory)
    events = _events(directory)
    clock = _read_trace(directory, "time-info.xml")
    issues: list[str] = []
    scored = []

    for gesture, contact, coast in zip(gestures, contacts, coasts):
        try:
            gesture_start, gesture_end = mach_window_ns(
                clock, gesture["start_mach"], gesture["end_mach"]
            )
        except ValueError as error:
            raise EvidenceError("invalid-time-calibration") from error
        expected = 1 if gesture["direction"] == "forward" else -1
        gesture_issues = []
        contact_sign = (contact["travel"] > 0) - (contact["travel"] < 0)
        coast_sign = (coast["travel"] > 0) - (coast["travel"] < 0)
        if not contact["completed"] or not coast["completed"]:
            gesture_issues.append("incomplete-native-interval")
        if contact_sign != expected:
            gesture_issues.append("contact-direction-mismatch")
        if coast["direction"] != expected or coast_sign != expected:
            gesture_issues.append("coast-direction-mismatch")
        if (
            contact["start_ns"] < gesture_start - MAX_BOUNDARY_MATCH_NS
            or contact["end_ns"] > gesture_end + MAX_BOUNDARY_MATCH_NS
            or not gesture_start - MAX_BOUNDARY_MATCH_NS <= contact["start_ns"] < contact["end_ns"]
        ):
            gesture_issues.append("contact-outside-gesture-bracket")
        if abs(coast["start_ns"] - contact["end_ns"]) > MAX_BOUNDARY_MATCH_NS:
            gesture_issues.append("coast-not-paired-with-release")
        velocity = coast["release_velocity_pt_s"]

        fast_end = _fast_coast_end(coast)
        tail_start = fast_end if fast_end is not None else coast["start_ns"]
        fast_end = fast_end if fast_end is not None else coast["start_ns"]

        windows = {
            "contact": _window(
                "drag-begin-to-release",
                contact["start_ns"],
                contact["end_ns"],
                frames,
                events,
                contact["travel"],
                "contact",
                gate_role="contact",
            ),
            "fast-coast": _window(
                "release-to-below-300-pt-per-second",
                coast["start_ns"],
                fast_end,
                frames,
                events,
                None,
                "unavailable-no-offset-marker-before-threshold",
                gate_role="fast-coast",
                allow_empty=abs(velocity) <= FAST_COAST_THRESHOLD_PT_S,
            ),
            "tail": _window(
                "modeled-fast-cut-to-settle",
                tail_start,
                coast["end_ns"],
                frames,
                events,
                None,
                "unavailable-no-offset-marker-at-threshold",
                gate_role="report-only",
                allow_empty=tail_start == coast["end_ns"],
            ),
            "fixed-400ms": _window(
                "release-to-400ms",
                coast["start_ns"],
                min(coast["end_ns"], coast["start_ns"] + FIXED_COAST_CROSSCHECK_NS),
                frames,
                events,
                None,
                "unavailable-no-offset-marker-at-400ms",
                gate_role="report-only",
            ),
            "moving": _window(
                "drag-begin-to-settle",
                contact["start_ns"],
                coast["end_ns"],
                frames,
                events,
                contact["travel"] + coast["travel"],
                "contact-plus-coast",
                gate_role="report-only",
            ),
        }
        if gesture_issues:
            for window in windows.values():
                window["eligible"] = False
                window["issues"] = sorted(set(window["issues"] + gesture_issues))
                if window["gated"]:
                    window["measurement_status"] = "inconclusive"
        scored.append(
            {
                "index": gesture["index"],
                "direction": gesture["direction"],
                "windows": windows,
                "issues": gesture_issues,
            }
        )

    for earlier, later in zip(scored, scored[1:]):
        earlier_index = earlier["index"] - 1
        if coasts[earlier_index]["end_ns"] >= contacts[later["index"] - 1]["start_ns"]:
            issues.append("coast-overlaps-next-contact")
    if frames[0]["presented_ns"] > contacts[0]["start_ns"] or frames[-1]["presented_ns"] < coasts[-1]["end_ns"]:
        issues.append("trace-does-not-cover-all-gestures")
    if issues:
        for gesture in scored:
            gesture["issues"] = sorted(set(gesture["issues"] + issues))
            for window in gesture["windows"].values():
                window["eligible"] = False
                window["issues"] = sorted(set(window["issues"] + issues))

    gated_windows = [
        window for gesture in scored for window in gesture["windows"].values()
        if window["gated"]
    ]
    if any(window["measurement_status"] == "inconclusive" for window in gated_windows) or issues:
        status = "inconclusive"
    elif any(window["measurement_status"] == "miss" for window in gated_windows):
        status = "miss"
    elif any(window["measurement_status"] == "descriptive" for window in gated_windows):
        status = "descriptive"
    else:
        status = "pass"
    return {
        "status": status,
        "page": page,
        "page_code": page_code,
        "gesture_count": len(gestures),
        "limits": {
            "presentation_budget_ns": PRESENTATION_BUDGET_NS,
            "preferred_contact_intervals": PREFERRED_CONTACT_INTERVALS,
            "fast_coast_threshold_pt_s": FAST_COAST_THRESHOLD_PT_S,
            "fixed_coast_crosscheck_ns": FIXED_COAST_CROSSCHECK_NS,
            "maximum_boundary_match_ns": MAX_BOUNDARY_MATCH_NS,
            "maximum_frame_free_ns": MAX_FRAME_FREE_NS,
            "percentile_method": "nearest-rank",
        },
        "gestures": scored,
        "issues": sorted(set(issues)),
        "assumptions": [
            "frame presentation time is Frame Lifetimes start plus duration",
            "contact and coast endpoints come only from UUID-attributed shared signposts",
            "fast-coast uses ln(300 / abs(v0)) / ln(rate_per_ms), clamped to native settle",
            "partial-coast travel is unknown because no intermediate offset marker is emitted",
            "tail, fixed-400ms and moving are report-only",
        ],
    }


def score(directory: Path) -> dict:
    """Return an anonymous pass, miss or inconclusive flick report."""
    try:
        return _score(Path(directory))
    except EvidenceError as error:
        return {
            "status": "inconclusive",
            "gestures": [],
            "issues": [error.code],
        }
    except (KeyError, TypeError, ValueError) as error:
        return {
            "status": "inconclusive",
            "gestures": [],
            "issues": [f"invalid-trace-{type(error).__name__}"],
        }


def main(argv: list[str] | None = None) -> int:
    """Print a complete anonymous aggregate and use 0/1/2 for pass/miss/inconclusive."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="Validated private flick capture directory")
    args = parser.parse_args(argv)
    report = score(args.directory)
    print(json.dumps(report, indent=2, sort_keys=True))
    return {"pass": 0, "miss": 1, "descriptive": 2, "inconclusive": 2}[report["status"]]


if __name__ == "__main__":
    raise SystemExit(main())
