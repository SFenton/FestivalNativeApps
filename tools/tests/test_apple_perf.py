"""Pure parts of ``tools/apple_perf.py``: CPU parsing, stall windows, trace parsing."""

import sys as _sys
import unittest as _unittest

if _sys.platform == "win32":  # Apple tooling imports the POSIX-only fcntl module.
    raise _unittest.SkipTest("Apple perf tooling runs only on macOS")

import unittest

from tools.apple_perf import (
    app_bundle,
    build_argv,
    cpu_percent,
    fling_frames,
    frame_presentations,
    ipad_product,
    mach_window_ns,
    missing_swap_rows,
    parse_cpu_time,
    parse_launch_pid,
    parse_time_profile,
    profile_window,
    read_trace_table,
    sealed_scroll_passes,
    summarize_cpu,
    summarize_frames,
    summarize_stalls,
    top_symbols,
    trace_argv,
)

TRACE = """<?xml version="1.0"?>
<trace-query-result><node>
<row><thread id="1" fmt="Main Thread 0x1"/><tagged-backtrace id="2">
<frame id="3" name="leafA"><binary id="4" name="SwiftUICore"/></frame>
<frame id="5" name="SongRow.body"><binary id="6" name="FestivalDesktop.debug.dylib"/></frame>
<frame id="7" name="main"><binary ref="6"/></frame></tagged-backtrace></row>
<row><thread ref="1"/><tagged-backtrace ref="2"/></row>
<row><thread id="8" fmt="Worker"/><tagged-backtrace id="9">
<frame ref="3"/><frame id="10" name="decode"><binary ref="6"/></frame></tagged-backtrace></row>
</node></trace-query-result>"""


class TraceClockTests(unittest.TestCase):
    def test_device_ticks_do_not_use_the_rounded_wall_or_continuous_epoch(self):
        clock = {"mabs-epoch": "9007199254740993", "mct-epoch": "18014398509481986",
                 "timebase-info": "125/3", "update-time": "0", "trace-start-time": "100.000000000"}
        base = int(clock["mabs-epoch"])
        self.assertEqual(mach_window_ns([clock], base + 3, base + 9), (125, 375))
        with self.assertRaises(ValueError):
            mach_window_ns([clock], base - 3, base + 9)
        with self.assertRaises(ValueError):
            mach_window_ns([{**clock, "timebase-info": "125/0"}], base + 3, base + 9)


class CpuTests(unittest.TestCase):
    def test_parse_cpu_time_forms(self):
        self.assertEqual(parse_cpu_time("0:01.50"), 1.5)
        self.assertEqual(parse_cpu_time(" 1:02:03.00\n"), 3723.0)
        self.assertEqual(parse_cpu_time("1-00:00:01"), 86401.0)
        with self.assertRaises(ValueError):
            parse_cpu_time("1:2:3:4")

    def test_cpu_percent_and_summary(self):
        self.assertEqual(cpu_percent(1.0, 2.0), 50.0)
        self.assertEqual(cpu_percent(1.0, 0), 0.0)
        summary = summarize_cpu([10.0, 20.0, 30.0])
        self.assertEqual((summary["mean"], summary["median"], summary["min"], summary["max"]), (20.0, 20.0, 10.0, 30.0))
        self.assertEqual(summarize_cpu([])["mean"], 0.0)


class StallTests(unittest.TestCase):
    def test_only_stalls_inside_the_marked_pass_count(self):
        report = {
            "stalls": [{"at": 1.0, "ms": 400}, {"at": 5.0, "ms": 150}, {"at": 6.0, "ms": 90},
                       {"at": 20.1, "ms": 200}, {"at": 30.0, "ms": 500}],
            "marks": {"songs.stress.start": 4.0, "songs.stress.end": 20.0},
            "counters": {"songs.stress.end": 1},
        }
        summary = summarize_stalls(report)
        self.assertEqual(summary["count"], 2)
        self.assertEqual(summary["worst_ms"], 200)
        self.assertTrue(summary["completed"])

    def test_main_thread_cpu_between_marks(self):
        report = {
            "stalls": [], "marks": {"songs.stress.start": 4.0, "songs.stress.end": 20.0},
            "cpuMarks": {"songs.stress.start": 3.25, "songs.stress.end": 9.5},
            "counters": {"songs.stress.end": 1, "songs.row": 900},
        }
        summary = summarize_stalls(report)
        self.assertEqual(summary["main_cpu_s"], 6.25)
        self.assertEqual(summary["rows_built"], 900)
        self.assertIsNone(summarize_stalls({"stalls": []})["main_cpu_s"])

    def test_report_without_marks_counts_every_stall(self):
        summary = summarize_stalls({"stalls": [{"at": 1.0, "ms": 120}]})
        self.assertEqual(summary["count"], 1)
        self.assertFalse(summary["completed"])


