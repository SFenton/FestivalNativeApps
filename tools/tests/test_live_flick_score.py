"""Synthetic, device-free scoring tests for variable-length native flicks."""

from __future__ import annotations

import hashlib
import json
import math
import tempfile
import unittest
from pathlib import Path

from tools.apple_perf import frame_presentations, read_trace_table
from tools.live_suggestions_capture import save_flick_markdown
from tools.live_flick_score import (
    PRESENTATION_BUDGET_NS,
    VSYNC_120_NS,
    _graded_static_press_intervals,
    _graded_touch_down_ramp_intervals,
    _optional_signpost_evidence,
    _static_press_intervals,
    _touch_down_ramp_intervals,
    _touch_down_ramp_motion_lost_intervals,
    _update_owning_frame,
    score,
)


SIGNPOST_COLUMNS = (
    "event-time",
    "thread",
    "process",
    "event-type",
    "scope",
    "identifier",
    "signpost-name",
    "format",
    "backtrace",
    "subsystem",
    "category",
    "message",
    "location",
)


def table(columns, rows):
    """Build one simplified Instruments XML table."""
    schema = "".join(f"<col><mnemonic>{column}</mnemonic></col>" for column in columns)
    body = ""
    for row in rows:
        body += "<row>" + "".join(
            f"<value>{value}</value>" if value is not None else "<sentinel/>"
            for value in row
        ) + "</row>"
    return f'<trace-query-result><node><schema>{schema}</schema>{body}</node></trace-query-result>'


def signpost_span(started, ended, name, identifier, *, category="Display"):
    """Build one paired main-thread signpost interval."""
    return [
        (
            started,
            "Main Thread 0x1",
            "FestivalMobile",
            "Begin",
            "Interval",
            identifier,
            name,
            None,
            None,
            "com.apple.quartzcore",
            category,
            None,
            None,
        ),
        (
            ended,
            "Main Thread 0x1",
            "FestivalMobile",
            "End",
            "Interval",
            identifier,
            name,
            None,
            None,
            "com.apple.quartzcore",
            category,
            None,
            None,
        ),
    ]


def write_move_start_evidence(directory: Path, first_move_started_ns: int) -> None:
    """Upgrade a synthetic receipt with exact first-move timestamps."""
    path = directory / "gestures.json"
    receipt = json.loads(path.read_text())
    receipt["version"] = 3
    for gesture in receipt["gestures"]:
        gesture["move_started_ns"] = (
            first_move_started_ns
            if gesture["index"] == 1
            else gesture["start_mach"] + 11_000_000
        )
        gesture["move_start_source"] = "signpost"
    path.write_text(json.dumps(receipt))


def add_presentations(rows, swap_id, start, intervals):
    """Append one bounded presentation sequence and return the next swap ID."""
    presented = start
    for interval in [*intervals, None]:
        rows.append((presented - 1, 1, swap_id, 1, 0, None))
        swap_id += 1
        if interval is not None:
            presented += interval
    return swap_id


def first_slow_contact_interval(directory: Path):
    """Return the frames surrounding the first slow contact interval."""
    lifetime_rows = read_trace_table(
        directory.joinpath("coreanimation-lifetime-interval.xml").read_text()
    )
    frames = frame_presentations(lifetime_rows)
    markers = json.loads(directory.joinpath("page-markers.json").read_text())
    contact = markers["contacts"][0]
    selected = [
        frame for frame in frames
        if contact["start_ns"] <= frame["presented_ns"] < contact["end_ns"]
    ]
    for previous, earlier, later in (
        (selected[index - 1] if index else None, selected[index], selected[index + 1])
        for index in range(len(selected) - 1)
    ):
        if (
            later["presented_ns"] - earlier["presented_ns"]
            > PRESENTATION_BUDGET_NS
        ):
            if previous is None:
                raise AssertionError("expected a frame before the slow interval")
            return contact, previous, earlier, later
    raise AssertionError("expected a classified contact interval")


def touch_down_ramp_fixture(*, pre_touch_at_120=False, second_slow=False,
                           with_pre_arm=False):
    """Build direct frame/swap evidence for the strict contact-ramp policy."""
    start = 1_000_000_000
    contact = {"start_ns": start, "end_ns": start + 100_000_000}
    offsets = (
        [-106_666_666, -98_333_333, -90_000_000]
        if pre_touch_at_120
        else [-90_000_000, -70_000_000, -50_000_000]
    )
    if with_pre_arm:
        offsets.append(-20_000_000)
    if second_slow:
        offsets.extend([1_000_000, 9_333_333, 26_000_000])
    else:
        offsets.extend([1_000_000, 17_667_667, 26_001_000])
    frames = [
        {"swap_id": index, "presented_ns": start + offset}
        for index, offset in enumerate(offsets, 1)
    ]
    swaps = []
    for index, frame in enumerate(frames, 1):
        desired = frame["presented_ns"]
        if index <= 3 and pre_touch_at_120:
            desired = start - 90_000_000 + (index - 1) * VSYNC_120_NS
        if frame["presented_ns"] > start:
            generation = (
                start - 10_000_000
                if frame is frames[-3]
                else start + 2_000_000 + (index - 5) * VSYNC_120_NS
            )
        else:
            generation = frame["presented_ns"] - 16_000_000
        swaps.append({
            "swap-id": str(frame["swap_id"]),
            "timestamp": str(frame["presented_ns"]),
            "generation-time": str(generation),
            "display-name": "Built-In Display",
            "desired-presentation-time": str(desired),
            "min-quanta": "2",
        })
    return contact, swaps, frames


