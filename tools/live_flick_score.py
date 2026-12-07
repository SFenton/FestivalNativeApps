#!/usr/bin/env python3
"""Grade variable-length native page flick captures from target-scoped Instruments exports."""

from __future__ import annotations

import argparse
import gzip
import json
import math
import re
import sys
from pathlib import Path
from typing import Any
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent))

from apple_perf import frame_presentations, mach_window_ns, read_trace_table  # noqa: E402


FORMAT_VERSION = 2
GESTURE_FORMAT_VERSION = 3
PAGE_MARKER_FORMAT_VERSION = 4
PRESENTATION_BUDGET_NS = 8_383_300
RATE_TRANSITION_REQUEST_NS = 8_400_000
VSYNC_120_NS = 8_333_333
HOLE_INTERVAL_TOLERANCE_NS = 500_000
TOUCH_DOWN_RAMP_PRE_WINDOW_NS = (100_000_000, 45_000_000)
TOUCH_DOWN_RAMP_MAX_PER_CONTACT = 1
STATIC_PRESS_MAX_PER_CONTACT = 1
UPDATE_LIFETIME_START_BEFORE_NS = 1_500_000
UPDATE_LIFETIME_START_AFTER_NS = 2_500_000
APP_FRAME_RENDER_DELAY_NS = 4_000_000
MISSING_SLOT_OWNER_EARLY_NS = 27_500_000
MISSING_SLOT_OWNER_LATE_NS = 23_500_000
DISPATCH_FRAME_LATENCY_NS = 26_000_000
DISPATCH_FRAME_LATENCY_TOLERANCE_NS = 600_000
MOTION_UPDATE_GRID_TOLERANCE_NS = 1_000_000
PREFERRED_CONTACT_INTERVALS = 300
FAST_COAST_THRESHOLD_PT_S = 300
FIXED_COAST_CROSSCHECK_NS = 400_000_000
MARKER_KINDS = ("batch-append", "artwork", "publication", "notice")
DRAG_RATE_HOLD_REASONS = {
    1: "speed<300",
    2: "boundary",
    3: "touch-down",
    4: "decel-end",
    5: "visibility/lifecycle",
    6: "power/thermal/reduce-motion",
    7: "cap-3s",
}
MAX_BOUNDARY_MATCH_NS = 100_000_000
MAX_FRAME_FREE_NS = 100_000_000
LEGACY_BOUNDARY_OVERSHOOT_PT = 20
SLOW_INTERVAL_CLASSIFICATIONS = (
    "hole",
    "rate-transition",
    "app-late",
    "stationary-hold",
    "static-press",
    "ramp-motion-lost",
    "unknown",
)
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
    "songs-filter",
    "songs-sort",
    "suggestions-filter",
    "songs-filter-sub",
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
        plain = directory / name
        compressed = directory / (name + ".gz")
        if plain.is_file() and compressed.is_file():
            raise EvidenceError(f"ambiguous-{name}")
        if compressed.is_file():
            with gzip.open(compressed, "rt", encoding="utf-8") as stream:
                return read_trace_table(stream.read())
        return read_trace_table(plain.read_text(encoding="utf-8"))
    except FileNotFoundError as error:
        raise EvidenceError(f"missing-{name}") from error
    except (ET.ParseError, ValueError) as error:
        raise EvidenceError(f"invalid-{name}") from error
    except (OSError, UnicodeError) as error:
        raise EvidenceError(f"unreadable-{name}") from error


def _optional_diagnostic_trace(
    directory: Path, name: str
) -> tuple[list[dict[str, str | None]], str]:
    """Load retained report-only evidence without changing a grading outcome."""
    plain = directory / name
    compressed = directory / (name + ".gz")
    if not plain.is_file() and not compressed.is_file():
        return [], "missing"
    try:
        return _read_trace(directory, name), "available"
    except EvidenceError as error:
        return [], error.code


def _integer(value: Any) -> bool:
    """Return whether a JSON value is an integer coordinate rather than a boolean."""
    return isinstance(value, int) and not isinstance(value, bool)


def _gestures(directory: Path) -> dict[str, Any]:
    """Validate the variable-length XCTest receipt."""
    document = _read_json(directory, "gestures.json")
    version = document.get("version") if isinstance(document, dict) else None
    if (
        not isinstance(document, dict)
        or set(document) != {"version", "page", "gestures"}
        or version not in {FORMAT_VERSION, GESTURE_FORMAT_VERSION}
        or document.get("page") not in PAGES
        or not isinstance(document.get("gestures"), list)
    ):
        raise EvidenceError("invalid-gestures")
    for index, gesture in enumerate(document["gestures"], 1):
        expected = {"index", "direction", "start_mach", "end_mach", "moved"}
        if version == GESTURE_FORMAT_VERSION:
            expected.update({"move_started_ns", "move_start_source"})
        if (
            not isinstance(gesture, dict)
            or set(gesture) != expected
            or gesture.get("index") != index
            or gesture.get("direction") not in ("forward", "reverse")
            or not _integer(gesture.get("start_mach"))
            or not _integer(gesture.get("end_mach"))
            or gesture["start_mach"] < 0
            or gesture["start_mach"] >= gesture["end_mach"]
            or gesture.get("moved") is not True
            or (
                version == GESTURE_FORMAT_VERSION
                and (
                    not _integer(gesture.get("move_started_ns"))
                    or gesture["move_started_ns"] < 0
                    or gesture.get("move_start_source") not in {"signpost", "fallback"}
                )
            )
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
            value.get("direction") not in (-1, 0, 1)
            or not _integer(value.get("release_velocity_pt_s"))
            or abs(value["release_velocity_pt_s"]) >= 1 << 31
            or not _integer(value.get("deceleration_rate_ppm"))
            or not 0 < value["deceleration_rate_ppm"] < 1_000_000
            or (
                not value["completed"]
                and (value["direction"] != 0 or value["travel"] != 0)
            )
            or (
                value["completed"]
                and (value["direction"] not in (-1, 1) or value["travel"] == 0)
            )
        ))
    ):
        raise EvidenceError(f"invalid-{kind}-markers")
    return value


def _markers(
    directory: Path, gesture_count: int, page_code: int
) -> tuple[
    list[dict],
    list[dict],
    dict[int, int],
    bool,
    list[dict],
    list[dict],
    list[dict],
    bool,
    dict[int, dict],
]:
    """Validate N shared intervals and optional boundary/reset evidence."""
    document = _read_json(directory, "page-markers.json")
    version = document.get("version") if isinstance(document, dict) else None
    expected_fields = {"version", "contacts", "coasts"}
    if version in {3, PAGE_MARKER_FORMAT_VERSION}:
        expected_fields.add("boundaries")
    if version == PAGE_MARKER_FORMAT_VERSION:
        expected_fields.update({"resets", "reset_wait_timeouts"})
    if isinstance(document, dict) and "holds" in document:
        expected_fields.add("holds")
    if isinstance(document, dict) and "range_primes" in document:
        expected_fields.add("range_primes")
    if (
        not isinstance(document, dict)
        or set(document) != expected_fields
        or version not in {FORMAT_VERSION, 3, PAGE_MARKER_FORMAT_VERSION}
        or not isinstance(document.get("contacts"), list)
        or not isinstance(document.get("coasts"), list)
        or len(document["contacts"]) != gesture_count
    ):
        raise EvidenceError("invalid-page-marker-count")
    contacts = [
        _interval(document, "contact", index)
        for index in range(1, len(document["contacts"]) + 1)
    ]
    coasts = [
        _interval(document, "coast", index)
        for index in range(1, len(document["coasts"]) + 1)
    ]
    if any(item["route"] != page_code for item in [*contacts, *coasts]):
        raise EvidenceError("page-marker-route-mismatch")
    boundaries: dict[int, int] = {}
    supports_boundaries = version in {3, PAGE_MARKER_FORMAT_VERSION}
    if supports_boundaries:
        values = document.get("boundaries")
        if not isinstance(values, list):
            raise EvidenceError("invalid-boundary-markers")
        for value in values:
            if (
                not isinstance(value, dict)
                or set(value) != {"coast_index", "time_ns"}
                or not _integer(value.get("coast_index"))
                or not _integer(value.get("time_ns"))
                or not 1 <= value["coast_index"] <= len(coasts)
                or value["coast_index"] in boundaries
            ):
                raise EvidenceError("invalid-boundary-markers")
            coast = coasts[value["coast_index"] - 1]
            if not coast["start_ns"] <= value["time_ns"] <= coast["end_ns"]:
                raise EvidenceError("boundary-marker-outside-coast")
            boundaries[value["coast_index"]] = value["time_ns"]
    resets = []
    if version == PAGE_MARKER_FORMAT_VERSION:
        values = document.get("resets")
        if not isinstance(values, list):
            raise EvidenceError("invalid-reset-markers")
        seen = set()
        for value in values:
            if (
                not isinstance(value, dict)
                or set(value) != {
                    "gesture_index",
                    "time_ns",
                    "from_offset_pt",
                    "to_offset_pt",
                    "waited_ms",
                    "timed_out",
                }
                or not _integer(value.get("gesture_index"))
                or not 1 <= value["gesture_index"] <= gesture_count
                or value["gesture_index"] in seen
                or not _integer(value.get("time_ns"))
                or value["time_ns"] < 0
                or not _integer(value.get("from_offset_pt"))
                or abs(value["from_offset_pt"]) >= 1 << 31
                or not _integer(value.get("to_offset_pt"))
                or abs(value["to_offset_pt"]) >= 1 << 31
                or not _integer(value.get("waited_ms"))
                or not 0 <= value["waited_ms"] < 60_000
                or not _integer(value.get("timed_out"))
                or value["timed_out"] not in (0, 1)
            ):
                raise EvidenceError("invalid-reset-markers")
            index = value["gesture_index"]
            contact = contacts[index - 1]
            if value["time_ns"] > contact["start_ns"]:
                raise EvidenceError("reset-marker-outside-gesture")
            if index > 1 and value["time_ns"] < contacts[index - 2]["end_ns"]:
                raise EvidenceError("reset-marker-outside-gesture")
            seen.add(index)
            resets.append(value)
        resets.sort(key=lambda value: value["time_ns"])
    reset_wait_timeouts = []
    if version == PAGE_MARKER_FORMAT_VERSION:
        values = document.get("reset_wait_timeouts")
        if not isinstance(values, list):
            raise EvidenceError("invalid-reset-timeout-markers")
        for value in values:
            if (
                not isinstance(value, dict)
                or set(value) != {"gesture_index", "time_ns", "waited_ms"}
                or not _integer(value.get("gesture_index"))
                or not 1 <= value["gesture_index"] <= gesture_count
                or not _integer(value.get("time_ns"))
                or value["time_ns"] < 0
                or not _integer(value.get("waited_ms"))
                or not 0 <= value["waited_ms"] < 60_000
            ):
                raise EvidenceError("invalid-reset-timeout-markers")
            index = value["gesture_index"]
            if (
                value["time_ns"] > contacts[index - 1]["start_ns"]
                or (
                    index > 1
                    and value["time_ns"] < contacts[index - 2]["end_ns"]
                )
            ):
                raise EvidenceError("reset-timeout-marker-outside-gesture")
            reset_wait_timeouts.append(value)
        reset_wait_timeouts.sort(key=lambda value: value["time_ns"])
        for reset in resets:
            if reset["timed_out"] and not any(
                timeout["gesture_index"] == reset["gesture_index"]
                and timeout["time_ns"] <= reset["time_ns"]
                for timeout in reset_wait_timeouts
            ):
                raise EvidenceError("missing-reset-timeout-marker")
    range_primes = []
    if "range_primes" in document:
        values = document["range_primes"]
        if version != PAGE_MARKER_FORMAT_VERSION or not isinstance(values, list):
            raise EvidenceError("invalid-range-prime-markers")
        for value in values:
            if (
                not isinstance(value, dict)
                or set(value) != {
                    "gesture_index",
                    "time_ns",
                    "before_maximum_pt",
                    "after_maximum_pt",
                }
                or value.get("gesture_index") != 0
                or not _integer(value.get("time_ns"))
                or value["time_ns"] < 0
                or value["time_ns"] > contacts[0]["start_ns"]
                or not _integer(value.get("before_maximum_pt"))
                or abs(value["before_maximum_pt"]) >= 1 << 31
                or not _integer(value.get("after_maximum_pt"))
                or abs(value["after_maximum_pt"]) >= 1 << 31
            ):
                raise EvidenceError("invalid-range-prime-markers")
            range_primes.append(value)
        range_primes.sort(key=lambda value: value["time_ns"])
        if len(range_primes) > 1:
            raise EvidenceError("invalid-range-prime-markers")
    holds = {}
    if "holds" in document:
        values = document["holds"]
        if version != PAGE_MARKER_FORMAT_VERSION or not isinstance(values, list):
            raise EvidenceError("invalid-hold-markers")
        for value in values:
            if (
                not isinstance(value, dict)
                or set(value) != {
                    "coast_index",
                    "start_ns",
                    "end_ns",
                    "reason",
                    "held_ms",
                }
                or not _integer(value.get("coast_index"))
                or not 1 <= value["coast_index"] <= len(coasts)
                or value["coast_index"] in holds
                or not _integer(value.get("start_ns"))
                or not _integer(value.get("end_ns"))
                or value["start_ns"] < 0
                or value["end_ns"] < value["start_ns"]
                or not _integer(value.get("reason"))
                or value["reason"] not in DRAG_RATE_HOLD_REASONS
                or not _integer(value.get("held_ms"))
                or value["held_ms"] < 0
            ):
                raise EvidenceError("invalid-hold-markers")
            coast = coasts[value["coast_index"] - 1]
            if abs(value["start_ns"] - coast["start_ns"]) > MAX_BOUNDARY_MATCH_NS:
                raise EvidenceError("hold-marker-outside-release")
            holds[value["coast_index"]] = {
                "held_ms": value["held_ms"],
                "reason": value["reason"],
            }
    return (
        contacts,
        coasts,
        boundaries,
        supports_boundaries,
        resets,
        reset_wait_timeouts,
        range_primes,
        version == PAGE_MARKER_FORMAT_VERSION,
        holds,
    )