class FlingTests(unittest.TestCase):
    def test_fling_frames_strip_the_prefix(self):
        report = {"peaks": {"fling.frames": 120, "fling.over8ms": 4, "Songs.rowBuild": 9}}
        self.assertEqual(fling_frames(report), {"frames": 120, "over8ms": 4})

    def test_no_fling_pass_is_none(self):
        self.assertIsNone(fling_frames({"peaks": {"Songs.rowBuild": 9}}))
        self.assertIsNone(fling_frames({}))


class LaunchAndBuildTests(unittest.TestCase):
    def test_parse_launch_pid(self):
        self.assertEqual(parse_launch_pid("com.sfenton.festivalscoretracker.ipad: 4242\n"), 4242)
        self.assertIsNone(parse_launch_pid("error"))

    def test_probe_builds_use_their_own_derived_data(self):
        self.assertTrue(str(app_bundle("mac", "Release", True)).endswith("mac-probe/Build/Products/Release/FestivalDesktop.app"))
        self.assertTrue(str(app_bundle("ipad", "Debug", False)).endswith(
            f"lane/Build/Products/Debug-iphonesimulator/{ipad_product().app_name}.app"))
        self.assertIn(ipad_product().scheme, build_argv("ipad", "Debug", False))
        argv = build_argv("mac", "Release", True)
        self.assertIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG", argv)
        self.assertNotIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG", build_argv("mac", "Release", False))

    def test_trace_argv_targets_the_simulator_when_given(self):
        from pathlib import Path
        argv = trace_argv(7, "Time Profiler", 10, Path("/tmp/x.trace"), "UDID")
        self.assertEqual(argv[3:5], ["--device", "UDID"])
        self.assertIn("--attach", argv)
        self.assertEqual(trace_argv(7, "SwiftUI", 5, Path("/tmp/x.trace"), None)[3], "--template")


class TraceTests(unittest.TestCase):
    def test_back_references_resolve(self):
        samples = parse_time_profile(TRACE)
        self.assertEqual(len(samples), 3)
        self.assertEqual(samples[1][0], "Main Thread 0x1")
        self.assertEqual(samples[1][1][1], ("SongRow.body", "FestivalDesktop.debug.dylib"))
        self.assertEqual(samples[2][1][0], ("leafA", "SwiftUICore"))

    def test_top_symbols_by_leaf_app_frame_and_thread(self):
        samples = parse_time_profile(TRACE)
        self.assertEqual(top_symbols(samples), [("leafA", 3)])
        self.assertEqual(top_symbols(samples, app_only=True), [("SongRow.body", 2), ("decode", 1)])
        self.assertEqual(top_symbols(samples, app_only=True, main_only=True), [("SongRow.body", 2)])

    def test_weighted_window_excludes_other_actions_and_counts_recursive_frames_once(self):
        def row(at, pid, thread, weight, state="Running"):
            return (f'<row><sample-time>{at}</sample-time><thread fmt="{thread}"/>'
                    f'<process><pid>{pid}</pid></process><weight>{weight}</weight>'
                    f'<thread-state>{state}</thread-state><tagged-backtrace ref="s"/></row>')
        xml = ('<trace-query-result><node><tagged-backtrace id="s">'
               '<frame name="layout"><binary name="UIKit"/></frame>'
               '<frame id="f" name="render"><binary name="FestivalMobile"/></frame><frame ref="f"/>'
               '</tagged-backtrace>' + row(100, 5, "Main Thread 1", 500_000)
               + row(101, 5, "Main Thread 1", 1_250_000) + row(102, 5, "Worker", 5_000_000)
               + row(102, 6, "Main Thread 1", 5_000_000) + row(102, 5, "Main Thread 1", 5_000_000, "Waiting")
               + row(103, 5, "Main Thread 1", 5_000_000) + '</node></trace-query-result>')
        result = profile_window(xml, 5, 100, 103, True, 10)
        self.assertEqual((result["samples"], result["sampled_cpu_ms"]), (2, 1.75))
        self.assertEqual(result["self"], [{"symbol": "layout", "binary": "UIKit", "sampled_ms": 1.75}])
        self.assertEqual(result["inclusive"][-1],
                         {"symbol": "render", "binary": "FestivalMobile", "sampled_ms": 1.75})
        with self.assertRaisesRegex(ValueError, "No running samples"):
            profile_window(xml, 5, 80, 100, True, 10)

    def test_window_requires_timestamp_pid_and_weight_not_an_implied_sample_period(self):
        with self.assertRaisesRegex(ValueError, "Missing Time Profiler fields"):
            profile_window(TRACE, 1, 0, 10, False, 3)