def static_press_fixture(*, missing_slots=1, ending_latency_ns=25_000_000,
                         empty_update_after_move=False,
                         move_inside_dispatch=False):
    """Build resolved no-damage UpdateSequence and lifetime evidence."""
    start = 1_000_000_000
    contact = {"start_ns": start, "end_ns": start + 100_000_000}
    interval_ns = (missing_slots + 1) * VSYNC_120_NS
    left_presented = start + 30_000_000
    right_presented = left_presented + interval_ns
    presentations = [
        left_presented - 2 * VSYNC_120_NS,
        left_presented - VSYNC_120_NS,
        left_presented,
        right_presented,
        right_presented + VSYNC_120_NS,
        right_presented + 2 * VSYNC_120_NS,
    ]
    frames = [
        {
            "swap_id": index,
            "presented_ns": presented,
            "hitch_ms": 0,
        }
        for index, presented in enumerate(presentations, 1)
    ]
    right_generation = right_presented - ending_latency_ns
    dispatch_start = right_presented - 26_000_000
    right_lifetime_start = dispatch_start + 1_000_000
    swaps = []
    for frame in frames:
        generation = (
            dispatch_start + 9_000_000
            if frame["swap_id"] == 4
            else frame["presented_ns"] - 25_000_000
        )
        swaps.append({
            "swap-id": str(frame["swap_id"]),
            "timestamp": str(frame["presented_ns"]),
            "generation-time": str(generation),
            "display-name": "Built-In Display",
            "desired-presentation-time": str(frame["presented_ns"]),
            "min-quanta": "2",
        })
        lifetime_start = (
            right_lifetime_start
            if frame["swap_id"] == 4
            else frame["presented_ns"] - 25_000_000
        )
        frame["lifetime_start_ns"] = lifetime_start
        frame["render_start_ns"] = lifetime_start + 8_000_000

    empty_updates = []
    for slot in range(missing_slots):
        update_start = (
            left_presented
            + (slot + 1) * VSYNC_120_NS
            - 25_500_000
        )
        empty_updates.append({
            "name": "UpdateSequence",
            "start_ns": update_start,
            "end_ns": update_start + 2_000_000,
            "duration_ns": 2_000_000,
            "main": True,
        })
    move_started = dispatch_start + 300_000
    if empty_update_after_move:
        move_started = empty_updates[0]["start_ns"] + 300_000
    elif not move_inside_dispatch:
        move_started = dispatch_start + 300_000
    spans = [
        *empty_updates,
        {
            "name": "UpdateSequence",
            "start_ns": dispatch_start,
            "end_ns": dispatch_start + 2_000_000,
            "duration_ns": (
                2_000_000
            ),
            "main": True,
        },
        {
            "name": "UpdateSequence",
            "start_ns": dispatch_start + 8_000_000,
            "end_ns": dispatch_start + 10_000_000,
            "duration_ns": 2_000_000,
            "main": True,
        },
    ]
    return (
        contact,
        move_started,
        swaps,
        frames,
        spans,
        {(left_presented, right_presented): "unknown"},
    )


def touch_down_ramp_dispatch_evidence(
    contact, swaps, frames, *, motion_lost=False
):
    """Build UpdateSequence evidence for the first contact interval."""
    start = contact["start_ns"]
    earlier_frame, right_frame = next(
        (earlier, later)
        for earlier, later in zip(frames, frames[1:])
        if start <= earlier["presented_ns"]
        and later["presented_ns"] - earlier["presented_ns"]
        > PRESENTATION_BUDGET_NS
    )
    right = next(
        row for row in swaps if row["swap-id"] == str(right_frame["swap_id"])
    )
    left = next(
        row for row in swaps if row["swap-id"] == str(earlier_frame["swap_id"])
    )
    earlier_lifetime_start = int(left["generation-time"])
    earlier_frame["lifetime_start_ns"] = earlier_lifetime_start
    earlier_frame["render_start_ns"] = earlier_lifetime_start + 8_000_000
    if motion_lost:
        right["generation-time"] = str(start + 10_000_000)
        dispatch_start = start + 1_000_000
        dispatch_end = start + 3_000_000
        spans = [
            {
                "name": "UpdateSequence",
                "start_ns": dispatch_start,
                "end_ns": dispatch_end,
                "duration_ns": dispatch_end - dispatch_start,
                "main": True,
            },
            {
                "name": "UpdateSequence",
                "start_ns": start + 9_000_000,
                "end_ns": start + 11_000_000,
                "duration_ns": 2_000_000,
                "main": True,
            },
        ]
    else:
        first_motion_generation = min(
            int(row["generation-time"])
            for row in swaps
            if int(row["generation-time"]) >= start
        )
        dispatch_frame = next(
            frame for frame in frames
            if any(
                row["swap-id"] == str(frame["swap_id"])
                and int(row["generation-time"]) == first_motion_generation
                for row in swaps
            )
        )
        dispatch_start = first_motion_generation - 1_000_000
        dispatch_end = first_motion_generation + 1_000_000
        spans = [{
            "name": "UpdateSequence",
            "start_ns": dispatch_start,
            "end_ns": dispatch_end,
            "duration_ns": dispatch_end - dispatch_start,
            "main": True,
        }]
    spans.insert(0, {
        "name": "UpdateSequence",
        "start_ns": start - 50_000_000,
        "end_ns": start - 48_000_000,
        "duration_ns": 2_000_000,
        "main": True,
    })
    lifetime_frame = dispatch_frame if not motion_lost else None
    if lifetime_frame is not None:
        lifetime_frame["lifetime_start_ns"] = dispatch_start + 1_000_000
        lifetime_frame["render_start_ns"] = (
            lifetime_frame["lifetime_start_ns"] + 8_000_000
        )
    else:
        right_frame["lifetime_start_ns"] = start + 10_000_000
        right_frame["render_start_ns"] = start + 18_000_000
    return dispatch_start + 300_000, spans