def paired_page_intervals(
    contacts: list[dict], coasts: list[dict]
) -> list[dict | None]:
    """Pair every coast with the contact immediately before it, preserving unmatched contacts."""
    if not contacts:
        raise ValueError("contradictory-page-marker-order")
    for previous, current in zip(contacts, contacts[1:]):
        if previous["start_ns"] >= current["start_ns"] or previous["end_ns"] >= current["start_ns"]:
            raise ValueError("contradictory-page-marker-order")
    for previous, current in zip(coasts, coasts[1:]):
        if previous["start_ns"] >= current["start_ns"] or previous["end_ns"] >= current["start_ns"]:
            raise ValueError("contradictory-page-marker-order")

    paired: list[dict | None] = [None] * len(contacts)
    for coast in coasts:
        candidates = []
        for index, contact in enumerate(contacts):
            next_start = (
                contacts[index + 1]["start_ns"]
                if index + 1 < len(contacts)
                else math.inf
            )
            if contact["end_ns"] <= coast["start_ns"] < next_start:
                candidates.append(index)
        if len(candidates) != 1 or paired[candidates[0]] is not None:
            raise ValueError("unpaired-coast-marker")
        index = candidates[0]
        if index + 1 < len(contacts) and coast["end_ns"] > contacts[index + 1]["start_ns"]:
            raise ValueError("coast-overlaps-next-contact")
        paired[index] = coast
    return paired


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


def _slow_counts() -> dict[str, int]:
    """Return a zeroed report-only slow-interval classification tally."""
    return {classification: 0 for classification in SLOW_INTERVAL_CLASSIFICATIONS}


def _decimal_ns(value: str | None) -> int | None:
    """Parse one nonnegative Instruments nanosecond value."""
    if not isinstance(value, str) or not value.isdecimal():
        return None
    return int(value)


def _optional_signpost_evidence(
    directory: Path,
) -> tuple[list[dict[str, Any]], list[dict[str, Any]], dict[int, int], str]:
    """Pair UIKit/CA spans and retain exact touch and offset telemetry."""
    plain = directory / "os-signpost.xml"
    compressed = directory / "os-signpost.xml.gz"
    if plain.is_file() and compressed.is_file():
        return [], [], {}, "ambiguous-os-signpost.xml"
    if not plain.is_file() and not compressed.is_file():
        return [], [], {}, "missing"
    try:
        if compressed.is_file():
            with gzip.open(compressed, "rt", encoding="utf-8") as stream:
                root = ET.fromstring(stream.read())
        else:
            root = ET.fromstring(plain.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, ET.ParseError):
        return [], [], {}, "invalid-os-signpost.xml"
    ids = {value.get("id"): value for value in root.iter() if value.get("id")}

    def resolved(element: ET.Element) -> ET.Element:
        reference = element.get("ref")
        return ids[reference] if reference is not None and reference in ids else element

    def formatted(element: ET.Element) -> str | None:
        if element.tag == "sentinel":
            return None
        return element.get("fmt") or element.text

    open_spans: dict[tuple[str, str, str, str], tuple[int, bool]] = {}
    seen_spans: dict[tuple[str, str, str, int, int, bool], int] = {}
    spans = []
    drag_offsets = []
    touch_begans: dict[int, set[int]] = {}
    for row in root.iter("row"):
        values = list(row)
        if len(values) < 13:
            continue
        values = [resolved(value) for value in values]
        timestamp = _decimal_ns(values[0].text)
        thread = formatted(values[1])
        event_type = formatted(values[3])
        identifier = values[5].text
        name = formatted(values[6])
        category = formatted(values[10]) or ""
        subsystem = formatted(values[9]) or ""
        if (
            timestamp is None
            or not isinstance(thread, str)
            or not isinstance(identifier, str)
            or name not in {
                "UpdateSequence",
                "Commit",
                "Scroll_Dragging",
                "PerfTouchGestureBegan",
            }
        ):
            continue
        if name == "PerfTouchGestureBegan":
            message = formatted(values[11]) or ""
            match = re.search(r"\bindex=(\d+)", message)
            if event_type == "Event" and match is not None:
                touch_begans.setdefault(int(match.group(1)), set()).add(timestamp)
            continue
        key = (name, identifier, thread, category)
        if event_type == "Begin":
            open_spans[key] = (timestamp, "main" in thread.lower())
        elif event_type == "End" and key in open_spans:
            started, on_main = open_spans.pop(key)
            if timestamp >= started:
                if name == "Scroll_Dragging":
                    message = formatted(values[11]) or ""
                    match = re.search(r"\boffsets[=:]\s*(\d+)", message)
                    if (
                        subsystem == "com.apple.UIKit"
                        and on_main
                        and match is not None
                    ):
                        drag_offsets.append({
                            "start_ns": started,
                            "end_ns": timestamp,
                            "offset_count": int(match.group(1)),
                        })
                else:
                    span_key = (
                        name,
                        identifier,
                        thread,
                        started,
                        timestamp,
                        on_main,
                    )
                    stalled = "Stalls" in category
                    existing = seen_spans.get(span_key)
                    if existing is not None:
                        if not stalled:
                            spans[existing]["stalled"] = False
                    else:
                        seen_spans[span_key] = len(spans)
                        spans.append({
                            "name": name,
                            "start_ns": started,
                            "end_ns": timestamp,
                            "duration_ns": timestamp - started,
                            "main": on_main,
                            "stalled": stalled,
                        })
    resolved_touch_begans = {
        index: next(iter(timestamps))
        for index, timestamps in touch_begans.items()
        if index > 0 and len(timestamps) == 1
    }
    return spans, drag_offsets, resolved_touch_begans, "available"


def _swap_evidence(
    frames: list[dict], rows: list[dict[str, str | None]]
) -> tuple[dict[tuple[str, int], dict[str, int]], list[int]]:
    """Resolve unique display swaps while retaining lifetime presentation times."""
    candidates: dict[str, list[dict[str, str | None]]] = {}
    for row in rows:
        swap_id = row.get("swap-id")
        if swap_id is not None:
            candidates.setdefault(str(swap_id), []).append(row)
    resolved = {}
    generations = []
    for frame in frames:
        matches = candidates.get(str(frame["swap_id"]), [])
        if len(matches) != 1:
            continue
        row = matches[0]
        timestamp = _decimal_ns(row.get("timestamp"))
        desired = _decimal_ns(row.get("desired-presentation-time"))
        generation = _decimal_ns(row.get("generation-time"))
        min_quanta = _decimal_ns(row.get("min-quanta"))
        if (
            row.get("display-name") != "Built-In Display"
            or timestamp is None
            or desired is None
            or generation is None
            or min_quanta is None
            or abs(timestamp - frame["presented_ns"]) > 1_000_000
        ):
            continue
        resolved[(str(frame["swap_id"]), frame["presented_ns"])] = {
            "timestamp_ns": timestamp,
            "desired_ns": desired,
            "generation_ns": generation,
            "min_quanta": min_quanta,
        }
        generations.append(generation)
    return resolved, sorted(set(generations))


def _move_start_evidence(
    directory: Path,
    receipt: dict[str, Any],
    clock: list[dict[str, str | None]],
) -> tuple[dict[int, int], str]:
    """Resolve exact move markers or derive legacy in-app starts from the retained plan."""
    gestures = receipt["gestures"]
    if receipt["version"] == GESTURE_FORMAT_VERSION:
        sources = {gesture["move_start_source"] for gesture in gestures}
        if len(sources) != 1:
            raise EvidenceError("mixed-move-start-sources")
        return (
            {gesture["index"]: gesture["move_started_ns"] for gesture in gestures},
            sources.pop(),
        )

    try:
        metadata = _read_json(directory, "capture-metadata.json")
    except EvidenceError as error:
        if error.code == "missing-capture-metadata.json":
            return {}, "unavailable"
        raise
    if metadata.get("driver") != "inapp":
        return {}, "unavailable"
    plan = metadata.get("gesture_plan")
    dwell_duration = plan.get("dwell_duration", 0) if isinstance(plan, dict) else None
    planned = plan.get("gestures") if isinstance(plan, dict) else None
    if (
        not isinstance(planned, list)
        or len(planned) != len(gestures)
        or not isinstance(dwell_duration, (int, float))
        or isinstance(dwell_duration, bool)
        or not math.isfinite(dwell_duration)
        or not 0 <= dwell_duration <= 0.3
    ):
        return {}, "unavailable"
    move_starts = {}
    for gesture, step in zip(gestures, planned):
        press_duration = step.get("press_duration") if isinstance(step, dict) else None
        if (
            not isinstance(press_duration, (int, float))
            or isinstance(press_duration, bool)
            or not math.isfinite(press_duration)
            or not 0 <= press_duration <= 1
        ):
            return {}, "unavailable"
        try:
            started_ns, _ = mach_window_ns(
                clock, gesture["start_mach"], gesture["start_mach"] + 1
            )
        except ValueError as error:
            raise EvidenceError("invalid-time-calibration") from error
        move_starts[gesture["index"]] = started_ns + round(
            (press_duration + dwell_duration) * 1_000_000_000
        )
    return move_starts, "fallback"


