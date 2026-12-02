#!/usr/bin/env python3
"""Offline grading for externally captured, native Suggestions scroll gestures.

The host is responsible for validating the device, signed target and capture
provenance. This module only checks the presentation evidence supplied in one
private trace directory and returns no identifying capture data.
"""

from __future__ import annotations

import argparse
import json
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

from apple_perf import frame_presentations, mach_window_ns, read_trace_table  # noqa: E402


FORMAT_VERSION = 1
EXPECTED_GESTURE_INDEXES = (1, 2, 3)
MIN_INTERVALS_PER_SWIPE = 300
MIN_INPUT_LINKS_PER_SWIPE = 2
MAX_FRESH_INPUT_GAP_NS = 100_000_000
PRESENTATION_BUDGET_NS = 1_000_000_000 // 120 + 50_000
TIMESTAMP_MATCH_TOLERANCE_NS = 1_000_000
REQUESTED_INTERVAL_TOLERANCE_NS = 1_000_000
REQUESTED_PERIOD_BUCKETS_NS = (
    ("120", PRESENTATION_BUDGET_NS),
    ("80", 1_000_000_000 // 80 + 50_000),
    ("60", 1_000_000_000 // 60 + 50_000),
)

ASSUMPTIONS = [
    "gestures are ordered external XCTest motion brackets; moved=true is verified outside this score",
    "frame lifetimes are target-scoped; only input-linked swap IDs belonging to those frames are relevant",
    "hid-time and network event time_ns use the lifetime trace's relative nanosecond coordinate",
    "native delegate begin/release markers take precedence; otherwise only the input-correlated span is observed",
    "general receive events cannot be attributed to artwork or polling without stronger evidence",
    "requested cadence uses desired-presentation-time differences after independent swap verification; HID and callback cadence are not substitutes",
    "requested cadence is a temporal diagnostic only and does not identify a cause",
]


class EvidenceError(Exception):
    """A sanitized failure code for incomplete or invalid scoring evidence."""

    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


def _limits() -> dict:
    """Return the evidence and measurement limits used by the current scorer."""
    return {
        "format_version": FORMAT_VERSION,
        "expected_gesture_indexes": list(EXPECTED_GESTURE_INDEXES),
        "minimum_intervals_per_swipe": MIN_INTERVALS_PER_SWIPE,
        "minimum_fresh_input_links_per_swipe": MIN_INPUT_LINKS_PER_SWIPE,
        "maximum_fresh_input_gap_ns": MAX_FRESH_INPUT_GAP_NS,
        "presentation_budget_ns": PRESENTATION_BUDGET_NS,
        "swap_timestamp_match_tolerance_ns": TIMESTAMP_MATCH_TOLERANCE_NS,
        "requested_interval_match_tolerance_ns": REQUESTED_INTERVAL_TOLERANCE_NS,
        "requested_period_bucket_upper_bounds_ns": {
            **dict(REQUESTED_PERIOD_BUCKETS_NS),
            "slower": None,
            "unknown": None,
        },
        "percentile_method": "nearest-rank",
    }


def _read_text(directory: Path, name: str) -> str:
    """Read one required capture file without exposing its path in an error."""
    try:
        return (directory / name).read_text(encoding="utf-8")
    except FileNotFoundError as error:
        raise EvidenceError(f"missing-{name}") from error
    except (OSError, UnicodeError) as error:
        raise EvidenceError(f"unreadable-{name}") from error


def _read_trace(directory: Path, name: str) -> list[dict[str, str | None]]:
    """Read one Instruments XML table with a sanitized malformed-evidence result."""
    text = _read_text(directory, name)
    try:
        return read_trace_table(text)
    except (ET.ParseError, ValueError) as error:
        raise EvidenceError(f"invalid-{name}") from error


def _load_json(directory: Path, name: str) -> Any:
    """Read a JSON sidecar with a sanitized malformed-evidence result."""
    text = _read_text(directory, name)
    try:
        return json.loads(text)
    except json.JSONDecodeError as error:
        raise EvidenceError(f"invalid-{name}") from error


def _integer(value: Any) -> bool:
    """Whether a value is an integer coordinate rather than a JSON boolean."""
    return isinstance(value, int) and not isinstance(value, bool)


def _validated_gestures(document: Any) -> list[dict[str, int | bool]]:
    """Validate the exact external gesture coordinate."""
    if not isinstance(document, dict) or set(document) != {"version", "gestures"}:
        raise EvidenceError("invalid-gestures-schema")
    if document.get("version") != FORMAT_VERSION or not isinstance(document.get("gestures"), list):
        raise EvidenceError("invalid-gestures-version")
    gestures = document["gestures"]
    if len(gestures) != len(EXPECTED_GESTURE_INDEXES):
        raise EvidenceError("invalid-gesture-count")
    for expected, gesture in zip(EXPECTED_GESTURE_INDEXES, gestures):
        if (not isinstance(gesture, dict)
                or set(gesture) != {"index", "start_mach", "end_mach", "moved"}
                or gesture.get("index") != expected
                or not _integer(gesture.get("start_mach"))
                or not _integer(gesture.get("end_mach"))
                or gesture["start_mach"] < 0
                or gesture["start_mach"] >= gesture["end_mach"]
                or gesture.get("moved") is not True):
            raise EvidenceError("invalid-gestures")
    return gestures


def _network_events(directory: Path) -> tuple[str, list[int]]:
    """Read supported target-verified receive events, or record absent capture."""
    path = directory / "network-events.json"
    if not path.exists():
        return "absent", []
    document = _load_json(directory, "network-events.json")
    if not isinstance(document, dict) or set(document) != {"version", "events"}:
        raise EvidenceError("invalid-network-events-schema")
    if document.get("version") != FORMAT_VERSION or not isinstance(document.get("events"), list):
        raise EvidenceError("invalid-network-events-version")
    events = []
    for event in document["events"]:
        if (not isinstance(event, dict) or set(event) != {"time_ns", "kind"}
                or not _integer(event.get("time_ns")) or event["time_ns"] < 0
                or event.get("kind") != "receive"):
            raise EvidenceError("unsupported-network-event")
        events.append(event["time_ns"])
    if events != sorted(events):
        raise EvidenceError("unordered-network-events")
    return "present", events


def _target_frames(rows: list[dict[str, str | None]]) -> tuple[list[dict], dict[str, dict]]:
    """Resolve actual presentations while rejecting ambiguous lifetime IDs."""
    frames = frame_presentations(rows)
    lifetime_ids = [row.get("swap-id") for row in rows if row.get("swap-id") is not None]
    if not frames or not lifetime_ids:
        raise EvidenceError("no-presented-target-frames")
    if len(lifetime_ids) != len(set(lifetime_ids)) or len(frames) != len(lifetime_ids):
        raise EvidenceError("ambiguous-frame-lifetimes")
    mapped = {str(frame["swap_id"]): frame for frame in frames}
    if len(mapped) != len(frames):
        raise EvidenceError("ambiguous-frame-lifetimes")
    return frames, mapped


def _target_swaps(rows: list[dict[str, str | None]]) -> list[dict[str, int | str]]:
    """Parse target swap IDs and input timestamps from the swap export."""
    if rows and not {"swap-id", "timestamp", "hid-time"}.issubset(rows[0]):
        raise EvidenceError("missing-swap-input-schema")
    swaps = []
    for row in rows:
        swap_id = row.get("swap-id")
        hid_time = row.get("hid-time")
        if swap_id is None:
            continue
        if not str(swap_id).isdecimal():
            raise EvidenceError("invalid-swap-id")
        if hid_time is None:
            continue
        if not hid_time.isdecimal() or not (row.get("timestamp") or "").isdecimal():
            raise EvidenceError("invalid-swap-input-time")
        swaps.append({"swap_id": str(swap_id), "hid_ns": int(hid_time), "swap_ns": int(row["timestamp"])})
    if len({swap["swap_id"] for swap in swaps}) != len(swaps):
        raise EvidenceError("ambiguous-swap-ids")
    return swaps


def _markers(directory: Path) -> list[dict] | None:
    """Load payload-free, PID-validated dynamic signposts from the host, if recorded."""
    if not (directory / "live-markers.json").is_file():
        return None
    data = _load_json(directory, "live-markers.json")
    if (not isinstance(data, list) or any(
        not isinstance(e, dict) or set(e) != {"time_ns", "kind"} or not _integer(e["time_ns"])
        or e["time_ns"] < 0 or e["kind"] not in ("began", "ended", "artwork", "publication", "notice")
        for e in data
    ) or any(a["time_ns"] > b["time_ns"] for a, b in zip(data, data[1:]))):
        raise EvidenceError("invalid-native-marker-evidence")
    return data


def _positive_decimal_ns(value: str | None) -> int | None:
    """Parse one positive Instruments nanosecond coordinate, otherwise unknown."""
    if not isinstance(value, str) or not value.isdecimal():
        return None
    parsed = int(value)
    return parsed if parsed > 0 else None


def _requested_period_bucket(period_ns: int) -> str:
    """Classify one positive desired-presentation interval into an anonymized rate band."""
    for bucket, upper_bound_ns in REQUESTED_PERIOD_BUCKETS_NS:
        if period_ns <= upper_bound_ns:
            return bucket
    return "slower"


def _requested_cadence(frames: list[dict], swap_rows: list[dict[str, str | None]]) -> dict:
    """Describe verified desired-presentation intervals without filtering lifetime intervals."""
    candidates: dict[str, list[dict[str, str | None]]] = {}
    for row in swap_rows:
        swap_id = row.get("swap-id")
        if swap_id is not None:
            candidates.setdefault(str(swap_id), []).append(row)

    period_counts = {bucket: 0 for bucket in ("120", "80", "60", "slower", "unknown")}
    result = {
        "interval_count": max(0, len(frames) - 1),
        "period_bucket_counts": period_counts,
        "within_budget_request_count": 0,
        "requested_match_count": 0,
        "late_requested_match_count": 0,
        "actual_over_request_count": 0,
        "late_actual_over_request_count": 0,
        "earlier_than_request_count": 0,
        "unknown_count": 0,
        "attribution": "temporal diagnostic only; no causal attribution",
    }

    def verified(frame: dict) -> tuple[tuple[str, str], int] | None:
        matches = candidates.get(str(frame["swap_id"]), [])
        if len(matches) != 1:
            return None
        row = matches[0]
        display = row.get("display-name")
        framebuffer = row.get("framebuffer-index")
        actual = _positive_decimal_ns(row.get("timestamp"))
        desired = _positive_decimal_ns(row.get("desired-presentation-time"))
        if (
            display != "Built-In Display"
            or framebuffer is None
            or actual is None
            or desired is None
            or abs(actual - frame["presented_ns"]) > TIMESTAMP_MATCH_TOLERANCE_NS
        ):
            return None
        return (display, framebuffer), desired

    for earlier, later in zip(frames, frames[1:]):
        left = verified(earlier)
        right = verified(later)
        if left is None or right is None:
            period_counts["unknown"] += 1
            result["unknown_count"] += 1
            continue
        left_coordinate, left_desired = left
        right_coordinate, right_desired = right
        if left_coordinate != right_coordinate or left_desired >= right_desired:
            period_counts["unknown"] += 1
            result["unknown_count"] += 1
            continue

        requested_ns = right_desired - left_desired
        actual_ns = later["presented_ns"] - earlier["presented_ns"]
        period_counts[_requested_period_bucket(requested_ns)] += 1
        if requested_ns <= PRESENTATION_BUDGET_NS:
            result["within_budget_request_count"] += 1
        delta_ns = actual_ns - requested_ns
        if abs(delta_ns) <= REQUESTED_INTERVAL_TOLERANCE_NS:
            result["requested_match_count"] += 1
            if actual_ns > PRESENTATION_BUDGET_NS:
                result["late_requested_match_count"] += 1
        elif delta_ns > 0:
            result["actual_over_request_count"] += 1
            if actual_ns > PRESENTATION_BUDGET_NS:
                result["late_actual_over_request_count"] += 1
        else:
            result["earlier_than_request_count"] += 1
    return result


def _native_swipe(
    index: int,
    start: int,
    end: int,
    frames: list[dict],
    markers: list[dict],
    swap_rows: list[dict[str, str | None]],
) -> dict:
    """Measure the whole native drag, including stalls unaccompanied by input-linked swaps."""
    local = [e for e in markers if start <= e["time_ns"] < end]
    bounds = [e for e in local if e["kind"] in ("began", "ended")]
    summary = {"index": index, "window": "native-drag-begin-to-release",
               "network": _empty_network("absent"), "natural_arrivals": None}
    if [e["kind"] for e in bounds] != ["began", "ended"] or bounds[0]["time_ns"] >= bounds[1]["time_ns"]:
        return {**summary, **_frame_metrics([]), "eligible": False, "issues": ["unpaired-native-drag"]}
    lo, hi = (e["time_ns"] for e in bounds)
    arrivals = {kind: sum(lo <= e["time_ns"] < hi and e["kind"] == kind for e in local)
                for kind in ("artwork", "publication", "notice")}
    return {**summary, **native_drag_metrics(frames, swap_rows, lo, hi), "natural_arrivals": arrivals}


def native_drag_metrics(frames: list[dict], swap_rows: list[dict], lo: int, hi: int) -> dict:
    """Grade all presented intervals inside one proven native drag on the same trace clock."""
    if not 0 <= lo < hi:
        raise ValueError("Invalid native drag window.")
    window = [f for f in frames if lo <= f["presented_ns"] < hi]
    metrics = _frame_metrics(window)
    issues = []
    if metrics["interval_count"] < MIN_INTERVALS_PER_SWIPE:
        issues.append("too-few-presentation-intervals")
    # A long stall cut by a phase boundary must not disappear behind a passing p99.
    leading = window[0]["presented_ns"] - lo if window else hi - lo
    trailing = hi - window[-1]["presented_ns"] if window else hi - lo
    if max(leading, trailing) > MAX_FRESH_INPUT_GAP_NS:
        issues.append("unobserved-native-window-edge")
    return {**metrics, "duration_ns": hi - lo,
            "leading_frame_free_ns": leading, "trailing_frame_free_ns": trailing,
            "requested_cadence": _requested_cadence(window, swap_rows),
            "render_over_budget": sum(f["render_ms"] is not None
                                      and f["render_ms"] > PRESENTATION_BUDGET_NS / 1e6 for f in window),
            "eligible": not issues, "issues": issues}


def _nearest_rank_ns(values: list[int], numerator: int, denominator: int = 100) -> int:
    """Return the unrounded nearest-rank percentile of nonempty sorted integers."""
    rank = (numerator * len(values) + denominator - 1) // denominator
    return values[max(0, rank - 1)]


def _hitch_summary(frames: list[dict]) -> dict:
    """Summarize Instruments hitch rows without returning trace labels or narratives."""
    hitches = [frame for frame in frames if frame["hitch_ms"] > 0 or frame["hitch_type"]]
    values = [int(round(frame["hitch_ms"] * 1_000_000)) for frame in hitches]
    return {
        "hitch_count": len(hitches),
        "hitch_ns": sum(values),
        "worst_hitch_ns": max(values, default=0),
    }


def _frame_metrics(frames: list[dict]) -> dict:
    """Compute raw presentation percentiles and counts for one bounded swipe."""
    gaps = sorted(
        later["presented_ns"] - earlier["presented_ns"]
        for earlier, later in zip(frames, frames[1:])
    )
    metrics = {
        "frame_count": len(frames),
        "interval_count": len(gaps),
        "p95_ns": None,
        "p99_ns": None,
        "sample_p99_within_budget": None,
        "worst_ns": max(gaps, default=None),
        "late_count": sum(gap > PRESENTATION_BUDGET_NS for gap in gaps),
        "late_fraction": None,
        **_hitch_summary(frames),
    }
    if gaps:
        metrics["p95_ns"] = _nearest_rank_ns(gaps, 95)
        metrics["p99_ns"] = _nearest_rank_ns(gaps, 99)
        metrics["sample_p99_within_budget"] = metrics["p99_ns"] <= PRESENTATION_BUDGET_NS
        metrics["late_fraction"] = round(metrics["late_count"] / len(gaps), 6)
    return metrics


def _empty_network(capture: str) -> dict:
    """An anonymized network-overlap result, preserving absent versus observed zero."""
    return {
        "capture": capture,
        "receive_overlap_count": 0 if capture == "present" else None,
        "attribution": "general-receive; artwork/polling unknown" if capture == "present" else None,
    }


def _score_swipe(
    gesture: dict[str, int | bool],
    start_ns: int,
    end_ns: int,
    frames: list[dict],
    frame_by_id: dict[str, dict],
    swaps: list[dict[str, int | str]],
    network_events: list[int],
    network_capture: str,
) -> dict:
    """Score one input-linked span without bridging across call edges."""
    issues: list[str] = []
    observations: list[str] = []
    bracket_frames = [
        frame for frame in frames
        if start_ns <= frame["presented_ns"] < end_ns
    ]
    bracket_swaps = [
        swap for swap in swaps
        if start_ns <= swap["hid_ns"] < end_ns
    ]
    matched = []
    for swap in bracket_swaps:
        frame = frame_by_id.get(swap["swap_id"])
        if frame is None:
            continue
        presented = frame["presented_ns"]
        if not start_ns <= presented < end_ns:
            continue
        if abs(swap["swap_ns"] - presented) > 1_000_000 or presented - swap["hid_ns"] > 500_000_000:
            issues.append("unverified-input-link")
            continue
        if swap["hid_ns"] > presented:
            issues.append("input-after-presentation")
            continue
        matched.append((presented, int(swap["hid_ns"]), swap["swap_id"]))
    matched.sort()

    fresh = []
    previous_hid = -1
    for presented, hid_ns, swap_id in matched:
        if hid_ns < previous_hid:
            issues.append("unordered-fresh-input")
            continue
        if hid_ns == previous_hid:
            observations.append("stale-input-link-ignored")
            continue
        fresh.append((presented, hid_ns, swap_id))
        previous_hid = hid_ns

    if len(fresh) < MIN_INPUT_LINKS_PER_SWIPE:
        issues.append("too-few-fresh-input-links")

    hid_gaps = [later[1] - earlier[1] for earlier, later in zip(fresh, fresh[1:])]
    presentation_link_gaps = [
        later[0] - earlier[0] for earlier, later in zip(fresh, fresh[1:])
    ]
    max_input_gap = max(hid_gaps, default=0)
    max_link_presentation_gap = max(presentation_link_gaps, default=0)
    if max(max_input_gap, max_link_presentation_gap) > MAX_FRESH_INPUT_GAP_NS:
        issues.append("ambiguous-multiple-input-bursts")

    selected_frames: list[dict] = []
    leading_count = 0
    trailing_count = 0
    if len(fresh) >= MIN_INPUT_LINKS_PER_SWIPE:
        first_presented, first_hid, _ = fresh[0]
        last_presented, _, _ = fresh[-1]
        selected_frames = [
            frame for frame in frames
            if first_presented <= frame["presented_ns"] <= last_presented
        ]
        leading_count = sum(frame["presented_ns"] < first_presented for frame in bracket_frames)
        trailing_count = sum(frame["presented_ns"] > last_presented for frame in bracket_frames)
        if any(
            first_hid <= frame["presented_ns"] < first_presented
            for frame in bracket_frames
        ):
            issues.append("unobserved-leading-frames")

    metrics = _frame_metrics(selected_frames)
    if metrics["interval_count"] < MIN_INTERVALS_PER_SWIPE:
        issues.append("too-few-presentation-intervals")
    if metrics["interval_count"] and (
        any(left["presented_ns"] >= right["presented_ns"] for left, right in zip(selected_frames, selected_frames[1:]))
        or selected_frames[0]["presented_ns"] != fresh[0][0]
        or selected_frames[-1]["presented_ns"] != fresh[-1][0]
    ):
        issues.append("ambiguous-frame-order")

    network = _empty_network(network_capture)
    if network_capture == "present" and selected_frames:
        overlaps = sum(
            selected_frames[0]["presented_ns"] <= time_ns <= selected_frames[-1]["presented_ns"]
            for time_ns in network_events
        )
        network["receive_overlap_count"] = overlaps

    eligible = not issues
    result = {
        "index": gesture["index"],
        "window": "input-correlated-presentations",
        "natural_arrivals": None,
        "eligible": eligible,
        **metrics,
        "fresh_input_link_count": len(fresh),
        "maximum_fresh_input_gap_ns": max_input_gap,
        "maximum_link_presentation_gap_ns": max_link_presentation_gap,
        "unobserved_leading_frame_count": leading_count,
        "unobserved_trailing_frame_count": trailing_count,
        "network": network,
        "observations": sorted(set(observations)),
        "issues": issues,
    }
    return result


def _aggregate(swipes: list[dict], network_capture: str, network_receive_count: int | None) -> dict:
    """Build a non-pooled per-window aggregate to preserve the qualification rule."""
    eligible = [swipe for swipe in swipes if swipe["eligible"]]
    p95_values = [swipe["p95_ns"] for swipe in swipes if swipe["p95_ns"] is not None]
    p99_values = [swipe["p99_ns"] for swipe in swipes if swipe["p99_ns"] is not None]
    overlap_counts = [
        swipe["network"]["receive_overlap_count"] for swipe in swipes
        if swipe["network"]["receive_overlap_count"] is not None
    ]
    named = [s["natural_arrivals"] for s in swipes if s["natural_arrivals"] is not None]
    requested = [s["requested_cadence"] for s in swipes if s.get("requested_cadence") is not None]
    requested_summary = None
    if requested:
        requested_summary = {
            "interval_count": sum(item["interval_count"] for item in requested),
            "period_bucket_counts": {
                bucket: sum(item["period_bucket_counts"][bucket] for item in requested)
                for bucket in ("120", "80", "60", "slower", "unknown")
            },
            **{
                key: sum(item[key] for item in requested)
                for key in (
                    "within_budget_request_count",
                    "requested_match_count",
                    "late_requested_match_count",
                    "actual_over_request_count",
                    "late_actual_over_request_count",
                    "earlier_than_request_count",
                    "unknown_count",
                )
            },
            "attribution": "temporal diagnostic only; no causal attribution",
        }
    render_over_budget = [
        swipe["render_over_budget"] for swipe in swipes
        if swipe.get("render_over_budget") is not None
    ]
    return {
        "expected_swipe_count": len(EXPECTED_GESTURE_INDEXES),
        "eligible_swipe_count": len(eligible),
        "descriptive_swipe_count": len(swipes),
        "frame_count": sum(swipe["frame_count"] for swipe in swipes),
        "interval_count": sum(swipe["interval_count"] for swipe in swipes),
        "late_count": sum(swipe["late_count"] for swipe in swipes),
        "late_fraction": (
            round(sum(swipe["late_count"] for swipe in swipes)
                  / sum(swipe["interval_count"] for swipe in swipes), 6)
            if sum(swipe["interval_count"] for swipe in swipes) else None
        ),
        "worst_swipe_p95_ns": max(p95_values, default=None),
        "worst_swipe_p99_ns": max(p99_values, default=None),
        "worst_interval_ns": max((swipe["worst_ns"] for swipe in swipes if swipe["worst_ns"] is not None),
                                 default=None),
        "hitch_count": sum(swipe["hitch_count"] for swipe in swipes),
        "hitch_ns": sum(swipe["hitch_ns"] for swipe in swipes),
        "worst_hitch_ns": max((swipe["worst_hitch_ns"] for swipe in swipes), default=0),
        "render_over_budget": sum(render_over_budget) if render_over_budget else None,
        "requested_cadence": requested_summary,
        "natural_arrivals": ({kind: sum(s[kind] for s in named) for kind in ("artwork", "publication", "notice")}
                             if len(named) == len(EXPECTED_GESTURE_INDEXES) else None),
        "network_capture": network_capture,
        "network_receive_count": network_receive_count,
        "network_receive_overlap_count": sum(overlap_counts) if overlap_counts else (
            0 if network_capture == "present" else None
        ),
        "network_artwork_or_polling_attribution": (
            None if network_capture != "present" else "unknown"
        ),
    }


def _report(status: str, swipes: list[dict], network_capture: str = "unavailable",
            network_receive_count: int | None = None,
            issues: list[str] | None = None) -> dict:
    """Create the sanitized public return shape."""
    return {
        "status": status,
        "limits": _limits(),
        "assumptions": ASSUMPTIONS,
        "aggregate": _aggregate(swipes, network_capture, network_receive_count),
        "swipes": swipes,
        "issues": issues or [],
    }


def _score(directory: Path) -> dict:
    """Score a validated trace coordinate, raising sanitized evidence errors."""
    gestures = _validated_gestures(_load_json(directory, "gestures.json"))
    clock = _read_trace(directory, "time-info.xml")
    lifetime_rows = _read_trace(directory, "coreanimation-lifetime-interval.xml")
    swap_rows = _read_trace(directory, "display-surface-swap.xml")
    network_capture, network_events = _network_events(directory)

    frames, frame_by_id = _target_frames(lifetime_rows)
    markers = _markers(directory)
    has_native = bool(markers and any(e["kind"] in ("began", "ended") for e in markers))
    swaps = [] if has_native else _target_swaps([s for s in swap_rows if s.get("swap-id") in frame_by_id])
    windows = []
    issues = []
    swipe_issues: dict[int, list[str]] = {
        gesture["index"]: [] for gesture in gestures
    }
    for gesture in gestures:
        try:
            bounds = mach_window_ns(clock, gesture["start_mach"], gesture["end_mach"])
        except ValueError as error:
            raise EvidenceError("invalid-time-calibration") from error
        windows.append(bounds)

    for index, ((start_ns, end_ns), gesture) in enumerate(zip(windows, gestures)):
        if not frames[0]["presented_ns"] < start_ns < end_ns < frames[-1]["presented_ns"]:
            issues.append(f"swipe-{gesture['index']}-outside-trace")
            swipe_issues[gesture["index"]].append("outside-trace")
        if index and start_ns < windows[index - 1][1]:
            issues.append("gesture-overlap")
            swipe_issues[gestures[index - 1]["index"]].append("gesture-overlap")
            swipe_issues[gesture["index"]].append("gesture-overlap")

    swipes = [
        _native_swipe(gesture["index"], start_ns, end_ns, frames, markers, swap_rows) if has_native else _score_swipe(
            gesture, start_ns, end_ns, frames, frame_by_id, swaps,
            network_events, network_capture,
        )
        for gesture, (start_ns, end_ns) in zip(gestures, windows)
    ]
    if has_native and sum(e["kind"] in ("began", "ended") for e in markers) != 2 * len(gestures):
        issues.append("unexpected-native-drags")
    for swipe in swipes:
        swipe["issues"].extend(swipe_issues[swipe["index"]])
        swipe["eligible"] = swipe["eligible"] and not swipe_issues[swipe["index"]]
        if not swipe["eligible"]:
            issues.extend(f"swipe-{swipe['index']}-{code}" for code in swipe["issues"])

    if issues or any(not swipe["eligible"] for swipe in swipes):
        status = "inconclusive"
    elif any(swipe["p99_ns"] > PRESENTATION_BUDGET_NS for swipe in swipes):
        status = "miss"
    else:
        status = "pass"
    return _report(
        status, swipes, network_capture,
        len(network_events) if network_capture == "present" else None,
        issues,
    )


def score(directory: Path) -> dict:
    """Offline-grade one private, externally validated Suggestions capture.

    Args:
        directory: Directory containing the four required trace/gesture exports
            and an optional supported ``network-events.json``.

    Returns:
        An anonymized report whose ``status`` is ``pass``, ``miss`` or
        ``inconclusive``. Invalid evidence returns ``inconclusive`` rather than
        raising.
    """
    try:
        return _score(Path(directory))
    except EvidenceError as error:
        return _report("inconclusive", [], "unavailable", None, [error.code])
    except (ValueError, KeyError, TypeError) as error:
        return _report("inconclusive", [], "unavailable", None, [f"invalid-trace-{type(error).__name__}"])


def main(argv: list[str] | None = None) -> int:
    """Print an anonymized score report; exit 0/1/2 for pass/miss/inconclusive."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="validated offline capture directory")
    args = parser.parse_args(argv)
    report = score(args.directory)
    print(json.dumps(report, indent=2, sort_keys=True))
    return {"pass": 0, "miss": 1, "inconclusive": 2}[report["status"]]


if __name__ == "__main__":
    raise SystemExit(main())