def write_capture(
    directory: Path,
    *,
    late=False,
    contact_late=False,
    tail_late=False,
    short_contact=False,
    gesture_count=2,
    contact_hitch_count=None,
    contact_hitch_interval_ns=None,
    boundary_at=None,
    boundary_signposts=False,
    resets=None,
    reset_wait_timeouts=None,
    native_hold=False,
    contact_hitch_position=10,
    range_prime=False,
) -> None:
    """Write N complete contacts/coasts with exact page and event metadata."""
    directions = ["forward", "forward", "reverse", "forward"][:gesture_count]
    gestures = {
        "version": 2,
        "page": "suggestions",
        "gestures": [
            {
                "index": index,
                "direction": direction,
                "start_mach": 10_000_000_000 * index,
                "end_mach": 10_000_000_000 * index + (
                    200_000_000 if short_contact else 3_000_000_000
                ),
                "moved": True,
            }
            for index, direction in enumerate(directions, 1)
        ],
    }
    directory.joinpath("gestures.json").write_text(json.dumps(gestures))
    directory.joinpath("time-info.xml").write_text(table(
        ("mabs-epoch", "timebase-info", "update-time"),
        (("0", "1/1", "0"),),
    ))

    contacts = []
    coasts = []
    events = []
    lifetime_rows = [(1_000_000_000, 1, 1, 1, 0, None)]
    swap_id = 2
    for index, gesture in enumerate(gestures["gestures"], 1):
        sign = 1 if gesture["direction"] == "forward" else -1
        contact_start = gesture["start_mach"] + 10_000_000
        contact_end = gesture["end_mach"] - 10_000_000
        coast_start = contact_end
        coast_end = coast_start + 320 * PRESENTATION_BUDGET_NS
        contact_gaps = [PRESENTATION_BUDGET_NS] * (21 if short_contact else 355)
        coast_gaps = [PRESENTATION_BUDGET_NS] * 319
        if contact_late and index == 1:
            for position in range(10, 20):
                contact_gaps[position] += 1
        elif contact_hitch_count and index == 1:
            for position in range(
                contact_hitch_position,
                contact_hitch_position + contact_hitch_count,
            ):
                contact_gaps[position] = (
                    contact_hitch_interval_ns
                    if contact_hitch_interval_ns is not None
                    else contact_gaps[position] + 1
                )
        if late and index == 1:
            for position in range(10, 20):
                coast_gaps[position] += 1
        if tail_late and index == 1:
            for position in range(200, 204):
                coast_gaps[position] += 1
        swap_id = add_presentations(
            lifetime_rows, swap_id, contact_start + 1_000_000, contact_gaps
        )
        swap_id = add_presentations(
            lifetime_rows, swap_id, coast_start + 1_000_000, coast_gaps
        )
        contacts.append({
            "index": index,
            "route": 15,
            "start_ns": contact_start,
            "end_ns": contact_end,
            "completed": True,
            "travel": sign * 180,
        })
        coasts.append({
            "index": index,
            "route": 15,
            "start_ns": coast_start,
            "end_ns": coast_end,
            "completed": True,
            "direction": sign,
            "travel": sign * 720,
            "release_velocity_pt_s": sign * 1_250,
            "deceleration_rate_ppm": 998_000,
        })
        events.extend([
            {"time_ns": contact_start + 2_000_000, "kind": "publication"},
            {"time_ns": coast_start + 2_000_000, "kind": "artwork"},
            {"time_ns": coast_start + 3_000_000, "kind": "notice"},
            {"time_ns": coast_start + 4_000_000, "kind": "batch-append"},
        ])
    lifetime_rows.append((50_000_000_000, 1, swap_id, 1, 0, None))
    directory.joinpath("coreanimation-lifetime-interval.xml").write_text(table(
        ("start", "duration", "swap-id", "render-duration", "hitch-duration", "type-label"),
        lifetime_rows,
    ))
    page_markers = {
        "version": 3 if boundary_signposts else 2,
        "contacts": contacts,
        "coasts": coasts,
    }
    if boundary_signposts:
        page_markers["boundaries"] = (
            []
            if boundary_at is None
            else [{
                "coast_index": boundary_at[0],
                "time_ns": (
                    coasts[boundary_at[0] - 1]["start_ns"]
                    + boundary_at[1]
                ),
            }]
        )
    if resets or reset_wait_timeouts or native_hold or range_prime:
        page_markers["version"] = 4
        page_markers["boundaries"] = page_markers.get("boundaries", [])
        page_markers["resets"] = [
            {
                "gesture_index": gesture_index,
                "time_ns": contacts[gesture_index - 1]["start_ns"] - 5_000_000,
                "from_offset_pt": -24,
                "to_offset_pt": 0,
                "waited_ms": 302,
                "timed_out": 0,
            }
            for gesture_index in resets or ()
        ]
        page_markers["reset_wait_timeouts"] = [
            {
                "gesture_index": gesture_index,
                "time_ns": contacts[gesture_index - 1]["start_ns"] - 6_000_000,
                "waited_ms": 2_001,
            }
            for gesture_index in reset_wait_timeouts or ()
        ]
    if range_prime:
        page_markers["range_primes"] = [{
            "gesture_index": 0,
            "time_ns": contacts[0]["start_ns"] - 25_000_000,
            "before_maximum_pt": 591,
            "after_maximum_pt": 735,
        }]
    if native_hold:
        coast = coasts[0]
        page_markers["holds"] = [{
            "coast_index": 1,
            "start_ns": coast["start_ns"],
            "end_ns": coast["start_ns"] + 125_000_000,
            "reason": 3,
            "held_ms": 125,
        }]
    directory.joinpath("page-markers.json").write_text(json.dumps(page_markers))
    directory.joinpath("live-markers.json").write_text(json.dumps(
        sorted(events, key=lambda event: event["time_ns"])
    ))


def write_contact_attribution(
    directory: Path,
    classification: str,
    *,
    category: str = "Display",
):
    """Add retained swap and signpost evidence for the first slow contact interval."""
    lifetime_rows = read_trace_table(
        directory.joinpath("coreanimation-lifetime-interval.xml").read_text()
    )
    frames = frame_presentations(lifetime_rows)
    _, previous, earlier, later = first_slow_contact_interval(directory)

    desired = {frame["swap_id"]: frame["presented_ns"] for frame in frames}
    if classification == "rate-transition":
        desired[previous["swap_id"]] = (
            desired[earlier["swap_id"]] - 20_000_000
        )
    swaps = []
    for frame in frames:
        swaps.append((
            frame["swap_id"],
            frame["presented_ns"],
            frame["presented_ns"] - 16_000_000,
            0,
            "Built-In Display",
            "26",
            desired[frame["swap_id"]],
            2,
        ))
    directory.joinpath("display-surface-swap.xml").write_text(table(
        (
            "swap-id",
            "timestamp",
            "generation-time",
            "hid-time",
            "display-name",
            "framebuffer-index",
            "desired-presentation-time",
            "min-quanta",
        ),
        swaps,
    ))

    if classification not in {"hole", "app-late"}:
        return
    if classification == "hole":
        started = earlier["presented_ns"] - 17_000_000
        ended = started + 1_000_000
        signposts = [
            *signpost_span(
                started,
                ended,
                "UpdateSequence",
                "diagnostic-update",
                category=category,
            ),
            *signpost_span(
                started,
                ended,
                "Commit",
                "diagnostic-commit",
                category=category,
            ),
        ]
    else:
        started = earlier["presented_ns"] - 1_000_000
        ended = started + PRESENTATION_BUDGET_NS + 1
        signposts = signpost_span(
            started,
            ended,
            "UpdateSequence",
            "diagnostic-1",
            category=category,
        )
    directory.joinpath("os-signpost.xml").write_text(
        table(SIGNPOST_COLUMNS, signposts)
    )
    return started, ended


