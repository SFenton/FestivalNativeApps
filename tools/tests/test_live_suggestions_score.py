"""Synthetic offline evidence tests for live Suggestions grading."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from tools.live_suggestions_score import (
    MAX_FRESH_INPUT_GAP_NS,
    MIN_INTERVALS_PER_SWIPE,
    PRESENTATION_BUDGET_NS,
    score,
)


def table(columns, rows):
    """Create one simplified Instruments export table."""
    schema = "".join(f"<col><mnemonic>{column}</mnemonic></col>" for column in columns)
    body = ""
    for row in rows:
        body += "<row>" + "".join(
            f"<value>{value}</value>" if value is not None else "<sentinel/>"
            for value in row
        ) + "</row>"
    return f'<trace-query-result><node><schema>{schema}</schema>{body}</node></trace-query-result>'


def write_capture(
    directory: Path,
    *,
    gap_lists: list[list[int]] | None = None,
    event_times: list[int] | None = None,
    overlapping_gestures: bool = False,
    input_links: bool = True,
    desired_gap_lists: list[list[int]] | None = None,
    missing_swap_positions: set[tuple[int, int]] | None = None,
):
    """Write a synthetic, target-scoped three-gesture capture."""
    if gap_lists is None:
        gap_lists = [[PRESENTATION_BUDGET_NS] * MIN_INTERVALS_PER_SWIPE for _ in range(3)]
    duration = [sum(gaps) for gaps in gap_lists]
    starts = [10_000_000_000, 20_000_000_000, 30_000_000_000]
    ends = [start + length + 10_000_000 for start, length in zip(starts, duration)]
    if overlapping_gestures:
        starts[1] = ends[0] - 20_000_000
    gestures = {
        "version": 1,
        "gestures": [
            {"index": index, "start_mach": starts[index - 1], "end_mach": ends[index - 1], "moved": True}
            for index in range(1, 4)
        ],
    }

    lifetime_rows = []
    swap_rows = []
    swap_id = 1
    lifetime_rows.append((1_000_000_000, 1_000_000, swap_id, 1_000_000, 0, None))
    swap_id += 1
    if desired_gap_lists is None:
        desired_gap_lists = gap_lists
    if missing_swap_positions is None:
        missing_swap_positions = set()
    for gesture_index, (gesture_start, gaps, desired_gaps) in enumerate(
        zip(starts, gap_lists, desired_gap_lists)
    ):
        presented = gesture_start + 1_000_000
        desired_presented = presented
        for position in range(len(gaps) + 1):
            lifetime_rows.append((
                presented - 1_000_000, 1_000_000, swap_id,
                1_000_000, 0, None,
            ))
            if input_links and (gesture_index, position) not in missing_swap_positions:
                swap_rows.append((
                    swap_id, presented, presented - 500_000,
                    "Built-In Display", "26", desired_presented,
                ))
            if position < len(gaps):
                presented += gaps[position]
                desired_presented += desired_gaps[position]
            swap_id += 1
    lifetime_rows.append((40_000_000_000, 1_000_000, swap_id, 1_000_000, 0, None))
    directory.joinpath("time-info.xml").write_text(table(
        ("mabs-epoch", "timebase-info", "update-time"),
        (("0", "1/1", "0"),),
    ))
    directory.joinpath("coreanimation-lifetime-interval.xml").write_text(table(
        ("start", "duration", "swap-id", "render-duration", "hitch-duration", "type-label"),
        lifetime_rows,
    ))
    directory.joinpath("display-surface-swap.xml").write_text(table(
        (
            "swap-id", "timestamp", "hid-time", "display-name",
            "framebuffer-index", "desired-presentation-time",
        ),
        swap_rows,
    ))
    directory.joinpath("gestures.json").write_text(json.dumps(gestures))
    if event_times is not None:
        directory.joinpath("network-events.json").write_text(json.dumps({
            "version": 1,
            "events": [{"time_ns": time_ns, "kind": "receive"} for time_ns in event_times],
        }))
    return starts, ends


def write_native_markers(directory: Path, starts: list[int], ends: list[int]) -> None:
    """Add complete native begin/release evidence for the synthetic gestures."""
    markers = []
    for start, end in zip(starts, ends):
        markers.extend([
            {"kind": "began", "time_ns": start + 1_000_000},
            {"kind": "ended", "time_ns": end - 5_000_000},
        ])
    directory.joinpath("live-markers.json").write_text(
        json.dumps(sorted(markers, key=lambda event: event["time_ns"]))
    )


class LiveSuggestionsScoreTests(unittest.TestCase):
    """Qualification and fail-closed behavior from synthetic capture files only."""

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.directory = Path(self.temporary.name)

    def tearDown(self):
        self.temporary.cleanup()

    def test_native_boundaries_include_hid_free_stalls_and_count_only_in_drag_arrivals(self):
        gap = 8_333_333
        starts, ends = write_capture(self.directory, gap_lists=[
            [gap] * 296 + [40_000_000] * 4, [gap] * 300, [gap] * 300], input_links=False)
        markers = []
        for i, (start, end) in enumerate(zip(starts, ends)):
            markers.extend([{"kind": "began", "time_ns": start + 1_000_000},
                            {"kind": "ended", "time_ns": end - 5_000_000}])
            if i == 0:
                markers.extend([{"kind": "publication", "time_ns": start},
                                {"kind": "artwork", "time_ns": start + 1_000_000},
                                {"kind": "notice", "time_ns": end - 5_000_000}])
        (self.directory / "live-markers.json").write_text(json.dumps(sorted(markers, key=lambda x: x["time_ns"])))
        report = score(self.directory)
        self.assertEqual(report["status"], "miss")
        self.assertEqual(report["swipes"][0]["p99_ns"], 40_000_000)
        self.assertEqual(report["aggregate"]["natural_arrivals"], {"artwork": 1, "notice": 0, "publication": 0})

    def test_partial_native_timing_does_not_fall_back_to_a_passing_subset(self):
        starts, _ = write_capture(self.directory)
        (self.directory / "live-markers.json").write_text(json.dumps([{"kind": "began", "time_ns": starts[0]}]))
        report = score(self.directory)
        self.assertEqual(report["status"], "inconclusive")
        self.assertIsNone(report["aggregate"]["natural_arrivals"])
        self.assertIn("unpaired-native-drag", report["swipes"][0]["issues"])

    def test_requested_cadence_distinguishes_scheduled_slow_from_missed_presentation(self):
        regular = PRESENTATION_BUDGET_NS
        slow = 1_000_000_000 // 60 + 1_333
        actual = [regular] * MIN_INTERVALS_PER_SWIPE
        requested = [regular] * MIN_INTERVALS_PER_SWIPE
        actual[100] = slow
        requested[100] = slow
        actual[101] = slow
        requested[101] = slow
        actual[200] = slow
        actual[201] = slow
        starts, ends = write_capture(
            self.directory,
            gap_lists=[
                actual,
                [regular] * MIN_INTERVALS_PER_SWIPE,
                [regular] * MIN_INTERVALS_PER_SWIPE,
            ],
            desired_gap_lists=[
                requested,
                [regular] * MIN_INTERVALS_PER_SWIPE,
                [regular] * MIN_INTERVALS_PER_SWIPE,
            ],
        )
        write_native_markers(self.directory, starts, ends)

        report = score(self.directory)

        self.assertEqual(report["status"], "miss")
        diagnostic = report["swipes"][0]["requested_cadence"]
        self.assertEqual(diagnostic["interval_count"], MIN_INTERVALS_PER_SWIPE)
        self.assertEqual(diagnostic["period_bucket_counts"], {
            "120": MIN_INTERVALS_PER_SWIPE - 2,
            "80": 0,
            "60": 2,
            "slower": 0,
            "unknown": 0,
        })
        self.assertEqual(diagnostic["within_budget_request_count"], MIN_INTERVALS_PER_SWIPE - 2)
        self.assertEqual(diagnostic["late_requested_match_count"], 2)
        self.assertEqual(diagnostic["actual_over_request_count"], 2)
        self.assertEqual(diagnostic["late_actual_over_request_count"], 2)
        self.assertEqual(diagnostic["earlier_than_request_count"], 0)
        self.assertEqual(diagnostic["unknown_count"], 0)
        self.assertEqual(report["swipes"][0]["late_count"], 4)

    def test_missing_swap_records_are_unknown_without_discarding_lifetime_intervals(self):
        starts, ends = write_capture(
            self.directory,
            missing_swap_positions={(0, 150)},
        )
        write_native_markers(self.directory, starts, ends)

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        diagnostic = report["swipes"][0]["requested_cadence"]
        self.assertEqual(diagnostic["interval_count"], MIN_INTERVALS_PER_SWIPE)
        self.assertEqual(diagnostic["period_bucket_counts"]["120"],
                         MIN_INTERVALS_PER_SWIPE - 2)
        self.assertEqual(diagnostic["period_bucket_counts"]["unknown"], 2)
        self.assertEqual(diagnostic["unknown_count"], 2)
        self.assertEqual(report["swipes"][0]["interval_count"], MIN_INTERVALS_PER_SWIPE)
        self.assertEqual(report["swipes"][0]["hitch_count"], 0)
        self.assertEqual(report["swipes"][0]["render_over_budget"], 0)

    def test_three_complete_windows_at_raw_boundary_pass(self):
        write_capture(self.directory)

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["aggregate"]["eligible_swipe_count"], 3)
        self.assertTrue(all(swipe["eligible"] for swipe in report["swipes"]))
        self.assertTrue(all(swipe["p95_ns"] == PRESENTATION_BUDGET_NS for swipe in report["swipes"]))
        self.assertTrue(all(swipe["p99_ns"] == PRESENTATION_BUDGET_NS for swipe in report["swipes"]))
        self.assertEqual(report["aggregate"]["network_capture"], "absent")
        self.assertIsNone(report["aggregate"]["network_receive_overlap_count"])

    def test_one_measured_window_one_nanosecond_over_budget_misses(self):
        regular = PRESENTATION_BUDGET_NS
        miss = [regular] * (MIN_INTERVALS_PER_SWIPE - 4) + [regular + 1] * 4
        write_capture(self.directory, gap_lists=[
            [regular] * MIN_INTERVALS_PER_SWIPE,
            miss,
            [regular] * MIN_INTERVALS_PER_SWIPE,
        ])

        report = score(self.directory)

        self.assertEqual(report["status"], "miss")
        self.assertEqual(report["swipes"][1]["p99_ns"], regular + 1)
        self.assertEqual(report["swipes"][1]["late_count"], 4)
        self.assertEqual(
            report["swipes"][1]["late_fraction"],
            round(4 / MIN_INTERVALS_PER_SWIPE, 6),
        )

    def test_short_fast_subset_is_descriptive_but_inconclusive(self):
        write_capture(self.directory, gap_lists=[
            [PRESENTATION_BUDGET_NS] * 40,
            [PRESENTATION_BUDGET_NS] * MIN_INTERVALS_PER_SWIPE,
            [PRESENTATION_BUDGET_NS] * MIN_INTERVALS_PER_SWIPE,
        ])

        report = score(self.directory)

        first = report["swipes"][0]
        self.assertEqual(report["status"], "inconclusive")
        self.assertFalse(first["eligible"])
        self.assertEqual(first["interval_count"], 40)
        self.assertEqual(first["p99_ns"], PRESENTATION_BUDGET_NS)
        self.assertIn("too-few-presentation-intervals", first["issues"])

    def test_missing_input_links_and_network_are_not_zero_evidence(self):
        write_capture(self.directory, input_links=False)

        report = score(self.directory)

        self.assertEqual(report["status"], "inconclusive")
        self.assertTrue(all("too-few-fresh-input-links" in swipe["issues"] for swipe in report["swipes"]))
        self.assertEqual(report["aggregate"]["network_capture"], "absent")
        self.assertIsNone(report["swipes"][0]["network"]["receive_overlap_count"])

    def test_overlapping_xctest_brackets_are_rejected(self):
        starts, ends = write_capture(self.directory, overlapping_gestures=True)

        report = score(self.directory)

        self.assertGreaterEqual(ends[0], starts[1])
        self.assertEqual(report["status"], "inconclusive")
        self.assertIn("gesture-overlap", report["issues"])

    def test_ambiguous_input_burst_cannot_hide_a_long_stall(self):
        gaps = [PRESENTATION_BUDGET_NS] * MIN_INTERVALS_PER_SWIPE
        gaps[150] = MAX_FRESH_INPUT_GAP_NS + 1
        write_capture(self.directory, gap_lists=[gaps, gaps, gaps])
        report = score(self.directory)
        self.assertEqual(report["status"], "inconclusive")
        self.assertIn("ambiguous-multiple-input-bursts", report["swipes"][0]["issues"])
        self.assertGreater(report["swipes"][0]["worst_ns"], MAX_FRESH_INPUT_GAP_NS)

    def test_network_receives_count_overlap_without_artwork_attribution(self):
        starts, _ = write_capture(self.directory, event_times=[
            10_001_100_000,
            10_001_500_000,
            20_001_100_000,
        ])

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["aggregate"]["network_receive_overlap_count"], 3)
        self.assertEqual(report["aggregate"]["network_artwork_or_polling_attribution"], "unknown")
        self.assertEqual(
            report["swipes"][0]["network"]["receive_overlap_count"], 2
        )
        self.assertGreater(starts[1], starts[0])

    def test_present_empty_network_capture_differs_from_absent_capture(self):
        write_capture(self.directory, event_times=[])

        report = score(self.directory)

        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["aggregate"]["network_receive_overlap_count"], 0)
        self.assertEqual(report["swipes"][0]["network"]["receive_overlap_count"], 0)

    def test_missing_required_export_is_sanitized_inconclusive_evidence(self):
        write_capture(self.directory)
        self.directory.joinpath("time-info.xml").unlink()

        report = score(self.directory)

        self.assertEqual(report["status"], "inconclusive")
        self.assertEqual(report["issues"], ["missing-time-info.xml"])
        self.assertEqual(report["swipes"], [])
        self.assertNotIn(str(self.directory), json.dumps(report))


if __name__ == "__main__":
    unittest.main()