def _main_updates(spans: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Return main-thread UpdateSequence spans in start order."""
    return sorted(
        (
            span for span in spans
            if span["name"] == "UpdateSequence" and span["main"]
        ),
        key=lambda span: span["start_ns"],
    )


def _update_owning_frame(
    frame: dict[str, Any],
    updates: list[dict[str, Any]],
) -> dict[str, Any] | None:
    """Match a lifetime start to its producing main UpdateSequence."""
    lifetime_start = frame.get("lifetime_start_ns")
    if not isinstance(lifetime_start, int):
        return None
    matches = [
        update for update in updates
        if update["start_ns"] - UPDATE_LIFETIME_START_BEFORE_NS
        <= lifetime_start
        <= update["start_ns"] + UPDATE_LIFETIME_START_AFTER_NS
    ]
    if len(matches) != 1:
        return None
    return matches[0]


def _app_frame_update_owners(
    frames: list[dict[str, Any]],
    spans: list[dict[str, Any]],
) -> dict[int, list[dict[str, Any]]]:
    """Map main UpdateSequence identities to app-drawn lifetime frames."""
    updates = _main_updates(spans)
    owners: dict[int, list[dict[str, Any]]] = {}
    for frame in frames:
        lifetime_start = frame.get("lifetime_start_ns")
        render_start = frame.get("render_start_ns")
        if (
            not isinstance(lifetime_start, int)
            or not isinstance(render_start, int)
            or render_start - lifetime_start < APP_FRAME_RENDER_DELAY_NS
        ):
            continue
        update = _update_owning_frame(frame, updates)
        if update is not None:
            owners.setdefault(id(update), []).append(frame)
    return owners


def _ramp_frame_update_owners(
    frames: list[dict[str, Any]],
    spans: list[dict[str, Any]],
) -> dict[int, list[dict[str, Any]]]:
    """Use lifetime ownership plus render causality for post-idle app frames."""
    owners = _app_frame_update_owners(frames, spans)
    updates = _main_updates(spans)
    commits = [
        span for span in spans
        if span["name"] == "Commit" and span["main"]
    ]
    rendered = sorted(
        (
            frame for frame in frames
            if isinstance(frame.get("render_start_ns"), int)
        ),
        key=lambda frame: frame["render_start_ns"],
    )
    previous_render_ns = None
    for frame in rendered:
        render_start_ns = frame["render_start_ns"]
        has_lifetime_owner = any(
            frame in owned_frames for owned_frames in owners.values()
        )
        if not has_lifetime_owner:
            commit_updates = {
                id(update)
                for commit in commits
                if (
                    previous_render_ns is None
                    or commit["end_ns"] > previous_render_ns
                )
                and commit["end_ns"] <= render_start_ns
                for update in updates
                if (
                    update["start_ns"]
                    <= commit["end_ns"]
                    <= update["end_ns"] + 50_000
                )
            }
            for update in updates:
                if id(update) in commit_updates:
                    owners.setdefault(id(update), []).append(frame)
        previous_render_ns = render_start_ns
    return owners


def _missing_slot_owners(
    earlier: dict[str, Any],
    later: dict[str, Any],
    spans: list[dict[str, Any]],
) -> list[dict[str, Any] | None] | None:
    """Resolve the update behind each missing 120 Hz presentation slot."""
    interval_ns = later["presented_ns"] - earlier["presented_ns"]
    if interval_ns <= PRESENTATION_BUDGET_NS:
        return []
    expected_slots = max(1, round(interval_ns / VSYNC_120_NS))
    updates = _main_updates(spans)
    owners: list[dict[str, Any] | None] = []
    for slot in range(1, expected_slots):
        expected_presentation_ns = (
            earlier["presented_ns"] + slot * VSYNC_120_NS
        )
        matches = [
            update for update in updates
            if (
                expected_presentation_ns - MISSING_SLOT_OWNER_EARLY_NS
                <= update["start_ns"]
                <= expected_presentation_ns - MISSING_SLOT_OWNER_LATE_NS
            )
        ]
        if len(matches) > 1:
            return None
        owners.append(matches[0] if matches else None)
    return owners


def _drag_offsets_for_contact(
    contact: dict[str, Any],
    drag_offsets: list[dict[str, Any]] | None,
) -> int | None:
    """Return unambiguous Scroll_Dragging offsets for one contact."""
    matches = [
        item["offset_count"]
        for item in drag_offsets or []
        if (
            contact["start_ns"] - 10_000_000
            <= item["start_ns"]
            < contact["end_ns"] + 10_000_000
            and contact["start_ns"]
            <= item["end_ns"]
            <= contact["end_ns"] + 100_000_000
        )
    ]
    return matches[0] if len(matches) == 1 else None


def _app_late_intervals(
    frames: list[dict],
    spans: list[dict[str, Any]],
) -> set[tuple[int, int]]:
    """Return slow presentation pairs overlapping over-budget main work."""
    main_work = [
        span for span in spans
        if span["main"] and span["duration_ns"] > PRESENTATION_BUDGET_NS
    ]
    result = set()
    for earlier, later in zip(frames, frames[1:]):
        interval_ns = later["presented_ns"] - earlier["presented_ns"]
        if interval_ns <= PRESENTATION_BUDGET_NS:
            continue
        key = (earlier["presented_ns"], later["presented_ns"])
        interval_start = earlier["presented_ns"]
        interval_end = later["presented_ns"]
        app_late = any(
            span["end_ns"] > interval_start - 2 * VSYNC_120_NS
            and span["start_ns"] < interval_end
            for span in main_work
        )
        if app_late:
            result.add(key)
    return result


def _slow_interval_classification_map(
    frames: list[dict],
    swap_rows: list[dict[str, str | None]],
    spans: list[dict[str, Any]],
) -> dict[tuple[int, int], str]:
    """Classify over-budget presentation pairs without changing the cadence gate."""
    swap_by_frame, _ = _swap_evidence(frames, swap_rows)
    app_late_intervals = _app_late_intervals(frames, spans)
    result = {}
    for index, (earlier, later) in enumerate(zip(frames, frames[1:])):
        interval_ns = later["presented_ns"] - earlier["presented_ns"]
        if interval_ns <= PRESENTATION_BUDGET_NS:
            continue
        key = (earlier["presented_ns"], later["presented_ns"])
        interval_start = earlier["presented_ns"]
        interval_end = later["presented_ns"]
        if key in app_late_intervals:
            result[key] = "app-late"
            continue

        earlier_key = (str(earlier["swap_id"]), interval_start)
        later_key = (str(later["swap_id"]), interval_end)
        left = swap_by_frame.get(earlier_key)
        right = swap_by_frame.get(later_key)
        previous = (
            swap_by_frame.get(
                (str(frames[index - 1]["swap_id"]), frames[index - 1]["presented_ns"])
            )
            if index > 0
            else None
        )
        if left is None or right is None or previous is None:
            result[key] = "unknown"
            continue
        previous_requested_ns = left["desired_ns"] - previous["desired_ns"]
        if previous_requested_ns > RATE_TRANSITION_REQUEST_NS:
            result[key] = "rate-transition"
            continue

        generation_delta_ns = right["generation_ns"] - left["generation_ns"]
        slot_owners = _missing_slot_owners(earlier, later, spans)
        owned_updates = _app_frame_update_owners(frames, spans)
        frameless_slots = (
            slot_owners is not None
            and any(
                owner is not None and id(owner) not in owned_updates
                for owner in slot_owners
            )
        )
        is_hole = (
            abs(interval_ns - 2 * VSYNC_120_NS) <= HOLE_INTERVAL_TOLERANCE_NS
            and abs(generation_delta_ns - 2 * VSYNC_120_NS)
                <= HOLE_INTERVAL_TOLERANCE_NS
            and previous_requested_ns > 0
            and previous_requested_ns <= RATE_TRANSITION_REQUEST_NS
            and left["min_quanta"] == 2
            and right["min_quanta"] == 2
            and frameless_slots
        )
        result[key] = "hole" if is_hole else "unknown"
    return result


def _touch_down_ramp_intervals(
    contact: dict[str, Any],
    swaps: list[dict[str, str | None]],
    frames: list[dict],
    move_started_ns: int | None = None,
    spans: list[dict[str, Any]] | None = None,
    *,
    move_start_is_fallback: bool = False,
) -> list[tuple[int, int]]:
    """Return the strict touch-down-ramp interval after the dispatch update."""
    excluded, _ = _touch_down_ramp_evidence(
        contact,
        swaps,
        frames,
        move_started_ns,
        spans or [],
        move_start_is_fallback=move_start_is_fallback,
    )
    return excluded


def _touch_down_ramp_motion_lost_intervals(
    contact: dict[str, Any],
    swaps: list[dict[str, str | None]],
    frames: list[dict],
    move_started_ns: int | None,
    spans: list[dict[str, Any]],
    *,
    move_start_is_fallback: bool = False,
) -> list[tuple[int, int]]:
    """Return ramp candidates whose dispatch update did not produce a frame."""
    _, motion_lost = _touch_down_ramp_evidence(
        contact,
        swaps,
        frames,
        move_started_ns,
        spans,
        move_start_is_fallback=move_start_is_fallback,
    )
    return motion_lost


def _dispatch_update(
    spans: list[dict[str, Any]],
    move_started_ns: int | None,
    *,
    move_start_is_fallback: bool = False,
) -> dict[str, Any] | None:
    """Resolve the main UpdateSequence that dispatched the first displaced move."""
    if move_started_ns is None:
        return None
    updates = _main_updates(spans)
    if move_start_is_fallback:
        return next(
            (
                update for update in updates
                if update["start_ns"] >= move_started_ns - 1_000_000
            ),
            None,
        )
    return next(
        (
            update for update in updates
            if update["start_ns"] <= move_started_ns <= update["end_ns"]
        ),
        None,
    ) or next(
        (
            update for update in updates
            if update["start_ns"] > move_started_ns
        ),
        None,
    )


def _stationary_hold_motion(
    contact: dict[str, Any],
    touch_started_ns: int | None,
    move_started_ns: int | None,
    frames: list[dict[str, Any]],
    spans: list[dict[str, Any]],
    drag_offsets: list[dict[str, Any]] | None,
    *,
    move_start_is_fallback: bool = False,
) -> dict[str, Any] | None:
    """Resolve R16's first moving UpdateSequence and its first app frame."""
    if (
        touch_started_ns is None
        or move_started_ns is None
        or move_start_is_fallback
    ):
        return None
    updates = _main_updates(spans)
    dispatch = next(
        (
            update for update in updates
            if update["start_ns"] <= move_started_ns <= update["end_ns"]
        ),
        None,
    )
    if dispatch is None or dispatch["start_ns"] >= contact["end_ns"]:
        return None
    offset_count = _drag_offsets_for_contact(contact, drag_offsets)
    if offset_count is None:
        return None
    dispatch_index = updates.index(dispatch)
    counted_updates = [
        update for update in updates
        if (
            dispatch["start_ns"]
            <= update["start_ns"]
            < contact["end_ns"]
        )
    ]
    update_count = max(0, len(counted_updates) - 1)
    app_frames = _app_frame_update_owners(frames, spans)
    dispatch_frames = sorted(
        app_frames.get(id(dispatch), []),
        key=lambda frame: frame["presented_ns"],
    )

    def on_time(frame: dict[str, Any], update: dict[str, Any]) -> bool:
        return (
            abs(
                frame["presented_ns"]
                - update["start_ns"]
                - DISPATCH_FRAME_LATENCY_NS
            ) <= DISPATCH_FRAME_LATENCY_TOLERANCE_NS
            and frame.get("hitch_ms", 0) == 0
        )

    def not_late(frame: dict[str, Any], update: dict[str, Any]) -> bool:
        return (
            frame["presented_ns"]
            - update["start_ns"]
            <= DISPATCH_FRAME_LATENCY_NS
            + DISPATCH_FRAME_LATENCY_TOLERANCE_NS
            and frame.get("hitch_ms", 0) == 0
        )

    if (
        offset_count == update_count
        and dispatch_frames
        and on_time(dispatch_frames[0], dispatch)
    ):
        motion = dispatch
        motion_frame = dispatch_frames[0]
        delayed = False
    elif (
        offset_count == update_count - 1
        and dispatch_index + 1 < len(updates)
        and (
            not dispatch_frames
            or not_late(dispatch_frames[0], dispatch)
        )
    ):
        motion = updates[dispatch_index + 1]
        if (
            abs(
                motion["start_ns"]
                - dispatch["start_ns"]
                - VSYNC_120_NS
            ) > MOTION_UPDATE_GRID_TOLERANCE_NS
            or motion["start_ns"] >= contact["end_ns"]
        ):
            return None
        motion_frames = sorted(
            app_frames.get(id(motion), []),
            key=lambda frame: frame["presented_ns"],
        )
        if not motion_frames or not on_time(motion_frames[0], motion):
            return None
        motion_frame = motion_frames[0]
        delayed = True
    else:
        return None
    return {
        "dispatch": dispatch,
        "motion": motion,
        "first_frame": motion_frame,
        "d_plus_one": delayed,
    }


def _stationary_hold_intervals(
    contact: dict[str, Any],
    touch_started_ns: int,
    frames: list[dict[str, Any]],
    spans: list[dict[str, Any]],
    slow_interval_classifications: dict[tuple[int, int], str],
    motion: dict[str, Any] | None,
) -> list[tuple[int, int]]:
    """Return passing and slow contact intervals excluded by R16 stationary hold."""
    if motion is None:
        return []
    updates = _main_updates(spans)
    app_frame_updates = _app_frame_update_owners(frames, spans)
    first_motion = motion["motion"]
    first_frame = motion["first_frame"]
    selected = [
        frame for frame in frames
        if contact["start_ns"] <= frame["presented_ns"] < contact["end_ns"]
    ]
    result = []
    for earlier, later in zip(selected, selected[1:]):
        interval = (earlier["presented_ns"], later["presented_ns"])
        if (
            later["presented_ns"] > first_frame["presented_ns"]
            or slow_interval_classifications.get(interval) == "app-late"
        ):
            continue
        if interval[1] - interval[0] > PRESENTATION_BUDGET_NS:
            slot_owners = _missing_slot_owners(earlier, later, spans)
            if slot_owners is None or any(
                owner is None
                or owner["start_ns"] < touch_started_ns
                or owner["start_ns"] >= first_motion["start_ns"]
                or id(owner) in app_frame_updates
                for owner in slot_owners
            ):
                continue

        if later is first_frame:
            result.append(interval)
            continue
        lifetime_start = later.get("lifetime_start_ns")
        render_start = later.get("render_start_ns")
        server_only = (
            isinstance(lifetime_start, int)
            and isinstance(render_start, int)
            and render_start - lifetime_start < APP_FRAME_RENDER_DELAY_NS
        )
        ending_update = _update_owning_frame(later, updates)
        owned_frames = (
            app_frame_updates.get(id(ending_update), [])
            if ending_update is not None
            else []
        )
        is_not_late_app_frame = (
            ending_update is not None
            and touch_started_ns
            <= ending_update["start_ns"]
            < first_motion["start_ns"]
            and any(frame is later for frame in owned_frames)
            and later["presented_ns"]
            - ending_update["start_ns"]
            <= DISPATCH_FRAME_LATENCY_NS
            + DISPATCH_FRAME_LATENCY_TOLERANCE_NS
            and later.get("hitch_ms", 0) == 0
        )
        if server_only or is_not_late_app_frame:
            result.append(interval)
    return result


def _touch_down_ramp_evidence(
    contact: dict[str, Any],
    swaps: list[dict[str, str | None]],
    frames: list[dict],
    move_started_ns: int | None,
    spans: list[dict[str, Any]],
    *,
    move_start_is_fallback: bool = False,
) -> tuple[list[tuple[int, int]], list[tuple[int, int]]]:
    """Resolve one ramp exclusion and any candidate with lost motion."""
    dispatch = _dispatch_update(
        spans,
        move_started_ns,
        move_start_is_fallback=move_start_is_fallback,
    )
    if dispatch is None or not swaps:
        return [], []
    contact_start = contact["start_ns"]
    pre_frames = [
        frame for frame in frames
        if frame["presented_ns"] < contact_start
    ]
    pre_below_120 = (
        len(pre_frames) >= 2
        and (
            pre_frames[-1]["presented_ns"]
            - pre_frames[-2]["presented_ns"]
            > PRESENTATION_BUDGET_NS
        )
    )
    no_recent_updates = not any(
        contact_start - TOUCH_DOWN_RAMP_PRE_WINDOW_NS[0]
        <= update["start_ns"]
        < contact_start
        for update in _main_updates(spans)
    )
    if not pre_below_120 and not no_recent_updates:
        return [], []

    selected = [
        frame
        for frame in frames
        if contact["start_ns"] <= frame["presented_ns"] < contact["end_ns"]
    ]
    first_slow = next(
        (
            (earlier, later)
            for earlier, later in zip(selected, selected[1:])
            if later["presented_ns"] - earlier["presented_ns"]
            > PRESENTATION_BUDGET_NS
        ),
        None,
    )
    if first_slow is None:
        return [], []
    earlier, later = first_slow
    slot_owners = _missing_slot_owners(earlier, later, spans)
    if not slot_owners:
        return [], []
    interval = (earlier["presented_ns"], later["presented_ns"])
    ramp_owners = _ramp_frame_update_owners(frames, spans)
    dispatch_frames = ramp_owners.get(id(dispatch), [])
    if later["presented_ns"] <= dispatch["start_ns"]:
        return [], []
    expected_dispatch_frame_deadline_ns = (
        dispatch["start_ns"]
        + DISPATCH_FRAME_LATENCY_NS
        + DISPATCH_FRAME_LATENCY_TOLERANCE_NS
    )
    dispatch_frame_deadline_ns = expected_dispatch_frame_deadline_ns
    if dispatch_frames:
        dispatch_frame_deadline_ns = min(
            dispatch_frame_deadline_ns,
            min(frame["presented_ns"] for frame in dispatch_frames),
        )
    if later["presented_ns"] > dispatch_frame_deadline_ns:
        return [], []
    if not dispatch_frames:
        return [], [interval]
    motion_not_pre_dispatch = any(
        owner is not None and owner["end_ns"] > dispatch["start_ns"]
        for owner in slot_owners
    )
    if motion_not_pre_dispatch:
        return [], [interval]
    return [interval][:TOUCH_DOWN_RAMP_MAX_PER_CONTACT], []


def _graded_touch_down_ramp_intervals(
    contact: dict[str, Any],
    swaps: list[dict[str, str | None]],
    frames: list[dict],
    slow_interval_classifications: dict[tuple[int, int], str],
    *,
    static_press_intervals: set[tuple[int, int]] | None = None,
    move_started_ns: int | None = None,
    spans: list[dict[str, Any]] | None = None,
    move_start_is_fallback: bool = False,
) -> list[tuple[int, int]]:
    """Return eligible ramp intervals after applying static-press precedence."""
    if static_press_intervals:
        return []
    return [
        interval
        for interval in _touch_down_ramp_intervals(
            contact,
            swaps,
            frames,
            move_started_ns,
            spans or [],
            move_start_is_fallback=move_start_is_fallback,
        )
        if slow_interval_classifications.get(interval)
        not in {"app-late", "ramp-motion-lost"}
    ][:TOUCH_DOWN_RAMP_MAX_PER_CONTACT]


def _static_press_intervals(
    contact: dict[str, Any],
    move_started_ns: int | None,
    swaps: list[dict[str, str | None]],
    frames: list[dict],
    spans: list[dict[str, Any]],
    slow_interval_classifications: dict[tuple[int, int], str],
    *,
    move_start_is_fallback: bool = False,
    drag_offsets: list[dict[str, Any]] | None = None,
) -> list[tuple[int, int]]:
    """Return one gap whose missing slots all finished before the move dispatch."""
    if move_started_ns is None or not spans:
        return []
    updates = _main_updates(spans)
    dispatch = _dispatch_update(
        updates,
        move_started_ns,
        move_start_is_fallback=move_start_is_fallback,
    )
    if dispatch is None or not updates:
        return []

    evidence_frames = [
        frame
        for frame in frames
        if contact["start_ns"] <= frame["presented_ns"] < contact["end_ns"]
    ]
    app_frame_updates = _app_frame_update_owners(frames, spans)
    candidates = []
    for earlier_frame, later_frame in zip(
        evidence_frames, evidence_frames[1:]
    ):
        interval = (earlier_frame["presented_ns"], later_frame["presented_ns"])
        interval_ns = interval[1] - interval[0]
        if (
            interval_ns <= PRESENTATION_BUDGET_NS
            or not isinstance(earlier_frame.get("lifetime_start_ns"), int)
            or not isinstance(later_frame.get("lifetime_start_ns"), int)
            or slow_interval_classifications.get(interval) == "app-late"
            or later_frame.get("hitch_ms", 0) != 0
        ):
            continue

        slot_owners = _missing_slot_owners(
            earlier_frame, later_frame, spans
        )
        if not slot_owners or any(
            owner is None
            or owner["end_ns"] > dispatch["start_ns"]
            or id(owner) in app_frame_updates
            for owner in slot_owners
        ):
            continue

        ending_update = _update_owning_frame(later_frame, updates)
        if (
            ending_update is not dispatch
            or id(ending_update) not in app_frame_updates
            or abs(
                later_frame["presented_ns"]
                - dispatch["start_ns"]
                - DISPATCH_FRAME_LATENCY_NS
            ) > DISPATCH_FRAME_LATENCY_TOLERANCE_NS
        ):
            continue

        offset_count = _drag_offsets_for_contact(contact, drag_offsets)
        if offset_count is not None:
            moved_updates = [
                update for update in updates
                if (
                    dispatch["start_ns"]
                    <= update["start_ns"]
                    < contact["end_ns"]
                )
            ]
            if offset_count != max(0, len(moved_updates) - 1):
                continue
        candidates.append(interval)
    return candidates[:STATIC_PRESS_MAX_PER_CONTACT]


def _graded_static_press_intervals(
    contact: dict[str, Any],
    move_started_ns: int | None,
    swaps: list[dict[str, str | None]],
    frames: list[dict],
    spans: list[dict[str, Any]],
    slow_interval_classifications: dict[tuple[int, int], str],
    *,
    move_start_is_fallback: bool = False,
    drag_offsets: list[dict[str, Any]] | None = None,
) -> list[tuple[int, int]]:
    """Return static-press exclusions from complete, on-time no-damage evidence."""
    return [
        interval
        for interval in _static_press_intervals(
            contact,
            move_started_ns,
            swaps,
            frames,
            spans,
            slow_interval_classifications,
            move_start_is_fallback=move_start_is_fallback,
            drag_offsets=drag_offsets,
        )
        if slow_interval_classifications.get(interval) != "app-late"
    ][:STATIC_PRESS_MAX_PER_CONTACT]


def _contact_exclusion_evidence(
    contact: dict[str, Any],
    touch_started_ns: int | None,
    move_started_ns: int | None,
    swaps: list[dict[str, str | None]],
    frames: list[dict[str, Any]],
    spans: list[dict[str, Any]],
    slow_interval_classifications: dict[tuple[int, int], str],
    drag_offsets: list[dict[str, Any]] | None,
    *,
    move_start_is_fallback: bool = False,
) -> dict[str, Any]:
    """Resolve stationary hold, static press and touch-down ramp as one union."""
    motion = _stationary_hold_motion(
        contact,
        touch_started_ns,
        move_started_ns,
        frames,
        spans,
        drag_offsets,
        move_start_is_fallback=move_start_is_fallback,
    )
    static_press_intervals = (
        []
        if motion is not None
        else _graded_static_press_intervals(
            contact,
            move_started_ns,
            swaps,
            frames,
            spans,
            slow_interval_classifications,
            move_start_is_fallback=move_start_is_fallback,
            drag_offsets=drag_offsets,
        )
    )
    stationary_hold_intervals = _stationary_hold_intervals(
        contact,
        touch_started_ns,
        frames,
        spans,
        slow_interval_classifications,
        motion,
    )
    ramp_motion_lost_candidates = (
        []
        if static_press_intervals
        else _touch_down_ramp_motion_lost_intervals(
            contact,
            swaps,
            frames,
            move_started_ns,
            spans,
            move_start_is_fallback=move_start_is_fallback,
        )
    )
    ramp_motion_lost_intervals = [
        interval
        for interval in ramp_motion_lost_candidates
        if (
            slow_interval_classifications.get(interval) != "app-late"
            and (
                motion is None
                or not motion["d_plus_one"]
                or interval[1] > motion["first_frame"]["presented_ns"]
            )
        )
    ]
    ramp_intervals = _graded_touch_down_ramp_intervals(
        contact,
        swaps,
        frames,
        slow_interval_classifications,
        static_press_intervals=set(static_press_intervals),
        move_started_ns=move_started_ns,
        spans=spans,
        move_start_is_fallback=move_start_is_fallback,
    )
    classifications = dict(slow_interval_classifications)
    for interval in static_press_intervals:
        classifications[interval] = "static-press"
    for interval in ramp_motion_lost_intervals:
        classifications[interval] = "ramp-motion-lost"
    for interval in stationary_hold_intervals:
        classifications[interval] = "stationary-hold"
    return {
        "motion": motion,
        "static_press_intervals": static_press_intervals,
        "stationary_hold_intervals": stationary_hold_intervals,
        "ramp_intervals": ramp_intervals,
        "ramp_motion_lost_intervals": ramp_motion_lost_intervals,
        "classifications": classifications,
        "excluded_intervals": (
            set(static_press_intervals)
            | set(stationary_hold_intervals)
            | set(ramp_intervals)
        ),
    }


def _masked_late_app_frame_offsets(
    contact: dict[str, Any],
    touch_started_ns: int,
    frames: list[dict[str, Any]],
    spans: list[dict[str, Any]],
    excluded_intervals: set[tuple[int, int]],
) -> list[float]:
    """Return late owned app frames masked by on-budget surrounding intervals."""
    selected = [
        frame for frame in frames
        if contact["start_ns"] <= frame["presented_ns"] < contact["end_ns"]
    ]
    updates = _main_updates(spans)
    app_frame_updates = _app_frame_update_owners(frames, spans)
    offsets = []
    for previous, frame, following in zip(
        selected, selected[1:], selected[2:]
    ):
        left = (previous["presented_ns"], frame["presented_ns"])
        right = (frame["presented_ns"], following["presented_ns"])
        if (
            left in excluded_intervals
            or right in excluded_intervals
            or left[1] - left[0] > PRESENTATION_BUDGET_NS
            or right[1] - right[0] > PRESENTATION_BUDGET_NS
        ):
            continue
        owner = _update_owning_frame(frame, updates)
        owned_frames = (
            app_frame_updates.get(id(owner), []) if owner is not None else []
        )
        if (
            not any(candidate is frame for candidate in owned_frames)
            or (
                frame["presented_ns"]
                - owner["start_ns"]
                <= DISPATCH_FRAME_LATENCY_NS
                + DISPATCH_FRAME_LATENCY_TOLERANCE_NS
                and frame.get("hitch_ms", 0) == 0
            )
        ):
            continue
        offsets.append(round(
            (frame["presented_ns"] - touch_started_ns) / 1_000_000,
            3,
        ))
    return offsets


def _window(
    name: str,
    start_ns: int,
    end_ns: int,
    frames: list[dict],
    events: list[dict],
    travel: int | None,
    travel_scope: str,
    attribution_origin_ns: int,
    *,
    gate_role: str,
    allow_empty: bool = False,
    slow_interval_classifications: dict[tuple[int, int], str] | None = None,
    excluded_intervals: set[tuple[int, int]] | None = None,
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
            "marker_events": [],
            "hitches": [],
            "eligible": allow_empty,
            "gated": False,
            "gate_role": gate_role,
            "measurement_status": "not-applicable" if allow_empty else "inconclusive",
            "issues": [] if allow_empty else ["empty-window"],
            "sample_p99_within_budget": None,
            "slow_interval_classification_counts": _slow_counts(),
            "_intervals_ns": [],
        }
    selected = [
        frame for frame in frames if start_ns <= frame["presented_ns"] < end_ns
    ]
    presentation_pairs = [
        (earlier, later)
        for earlier, later in zip(selected, selected[1:])
        if (
            earlier["presented_ns"],
            later["presented_ns"],
        ) not in (excluded_intervals or set())
    ]
    gaps = [
        later["presented_ns"] - earlier["presented_ns"]
        for earlier, later in presentation_pairs
    ]
    sorted_gaps = sorted(gaps)
    issues = []
    if not selected and not allow_empty:
        issues.append("no-presented-target-frames")
    elif gate_role != "transition":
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
    marker_events = [
        {
            "kind": event["kind"],
            "gesture_offset_ms": round(
                (event["time_ns"] - attribution_origin_ns) / 1_000_000, 3
            ),
        }
        for event in events
        if start_ns <= event["time_ns"] < end_ns and event["kind"] in MARKER_KINDS
    ]
    over_budget = sum(gap > PRESENTATION_BUDGET_NS for gap in gaps)
    sample_within = p99 is not None and p99 <= PRESENTATION_BUDGET_NS
    if issues:
        measurement_status = "inconclusive"
    elif allow_empty and not gaps:
        measurement_status = "not-applicable"
    elif gate_role in {"contact", "fast-coast"}:
        measurement_status = "descriptive"
    else:
        measurement_status = "report-only"
    hitch_rows = [
        {
            "gesture_offset_start_ms": round(
                (earlier["presented_ns"] - attribution_origin_ns) / 1_000_000, 3
            ),
            "gesture_offset_end_ms": round(
                (later["presented_ns"] - attribution_origin_ns) / 1_000_000, 3
            ),
            "interval_ms": round(
                (later["presented_ns"] - earlier["presented_ns"]) / 1_000_000, 3
            ),
            "classification": (
                slow_interval_classifications or {}
            ).get(
                (earlier["presented_ns"], later["presented_ns"]),
                "unknown",
            ),
        }
        for earlier, later in presentation_pairs
        if later["presented_ns"] - earlier["presented_ns"] > PRESENTATION_BUDGET_NS
    ]
    classification_counts = _slow_counts()
    for hitch in hitch_rows:
        classification_counts[hitch["classification"]] += 1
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
        "marker_events": marker_events,
        "hitches": hitch_rows,
        "eligible": not issues,
        "gated": False,
        "gate_role": gate_role,
        "measurement_status": measurement_status,
        "sample_p99_within_budget": sample_within,
        "slow_interval_classification_counts": classification_counts,
        "issues": issues,
        "_intervals_ns": gaps,
    }