class LiveFlickScoreTests(unittest.TestCase):
    """Nearest-rank and variable-gesture behavior without a device."""

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.directory = Path(self.temporary.name)

    def tearDown(self):
        self.temporary.cleanup()

    def test_lone_stalls_span_classifies_app_late_without_ramp_override(self):
        write_capture(
            self.directory,
            contact_hitch_count=1,
            contact_hitch_interval_ns=2 * VSYNC_120_NS,
        )
        started, _ = write_contact_attribution(
            self.directory,
            "app-late",
            category="UpdateCycle.Stalls",
        )
        write_move_start_evidence(
            self.directory,
            started + 300_000,
        )

        report = score(self.directory)
        gesture = report["gestures"][0]
        hitch = gesture["windows"]["contact_raw"]["hitches"][0]

        self.assertEqual(hitch["classification"], "app-late")
        self.assertFalse(gesture["ramp_motion_lost"])
        self.assertEqual(
            report["pooled"]["contact_raw"]
            ["slow_interval_classification_counts"]["app-late"],
            1,
        )

    def test_matching_plain_and_stalls_signposts_are_deduplicated(self):
        rows = [
            *signpost_span(
                1_000,
                12_000,
                "UpdateSequence",
                "duplicate",
                category="Display",
            ),
            *signpost_span(
                1_000,
                12_000,
                "UpdateSequence",
                "duplicate",
                category="UpdateCycle.Stalls",
            ),
        ]
        self.directory.joinpath("os-signpost.xml").write_text(
            table(SIGNPOST_COLUMNS, rows)
        )

        spans, offsets, status = _optional_signpost_evidence(self.directory)

        self.assertEqual(status, "available")
        self.assertEqual(spans, [{
            "name": "UpdateSequence",
            "start_ns": 1_000,
            "end_ns": 12_000,
            "duration_ns": 11_000,
            "main": True,
            "stalled": False,
        }])
        self.assertEqual(offsets, [])

    def test_mid_contact_slow_interval_is_not_ramp_motion_lost(self):
        write_capture(
            self.directory,
            contact_hitch_count=1,
            contact_hitch_interval_ns=2 * VSYNC_120_NS,
            contact_hitch_position=10,
        )
        write_contact_attribution(self.directory, "unknown")
        contact, _, _, _ = first_slow_contact_interval(self.directory)
        dispatch_start = contact["start_ns"] + 1_000_000
        self.directory.joinpath("os-signpost.xml").write_text(
            table(
                SIGNPOST_COLUMNS,
                signpost_span(
                    dispatch_start,
                    dispatch_start + 1_000_000,
                    "UpdateSequence",
                    "dispatch",
                ),
            )
        )
        write_move_start_evidence(
            self.directory,
            dispatch_start + 300_000,
        )

        report = score(self.directory)
        gesture = report["gestures"][0]

        self.assertEqual(
            gesture["windows"]["contact_raw"]["hitches"][0]["classification"],
            "unknown",
        )
        self.assertFalse(gesture["ramp_motion_lost"])

    def test_at_dispatch_gap_is_ramp_motion_lost(self):
        write_capture(
            self.directory,
            contact_hitch_count=1,
            contact_hitch_interval_ns=2 * VSYNC_120_NS,
            contact_hitch_position=1,
        )
        write_contact_attribution(self.directory, "unknown")
        _, _, earlier, _ = first_slow_contact_interval(self.directory)
        dispatch_start = earlier["presented_ns"] + 1_000_000
        self.directory.joinpath("os-signpost.xml").write_text(
            table(
                SIGNPOST_COLUMNS,
                signpost_span(
                    dispatch_start,
                    dispatch_start + 1_000_000,
                    "UpdateSequence",
                    "dispatch",
                ),
            )
        )
        write_move_start_evidence(
            self.directory,
            dispatch_start + 300_000,
        )

        report = score(self.directory)
        gesture = report["gestures"][0]

        self.assertEqual(
            gesture["windows"]["contact_raw"]["hitches"][0]["classification"],
            "ramp-motion-lost",
        )
        self.assertTrue(gesture["ramp_motion_lost"])

    def test_touch_down_ramp_excludes_first_motion_interval(self):
        contact, swaps, frames = touch_down_ramp_fixture()
        move_started, spans = touch_down_ramp_dispatch_evidence(
            contact, swaps, frames
        )

        ramp = _touch_down_ramp_intervals(
            contact, swaps, frames, move_started, spans
        )

        self.assertEqual(len(ramp), 1)
        self.assertEqual(ramp[0][1], contact["start_ns"] + 17_667_667)

    def test_touch_down_ramp_does_not_exclude_120_hz_touch_down(self):
        contact, swaps, frames = touch_down_ramp_fixture(pre_touch_at_120=True)
        move_started, spans = touch_down_ramp_dispatch_evidence(
            contact, swaps, frames
        )

        self.assertEqual(
            _touch_down_ramp_intervals(
                contact, swaps, frames, move_started, spans
            ),
            [],
        )

    def test_touch_down_ramp_does_not_exclude_second_mid_motion_interval(self):
        contact, swaps, frames = touch_down_ramp_fixture(second_slow=True)
        move_started, spans = touch_down_ramp_dispatch_evidence(
            contact, swaps, frames
        )

        self.assertEqual(
            _touch_down_ramp_intervals(
                contact, swaps, frames, move_started, spans
            ),
            [],
        )

    def test_touch_down_ramp_does_not_exclude_app_late_interval(self):
        contact, swaps, frames = touch_down_ramp_fixture()
        move_started, spans = touch_down_ramp_dispatch_evidence(
            contact, swaps, frames
        )
        ramp = _touch_down_ramp_intervals(
            contact, swaps, frames, move_started, spans
        )

        self.assertEqual(
            _graded_touch_down_ramp_intervals(
                contact,
                swaps,
                frames,
                {ramp[0]: "app-late"},
                move_started_ns=move_started,
                spans=spans,
            ),
            [],
        )

    def test_touch_down_ramp_ignores_driver_pre_arm_inside_45_ms(self):
        baseline = touch_down_ramp_fixture()
        pre_armed = touch_down_ramp_fixture(with_pre_arm=True)
        baseline_move, baseline_spans = touch_down_ramp_dispatch_evidence(
            *baseline
        )
        pre_armed_move, pre_armed_spans = touch_down_ramp_dispatch_evidence(
            *pre_armed
        )

        self.assertEqual(
            _touch_down_ramp_intervals(
                *pre_armed, pre_armed_move, pre_armed_spans
            ),
            _touch_down_ramp_intervals(
                *baseline, baseline_move, baseline_spans
            ),
        )

    def test_touch_down_ramp_grades_lost_motion_update(self):
        contact, swaps, frames = touch_down_ramp_fixture()
        move_started, spans = touch_down_ramp_dispatch_evidence(
            contact, swaps, frames, motion_lost=True
        )
        lost = _touch_down_ramp_motion_lost_intervals(
            contact, swaps, frames, move_started, spans
        )

        self.assertEqual(len(lost), 1)
        self.assertEqual(
            _graded_touch_down_ramp_intervals(
                contact,
                swaps,
                frames,
                {lost[0]: "hole"},
                move_started_ns=move_started,
                spans=spans,
            ),
            [],
        )

    def test_touch_down_ramp_uses_render_causality_for_post_idle_dispatch(self):
        contact, swaps, frames = touch_down_ramp_fixture()
        move_started, spans = touch_down_ramp_dispatch_evidence(
            contact, swaps, frames
        )
        dispatch = spans[1]
        dispatch_frame = next(
            frame for frame in frames
            if frame.get("lifetime_start_ns") == (
                dispatch["start_ns"] + 1_000_000
            )
        )
        dispatch_frame["lifetime_start_ns"] = (
            dispatch["start_ns"] - 3_000_000
        )
        dispatch_frame["render_start_ns"] = (
            dispatch["start_ns"] + 5_000_000
        )
        spans.append({
            "name": "Commit",
            "start_ns": dispatch["start_ns"],
            "end_ns": dispatch["start_ns"] + 1_000_000,
            "duration_ns": 1_000_000,
            "main": True,
        })

        self.assertEqual(
            len(_touch_down_ramp_intervals(
                contact, swaps, frames, move_started, spans
            )),
            1,
        )

    def test_static_press_excludes_no_damage_interval_before_motion(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture()
        )

        static_press = _static_press_intervals(
            contact,
            move_started,
            swaps,
            frames,
            spans,
            classifications,
        )

        self.assertEqual(len(static_press), 1)
        self.assertEqual(static_press[0][1] - static_press[0][0], 2 * VSYNC_120_NS)

    def test_static_press_matches_lifetime_start_not_swap_generation(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture()
        )
        dispatch = spans[-2]
        following = spans[-1]
        ending_frame = frames[3]

        self.assertTrue(
            dispatch["start_ns"]
            <= ending_frame["lifetime_start_ns"]
            <= dispatch["end_ns"]
        )
        ending_swap = next(
            row for row in swaps
            if row["swap-id"] == str(ending_frame["swap_id"])
        )
        self.assertTrue(
            following["start_ns"]
            <= int(ending_swap["generation-time"])
            <= following["end_ns"]
        )
        self.assertEqual(
            len(_static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
            )),
            1,
        )

    def test_frame_owner_window_edges_are_inclusive_and_lower_bound_is_wider(self):
        update = {
            "start_ns": 100_000_000,
            "end_ns": 102_000_000,
            "duration_ns": 2_000_000,
            "main": True,
            "name": "UpdateSequence",
        }

        self.assertIs(
            _update_owning_frame(
                {"lifetime_start_ns": 98_500_000}, [update]
            ),
            update,
        )
        self.assertIs(
            _update_owning_frame(
                {"lifetime_start_ns": 102_500_000}, [update]
            ),
            update,
        )
        self.assertIsNone(_update_owning_frame(
            {"lifetime_start_ns": 98_499_999}, [update]
        ))
        self.assertIsNone(_update_owning_frame(
            {"lifetime_start_ns": 102_500_001}, [update]
        ))

    def test_static_press_honors_scroll_dragging_offset_count(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture()
        )
        offsets = [{
            "start_ns": contact["start_ns"],
            "end_ns": contact["end_ns"],
            "offset_count": 1,
        }]

        self.assertEqual(
            len(_static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
                drag_offsets=offsets,
            )),
            1,
        )
        offsets[0]["offset_count"] = 2
        self.assertEqual(
            _static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
                drag_offsets=offsets,
            ),
            [],
        )

    def test_static_press_does_not_treat_server_only_fill_as_app_damage(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture()
        )
        frames[3]["render_start_ns"] = frames[3]["lifetime_start_ns"]

        self.assertEqual(
            _static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
            ),
            [],
        )

    def test_static_press_dispatch_latency_uses_inclusive_600_microsecond_window(self):
        for latency_ns, excluded in (
            (25_400_000, True),
            (26_600_000, True),
            (25_399_999, False),
            (26_600_001, False),
        ):
            with self.subTest(latency_ns=latency_ns):
                contact, move_started, swaps, frames, spans, classifications = (
                    static_press_fixture()
                )
                dispatch = spans[-2]
                ending = frames[3]
                old_interval = next(iter(classifications))
                ending["presented_ns"] = (
                    dispatch["start_ns"] + latency_ns
                )
                new_interval = (
                    old_interval[0],
                    ending["presented_ns"],
                )
                classifications.clear()
                classifications[new_interval] = "unknown"

                self.assertEqual(
                    bool(_static_press_intervals(
                        contact,
                        move_started,
                        swaps,
                        frames,
                        spans,
                        classifications,
                    )),
                    excluded,
                )

    def test_static_press_requires_a_real_presentation_gap(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture()
        )
        frames[3]["presented_ns"] = (
            frames[2]["presented_ns"] + VSYNC_120_NS
        )

        self.assertEqual(
            _static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
            ),
            [],
        )

    def test_static_press_signpost_inside_dispatch_stays_excluded(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture(move_inside_dispatch=True)
        )

        self.assertEqual(
            len(_static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
            )),
            1,
        )

    def test_static_press_fallback_resolves_dispatch_without_grace(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture()
        )

        self.assertEqual(
            len(_static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
                move_start_is_fallback=True,
            )),
            1,
        )

    def test_static_press_keeps_app_late_next_frame_graded(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture()
        )
        classifications[next(iter(classifications))] = "app-late"

        self.assertEqual(
            _graded_static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
            ),
            [],
        )

    def test_static_press_keeps_empty_update_after_move_graded(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture(empty_update_after_move=True)
        )

        self.assertEqual(
            _graded_static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
            ),
            [],
        )

    def test_static_press_does_not_relabel_frameless_motion_hole(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture(empty_update_after_move=True)
        )
        interval = next(iter(classifications))
        classifications[interval] = "hole"

        self.assertEqual(
            _graded_static_press_intervals(
                contact,
                move_started,
                swaps,
                frames,
                spans,
                classifications,
            ),
            [],
        )

    def test_static_press_excludes_one_multi_slot_dwell_gap(self):
        contact, move_started, swaps, frames, spans, classifications = (
            static_press_fixture(missing_slots=2)
        )

        static_press = _graded_static_press_intervals(
            contact,
            move_started,
            swaps,
            frames,
            spans,
            classifications,
        )

        self.assertEqual(len(static_press), 1)
        self.assertEqual(static_press[0][1] - static_press[0][0], 24_999_999)

    def test_static_press_takes_precedence_over_touch_down_ramp(self):
        contact, swaps, frames = touch_down_ramp_fixture()
        move_started, spans = touch_down_ramp_dispatch_evidence(
            contact, swaps, frames
        )
        ramp = _touch_down_ramp_intervals(
            contact, swaps, frames, move_started, spans
        )

        self.assertEqual(
            _graded_touch_down_ramp_intervals(
                contact,
                swaps,
                frames,
                {ramp[0]: "rate-transition"},
                static_press_intervals={ramp[0]},
                move_started_ns=move_started,
                spans=spans,
            ),
            [],
        )

    def test_two_complete_gestures_score_all_four_windows(self):
        write_capture(self.directory)

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["gesture_count"], 2)
        self.assertEqual(report["pooled"]["contact"]["interval_count"], 710)
        self.assertEqual(report["pooled"]["fast-coast"]["interval_count"], 168)
        self.assertEqual(report["continuation_batches_loaded"], 2)
        self.assertEqual(set(report["gestures"][0]["windows"]),
                         {
                             "contact", "fast-coast", "post-boundary", "tail",
                             "fixed-400ms", "moving",
                         })
        self.assertTrue(all(
            window["sample_p99_within_budget"]
            for gesture in report["gestures"]
            for window in gesture["windows"].values()
            if window["window"] != "content-boundary-to-modeled-fast-cut"
        ))
        self.assertEqual(
            [gesture["windows"]["contact"]["measurement_status"]
             for gesture in report["gestures"]],
            ["descriptive", "descriptive"],
        )
        self.assertEqual(report["pooled"]["static_press"], {
            "count": 0,
            "interval_ms": [],
            "gestures": [],
            "availability": "unavailable",
        })
        self.assertEqual(
            report["slow_interval_evidence"]["move_start"],
            "unavailable",
        )
        expected_fast_ns = round(
            math.log(300 / 1_250) / math.log(0.998) * 1_000_000
        )
        self.assertEqual(
            report["gestures"][0]["windows"]["fast-coast"]["duration_ns"],
            expected_fast_ns,
        )

    def test_equal_count_capture_report_remains_byte_identical(self):
        write_capture(self.directory)

        report = score(self.directory)
        encoded = json.dumps(
            report, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")

        self.assertEqual(
            hashlib.sha256(encoded).hexdigest(),
            "8f7af25f19e538a2ee76c0d62b5bab80462e18b2b399090e6b66bbc7b9b754f1",
        )

    def test_slow_contact_intervals_have_report_only_classifications(self):
        for classification in ("hole", "rate-transition", "app-late", "unknown"):
            with self.subTest(classification=classification):
                fixture = self.directory / classification
                fixture.mkdir()
                write_capture(
                    fixture,
                    contact_hitch_count=1,
                    contact_hitch_interval_ns=2 * VSYNC_120_NS,
                )
                if classification != "unknown":
                    write_contact_attribution(fixture, classification)

                report = score(fixture)
                contact = report["gestures"][0]["windows"]["contact"]
                counts = contact["slow_interval_classification_counts"]

                self.assertEqual(report["status"], "pass")
                self.assertEqual(
                    contact["hitches"][0]["classification"],
                    classification,
                )
                self.assertEqual(counts[classification], 1)
                self.assertEqual(
                    report["pooled"]["contact"]
                    ["slow_interval_classification_counts"][classification],
                    1,
                )
                markdown = fixture / "report.md"
                save_flick_markdown(markdown, {"cadence": report})
                self.assertIn(
                    f"`{classification}`", markdown.read_text()
                )

    def test_real_boundary_gap_scores_as_a_no_coast_sample(self):
        fixture = Path(__file__).parent / "fixtures" / (
            "h3-base-songs-1-page-markers.json"
        )
        markers = json.loads(fixture.read_text())
        contacts = markers["contacts"]
        gestures = {
            "version": 2,
            "page": "songs",
            "gestures": [
                {
                    "index": contact["index"],
                    "direction": "reverse" if contact["travel"] < 0 else "forward",
                    "start_mach": contact["start_ns"] - 1_000_000,
                    "end_mach": contact["end_ns"] + 1_000_000,
                    "moved": True,
                }
                for contact in contacts
            ],
        }
        self.directory.joinpath("gestures.json").write_text(json.dumps(gestures))
        self.directory.joinpath("page-markers.json").write_text(json.dumps(markers))
        self.directory.joinpath("time-info.xml").write_text(table(
            ("mabs-epoch", "timebase-info", "update-time"),
            (("0", "1/1", "0"),),
        ))
        self.directory.joinpath("live-markers.json").write_text("[]")
        presentation_start = contacts[0]["start_ns"] - PRESENTATION_BUDGET_NS
        presentation_end = markers["coasts"][-1]["end_ns"] + PRESENTATION_BUDGET_NS
        interval_count = math.ceil(
            (presentation_end - presentation_start) / PRESENTATION_BUDGET_NS
        )
        lifetime_rows = []
        swap_id = add_presentations(
            lifetime_rows,
            1,
            presentation_start,
            [PRESENTATION_BUDGET_NS] * interval_count,
        )
        lifetime_rows.append((
            presentation_end + PRESENTATION_BUDGET_NS,
            1,
            swap_id,
            1,
            0,
            None,
        ))
        self.directory.joinpath(
            "coreanimation-lifetime-interval.xml"
        ).write_text(table(
            (
                "start",
                "duration",
                "swap-id",
                "render-duration",
                "hitch-duration",
                "type-label",
            ),
            lifetime_rows,
        ))

        report = score(self.directory)

        self.assertNotEqual(report["status"], "inconclusive")
        self.assertEqual(report["issues"], [])
        self.assertEqual(report["gesture_count"], 3)
        self.assertEqual(
            report["gestures"][1]["coast_status"],
            "no-coast",
        )
        self.assertGreater(
            report["gestures"][1]["windows"]["contact"]["interval_count"],
            0,
        )
        self.assertEqual(
            report["gestures"][1]["windows"]["fast-coast"]["interval_count"],
            0,
        )
        self.assertEqual(
            report["gestures"][1]["windows"]["fast-coast"]["measurement_status"],
            "not-applicable",
        )
        save_flick_markdown(
            self.directory / "report.md",
            {"cadence": report},
        )
        self.assertIn(
            "| 2 | no-coast | fast-coast | not-applicable |",
            (self.directory / "report.md").read_text(),
        )

    def test_one_nanosecond_raw_miss_and_event_counts_are_preserved(self):
        write_capture(self.directory, late=True)

        report = score(self.directory)
        coast = report["gestures"][0]["windows"]["fast-coast"]

        self.assertEqual(report["status"], "miss")
        self.assertEqual(coast["p99_ns"], PRESENTATION_BUDGET_NS + 1)
        self.assertEqual(coast["over_budget_count"], 10)
        self.assertEqual(coast["marker_counts"], {
            "batch-append": 1,
            "artwork": 1,
            "publication": 0,
            "notice": 1,
        })
        self.assertEqual(coast["hitches"][0]["interval_ms"], 8.383)
        self.assertEqual(report["gestures"][0]["windows"]["contact"]["marker_counts"]["publication"], 1)

    def test_missing_contact_never_falls_back_to_a_shorter_capture(self):
        write_capture(self.directory)
        document = json.loads(self.directory.joinpath("page-markers.json").read_text())
        document["contacts"].pop()
        self.directory.joinpath("page-markers.json").write_text(json.dumps(document))

        report = score(self.directory)

        self.assertEqual(report["status"], "inconclusive")
        self.assertEqual(report["issues"], ["invalid-page-marker-count"])

    def test_direction_field_cannot_mask_reverse_signed_coast_travel(self):
        write_capture(self.directory)
        document = json.loads(self.directory.joinpath("page-markers.json").read_text())
        document["coasts"][0]["direction"] = 1
        document["coasts"][0]["travel"] = -720
        self.directory.joinpath("page-markers.json").write_text(json.dumps(document))

        report = score(self.directory)

        self.assertEqual(report["status"], "inconclusive")
        self.assertIn("coast-direction-mismatch", report["gestures"][0]["issues"])

    def test_low_release_velocity_makes_fast_coast_empty_and_tail_complete(self):
        write_capture(self.directory)
        document = json.loads(self.directory.joinpath("page-markers.json").read_text())
        document["coasts"][0]["release_velocity_pt_s"] = 250
        self.directory.joinpath("page-markers.json").write_text(json.dumps(document))

        report = score(self.directory)
        windows = report["gestures"][0]["windows"]

        self.assertEqual(windows["fast-coast"]["measurement_status"], "not-applicable")
        self.assertEqual(windows["fast-coast"]["interval_count"], 0)
        self.assertEqual(windows["tail"]["measurement_status"], "report-only")
        self.assertGreater(windows["tail"]["interval_count"], 0)

    def test_contact_is_primary_gated_and_tail_is_report_only(self):
        write_capture(self.directory, contact_late=True, tail_late=True)

        report = score(self.directory)

        self.assertEqual(report["status"], "miss")
        self.assertEqual(
            report["gestures"][0]["windows"]["contact"]["measurement_status"],
            "descriptive",
        )
        self.assertFalse(
            report["gestures"][0]["windows"]["tail"]["sample_p99_within_budget"]
        )
        self.assertEqual(
            report["gestures"][0]["windows"]["tail"]["measurement_status"],
            "report-only",
        )

    def test_short_contact_is_descriptive_even_at_budget(self):
        write_capture(self.directory, short_contact=True)

        report = score(self.directory)

        self.assertEqual(report["status"], "descriptive")
        self.assertEqual(
            report["pooled"]["contact"]["measurement_status"],
            "descriptive",
        )

    def test_pooled_contact_passes_when_single_gesture_p99_is_descriptive_miss(self):
        write_capture(self.directory, contact_hitch_count=4)

        report = score(self.directory)
        gesture = report["gestures"][0]["windows"]["contact"]
        pooled = report["pooled"]["contact"]

        self.assertGreater(gesture["p99_ns"], PRESENTATION_BUDGET_NS)
        self.assertEqual(gesture["measurement_status"], "descriptive")
        self.assertEqual(pooled["interval_count"], 710)
        self.assertEqual(pooled["over_budget_count"], 4)
        self.assertEqual(pooled["measurement_status"], "pass")
        self.assertEqual(report["status"], "pass")
        self.assertTrue(all("gesture" in hitch for hitch in pooled["hitches"]))

    def test_zero_travel_boundary_stop_is_excluded_from_fast_coast_pool(self):
        write_capture(self.directory)
        document = json.loads(self.directory.joinpath("page-markers.json").read_text())
        document["coasts"][0].update({
            "completed": False,
            "direction": 0,
            "travel": 0,
        })
        self.directory.joinpath("page-markers.json").write_text(json.dumps(document))

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["gestures"][0]["issues"], [])
        self.assertEqual(
            report["gestures"][0]["windows"]["fast-coast"]["measurement_status"],
            "not-applicable",
        )
        self.assertEqual(report["pooled"]["fast-coast"]["interval_count"], 84)

    def test_boundary_signpost_cuts_fast_coast_and_reports_post_boundary(self):
        boundary_offset = 20 * PRESENTATION_BUDGET_NS
        write_capture(
            self.directory,
            boundary_signposts=True,
            boundary_at=(1, boundary_offset),
        )

        report = score(self.directory)
        gesture = report["gestures"][0]
        windows = gesture["windows"]
        coast_start = json.loads(
            self.directory.joinpath("page-markers.json").read_text()
        )["coasts"][0]["start_ns"]

        self.assertEqual(report["status"], "pass")
        self.assertEqual(gesture["boundary"], {
            "time_ns": coast_start + boundary_offset,
            "source": "signpost",
        })
        self.assertEqual(
            windows["fast-coast"]["duration_ns"],
            boundary_offset,
        )
        self.assertGreater(windows["post-boundary"]["duration_ns"], 0)
        self.assertGreater(windows["post-boundary"]["interval_count"], 0)
        self.assertEqual(
            windows["post-boundary"]["measurement_status"],
            "report-only",
        )
        self.assertEqual(
            report["pooled"]["post-boundary"]["measurement_status"],
            "report-only",
        )
        self.assertFalse(report["pooled"]["post-boundary"]["gated"])
        self.assertEqual(report["boundary_evidence"]["signpost_count"], 1)

    def test_driver_reset_is_report_only_and_attributed_per_gesture(self):
        write_capture(self.directory, resets=(2,))

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["driver_reset_count"], 1)
        self.assertEqual(report["driver_reset_wait_timeout_count"], 0)
        self.assertEqual(report["gestures"][0]["driver_resets"], [])
        self.assertEqual(report["gestures"][1]["driver_resets"], [{
            "gesture_index": 2,
            "time_ns": 20_005_000_000,
            "from_offset_pt": -24,
            "to_offset_pt": 0,
            "waited_ms": 302,
            "timed_out": 0,
            "contact_offset_ms": -5.0,
        }])
        markdown = self.directory / "report.md"
        save_flick_markdown(markdown, {"cadence": report})
        rendered = markdown.read_text()
        self.assertIn(
            "| 2 | `PerfDriverReset` | -5.000 | 302 | -24 | 0 | 0 |",
            rendered,
        )
        self.assertIn(
            "| 1 | - | - | - | - | - | - |",
            rendered,
        )

    def test_driver_reset_timeout_is_report_only_and_attributed_per_gesture(self):
        write_capture(self.directory, reset_wait_timeouts=(2,))

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["driver_reset_count"], 0)
        self.assertEqual(report["driver_reset_wait_timeout_count"], 1)
        self.assertEqual(report["gestures"][1]["driver_reset_wait_timeouts"], [{
            "gesture_index": 2,
            "time_ns": 20_004_000_000,
            "waited_ms": 2_001,
            "contact_offset_ms": -6.0,
        }])
        self.assertEqual(
            report["gestures"][1]["driver_markers"][0]["kind"],
            "PerfDriverResetWaitTimeout",
        )
        markdown = self.directory / "report.md"
        save_flick_markdown(markdown, {"cadence": report})
        self.assertIn(
            "| 2 | `PerfDriverResetWaitTimeout` | -6.000 | 2001 | - | - | 1 |",
            markdown.read_text(),
        )

    def test_driver_range_prime_is_report_only_and_rendered_per_plan(self):
        write_capture(self.directory, range_prime=True)

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["driver_range_prime_count"], 1)
        self.assertEqual(report["gestures"][0]["driver_range_primes"], [{
            "gesture_index": 0,
            "time_ns": 9_985_000_000,
            "before_maximum_pt": 591,
            "after_maximum_pt": 735,
            "contact_offset_ms": -25.0,
        }])
        self.assertEqual(
            report["gestures"][0]["driver_markers"][0]["kind"],
            "PerfRangePrimed",
        )
        markdown = self.directory / "report.md"
        save_flick_markdown(markdown, {"cadence": report})
        self.assertIn(
            "| 1 | `PerfRangePrimed` | -25.000 | - | 591 | 735 | - |",
            markdown.read_text(),
        )

    def test_native_drag_rate_hold_is_report_only_and_renders_per_gesture(self):
        write_capture(self.directory, native_hold=True)

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["gestures"][0]["drag_rate_hold"], {
            "held_ms": 125,
            "reason": 3,
            "reason_label": "touch-down",
        })
        self.assertNotIn("drag_rate_hold", report["gestures"][1])
        markers = json.loads(self.directory.joinpath("page-markers.json").read_text())
        del markers["holds"]
        self.directory.joinpath("page-markers.json").write_text(json.dumps(markers))
        without_diagnostic = score(self.directory)
        self.assertEqual(without_diagnostic["status"], report["status"])
        self.assertEqual(without_diagnostic["pooled"], report["pooled"])
        self.assertNotIn("drag_rate_hold", without_diagnostic["gestures"][0])

        markdown = self.directory / "report.md"
        save_flick_markdown(markdown, {"cadence": report})
        rendered = markdown.read_text()
        self.assertIn("## Native drag-rate hold (report-only)", rendered)
        self.assertIn("| 1 | 125 | `3` touch-down |", rendered)
        self.assertIn("| 2 | - | not recorded |", rendered)

    def test_legacy_marker_capture_keeps_legacy_report_shape(self):
        write_capture(self.directory)

        report = score(self.directory)

        self.assertNotIn("driver_reset_count", report)
        self.assertNotIn("driver_reset_wait_timeout_count", report)
        self.assertTrue(all("driver_markers" not in gesture for gesture in report["gestures"]))

    def test_missing_boundary_signposts_are_marked_without_recutting(self):
        write_capture(self.directory)

        report = score(self.directory)
        gesture = report["gestures"][0]

        self.assertFalse(report["boundary_evidence"]["signposts_supported"])
        self.assertEqual(
            report["boundary_evidence"]["legacy_proxy_status"],
            "unavailable",
        )
        self.assertEqual(report["boundary_evidence"]["missing_count"], 2)
        self.assertEqual(gesture["boundary"]["source"], "missing")
        self.assertEqual(gesture["windows"]["post-boundary"]["interval_count"], 0)
        self.assertEqual(
            gesture["windows"]["fast-coast"]["duration_ns"],
            round(
                math.log(300 / 1_250)
                / math.log(0.998)
                * 1_000_000
            ),
        )

    def test_v2_scroll_deceleration_proxy_replays_boundary_cut(self):
        write_capture(self.directory)
        markers_path = self.directory / "page-markers.json"
        markers = json.loads(markers_path.read_text())
        for coast in markers["coasts"]:
            coast["release_velocity_pt_s"] = 2_000
        markers_path.write_text(json.dumps(markers))
        rows = []
        for coast in markers["coasts"]:
            rows.append(f"""
                <row>
                    <event-time>{coast["end_ns"]}</event-time>
                    <event-type>End</event-type>
                    <signpost-name>Scroll_Deceleration</signpost-name>
                    <os-log-metadata fmt="sy=1,000.0000"/>
                </row>
            """)
        self.directory.joinpath("os-signpost.xml").write_text(
            "<trace-query-result><node>"
            + "".join(rows)
            + "</node></trace-query-result>"
        )

        report = score(self.directory)

        self.assertEqual(
            report["boundary_evidence"]["legacy_proxy_status"],
            "applied",
        )
        self.assertEqual(report["boundary_evidence"]["legacy_proxy_count"], 2)
        self.assertTrue(all(
            gesture["boundary"]["source"] == "proxy"
            for gesture in report["gestures"]
        ))
        self.assertLess(
            report["gestures"][0]["windows"]["fast-coast"]["duration_ns"],
            report["gestures"][0]["windows"]["fast-coast"]["duration_ns"]
            + report["gestures"][0]["windows"]["post-boundary"]["duration_ns"],
        )


if __name__ == "__main__":
    unittest.main()