def lifetime_table(rows):
    """A ``coreanimation-lifetime-interval`` export: ``(start, duration, swap, render, hitch, type)`` rows in ns."""
    columns = ("start", "duration", "swap-id", "render-duration", "hitch-duration", "type-label", "narrative")
    schema = "".join(f"<col><mnemonic>{name}</mnemonic></col>" for name in columns)
    body, next_id = "", 1
    for start, duration, swap, render, hitch, label in rows:
        cells = [f'<start-time id="{next_id}">{start}</start-time>', f'<duration id="{next_id + 1}">{duration}</duration>',
                 f'<uint32 id="{next_id + 2}">{swap}</uint32>' if swap else "<sentinel/>",
                 f'<duration id="{next_id + 3}">{render}</duration>' if render else "<sentinel/>",
                 f'<duration id="{next_id + 4}">{hitch}</duration>' if hitch else "<sentinel/>",
                 f'<string id="{next_id + 5}">{label}</string>' if label else "<sentinel/>",
                 f'<formatted-label id="{next_id + 6}" fmt="Frame {swap}"><narrative-text>: x</narrative-text></formatted-label>']
        body += "<row>" + "".join(cells) + "</row>"
        next_id += 7
    return f'<trace-query-result><node><schema name="t">{schema}</schema>{body}</node></trace-query-result>'


class FrameLifetimeTests(unittest.TestCase):
    MS = 1_000_000

    def frames(self, ends_ms, render_ms=3):
        """Frames presented at ``ends_ms``, each with a 25 ms lifetime."""
        return [(int((end - 25) * self.MS), 25 * self.MS, 100 + i, int(render_ms * self.MS), 0, None)
                for i, end in enumerate(ends_ms)]

    def test_table_resolves_references_sentinels_and_formatted_labels(self):
        xml = ('<trace-query-result><node><schema name="t"><col><mnemonic>start</mnemonic></col>'
               '<col><mnemonic>duration</mnemonic></col><col><mnemonic>narrative</mnemonic></col></schema>'
               '<row><start-time id="1">10</start-time><duration id="2">5</duration><sentinel/></row>'
               '<row><start-time id="3">20</start-time><duration ref="2"/>'
               '<formatted-label id="4" fmt="Frame 9: on-time"><n>x</n></formatted-label></row>'
               '</node></trace-query-result>')
        self.assertEqual(read_trace_table(xml), [{"start": "10", "duration": "5", "narrative": None},
                                                 {"start": "20", "duration": "5", "narrative": "Frame 9: on-time"}])
        with self.assertRaisesRegex(ValueError, "Unknown Instruments XML reference"):
            read_trace_table(xml.replace('ref="2"', 'ref="77"'))
        with self.assertRaisesRegex(ValueError, "schema"):
            read_trace_table("<trace-query-result><node/></trace-query-result>")

    def test_presentation_is_lifetime_end_and_skips_frames_never_swapped(self):
        rows = self.frames([100, 108.333]) + [(0, 25 * self.MS, None, 0, 0, None)]
        frames = frame_presentations(read_trace_table(lifetime_table(rows)))
        self.assertEqual([f["presented_ns"] for f in frames], [100 * self.MS, 108_333_000])
        self.assertEqual((frames[0]["swap_id"], frames[0]["render_ms"], frames[0]["hitch_ms"]), ("100", 3.0, 0.0))
        self.assertEqual(frames[0]["lifetime_start_ns"], 75 * self.MS)
        self.assertIsNone(frames[0]["render_start_ns"])

    def test_presentation_retains_lifetime_and_render_starts(self):
        frame = frame_presentations([{
            "start": "101000000",
            "duration": "25000000",
            "render-start": "109000000",
            "render-duration": "8000000",
            "swap-id": "9",
            "hitch-duration": None,
            "type-label": None,
            "narrative": None,
        }])[0]

        self.assertEqual(frame["lifetime_start_ns"], 101_000_000)
        self.assertEqual(frame["render_start_ns"], 109_000_000)

    def test_a_dropped_swap_export_row_does_not_become_a_gap(self):
        # Twelve frames 8.333 ms apart; the swap export lost four in a row (what the physical Duo captures show).
        ends = [100 + 8.333 * i for i in range(12)]
        lifetimes = read_trace_table(lifetime_table(self.frames(ends)))
        swaps = [{"swap-id": str(100 + i)} for i in range(12) if i not in (4, 5, 6, 7)]
        self.assertEqual(missing_swap_rows(lifetimes, swaps), {"frames": 12, "missing": 4, "longest_burst": 4})
        summary = summarize_frames(frame_presentations(lifetimes))
        self.assertEqual((summary["intervals"], summary["intervals_over_budget"]), (11, 0))
        self.assertEqual(summary["interval_max_ms"], 8.33)
        self.assertEqual(summary["cadence_ms"], {"8.3": 11})

    def test_summary_reports_cadence_render_cost_and_hitch_types_inside_the_window_only(self):
        rows = (self.frames([100, 112.5, 125, 137.5], render_ms=10)          # 80 Hz, render over one 120 Hz period
                + [(int(150 * self.MS), int(50 * self.MS), 900, int(10.5 * self.MS), int(16.7 * self.MS),
                    "Complex Layer Tree")]                                      # presented at 200 ms, outside the window
                + self.frames([154.167], render_ms=4))
        frames = frame_presentations(read_trace_table(lifetime_table(rows)))
        window = summarize_frames(frames, 100 * self.MS, 160 * self.MS)
        self.assertEqual(window["cadence_ms"], {"12.5": 3, "16.7": 1})
        self.assertEqual((window["interval_p50_ms"], window["interval_p95_ms"]), (12.5, 16.67))
        self.assertEqual(window["intervals_over_budget"], 4)
        self.assertEqual((window["render_p50_ms"], window["render_over_budget"], window["render_frames"]), (10.0, 4, 5))
        self.assertEqual((window["hitch_ms"], window["hitches"]), (0, []))
        whole = summarize_frames(frames)
        self.assertEqual(whole["hitches"], [{"at_ns": 200 * self.MS, "hitch_ms": 16.7,
                                             "type": "Complex Layer Tree", "render_ms": 10.5}])
        self.assertEqual(summarize_frames(frames, 0, 50 * self.MS)["frames"], 0)