def _pooled_window(
    name: str,
    sources: list[tuple[int, dict]],
    *,
    minimum_intervals: int = PREFERRED_CONTACT_INTERVALS,
    report_only: bool = False,
    empty_is_not_applicable: bool = False,
) -> dict:
    """Pool interval samples across gestures while retaining per-gesture attribution."""
    values = sorted(
        value
        for _, window in sources
        for value in window["_intervals_ns"]
    )
    hitches = [
        {"gesture": gesture, **hitch}
        for gesture, window in sources
        for hitch in window["hitches"]
    ]
    marker_events = [
        {"gesture": gesture, **event}
        for gesture, window in sources
        for event in window["marker_events"]
    ]
    p95 = _nearest_rank_ns(values, 95) if values else None
    p99 = _nearest_rank_ns(values, 99) if values else None
    if (report_only or empty_is_not_applicable) and not values:
        status = "not-applicable"
    elif not values or any(not window["eligible"] for _, window in sources):
        status = "inconclusive"
    elif report_only:
        status = "report-only"
    elif len(values) < minimum_intervals:
        status = "inconclusive" if name in {"contact", "transition"} else "descriptive"
    else:
        status = "pass" if p99 <= PRESENTATION_BUDGET_NS else "miss"
    return {
        "window": name,
        "interval_count": len(values),
        "p95_ns": p95,
        "p99_ns": p99,
        "max_ns": max(values, default=None),
        "over_budget_count": len(hitches),
        "hitches": hitches,
        "slow_interval_classification_counts": {
            classification: sum(
                window["slow_interval_classification_counts"][classification]
                for _, window in sources
            )
            for classification in SLOW_INTERVAL_CLASSIFICATIONS
        },
        "marker_counts": {
            kind: sum(event["kind"] == kind for event in marker_events)
            for kind in MARKER_KINDS
        },
        "marker_events": marker_events,
        "eligible": (bool(values) or report_only or empty_is_not_applicable)
        and all(window["eligible"] for _, window in sources),
        "gated": not report_only and not (empty_is_not_applicable and not values),
        "gate_role": name if not report_only else "report-only",
        "measurement_status": status,
        "sample_p99_within_budget": p99 is not None and p99 <= PRESENTATION_BUDGET_NS,
    }