class SealedScrollTests(unittest.TestCase):
    """Public p99 is a property of each complete post-seal pass, never of pooled intervals."""

    def setUp(self):
        self.page, self.controller = "global-search-songs", "UKGlobalSearchViewController"
        self.clock = [{"update-time": "0", "mabs-epoch": "0", "timebase-info": "1/1"}]
        self.counts = ("admitted=4\tservice_reads=2\timage_reads=2\tservice_bytes=500\timage_bytes=900"
                       "\tinflight=0\tpolicy_denials=0\tsealed=true\tsearch_admissions=0\tsearch_replies=0")
        self.frames = []
        self.lines = [f"render-sealed\t1\t{self.counts}"]
        for i, count in enumerate([700, 699], 1):
            start = 10**10 * i
            tick = start
            self.frames.append({"presented_ns": tick, "hitch_ms": 0})
            for gap in [8_333_333] * (count - 7) + [16_666_667] * 7:
                tick += gap
                self.frames.append({"presented_ns": tick, "hitch_ms": 0})
            self.lines.append(f"journey-motion\tpage={self.page}\tcontroller={self.controller}\tpass={i}\trows=10"
                              f"\tqualified_art=true\tno_op=0\trange_y=750\ttravelled=5300\tmach_t0={start}"
                              f"\tmach_t1={tick + 1}\t{self.counts}")
        self.lines.append(f"journey-end\t{tick + 2}")

    def grade(self, lines):
        return sealed_scroll_passes("\n".join(lines), self.clock, self.frames, self.page, self.controller, {})

    def test_seventh_late_interval_depends_on_each_pass_count(self):
        first, second = self.grade(self.lines)
        self.assertEqual((first["p99_ns"], first["late"], first["within_budget"]), (8_333_333, 7, True))
        self.assertEqual((second["p99_ns"], second["late"], second["within_budget"]), (16_666_667, 7, False))

    def test_successful_reply_count_is_not_proof_of_zero_search_admissions(self):
        for altered in ([line.replace("\tsearch_admissions=0", "") for line in self.lines],
                        [line.replace("search_admissions=0", "search_admissions=2") for line in self.lines]):
            with self.subTest(altered=altered[0]), self.assertRaises(ValueError):
                self.grade(altered)

    def test_invalid_partial_or_unsealed_evidence_cannot_pass(self):
        for bad in ([*self.lines, "render-invalid\tpresentation-changed"],
                    self.lines[:2] + self.lines[3:],
                    [self.lines[1], self.lines[0], *self.lines[2:]],
                    [*self.lines[:2], self.lines[2].replace("admitted=4", "admitted=5"), self.lines[-1]],
                    [*self.lines[:2], self.lines[2].replace("travelled=5300", "travelled=inf"), self.lines[-1]],
                    [*self.lines[:2], self.lines[2].replace("qualified_art=true", "qualified_art=false"), self.lines[-1]]):
            with self.subTest(last=bad[-1]), self.assertRaises(ValueError):
                self.grade(bad)


if __name__ == "__main__":
    unittest.main()