def _modeled_fast_coast_end(coast: dict[str, Any]) -> int | None:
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


def _fast_coast_end(
    coast: dict[str, Any], boundary_ns: int | None = None
) -> int | None:
    """Clamp the modeled fast-coast endpoint to an explicit boundary event."""
    modeled = _modeled_fast_coast_end(coast)
    if modeled is None:
        return None
    return min(modeled, boundary_ns) if boundary_ns is not None else modeled


def _resolved(element: ET.Element | None, ids: dict[str, ET.Element]) -> ET.Element | None:
    """Resolve one Instruments XML reference without assuming a column order."""
    if element is None:
        return None
    return ids.get(element.get("ref", "")) if "ref" in element.attrib else element


def _legacy_scroll_decelerations(directory: Path) -> list[tuple[int, float]] | None:
    """Read old UIKit `sy` end metadata for the optional pre-boundary proxy."""
    try:
        plain = directory / "os-signpost.xml"
        compressed = directory / "os-signpost.xml.gz"
        if plain.is_file() and compressed.is_file():
            return None
        if compressed.is_file():
            with gzip.open(compressed, "rt", encoding="utf-8") as stream:
                root = ET.fromstring(stream.read())
        else:
            root = ET.fromstring(plain.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return None
    except (OSError, UnicodeError, ET.ParseError):
        return None
    ids = {value.get("id"): value for value in root.iter() if value.get("id")}
    values = []
    for row in root.iter("row"):
        name = _resolved(row.find("signpost-name"), ids)
        event_type = _resolved(row.find("event-type"), ids)
        if (
            name is None
            or event_type is None
            or (name.get("fmt") or name.text) != "Scroll_Deceleration"
            or (event_type.get("fmt") or event_type.text) != "End"
        ):
            continue
        metadata = _resolved(row.find("os-log-metadata"), ids)
        timestamp = _resolved(row.find("event-time"), ids)
        if metadata is None or timestamp is None or timestamp.text is None:
            return None
        match = re.search(
            r"\bsy=(-?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?)",
            metadata.get("fmt") or metadata.text or "",
        )
        if match is None:
            return None
        values.append((int(timestamp.text), abs(float(match[1].replace(",", "")))))
    return values


def _legacy_boundary_proxies(
    directory: Path, coasts: list[dict[str, Any]]
) -> tuple[dict[int, int], str]:
    """Estimate first valid-range contact for v2 captures using UIKit deceleration metadata."""
    decelerations = _legacy_scroll_decelerations(directory)
    if decelerations is None or len(decelerations) != len(coasts):
        return {}, "unavailable"
    boundaries = {}
    for coast, (_, sy) in zip(coasts, decelerations):
        if (
            not coast["completed"]
            and coast["direction"] == 0
            and coast["travel"] == 0
        ):
            continue
        travel = abs(coast["travel"])
        if sy - travel <= LEGACY_BOUNDARY_OVERSHOOT_PT:
            continue
        speed = abs(coast["release_velocity_pt_s"])
        rate = coast["deceleration_rate_ppm"] / 1_000_000
        if speed <= FAST_COAST_THRESHOLD_PT_S or not 0 < rate < 1:
            continue
        modeled_scale = speed / 1_000 / -math.log(rate)
        fraction = 1 - travel / modeled_scale
        if not 0 < fraction < 1:
            continue
        offset_ns = round(
            math.log(fraction) / math.log(rate) * 1_000_000
        )
        timestamp = coast["start_ns"] + offset_ns
        if coast["start_ns"] <= timestamp <= coast["end_ns"]:
            boundaries[coast["index"]] = timestamp
    return boundaries, "applied" if boundaries else "no-boundary"


def _score(directory: Path) -> dict:
    """Grade one fully exported variable-length native flick trace."""
    readiness_path = directory / "perf-readiness.json"
    if readiness_path.is_file():
        readiness = _read_json(directory, "perf-readiness.json")
        if not isinstance(readiness, list):
            raise EvidenceError("invalid-perf-readiness")
        failure = next(
            (
                value for value in readiness
                if isinstance(value, dict)
                and value.get("kind") == "driver-failed"
            ),
            None,
        )
        if failure is not None:
            metadata = _read_json(directory, "capture-metadata.json")
            page = metadata.get("surface") if isinstance(metadata, dict) else None
            return driver_terminal_score(page, failure)
        not_applicable = next(
            (
                value for value in readiness
                if isinstance(value, dict)
                and value.get("kind") == "not-applicable"
            ),
            None,
        )
        if not_applicable is not None:
            metadata = _read_json(directory, "capture-metadata.json")
            page = metadata.get("surface") if isinstance(metadata, dict) else None
            return driver_terminal_score(page, not_applicable)
        timeout = next(
            (
                value for value in readiness
                if isinstance(value, dict)
                and value.get("kind") == "readiness-timeout"
            ),
            None,
        )
        if timeout is not None:
            metadata = _read_json(directory, "capture-metadata.json")
            page = metadata.get("surface") if isinstance(metadata, dict) else None
            return readiness_timeout_score(page, timeout)
    receipt = _gestures(directory)
    page = receipt["page"]
    page_code = PAGES.index(page) + 1
    gestures = receipt["gestures"]
    if not gestures:
        return _score_transitions(Path(directory), page)
    marker_document = _read_json(directory, "page-markers.json")
    missing_contacts = (
        marker_document.get("missing_contact_gestures")
        if isinstance(marker_document, dict)
        else None
    )
    if missing_contacts is not None:
        if (
            not isinstance(missing_contacts, list)
            or not missing_contacts
            or len(set(missing_contacts)) != len(missing_contacts)
            or any(
                not _integer(index)
                or index < 1
                or index > len(gestures)
                for index in missing_contacts
            )
        ):
            raise EvidenceError("invalid-missing-contact-markers")
        return _no_drag_score(page, page_code, len(gestures), missing_contacts)
    (
        contacts,
        coasts,
        boundaries,
        supports_boundaries,
        resets,
        reset_wait_timeouts,
        range_primes,
        supports_driver_markers,
        holds,
    ) = _markers(directory, len(gestures), page_code)
    zero_drag = []
    for contact in contacts:
        if contact["completed"] or contact["travel"] != 0:
            continue
        matching_no_op_reset = any(
            reset["gesture_index"] == contact["index"]
            and reset["from_offset_pt"] == reset["to_offset_pt"]
            and reset["timed_out"] == 0
            and 0 <= contact["start_ns"] - reset["time_ns"] <= 1_000_000_000
            for reset in resets
        )
        if contact["index"] == 1 and matching_no_op_reset:
            continue
        zero_drag.append(contact["index"])
    if zero_drag:
        return _no_drag_score(page, page_code, len(gestures), zero_drag)
    legacy_proxies: dict[int, int] = {}
    proxy_status = "not-needed"
    if not supports_boundaries:
        legacy_proxies, proxy_status = _legacy_boundary_proxies(directory, coasts)
    try:
        paired_coasts = paired_page_intervals(contacts, coasts)
    except ValueError as error:
        raise EvidenceError(str(error)) from error
    frames = _frames(directory)
    swap_rows, swap_evidence_status = _optional_diagnostic_trace(
        directory, "display-surface-swap.xml"
    )
    (
        signpost_spans,
        drag_offsets,
        touch_begans,
        signpost_evidence_status,
    ) = _optional_signpost_evidence(directory)
    slow_interval_classifications = _slow_interval_classification_map(
        frames, swap_rows, signpost_spans
    )
    events = _events(directory)
    clock = _read_trace(directory, "time-info.xml")
    move_starts, move_start_evidence = _move_start_evidence(
        directory, receipt, clock
    )
    issues: list[str] = []
    scored = []
    stationary_hold_rows = []
    masked_late_app_rows = []

    for gesture, contact, coast in zip(gestures, contacts, paired_coasts):
        try:
            gesture_start, gesture_end = mach_window_ns(
                clock, gesture["start_mach"], gesture["end_mach"]
            )
        except ValueError as error:
            raise EvidenceError("invalid-time-calibration") from error
        expected = 1 if gesture["direction"] == "forward" else -1
        gesture_issues = []
        contact_sign = (contact["travel"] > 0) - (contact["travel"] < 0)
        coast_sign = (
            (coast["travel"] > 0) - (coast["travel"] < 0)
            if coast is not None
            else 0
        )
        no_coast_boundary_stop = (
            coast is None
            and not contact["completed"]
            and contact["travel"] == 0
        )
        boundary_stop = coast is not None and (
            not coast["completed"]
            and coast["direction"] == 0
            and coast["travel"] == 0
        )
        matching_no_op_resets = [
            reset for reset in resets
            if (
                reset["gesture_index"] == gesture["index"]
                and reset["from_offset_pt"] == reset["to_offset_pt"]
                and reset["timed_out"] == 0
                and 0 <= contact["start_ns"] - reset["time_ns"] <= 1_000_000_000
            )
        ]
        pre_ready_warmup = (
            gesture["index"] == 1
            and not contact["completed"]
            and contact["travel"] == 0
            and bool(matching_no_op_resets)
        )
        if (
            not pre_ready_warmup
            and (
                (not contact["completed"] and not no_coast_boundary_stop)
                or (
                    coast is not None
                    and not coast["completed"]
                    and not boundary_stop
                )
            )
        ):
            gesture_issues.append("incomplete-native-interval")
        if (
            not pre_ready_warmup
            and contact_sign != expected
            and not no_coast_boundary_stop
        ):
            gesture_issues.append("contact-direction-mismatch")
        if coast is not None and not boundary_stop and (
            coast["direction"] != expected or coast_sign != expected
        ):
            gesture_issues.append("coast-direction-mismatch")
        if (
            contact["start_ns"] < gesture_start - MAX_BOUNDARY_MATCH_NS
            or contact["end_ns"] > gesture_end + MAX_BOUNDARY_MATCH_NS
            or not gesture_start - MAX_BOUNDARY_MATCH_NS <= contact["start_ns"] < contact["end_ns"]
        ):
            gesture_issues.append("contact-outside-gesture-bracket")
        if coast is None:
            velocity = 0
            boundary_ns = None
            boundary_source = "not-applicable"
            modeled_fast_end = contact["end_ns"]
            fast_end = contact["end_ns"]
            post_boundary_start = contact["end_ns"]
            coast_end = contact["end_ns"]
        else:
            velocity = coast["release_velocity_pt_s"]
            boundary_ns = boundaries.get(coast["index"])
            boundary_source = "signpost" if boundary_ns is not None else None
            if boundary_ns is None and not supports_boundaries:
                boundary_ns = legacy_proxies.get(coast["index"])
                boundary_source = "proxy" if boundary_ns is not None else None
            if boundary_source is None:
                boundary_source = "not-observed" if supports_boundaries else "missing"

            modeled_fast_end = (
                coast["start_ns"]
                if boundary_stop
                else (_modeled_fast_coast_end(coast) or coast["start_ns"])
            )
            fast_end = (
                coast["start_ns"]
                if boundary_stop
                else (_fast_coast_end(coast, boundary_ns) or coast["start_ns"])
            )
            post_boundary_start = (
                min(boundary_ns, modeled_fast_end)
                if boundary_ns is not None
                else modeled_fast_end
            )
            coast_end = coast["end_ns"]

        exclusion_evidence = _contact_exclusion_evidence(
            contact,
            touch_begans.get(gesture["index"]),
            move_starts.get(gesture["index"]),
            swap_rows,
            frames,
            signpost_spans,
            slow_interval_classifications,
            drag_offsets,
            move_start_is_fallback=move_start_evidence == "fallback",
        )
        static_press_intervals = exclusion_evidence["static_press_intervals"]
        stationary_hold_intervals = exclusion_evidence[
            "stationary_hold_intervals"
        ]
        ramp_motion_lost_intervals = exclusion_evidence[
            "ramp_motion_lost_intervals"
        ]
        excluded_ramp_intervals = exclusion_evidence["ramp_intervals"]
        contact_classifications = exclusion_evidence["classifications"]
        excluded_contact_intervals = exclusion_evidence["excluded_intervals"]
        stationary_hold_rows.extend({
            "gesture": gesture["index"],
            "interval": interval,
            "slow": interval[1] - interval[0] > PRESENTATION_BUDGET_NS,
        } for interval in stationary_hold_intervals)
        raw_contact = _window(
            "drag-begin-to-release",
            contact["start_ns"],
            contact["end_ns"],
            frames,
            events,
            contact["travel"],
            "contact",
            contact["start_ns"],
            gate_role="contact",
            slow_interval_classifications=contact_classifications,
        )
        masked_late_app_offsets = _masked_late_app_frame_offsets(
            contact,
            touch_begans.get(gesture["index"], gesture_start),
            frames,
            signpost_spans,
            excluded_contact_intervals,
        )
        if masked_late_app_offsets:
            masked_late_app_rows.append({
                "gesture": gesture["index"],
                "offsets_ms": masked_late_app_offsets,
            })
        windows = {
            "contact": _window(
                "drag-begin-to-release",
                contact["start_ns"],
                contact["end_ns"],
                frames,
                events,
                contact["travel"],
                "contact",
                contact["start_ns"],
                gate_role="contact",
                slow_interval_classifications=contact_classifications,
                excluded_intervals=excluded_contact_intervals,
            ),
            "fast-coast": _window(
                "release-to-below-300-pt-per-second",
                coast["start_ns"] if coast is not None else contact["end_ns"],
                fast_end,
                frames,
                events,
                None,
                "unavailable-no-offset-marker-before-threshold",
                contact["start_ns"],
                gate_role="fast-coast",
                allow_empty=(
                    coast is None
                    or boundary_stop
                    or abs(velocity) <= FAST_COAST_THRESHOLD_PT_S
                ),
            ),
            "post-boundary": _window(
                "content-boundary-to-modeled-fast-cut",
                post_boundary_start,
                modeled_fast_end,
                frames,
                events,
                None,
                "unavailable-no-offset-marker-at-boundary",
                contact["start_ns"],
                gate_role="report-only",
                allow_empty=True,
            ),
            "tail": _window(
                "modeled-fast-cut-to-settle",
                modeled_fast_end,
                coast_end,
                frames,
                events,
                None,
                "unavailable-no-offset-marker-at-threshold",
                contact["start_ns"],
                gate_role="report-only",
                allow_empty=modeled_fast_end == coast_end,
            ),
            "fixed-400ms": _window(
                "release-to-400ms",
                coast["start_ns"] if coast is not None else contact["end_ns"],
                min(
                    coast_end,
                    (coast["start_ns"] if coast is not None else contact["end_ns"])
                    + FIXED_COAST_CROSSCHECK_NS,
                ),
                frames,
                events,
                None,
                "unavailable-no-offset-marker-at-400ms",
                contact["start_ns"],
                gate_role="report-only",
            ),
            "moving": _window(
                "drag-begin-to-settle",
                contact["start_ns"],
                coast_end,
                frames,
                events,
                contact["travel"] + (coast["travel"] if coast is not None else 0),
                "contact-plus-coast",
                contact["start_ns"],
                gate_role="report-only",
            ),
        }
        if pre_ready_warmup:
            for name in ("contact", "fast-coast"):
                window = windows[name]
                window["eligible"] = True
                window["measurement_status"] = "excluded-warm-up"
                window["issues"] = []
                window["_intervals_ns"] = []
                window["hitches"] = []
                window["over_budget_count"] = 0
                window["interval_count"] = 0
                window["p95_ns"] = None
                window["p99_ns"] = None
                window["max_ns"] = None
                window["sample_p99_within_budget"] = None
        if swap_evidence_status == "available":
            windows["contact_raw"] = raw_contact
            if pre_ready_warmup:
                windows["contact_raw"]["eligible"] = True
                windows["contact_raw"]["measurement_status"] = "excluded-warm-up"
                windows["contact_raw"]["issues"] = []
                windows["contact_raw"]["_intervals_ns"] = []
                windows["contact_raw"]["hitches"] = []
                windows["contact_raw"]["over_budget_count"] = 0
                windows["contact_raw"]["interval_count"] = 0
                windows["contact_raw"]["p95_ns"] = None
                windows["contact_raw"]["p99_ns"] = None
                windows["contact_raw"]["max_ns"] = None
                windows["contact_raw"]["sample_p99_within_budget"] = None
        if gesture_issues:
            for window in windows.values():
                window["eligible"] = False
                window["issues"] = sorted(set(window["issues"] + gesture_issues))
                if window["gated"]:
                    window["measurement_status"] = "inconclusive"
        gesture_report = {
            "index": gesture["index"],
            "direction": gesture["direction"],
            "windows": windows,
            "boundary": {
                "time_ns": boundary_ns,
                "source": boundary_source,
            },
            "issues": gesture_issues,
        }
        if pre_ready_warmup:
            gesture_report["exclusion"] = "pre-ready-zero-travel-warmup"
        gesture_report["static_press_excluded"] = bool(static_press_intervals)
        gesture_report["stationary_hold_excluded"] = bool(
            stationary_hold_intervals
        )
        gesture_report["masked_late_app_frames"] = masked_late_app_offsets
        if swap_evidence_status == "available":
            gesture_report["ramp_excluded"] = bool(excluded_ramp_intervals)
            gesture_report["ramp_motion_lost"] = bool(ramp_motion_lost_intervals)
        if gesture["index"] in move_starts:
            gesture_report["move_start"] = {
                "time_ns": move_starts[gesture["index"]],
                "source": move_start_evidence,
            }
        if coast is None:
            gesture_report["coast_status"] = "no-coast"
        if coast is not None and (hold := holds.get(coast["index"])):
            gesture_report["drag_rate_hold"] = {
                **hold,
                "reason_label": DRAG_RATE_HOLD_REASONS[hold["reason"]],
            }
        if supports_driver_markers:
            attributed_range_primes = [
                {
                    **prime,
                    "contact_offset_ms": round(
                        (prime["time_ns"] - contact["start_ns"]) / 1_000_000,
                        3,
                    ),
                }
                for prime in range_primes
                if gesture["index"] == 1
            ]
            attributed_resets = [
                {
                    **reset,
                    "contact_offset_ms": round(
                        (reset["time_ns"] - contact["start_ns"]) / 1_000_000,
                        3,
                    ),
                }
                for reset in resets
                if reset["gesture_index"] == gesture["index"]
            ]
            attributed_timeouts = [
                {
                    **timeout,
                    "contact_offset_ms": round(
                        (timeout["time_ns"] - contact["start_ns"]) / 1_000_000,
                        3,
                    ),
                }
                for timeout in reset_wait_timeouts
                if timeout["gesture_index"] == gesture["index"]
            ]
            gesture_report.update({
                "driver_range_primes": attributed_range_primes,
                "driver_resets": attributed_resets,
                "driver_reset_wait_timeouts": attributed_timeouts,
                "driver_markers": sorted(
                    [
                        {"kind": "PerfRangePrimed", **marker}
                        for marker in attributed_range_primes
                    ] + [
                        {"kind": "PerfDriverReset", **marker}
                        for marker in attributed_resets
                    ] + [
                        {"kind": "PerfDriverResetWaitTimeout", **marker}
                        for marker in attributed_timeouts
                    ],
                    key=lambda marker: marker["time_ns"],
                ),
            })
        scored.append(gesture_report)

    for index, earlier in enumerate(scored[:-1]):
        coast = paired_coasts[index]
        if coast is not None and coast["end_ns"] > contacts[index + 1]["start_ns"]:
            earlier["issues"] = sorted(set(earlier["issues"] + ["coast-overlaps-next-contact"]))
    run_end = max(
        contact["end_ns"]
        if coast is None
        else coast["end_ns"]
        for contact, coast in zip(contacts, paired_coasts)
    )
    if frames[0]["presented_ns"] > contacts[0]["start_ns"] or frames[-1]["presented_ns"] < run_end:
        issues.append("trace-does-not-cover-all-gestures")
    if issues:
        for gesture in scored:
            gesture["issues"] = sorted(set(gesture["issues"] + issues))
            for window in gesture["windows"].values():
                window["eligible"] = False
                window["issues"] = sorted(set(window["issues"] + issues))

    pooled = {
        "contact": _pooled_window(
            "contact",
            [(gesture["index"], gesture["windows"]["contact"]) for gesture in scored],
        ),
        "fast-coast": _pooled_window(
            "fast-coast",
            [(gesture["index"], gesture["windows"]["fast-coast"]) for gesture in scored],
            minimum_intervals=1,
            empty_is_not_applicable=True,
        ),
        "post-boundary": _pooled_window(
            "post-boundary",
            [(gesture["index"], gesture["windows"]["post-boundary"]) for gesture in scored],
            report_only=True,
        ),
        "tail": _pooled_window(
            "tail",
            [(gesture["index"], gesture["windows"]["tail"]) for gesture in scored],
            report_only=True,
        ),
    }
    if swap_evidence_status == "available":
        pooled["contact_raw"] = _pooled_window(
            "contact-raw",
            [(gesture["index"], gesture["windows"]["contact_raw"]) for gesture in scored],
            report_only=True,
        )
        ramp_rows = [
            {
                "gesture": gesture["index"],
                "interval_ms": round(
                    (right - left) / 1_000_000,
                    3,
                ),
            }
            for gesture in scored
            if gesture["ramp_excluded"]
            for left, right in _touch_down_ramp_intervals(
                contacts[gesture["index"] - 1],
                swap_rows,
                frames,
                move_starts.get(gesture["index"]),
                signpost_spans,
                move_start_is_fallback=move_start_evidence == "fallback",
            )
            if slow_interval_classifications.get((left, right))
            not in {"app-late", "hole"}
        ]
        pooled["touch_down_ramp"] = {
            "count": len(ramp_rows),
            "interval_ms": [row["interval_ms"] for row in ramp_rows],
            "gestures": [row["gesture"] for row in ramp_rows],
            "availability": "available",
            "motion_lost_count": sum(
                gesture.get("ramp_motion_lost", False) for gesture in scored
            ),
        }
        static_press_rows = [
            {
                "gesture": gesture["index"],
                "interval_ms": round(
                    (right - left) / 1_000_000,
                    3,
                ),
            }
            for gesture in scored
            if gesture.get("static_press_excluded")
            for left, right in _static_press_intervals(
                contacts[gesture["index"] - 1],
                move_starts.get(gesture["index"]),
                swap_rows,
                frames,
                signpost_spans,
                slow_interval_classifications,
                move_start_is_fallback=move_start_evidence == "fallback",
                drag_offsets=drag_offsets,
            )
        ]
        pooled["static_press"] = {
            "count": len(static_press_rows),
            "interval_ms": [
                row["interval_ms"] for row in static_press_rows
            ],
            "gestures": [
                row["gesture"] for row in static_press_rows
            ],
            "availability": (
                "available"
                if move_start_evidence != "unavailable"
                and signpost_evidence_status == "available"
                else "unavailable"
            ),
        }
    else:
        pooled["static_press"] = {
            "count": 0,
            "interval_ms": [],
            "gestures": [],
            "availability": "unavailable",
        }
    pooled["stationary_hold"] = {
        "count": len(stationary_hold_rows),
        "slow": sum(row["slow"] for row in stationary_hold_rows),
        "gestures": sorted({
            row["gesture"] for row in stationary_hold_rows
        }),
    }
    pooled["masked_late_app_frames"] = {
        "count": sum(
            len(row["offsets_ms"]) for row in masked_late_app_rows
        ),
        "gestures": masked_late_app_rows,
    }
    if (
        issues
        or any(gesture["issues"] for gesture in scored)
        or any(
            pooled[name]["measurement_status"] == "inconclusive"
            for name in ("contact", "fast-coast")
        )
    ):
        status = "inconclusive"
    elif any(
        pooled[name]["measurement_status"] == "miss"
        for name in ("contact", "fast-coast")
    ):
        status = "miss"
    elif any(
        pooled[name]["measurement_status"] == "descriptive"
        for name in ("contact", "fast-coast")
    ):
        status = "descriptive"
    else:
        status = "pass"

    for gesture in scored:
        for window in gesture["windows"].values():
            window.pop("_intervals_ns", None)
    scroll_depth = 0
    max_scroll_depth = 0
    for contact, coast in zip(contacts, paired_coasts):
        scroll_depth += contact["travel"] + (coast["travel"] if coast is not None else 0)
        max_scroll_depth = max(max_scroll_depth, scroll_depth)
    run_events = [
        event for event in events
        if contacts[0]["start_ns"] <= event["time_ns"] <= run_end
    ]
    assumptions = [
        "frame presentation time is Frame Lifetimes start plus duration",
        "contact and coast endpoints come only from UUID-attributed shared signposts",
        "fast-coast uses ln(300 / abs(v0)) / ln(rate_per_ms), clamped to native settle and coast boundary",
        "post-boundary is report-only and spans the boundary to the modeled fast-coast cutoff",
        "v2 captures lack boundary signposts and may use the Scroll_Deceleration sy proxy",
        "partial-coast travel is unknown because no intermediate offset marker is emitted",
        "per-gesture contact and fast-coast rows are descriptive; pooled runs are gated",
        "pooled contact qualifies at 300 intervals; pooled fast-coast gates any sample",
        "tail, fixed-400ms and moving are report-only",
    ]
    result = {
        "status": status,
        "page": page,
        "page_code": page_code,
        "gesture_count": len(gestures),
        "max_scroll_depth_pt": max_scroll_depth,
        "continuation_batches_loaded": sum(
            event["kind"] == "batch-append" for event in run_events
        ),
        "boundary_evidence": {
            "signposts_supported": supports_boundaries,
            "signpost_count": len(boundaries),
            "legacy_proxy_status": proxy_status,
            "legacy_proxy_count": len(legacy_proxies),
            "missing_count": sum(
                gesture["boundary"]["source"] == "missing" for gesture in scored
            ),
        },
        "limits": {
            "presentation_budget_ns": PRESENTATION_BUDGET_NS,
            "preferred_contact_intervals": PREFERRED_CONTACT_INTERVALS,
            "fast_coast_threshold_pt_s": FAST_COAST_THRESHOLD_PT_S,
            "fixed_coast_crosscheck_ns": FIXED_COAST_CROSSCHECK_NS,
            "maximum_boundary_match_ns": MAX_BOUNDARY_MATCH_NS,
            "maximum_frame_free_ns": MAX_FRAME_FREE_NS,
            "percentile_method": "nearest-rank",
            "pooled_minimum_contact_intervals": PREFERRED_CONTACT_INTERVALS,
        },
        "pooled": pooled,
        "gestures": scored,
        "issues": sorted(set(issues)),
        "slow_interval_evidence": {
            "display_swap": swap_evidence_status,
            "commit_signposts": signpost_evidence_status,
            "move_start": move_start_evidence,
            "scroll_dragging_offsets": (
                "available" if drag_offsets else "unavailable"
            ),
        },
        "assumptions": assumptions,
    }
    if supports_driver_markers:
        result.update({
            "driver_reset_count": len(resets),
            "driver_reset_wait_timeout_count": len(reset_wait_timeouts),
            "driver_range_prime_count": len(range_primes),
            "excluded_warmup_count": sum(
                gesture.get("exclusion") == "pre-ready-zero-travel-warmup"
                for gesture in scored
            ),
            "excluded_warmup_gestures": [
                gesture["index"] for gesture in scored
                if gesture.get("exclusion") == "pre-ready-zero-travel-warmup"
            ],
        })
        assumptions.append(
            "driver range priming and scroll resets are report-only numeric diagnostics",
        )
        assumptions.append(
            "one leading incomplete zero-travel contact immediately after a no-op "
            "driver reset is a counted pre-readiness warm-up; pooled n >= 300 remains strict",
        )
    if holds:
        assumptions.append(
            "native drag-rate hold duration and reason are report-only diagnostics",
        )
    if any(coast is None for coast in paired_coasts):
        assumptions.append(
            "contacts without a native coast are valid no-coast samples; contact is graded and fast-coast is empty",
        )
    if swap_evidence_status == "available":
        result["slow_interval_evidence"]["touch_down_ramp"] = "available"
    static_press_available = (
        swap_evidence_status == "available"
        and signpost_evidence_status == "available"
        and move_start_evidence != "unavailable"
    )
    result["slow_interval_evidence"]["static_press"] = (
        "available" if static_press_available else "unavailable"
    )
    stationary_hold_available = (
        signpost_evidence_status == "available"
        and move_start_evidence == "signpost"
        and bool(drag_offsets)
        and all(gesture["index"] in touch_begans for gesture in gestures)
    )
    result["slow_interval_evidence"]["stationary_hold"] = (
        "available" if stationary_hold_available else "unavailable"
    )
    if move_start_evidence == "fallback":
        result["slow_interval_evidence"]["move_start_fallback_rule"] = (
            "PerfTouchGestureBegan + press_duration + dwell_duration"
        )
        assumptions.append(
            "legacy move-start evidence uses gesture-began plus press_duration plus dwell_duration "
            "resolved to the first main update at or after the inferred time minus 1 ms",
        )
    if move_start_evidence == "signpost":
        assumptions.append(
            "move-start evidence comes from the first PerfTouchMoveStarted event per gesture",
        )
    assumptions.append(
        "Scroll_Dragging offsets are checked when target-attributed telemetry is available"
        if drag_offsets
        else "Scroll_Dragging offsets are unavailable; the optional content-count cross-check is skipped"
    )
    assumptions.append(
        "stationary-hold uses Stalls-inclusive main UpdateSequence spans, "
        "requires signpost move-start and offsets evidence, and is skipped when M cannot be resolved"
    )
    assumptions.append(
        "masked_late_app_frames is a report-only diagnostic; it counts no scored presentation gap"
    )
    conditions_path = directory / "perf-conditions.json"
    if conditions_path.is_file():
        conditions = _read_json(directory, "perf-conditions.json")
        if (
            not isinstance(conditions, list)
            or len(conditions) != len(gestures)
            or any(
                not isinstance(value, dict)
                or type(value.get("thermal")) is not int
                or type(value.get("low_power")) is not bool
                for value in conditions
            )
        ):
            raise EvidenceError("invalid-perf-conditions")
        recorded_rates = [
            value.get("maximum_frames_per_second") for value in conditions
        ]
        if any(rate is not None for rate in recorded_rates):
            if any(type(rate) is not int or rate < 0 for rate in recorded_rates):
                raise EvidenceError("invalid-perf-conditions")
            cadence_target_hz = min(recorded_rates)
            result["cadence_target_hz"] = cadence_target_hz
            if cadence_target_hz < 120:
                result["status"] = "inconclusive"
                result["issues"].append("display-not-promotion")
    return result


def _native_report_page(page: str | None) -> str:
    """Resolve a capture page key to the shared scorer route name."""
    native_page = (
        page.partition(":")[0] if isinstance(page, str) else ""
    )
    if native_page == "search":
        native_page = "global-search"
    if native_page not in PAGES:
        raise EvidenceError("invalid-terminal-page")
    return native_page


def driver_terminal_score(page: str | None, outcome: dict) -> dict:
    """Return an explicit driver-failure or not-applicable score."""
    native_page = _native_report_page(page)
    if not isinstance(outcome, dict):
        raise EvidenceError("invalid-driver-terminal")
    kind = outcome.get("kind")
    if kind == "driver-failed":
        message = outcome.get("message")
        if message is not None and (
            not isinstance(message, str)
            or len(message) > 512
            or "\n" in message
        ):
            raise EvidenceError("invalid-driver-failure")
        issue = "driver-failed" + (f": {message}" if message else "")
        return {
            "status": "inconclusive",
            "page": native_page,
            "page_code": PAGES.index(native_page) + 1,
            "gesture_count": 0,
            "driver_failure": "failed",
            **({"driver_error": message} if message else {}),
            "gestures": [],
            "pooled": {},
            "issues": [issue],
            "slow_interval_evidence": {
                "display_swap": "not-applicable",
                "commit_signposts": "not-applicable",
                "move_start": "not-applicable",
            },
            "assumptions": [
                "the in-app driver failed before a complete measurement plan",
                "a driver failure takes precedence over an unmatched transition interval",
            ],
        }
    not_applicable = {
        (
            "sheet-fits-no-scroll-range",
            "measure-at-ax3-and-gate-transitions-at-default-size",
        ): (
            "the populated topmost sheet remained laid out with no vertical range",
            "this result does not invent an AX3 capture path or alter cadence gates",
        ),
        (
            "deep-flicks-range-insufficient",
            "use-sized-scroll-plan-or-transition-workload",
        ): (
            "the finite scroll range cannot contain the modeled deep-flick contact and coast",
            "a short-range scroll plan or transition workload is required; no drag was injected",
        ),
    }
    terminal_key = (outcome.get("reason"), outcome.get("guidance"))
    if (
        kind != "not-applicable"
        or terminal_key not in not_applicable
        or not _integer(outcome.get("page"))
        or outcome["page"] != PAGES.index(native_page) + 1
    ):
        raise EvidenceError("invalid-driver-not-applicable")
    assumptions = not_applicable[terminal_key]
    return {
        "status": "not-applicable",
        "page": native_page,
        "page_code": PAGES.index(native_page) + 1,
        "gesture_count": 0,
        "gestures": [],
        "pooled": {},
        "issues": [terminal_key[0]],
        "guidance": terminal_key[1],
        "slow_interval_evidence": {
            "display_swap": "not-applicable",
            "commit_signposts": "not-applicable",
            "move_start": "not-applicable",
        },
        "assumptions": list(assumptions),
    }


def readiness_timeout_score(page: str | None, failure: dict) -> dict:
    """Return a named inconclusive result for a bounded driver-readiness failure."""
    native_page = _native_report_page(page)
    if (
        not isinstance(failure, dict)
        or failure.get("kind") != "readiness-timeout"
        or failure.get("stage") not in {
            "presentation", "target", "topmost", "layout",
            "content", "range", "stable",
        }
        or not _integer(failure.get("waited_ms"))
        or failure["waited_ms"] < 0
        or not _integer(failure.get("page"))
        or failure["page"] < 1
        or failure["page"] > len(PAGES)
    ):
        raise EvidenceError("invalid-readiness-timeout")
    return {
        "status": "inconclusive",
        "page": native_page,
        "page_code": PAGES.index(native_page) + 1,
        "gesture_count": 0,
        "driver_failure": "readiness-timeout",
        "readiness": {
            "stage": failure["stage"],
            "waited_ms": failure["waited_ms"],
            "marker_page_code": failure["page"],
        },
        "gestures": [],
        "pooled": {},
        "issues": [f"driver-readiness-timeout:{failure['stage']}"],
        "slow_interval_evidence": {
            "display_swap": "not-applicable",
            "commit_signposts": "not-applicable",
            "move_start": "not-applicable",
        },
        "assumptions": [
            "readiness timeouts stop before touch injection and do not grade frame intervals",
        ],
    }


def _score_transitions(directory: Path, page: str) -> dict:
    """Grade sheet/control transitions against target-scoped frame lifetime intervals."""
    document = _read_json(directory, "page-markers.json")
    expected = {"version", "contacts", "coasts", "transitions"}
    if (
        not isinstance(document, dict)
        or set(document) != expected
        or document.get("version") != 5
        or document.get("contacts") != []
        or document.get("coasts") != []
        or not isinstance(document.get("transitions"), list)
        or not document["transitions"]
    ):
        raise EvidenceError("invalid-transition-markers")
    transitions = document["transitions"]
    for index, transition in enumerate(transitions, 1):
        if (
            not isinstance(transition, dict)
            or set(transition) != {"index", "start_ns", "end_ns"}
            or transition.get("index") != index
            or not _integer(transition.get("start_ns"))
            or not _integer(transition.get("end_ns"))
            or transition["start_ns"] < 0
            or transition["start_ns"] >= transition["end_ns"]
            or (index > 1 and transitions[index - 2]["end_ns"] > transition["start_ns"])
        ):
            raise EvidenceError("invalid-transition-markers")

    frames = _frames(directory)
    events = _events(directory)
    signpost_evidence = _optional_signpost_evidence(directory)[3]
    windows = [
        _window(
            f"transition-{transition['index']}",
            transition["start_ns"],
            transition["end_ns"],
            frames,
            events,
            0,
            "not-applicable",
            transition["start_ns"],
            gate_role="transition",
        )
        for transition in transitions
    ]
    pooled = _pooled_window(
        "transition",
        [(index, window) for index, window in enumerate(windows, 1)],
        minimum_intervals=300,
    )
    first_frames = []
    for transition in transitions:
        first = next(
            (
                frame
                for frame in frames
                if transition["start_ns"] <= frame["presented_ns"] <= transition["end_ns"]
            ),
            None,
        )
        latency_ns = (
            first["presented_ns"] - transition["start_ns"]
            if first is not None
            else None
        )
        first_frames.append({
            "index": transition["index"],
            "latency_ns": latency_ns,
            "within_two_frames": latency_ns is not None
                and latency_ns <= 2 * PRESENTATION_BUDGET_NS,
        })
    conditions_path = directory / "perf-conditions.json"
    if conditions_path.is_file():
        conditions = _read_json(directory, "perf-conditions.json")
        if (
            not isinstance(conditions, list)
            or len(conditions) != len(transitions)
            or any(
                not isinstance(value, dict)
                or type(value.get("maximum_frames_per_second")) is not int
                or value["maximum_frames_per_second"] < 0
                for value in conditions
            )
        ):
            raise EvidenceError("invalid-perf-conditions")
        cadence_target_hz = min(
            value["maximum_frames_per_second"] for value in conditions
        )
    else:
        cadence_target_hz = None

    issues = [
        issue
        for window in windows
        for issue in window["issues"]
    ]
    if cadence_target_hz is not None and cadence_target_hz < 120:
        status = "inconclusive"
        issues.append("display-not-promotion")
        pooled["measurement_status"] = "not-applicable"
        pooled["gated"] = False
    else:
        status = pooled["measurement_status"]
        if status not in {"pass", "miss", "inconclusive"}:
            status = "inconclusive"
    if cadence_target_hz is None:
        issues.append("display-rate-unrecorded")
    for window in windows:
        window.pop("_intervals_ns", None)
    return {
        "status": status,
        "gestures": [],
        "surface": page,
        "transitions": windows,
        "pooled": {"transition": pooled},
        "transition": pooled,
        "action_latency": first_frames,
        "cadence_target_hz": cadence_target_hz,
        "issues": sorted(set(issues)),
        "slow_interval_evidence": {
            "display_swap": "unavailable",
            "commit_signposts": signpost_evidence,
            "move_start": "not-applicable",
        },
        "assumptions": [
            "transition windows are action through completion plus one display frame",
            "action latency is report-only; transition cadence gates pooled frame intervals",
        ],
    }


def _no_drag_score(page: str, page_code: int, gesture_count: int, indices: list[int]) -> dict:
    """Report gesture receipts that produced no measured native drag."""
    unique = sorted(set(indices))
    return {
        "status": "inconclusive",
        "page": page,
        "page_code": page_code,
        "gesture_count": gesture_count,
        "gestures": [],
        "pooled": {},
        "issues": [
            f"gesture-produced-no-drag:{index}"
            for index in unique
        ],
        "missing_contact_gestures": unique,
        "slow_interval_evidence": {
            "display_swap": "not-applicable",
            "commit_signposts": "available",
            "move_start": "not-applicable",
        },
        "assumptions": [
            "a receipt gesture without a shared-page drag cannot be graded",
            "missing gesture contacts are attributed by signpost time, never by list index",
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
    return {
        "pass": 0,
        "miss": 1,
        "descriptive": 2,
        "inconclusive": 2,
        "not-applicable": 2,
    }[report["status"]]


if __name__ == "__main__":
    raise SystemExit(main())
