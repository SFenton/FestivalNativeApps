"""Verify retail identity and the privacy boundary of the live Suggestions host."""

import io
import math
import unittest
from contextlib import redirect_stderr
from unittest.mock import patch
import xml.etree.ElementTree as ET
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile

from tools import live_suggestions_capture as capture
from tools.live_flick_score import PAGES, driver_terminal_score
from tools.tests.test_live_flick_score import write_capture


class ReportTests(unittest.TestCase):
    def test_device_perf_accepts_only_authorized_wired_iphone_targets(self):
        for udid, model in capture.AUTHORIZED_PERF_DEVICES.items():
            with self.subTest(udid=udid), patch.object(
                capture,
                "device_info",
                return_value={
                    "hardwareProperties": {
                        "marketingName": model,
                        "udid": udid.upper(),
                    },
                    "connectionProperties": {"transportType": "USB"},
                },
            ):
                self.assertEqual(capture.require_usb_pro(udid.upper()), model)
        with self.assertRaisesRegex(capture.CaptureError, "authorized physical"):
            capture.require_usb_pro("00000000-0000000000000000")

    def test_duo_accepts_generic_marketing_name_only_for_its_udid(self):
        duo, pro = "00008160-000E30D934C00036", "00008160-00022D8230914036"
        for udid, expected in ((duo, "iPhone Duo"), (pro, None)):
            with self.subTest(udid=udid), patch.object(
                capture,
                "device_info",
                return_value={
                    "hardwareProperties": {"marketingName": "iPhone", "udid": udid},
                    "connectionProperties": {"transportType": "wired"},
                },
            ):
                if expected:
                    self.assertEqual(capture.require_usb_pro(udid), expected)
                else:
                    with self.assertRaisesRegex(capture.CaptureError, "identity"):
                        capture.require_usb_pro(udid)

    def test_transition_plan_uses_actions_instead_of_scroll_gestures(self):
        sheet = capture.validated_gesture_plan(
            None, workload="sheet-cycle", page="songs-filter"
        )
        self.assertEqual(sheet["workload"], "sheet-cycle")
        self.assertEqual(sheet["action_count"], 10)
        self.assertEqual(sheet["gestures"], [])
        with self.assertRaises(capture.CaptureError):
            capture.validated_gesture_plan(
                None, workload="toggle-cycle", page="songs-sort"
            )
        toggle = capture.validated_gesture_plan(
            None,
            workload="toggle-cycle",
            page="songs-sort",
            control="fst.songs.sort.direction.descending",
        )
        self.assertEqual(toggle["action_count"], 64)
        self.assertEqual(
            capture.transition_marker_count(
                toggle["workload"], toggle["action_count"]
            ),
            64,
        )
        self.assertEqual(
            capture.transition_marker_count(
                sheet["workload"], sheet["action_count"]
            ),
            20,
        )
        self.assertEqual(
            toggle["control"], "fst.songs.sort.direction.descending"
        )
        subpage = capture.validated_gesture_plan(
            None,
            workload="subpage-cycle",
            page="songs-filter-sub:score.individual",
        )
        self.assertEqual(subpage["workload"], "subpage-cycle")
        self.assertEqual(subpage["action_count"], 10)
        self.assertEqual(subpage["gestures"], [])
        with self.assertRaisesRegex(
            capture.CaptureError, "requires songs-filter-sub"
        ):
            capture.validated_gesture_plan(
                None, workload="subpage-cycle", page="songs-filter"
            )
        subpage_toggle = capture.validated_gesture_plan(
            None,
            workload="toggle-cycle",
            page="songs-filter-sub:shop",
            control="fst.songs.filter.shop-available",
        )
        self.assertEqual(subpage_toggle["workload"], "toggle-cycle")
        self.assertEqual(
            subpage_toggle["control"], "fst.songs.filter.shop-available"
        )
        with self.assertRaisesRegex(
            capture.CaptureError, "subpage-cycle or toggle-cycle"
        ):
            capture.validated_gesture_plan(
                None,
                workload="sheet-cycle",
                page="songs-filter-sub:year",
            )

    def test_gesture_plan_accepts_sustained_drags_and_rejects_short_work(self):
        plan = {
            "workload": "sustained-drags",
            "gestures": [{
                "direction": "forward",
                "start_y": 0.9,
                "end_y": 0.1,
                "velocity": 400,
                "press_duration": 0.05,
                "hold_duration": 0,
            }],
        }
        self.assertEqual(
            capture.validated_gesture_plan(plan),
            {**plan, "dwell_duration": 0},
        )
        plan["gestures"][0]["end_y"] = 0.8
        with self.assertRaisesRegex(capture.CaptureError, "out of bounds"):
            capture.validated_gesture_plan(plan)

    def test_deep_flick_plan_has_realistic_chained_contacts(self):
        plan = capture.validated_gesture_plan(None, workload="deep-flicks")

        self.assertEqual(plan["dwell_duration"], 0)
        self.assertEqual(len(plan["gestures"]), 18)
        self.assertEqual(
            [gesture["direction"] for gesture in plan["gestures"]],
            ["forward"] * 14 + ["reverse"] * 4,
        )
        self.assertTrue(all(gesture["velocity"] == 4_500 for gesture in plan["gestures"]))
        self.assertTrue(all(gesture["gap_after"] == 0.3 for gesture in plan["gestures"]))
        self.assertTrue(all(gesture["press_duration"] == 0.01 for gesture in plan["gestures"]))
        self.assertTrue(all(
            0.12 <= (
                abs(gesture["end_y"] - gesture["start_y"]) * 700 / gesture["velocity"]
            ) <= 0.16
            for gesture in plan["gestures"]
        ))

    def test_sheet_gestures_start_in_the_scroll_gutter_not_control_content(self):
        for page in ("songs-sort", "songs-filter-sub:score.individual"):
            with self.subTest(page=page):
                plan = capture.validated_gesture_plan(
                    None, workload="flicks", page=page
                )
                self.assertTrue(
                    all(
                        gesture["horizontal_fraction"] == 0.02
                        for gesture in plan["gestures"]
                    )
                )
                self.assertTrue(
                    all(
                        (gesture["start_y"], gesture["end_y"]) in {
                            (0.8, 0.25), (0.25, 0.8)
                        }
                        for gesture in plan["gestures"]
                    )
                )

    def test_notifications_deep_flicks_keep_contact_sample_margin(self):
        plan = capture.validated_gesture_plan(
            None, workload="deep-flicks", page="notifications"
        )

        self.assertEqual(len(plan["gestures"]), 18)
        self.assertTrue(all(gesture["velocity"] == 3_800 for gesture in plan["gestures"]))
        modeled_intervals = sum(
            abs(gesture["end_y"] - gesture["start_y"]) * 700
            / gesture["velocity"] * 120
            for gesture in plan["gestures"]
        )
        self.assertGreaterEqual(modeled_intervals, 330)

    def test_search_deep_flicks_keep_contact_sample_margin(self):
        for page in ("search", "global-search"):
            with self.subTest(page=page):
                plan = capture.validated_gesture_plan(
                    None, workload="deep-flicks", page=page
                )

                self.assertEqual(len(plan["gestures"]), 18)
                self.assertTrue(
                    all(gesture["velocity"] == 3_000 for gesture in plan["gestures"])
                )
                modeled_intervals = sum(
                    abs(gesture["end_y"] - gesture["start_y"]) * 700
                    / gesture["velocity"] * 120
                    for gesture in plan["gestures"]
                )
                self.assertGreaterEqual(modeled_intervals, 330)

    def test_song_leaderboard_deep_flicks_leave_fast_coast_runway(self):
        plan = capture.validated_gesture_plan(
            None, workload="deep-flicks", page="song-leaderboard"
        )

        self.assertEqual(
            [gesture["direction"] for gesture in plan["gestures"]],
            ["forward"] * 14 + ["reverse"] * 4,
        )
        self.assertTrue(
            all(gesture["velocity"] == 3_000 for gesture in plan["gestures"])
        )
        for gesture in plan["gestures"][:14]:
            self.assertEqual((gesture["start_y"], gesture["end_y"]), (0.74, 0.10))
        for gesture in plan["gestures"][14:]:
            self.assertEqual((gesture["start_y"], gesture["end_y"]), (0.10, 0.74))

        viewport = 862
        scroll_range = 789
        travel = 0.64 * viewport
        runway = scroll_range - travel
        release_velocity = 3_000 * 0.973
        boundary_ms = (
            math.log(1 - runway / (0.4995 * release_velocity))
            / math.log(0.998)
        )
        graded_contact_intervals = 18 * (travel / 3_000 * 120 - 2.5)
        fast_coast_intervals = 18 * (math.floor(boundary_ms / (1_000 / 120)) - 1)

        self.assertGreaterEqual(graded_contact_intervals, 350)
        self.assertGreaterEqual(runway, 200)
        self.assertGreaterEqual(boundary_ms, 60)
        self.assertGreaterEqual(fast_coast_intervals, 160)

    def test_other_deep_flick_plans_keep_the_existing_generated_bytes(self):
        directions = ["forward"] * 14 + ["reverse"] * 4
        for page in capture.PAGE_NAMES:
            if page == "song-leaderboard" or page in capture.SHEET_PAGE_NAMES:
                continue
            with self.subTest(page=page):
                canonical = capture.canonical_page(page)
                velocity = {
                    "notifications": 3_800.0,
                    "global-search": 3_000.0,
                }.get(canonical, 4_500.0)
                expected = {
                    "workload": "deep-flicks",
                    "dwell_duration": 0.0,
                    "gestures": [
                        {
                            "direction": direction,
                            "start_y": 0.94 if direction == "forward" else 0.07,
                            "end_y": 0.07 if direction == "forward" else 0.94,
                            "velocity": velocity,
                            "press_duration": 0.01,
                            "hold_duration": 0,
                            "gap_after": 0.3,
                        }
                        for direction in directions
                    ],
                }
                actual = capture.validated_gesture_plan(
                    None, workload="deep-flicks", page=page
                )
                self.assertEqual(
                    json.dumps(actual, sort_keys=True, separators=(",", ":")),
                    json.dumps(expected, sort_keys=True, separators=(",", ":")),
                )

    def test_gesture_plan_encodes_and_bounds_dwell_duration(self):
        plan = capture.validated_gesture_plan(
            None,
            pattern="forward",
            workload="deep-flicks",
            dwell_ms=80,
        )
        self.assertEqual(plan["dwell_duration"], 0.08)
        with self.assertRaisesRegex(capture.CaptureError, "0-300"):
            capture.validated_gesture_plan(
                None,
                pattern="forward",
                workload="deep-flicks",
                dwell_ms=301,
            )

    def test_only_complete_private_output_is_published_and_never_replaced(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "report.json"
            with self.assertRaises(ValueError):
                capture.save_report(path, {"p99": float("nan")})
            self.assertFalse(path.exists())
            capture.save_report(path, {"status": "miss"})
            with self.assertRaises(FileExistsError):
                capture.save_report(path, {"status": "pass"})
            self.assertEqual(json.loads(path.read_text()), {"status": "miss"})
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual(list(path.parent.iterdir()), [path])

    def test_inapp_receipt_preserves_the_existing_scorer_schema(self):
        plan = capture.validated_gesture_plan(
            None, pattern="forward", velocity=700, workload="flicks"
        )
        receipt = {
            "version": 2,
            "page": "songs",
            "gestures": [{
                "index": 1,
                "direction": "forward",
                "start_mach": 10,
                "end_mach": 20,
                "moved": True,
            }],
            "conditions": [{"thermal": 0, "low_power": False}],
        }
        with tempfile.TemporaryDirectory() as directory:
            conditions = capture.write_inapp_receipt(
                receipt, Path(directory), page="songs", plan=plan
            )
            self.assertEqual(conditions, receipt["conditions"])
            self.assertEqual(json.loads((Path(directory) / "gestures.json").read_text()), {
                "version": 2,
                "page": "songs",
                "gestures": receipt["gestures"],
            })

    def test_inapp_failure_writes_bounded_capture_diagnostic(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            with (
                patch.object(
                    capture,
                    "inapp_record",
                    side_effect=capture.CaptureError(
                        "In-app perf driver did not emit one ordered ready/complete pair."
                    ),
                ),
                redirect_stderr(io.StringIO()),
            ):
                status = capture.main([
                    "inapp-record",
                    "--device", "A",
                    "--page", "songs",
                    "--expected-marker-image-uuid",
                    "AABBCCDD-1122-3344-5566-001122334455",
                    "--output", str(output / "report.json"),
                    "--markdown", str(output / "report.md"),
                ])

            self.assertEqual(status, 2)
            diagnostic = json.loads(
                (output / "capture-diagnostics.json").read_text()
            )
            self.assertEqual(diagnostic, {
                "stage": "inapp-record",
                "error_type": "CaptureError",
                "reason": (
                    "In-app perf driver did not emit one ordered "
                    "ready/complete pair."
                ),
            })

    def test_search_alias_preserves_receipt_name_but_scores_the_shared_route(self):
        plan = capture.validated_gesture_plan(
            None, pattern="forward", velocity=700, workload="flicks"
        )
        receipt = {
            "version": 2,
            "page": "search",
            "gestures": [{
                "index": 1,
                "direction": "forward",
                "start_mach": 10,
                "end_mach": 20,
                "moved": True,
            }],
            "conditions": [{"thermal": 0, "low_power": False}],
        }
        self.assertEqual(capture.page_code("search"), capture.PAGE_CODES["global-search"])
        with tempfile.TemporaryDirectory() as directory:
            capture.write_inapp_receipt(
                receipt, Path(directory), page="search", plan=plan
            )
            scored = json.loads((Path(directory) / "gestures.json").read_text())
            self.assertEqual(scored["page"], "global-search")

    def test_inapp_scoring_sees_exported_commit_signposts_in_tmp(self):
        app = {
            "url": "/Applications/FestivalMobile.app",
            "version": "1.0",
            "bundleVersion": "1",
        }
        toc = b"""\
        <trace-toc>
          <run number="1">
            <info><target><process pid="42" type="launched"/></target></info>
          </run>
        </trace-toc>
        """
        run = ET.fromstring("""\
        <run number="1">
          <info><target><device os-version="18.0"/></target></info>
          <data>
            <table schema="coreanimation-lifetime-interval"
                   target-pid="SINGLE"/>
            <table schema="time-info" target-pid="SINGLE"/>
            <table schema="display-surface-swap" target-pid="SINGLE"/>
            <table schema="os-signpost" target-pid="SINGLE"
                   dynamic-tracing-enabled-subsystems="yes"/>
          </data>
        </run>
        """)
        raw = b"<trace-query-result><node/></trace-query-result>"

        class Recorder:
            returncode = 0

            def __init__(self, *args, stdout, **kwargs):
                stdout.write(b"ctrl-c to stop")
                stdout.flush()

            def poll(self):
                return None

        def exported(command, *_args, **_kwargs):
            return toc if "--toc" in command else raw if "--xpath" in command else b""

        with tempfile.TemporaryDirectory() as private:
            tmp = Path(private)

            def scored(directory):
                self.assertEqual(directory, tmp)
                self.assertEqual(
                    (directory / "os-signpost.xml").read_bytes(),
                    raw,
                )
                return {
                    "slow_interval_evidence": {
                        "commit_signposts": "available",
                    },
                }

            with (
                patch.object(
                    capture, "require_usb_pro", return_value="iPhone 18 Pro"
                ),
                patch.object(capture, "installed_app", return_value=app),
                patch.object(
                    capture,
                    "device_info",
                    return_value={"runningProcesses": []},
                ),
                patch.object(capture, "checked", side_effect=exported),
                patch.object(capture, "check_target", return_value=run),
                patch.object(capture, "named_events", return_value=[]),
                patch.object(
                    capture, "named_perf_readiness_events", return_value=[]
                ),
                patch.object(
                    capture, "named_perf_terminal_events", return_value=[]
                ),
                patch.object(
                    capture,
                    "named_page_intervals",
                    return_value={"coasts": []},
                ),
                patch.object(capture, "named_perf_events", return_value={}),
                patch.object(capture, "named_perf_receipt", return_value={}),
                patch.object(capture, "write_inapp_receipt", return_value=[]),
                patch.object(capture.subprocess, "Popen", Recorder),
                patch.object(capture, "INAPP_RECORD_SECONDS", 0),
                patch.object(capture, "INAPP_SAVE_GRACE_SECONDS", 0),
                patch("live_flick_score.score", side_effect=scored) as scorer,
            ):
                capture.inapp_record(
                    "A",
                    tmp,
                    page="songs",
                    plan={
                        "workload": "flicks",
                        "gestures": [{"direction": "forward"}],
                    },
                    expected_marker_uuid=(
                        "AABBCCDD-1122-3344-5566-001122334455"
                    ),
                )

            scorer.assert_called_once_with(tmp)

    def test_exported_xml_and_rescore_support_gzip_artifacts(self):
        with tempfile.TemporaryDirectory() as private:
            directory = Path(private)
            write_capture(directory)
            (directory / "capture-metadata.json").write_text(json.dumps({
                "surface": "suggestions",
                "driver": "inapp",
                "gesture_pattern": "forward,forward",
                "marker_image_uuids": ["AABBCCDD"],
            }))
            (directory / "perf-readiness.json").write_text("[]")
            compressed_source = directory / "coreanimation-lifetime-interval.xml"
            exports = directory / "exports"
            exports.mkdir()
            saved = exports / compressed_source.name
            compressed_source.rename(saved)
            capture.persist_exported_xml(
                saved, directory, threshold=saved.stat().st_size - 1
            )

            report = capture.rescore_capture(directory)

            self.assertEqual(report["cadence"]["status"], "pass")
            self.assertTrue(
                (directory / "coreanimation-lifetime-interval.xml.gz").is_file()
            )
            output = directory / "report.rescore.json"
            capture.save_report(output, report)
            self.assertEqual(json.loads(output.read_text()), report)

    def test_rescore_reports_missing_frame_export_without_a_traceback(self):
        with tempfile.TemporaryDirectory() as private:
            directory = Path(private)
            write_capture(directory)
            (directory / "coreanimation-lifetime-interval.xml").unlink()
            stderr = io.StringIO()

            with redirect_stderr(stderr):
                status = capture.main(["rescore", str(directory)])

            self.assertEqual(status, 2)
            self.assertIn(
                "Unscored: Cannot rescore: missing "
                "coreanimation-lifetime-interval.xml (or .gz).",
                stderr.getvalue(),
            )
            self.assertNotIn("Traceback", stderr.getvalue())

    def test_rescore_in_place_replaces_both_report_forms(self):
        with tempfile.TemporaryDirectory() as private:
            directory = Path(private)
            write_capture(directory)
            (directory / "capture-metadata.json").write_text(json.dumps({
                "surface": "suggestions",
                "driver": "inapp",
            }))
            (directory / "report.json").write_text(json.dumps({"cadence": {"status": "miss"}}))
            (directory / "report.md").write_text("old")

            status = capture.main(["rescore", str(directory), "--in-place"])

            self.assertEqual(status, 0)
            self.assertEqual(json.loads((directory / "report.json").read_text())["cadence"]["status"], "pass")
            self.assertIn("Status: `pass`", (directory / "report.md").read_text())

    def test_flick_harness_usage_exit_codes(self):
        root = Path(__file__).resolve().parents[2]
        script = root / "tools" / "ios_flick_ab.sh"
        for arguments in ([], ["HEAD"], ["--dry-run"]):
            with self.subTest(arguments=arguments):
                result = subprocess.run(
                    [str(script), *arguments], cwd=root, text=True, capture_output=True
                )
                self.assertEqual(result.returncode, 2)
                self.assertIn("Usage:", result.stderr)
        for option in ("-h", "--help"):
            with self.subTest(option=option):
                result = subprocess.run(
                    [str(script), option], cwd=root, text=True, capture_output=True
                )
                self.assertEqual(result.returncode, 0)
                self.assertIn("Usage:", result.stdout)

    def test_harness_uses_only_the_inapp_driver(self):
        root = Path(__file__).resolve().parents[2]
        script = root / "tools" / "ios_flick_ab.sh"
        common = [str(script), "--dry-run", "HEAD", "driver-argument-test", "--page", "songs"]
        inapp = subprocess.run(
            common, cwd=root, check=True, text=True, capture_output=True
        ).stdout
        legacy = subprocess.run(
            common + ["--driver", "xctest"], cwd=root,
            text=True, capture_output=True,
        )
        self.assertIn("driver=inapp", inapp)
        self.assertEqual(legacy.returncode, 2)
        self.assertIn("Unknown option: --driver", legacy.stderr)
        deep = subprocess.run(
            common + ["--workload", "deep-flicks"],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("flick_velocity=4500", deep)
        self.assertEqual(deep.count("forward"), 14)
        self.assertEqual(deep.count("reverse"), 4)
        notifications = subprocess.run(
            common + ["--page", "notifications", "--workload", "deep-flicks"],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("flick_velocity=3800", notifications)
        self.assertEqual(notifications.count("forward"), 14)
        search = subprocess.run(
            common + ["--page", "search", "--workload", "deep-flicks"],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("flick_velocity=3000", search)
        song_leaderboard = subprocess.run(
            common + ["--page", "song-leaderboard", "--workload", "deep-flicks"],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("flick_velocity=3000", song_leaderboard)
        dwell = subprocess.run(
            common + ["--workload", "deep-flicks", "--dwell-ms", "80"],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("dwell_ms=80", dwell)
        invalid_dwell = subprocess.run(
            common + ["--dwell-ms", "301"],
            cwd=root, text=True, capture_output=True,
        )
        self.assertEqual(invalid_dwell.returncode, 2)
        self.assertIn("between 0 and 300", invalid_dwell.stderr)
        trailing_dry_run = subprocess.run(
            [
                str(script), "HEAD", "driver-trailing-dry-run",
                "--page", "songs", "--dry-run",
            ],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("driver=inapp", trailing_dry_run)
        sheet = subprocess.run(
            common + ["--page", "songs-filter", "--workload", "sheet-cycle"],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("workload=sheet-cycle", sheet)
        toggle = subprocess.run(
            common + [
                "--page", "songs-sort", "--workload", "toggle-cycle",
                "--control", "fst.songs.sort.direction.descending",
            ],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("control=fst.songs.sort.direction.descending", toggle)
        missing_control = subprocess.run(
            common + ["--page", "songs-sort", "--workload", "toggle-cycle"],
            cwd=root, text=True, capture_output=True,
        )
        self.assertEqual(missing_control.returncode, 2)
        self.assertIn("toggle-cycle needs --control", missing_control.stderr)
        subpage_scroll = subprocess.run(
            common + [
                "--page", "songs-filter-sub:year",
                "--workload", "deep-flicks",
            ],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("page=songs-filter-sub:year", subpage_scroll)
        self.assertIn("flick_velocity=2000", subpage_scroll)
        self.assertEqual(subpage_scroll.count("forward"), 10)
        self.assertEqual(subpage_scroll.count("reverse"), 10)
        subpage_cycle = subprocess.run(
            common + [
                "--page", "songs-filter-sub:score.individual",
                "--workload", "subpage-cycle",
            ],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("page=songs-filter-sub:score.individual", subpage_cycle)
        self.assertIn("workload=subpage-cycle", subpage_cycle)
        subpage_toggle = subprocess.run(
            common + [
                "--page", "songs-filter-sub:shop",
                "--workload", "toggle-cycle",
                "--control", "fst.songs.filter.shop-available",
            ],
            cwd=root, check=True, text=True, capture_output=True,
        ).stdout
        self.assertIn("page=songs-filter-sub:shop", subpage_toggle)
        self.assertIn("workload=toggle-cycle", subpage_toggle)
        self.assertIn(
            "control=fst.songs.filter.shop-available", subpage_toggle
        )

    def test_harness_cleans_capture_builds_on_success_and_failure(self):
        root = Path(__file__).resolve().parents[2]
        script = (root / "tools" / "ios_flick_ab.sh").read_text()
        with tempfile.TemporaryDirectory() as directory:
            temp = Path(directory)
            output = temp / "captures"
            output.mkdir()
            self.assertIn('ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"', script)
            self.assertIn(
                'OUTPUT_ROOT="${FST_PERF_OUTPUT_ROOT:-'
                '$ROOT/apple/build/perf/flick-ab}"',
                script,
            )
            script = script.replace(
                'ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"',
                f"ROOT={shlex.quote(str(root))}",
            ).replace(
                'OUTPUT_ROOT="${FST_PERF_OUTPUT_ROOT:-'
                '$ROOT/apple/build/perf/flick-ab}"',
                f"OUTPUT_ROOT={shlex.quote(str(output))}",
            )
            harness = temp / "harness.sh"
            harness.write_text(script)
            bin_dir = temp / "bin"
            bin_dir.mkdir()
            stub = bin_dir / "stub"
            stub.write_text(f"""#!{sys.executable}
import json
import os
from pathlib import Path
import sys

name = Path(sys.argv[0]).name
run = Path(os.environ["FST_TEST_RUN"])
if name == "python3":
    if not sys.argv[1].endswith("/tools/devcap.py"):
        os.execv({sys.executable!r}, [{sys.executable!r}, *sys.argv[1:]])
    if "--pool" in sys.argv:
        binary = run / "derived-data/Build/Products/Release-iphoneos/FestivalMobile.app/FestivalMobile"
        binary.parent.mkdir(parents=True)
        binary.write_bytes(b"test binary")
        sys.exit(19 if os.environ.get("FST_TEST_FAIL") == "build" else 0)
    if not Path(os.environ["FST_FLICK_APP"]).is_dir():
        sys.exit(20)
    for artifact in ("report.md", "os-signpost.xml", "page-markers.json",
                     "frames.trace", "screenshot-before.png"):
        (run / artifact).write_text("0")
    report_status = os.environ.get("FST_TEST_REPORT_STATUS")
    (run / "report.json").write_text(
        json.dumps({{"cadence": {{"status": report_status or "pass"}}}})
    )
    (run / "capture.exit").write_text(
        os.environ.get("FST_TEST_CAPTURE_STATUS", "0")
    )
    sys.exit(19 if os.environ.get("FST_TEST_FAIL") == "capture" else 0)
elif name == "xcodegen":
    (run / "xcodegen-cache").mkdir()
    sys.exit(19 if os.environ.get("FST_TEST_FAIL") == "xcodegen" else 0)
elif name == "xcrun":
    print("UUID: 12345678-1234-1234-1234-123456789ABC (arm64) test")
""")
            stub.chmod(0o755)
            for name in ("python3", "xcodegen", "xcrun", "codesign", "rsync"):
                (bin_dir / name).symlink_to(stub)
            for failure, keep in ((None, False), ("capture", False), ("build", False),
                                  ("xcodegen", False), (None, True), ("capture", True)):
                with self.subTest(failure=failure, keep=keep):
                    label = f"{failure or 'success'}-{'keep' if keep else 'clean'}"
                    run = output / label
                    env = os.environ.copy()
                    env.update(PATH=f"{bin_dir}{os.pathsep}{env['PATH']}", FST_TEST_RUN=str(run))
                    env.pop("FST_PERF_KEEP_DERIVED_DATA", None)
                    env.pop("FST_TEST_FAIL", None)
                    env.pop("FST_TEST_CAPTURE_STATUS", None)
                    env.pop("FST_TEST_REPORT_STATUS", None)
                    if keep:
                        env["FST_PERF_KEEP_DERIVED_DATA"] = "1"
                    if failure:
                        env["FST_TEST_FAIL"] = failure
                    result = subprocess.run(
                        ["bash", str(harness), str(root), label],
                        cwd=root, env=env, text=True, capture_output=True,
                    )
                    self.assertEqual(result.returncode, 19 if failure else 0, result.stderr)
                    self.assertEqual((run / "derived-data").exists(), keep)
                    self.assertEqual((run / "xcodegen-cache").exists(), keep)
                    if failure != "xcodegen":
                        self.assertTrue((run / "build-release.log").exists())
                    if failure in (None, "capture"):
                        for artifact in ("identity.json", "report.json", "report.md", "os-signpost.xml",
                                         "page-markers.json", "frames.trace", "screenshot-before.png"):
                            self.assertTrue((run / artifact).exists(), artifact)

            na_label = "capture-status-not-applicable"
            na_run = output / na_label
            na_env = os.environ.copy()
            na_env.update(
                PATH=f"{bin_dir}{os.pathsep}{env['PATH']}",
                FST_TEST_RUN=str(na_run),
                FST_TEST_CAPTURE_STATUS="2",
                FST_TEST_REPORT_STATUS="not-applicable",
            )
            na_env.pop("FST_PERF_KEEP_DERIVED_DATA", None)
            na_env.pop("FST_TEST_FAIL", None)
            result = subprocess.run(
                ["bash", str(harness), str(root), na_label],
                cwd=root, env=na_env, text=True, capture_output=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("result=not-applicable", result.stdout)
            for capture_status, expected in (("1", 1), ("2", 2), ("invalid", 2)):
                with self.subTest(capture_status=capture_status):
                    label = f"capture-status-{capture_status}"
                    run = output / label
                    env = os.environ.copy()
                    env.update(
                        PATH=f"{bin_dir}{os.pathsep}{env['PATH']}",
                        FST_TEST_RUN=str(run),
                        FST_TEST_CAPTURE_STATUS=capture_status,
                    )
                    env.pop("FST_PERF_KEEP_DERIVED_DATA", None)
                    env.pop("FST_TEST_FAIL", None)
                    env.pop("FST_TEST_REPORT_STATUS", None)
                    result = subprocess.run(
                        ["bash", str(harness), str(root), label],
                        cwd=root, env=env, text=True, capture_output=True,
                    )
                    self.assertEqual(result.returncode, expected, result.stderr)
                    self.assertFalse((run / "derived-data").exists())
                    self.assertFalse((run / "xcodegen-cache").exists())
                    for artifact in (
                        "report.json", "report.md", "os-signpost.xml",
                        "page-markers.json", "frames.trace", "screenshot-before.png",
                    ):
                        self.assertTrue((run / artifact).exists(), artifact)


class TargetTests(unittest.TestCase):
    def setUp(self):
        self.container = "file:///private/var/containers/Bundle/Application/ABC/FestivalMobile.app/"
        self.root = ET.fromstring("""
            <trace-toc><run number="1"><info><target><device uuid="A" platform="iOS"/>
            <process pid="12"/></target></info><process pid="12"
            path="/var/containers/Bundle/Application/ABC/FestivalMobile.app"/>
            <data><table schema="coreanimation-lifetime-interval" target-pid="SINGLE"/>
            <table schema="coreanimation-lifetime-interval" target-pid="34"/>
            </data></run></trace-toc>""")

    def test_exact_container_and_scoped_frame_source(self):
        run = capture.check_target(self.root, "A", 12, self.container)
        self.assertIn('@target-pid="SINGLE"', capture.job_table(run, "coreanimation-lifetime-interval", 12))
        del run.find("data/table").attrib["target-pid"]
        with self.assertRaises(capture.CaptureError):
            capture.job_table(run, "coreanimation-lifetime-interval", 12)

    def test_wrong_device_recycled_pid_or_prefix_match_cannot_grade(self):
        for udid, pid, path in [("B", 12, self.container), ("A", 34, self.container),
                                ("A", 12, self.container.replace("ABC", "A"))]:
            with self.subTest(udid=udid, pid=pid), self.assertRaises(capture.CaptureError):
                capture.check_target(self.root, udid, pid, path)

class MarkerTests(unittest.TestCase):
    def test_host_page_codes_match_shared_native_route_order(self):
        self.assertEqual(tuple(capture.PAGE_CODES), PAGES)
        self.assertIn("search", capture.PAGE_NAMES)
        self.assertEqual(capture.page_code("search"), capture.page_code("global-search"))
        self.assertEqual(capture.page_code("songs-filter"), 26)
        self.assertEqual(capture.page_code("songs-sort"), 27)
        self.assertEqual(capture.page_code("suggestions-filter"), 28)
        self.assertEqual(capture.page_code("songs-filter-sub:year"), 29)
        self.assertFalse(capture.is_registered_page("songs-filter-sub"))
        self.assertFalse(capture.is_registered_page("songs-filter-sub:unknown"))

    def test_sheet_deep_flick_profile_is_finite_and_alternating(self):
        for page in ("songs-filter", "songs-filter-sub:year"):
            with self.subTest(page=page):
                plan = capture.validated_gesture_plan(
                    None, workload="deep-flicks", page=page
                )
                self.assertEqual(
                    [gesture["direction"] for gesture in plan["gestures"]],
                    ["forward", "reverse"] * 10,
                )
                self.assertTrue(all(
                    gesture["velocity"] == 2_000
                    and gesture["start_y"] == 0.80
                    and gesture["end_y"] == 0.25
                    for gesture in plan["gestures"][::2]
                ))

    def test_driver_readiness_markers_classify_a_bounded_timeout(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        cols = (
            "time", "process", "event-type", "name", "subsystem", "category",
            "message", "emit-location",
        )
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(
                ET.SubElement(node.find("schema"), "col"), "mnemonic"
            ).text = col
        for stamp, name, message in (
            (
                "10",
                "PerfDriverReadinessSatisfied",
                "page=26 waited_ms=350 scrollable=0",
            ),
            (
                "45000000000",
                "PerfDriverReadinessTimeout",
                "page=23 stage=5 waited_ms=45,000",
            ),
        ):
            node.append(ET.fromstring(f"""<row><event-time>{stamp}</event-time>
                <process><pid>12</pid></process><event-type>Event</event-type>
                <string>{name}</string><string>{capture.PAGE_SUBSYSTEM}</string>
                <string>DynamicTracing</string><string>{message}</string>
                <return-location><uuid>{image}</uuid></return-location></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)

        parsed = capture.named_perf_readiness_events(
            ET.tostring(root), 12, image
        )

        self.assertEqual(parsed, [{
            "time_ns": 10,
            "kind": "readiness-satisfied",
            "page": 26,
            "waited_ms": 350,
            "scrollable": False,
        }, {
            "time_ns": 45_000_000_000,
            "kind": "readiness-timeout",
            "page": 23,
            "stage": "content",
            "waited_ms": 45_000,
        }])

    def test_driver_failure_wins_over_unpaired_transition_interval(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        cols = (
            "time", "process", "event-type", "name", "subsystem", "category",
            "identifier", "message", "emit-location",
        )
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(
                ET.SubElement(node.find("schema"), "col"), "mnemonic"
            ).text = col
        rows = (
            (
                "10", "Begin", "PerfTransition", "1",
                "kind=2 index=1 thermal=0 low_power=0 maximum_fps=120 pose=0",
            ),
            (
                "20", "Event", "PerfFailed", "",
                "message=toggle-cycle could not find control "
                "fst.songs.filter.shop-available",
            ),
        )
        for stamp, event_type, name, identifier, message in rows:
            node.append(ET.fromstring(f"""<row><event-time>{stamp}</event-time>
                <process><pid>12</pid></process>
                <event-type>{event_type}</event-type><string>{name}</string>
                <string>{capture.PAGE_SUBSYSTEM}</string>
                <string>DynamicTracing</string><string>{identifier}</string>
                <string>{message}</string>
                <return-location><uuid>{image}</uuid></return-location></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)
        raw = ET.tostring(root)

        outcomes = capture.named_perf_terminal_events(raw, 12, image)
        report = driver_terminal_score("songs-filter-sub:shop", outcomes[0])
        with self.assertRaisesRegex(
            capture.CaptureError, "Missing in-app transition interval end"
        ):
            capture.named_perf_transitions(
                raw, 12, image, expected_count=12
            )

        self.assertEqual(report["status"], "inconclusive")
        self.assertEqual(report["driver_failure"], "failed")
        self.assertEqual(report["issues"], [
            "driver-failed: toggle-cycle could not find control "
            "fst.songs.filter.shop-available",
        ])

    def page_export(
        self,
        image="AABBCCDD-1122-3344-5566-001122334455",
        *,
        boundary=False,
        reset=False,
        reset_timed_out=False,
        reset_from="-2,400",
        reset_timeout=False,
        hold=False,
        hold_reason=3,
        range_prime=False,
        coast=True,
    ):
        cols = (
            "time", "process", "event-type", "name", "subsystem", "category",
            "identifier", "message", "emit-location",
        )
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(ET.SubElement(node.find("schema"), "col"), "mnemonic").text = col
        rows = [
            ("10", "Begin", "NativePageDrag", "7", "route=15"),
            ("20", "End", "NativePageDrag", "7", "route=15 completed=1 travel=180"),
        ]
        if coast:
            rows.extend([
                ("20", "Begin", "NativePageCoast", "8",
                 "route=15 velocity=1,250 rate=998,000"),
                ("30", "End", "NativePageCoast", "8",
                 "route=15 completed=1 direction=1 travel=720"),
            ])
        if boundary:
            rows.append((
                "25",
                "Event",
                "NativePageCoastBoundary",
                "8",
                "route=15",
            ))
        if reset:
            rows.append((
                "9",
                "Event",
                "PerfDriverReset",
                "",
                f"index=1 from_offset={reset_from} to_offset=1,200 "
                f"waited_ms=1,302 timed_out={int(reset_timed_out)}",
            ))
        if reset_timeout:
            rows.append((
                "8",
                "Event",
                "PerfDriverResetWaitTimeout",
                "",
                "index=1 waited_ms=2,001",
            ))
        if range_prime:
            rows.append((
                "5",
                "Event",
                "PerfRangePrimed",
                "",
                "index=0 before=591 after=735",
            ))
        if hold:
            rows.extend([
                ("20", "Begin", "NativeDragRateHold", "9", ""),
                (
                    "145",
                    "End",
                    "NativeDragRateHold",
                    "9",
                    f"reason={hold_reason} heldMs=125",
                ),
            ])
        for stamp, event_type, name, identifier, message in rows:
            node.append(ET.fromstring(f"""<row><event-time>{stamp}</event-time>
                <process><pid>12</pid></process><event-type>{event_type}</event-type>
                <string>{name}</string><string>{capture.PAGE_SUBSYSTEM}</string>
                <string>DynamicTracing</string><string>{identifier}</string>
                <string>{message}</string><return-location><uuid>{image}</uuid></return-location></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)
        return ET.tostring(root)

    def loading_export(self, image):
        cols = (
            "time", "process", "event-type", "name", "subsystem", "category",
            "identifier", "message", "emit-location",
        )
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(ET.SubElement(node.find("schema"), "col"), "mnemonic").text = col
        rows = [
            ("1", "PerfDeepForwardRangeWaitSatisfied",
             "index=1 waited_ms=40 required=2,800"),
            ("2", "PerfDeepForwardRangeWaitSatisfied",
             "index=2 waited_ms=120 required=2,800"),
            ("3", "PerfDeepForwardRangeWaitTimeout",
             "index=3 required=2,800 available=1,200"),
            ("4", "PerfSuggestionsClaim",
             "reason=4 remaining=2,800 runway=2,845"),
            ("5", "PerfSuggestionsClaim",
             "reason=5 remaining=1,200 runway=1,500"),
            ("6", "PerfSuggestionsBatchAppend",
             "added_height=2,200 remaining=1,000 velocity=2,500"),
            ("6", "PerfSuggestionsBatchAppend", ""),
            ("7", "PerfSuggestionsBatchAppend",
             "added_height=100 remaining=900 velocity=2,000"),
            ("8", "PerfSuggestionsBoundaryWithMore", "index=4"),
            ("9", "PerfSuggestionsClaim",
             "reason=7 remaining=0 runway=5,244"),
            ("10", "PerfSuggestionsLoadMoreFooter", ""),
        ]
        for stamp, name, message in rows:
            node.append(ET.fromstring(f"""<row><event-time>{stamp}</event-time>
                <process><pid>12</pid></process><event-type>Event</event-type>
                <string>{name}</string><string>{capture.PAGE_SUBSYSTEM}</string>
                <string>DynamicTracing</string><string></string>
                <string>{message}</string><return-location><uuid>{image}</uuid></return-location></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)
        return ET.tostring(root)

    def transition_export(self, image, kind=1):
        cols = (
            "time", "process", "event-type", "name", "subsystem", "category",
            "identifier", "message", "emit-location",
        )
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(ET.SubElement(node.find("schema"), "col"), "mnemonic").text = col
        for stamp, event_type, identifier, message in [
            ("10", "Begin", "1",
             f"kind={kind} index=1 thermal=0 low_power=0 maximum_fps=120 pose=2"),
            ("410000000", "End", "1", f"kind={kind} index=1"),
        ]:
            node.append(ET.fromstring(f"""<row><event-time>{stamp}</event-time>
                <process><pid>12</pid></process><event-type>{event_type}</event-type>
                <string>PerfTransition</string><string>{capture.PAGE_SUBSYSTEM}</string>
                <string>DynamicTracing</string><string>{identifier}</string>
                <string>{message}</string><return-location><uuid>{image}</uuid></return-location></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)
        return ET.tostring(root)

    def test_transition_markers_require_matching_kind_and_conditions(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        transitions, conditions = capture.named_perf_transitions(
            self.transition_export(image), 12, image, expected_count=1
        )
        self.assertEqual(transitions, [{
            "index": 1, "start_ns": 10, "end_ns": 410_000_000,
        }])
        self.assertEqual(conditions, [{
            "thermal": 0,
            "low_power": False,
            "maximum_frames_per_second": 120,
            "duo_pose": "unfolded",
        }])

    def test_transition_markers_carry_each_workload_kind(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        for kind, workload in ((1, "sheet-cycle"), (2, "toggle-cycle"), (3, "subpage-cycle")):
            with self.subTest(workload=workload):
                transitions, _ = capture.named_perf_transitions(
                    self.transition_export(image, kind=kind), 12, image,
                    expected_count=1, workload=workload,
                )
                self.assertEqual(len(transitions), 1)
        with self.assertRaisesRegex(capture.CaptureError, "kind does not match"):
            capture.named_perf_transitions(
                self.transition_export(image, kind=1), 12, image,
                expected_count=1, workload="subpage-cycle",
            )

    def test_suggestions_loading_metrics_are_bounded_and_anonymous(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        parsed = capture.named_suggestions_loading_metrics(
            self.loading_export(image), 12, image
        )
        self.assertEqual(parsed["range_waits"], {
            "count": 2, "p50_ms": 40, "max_ms": 120,
        })
        self.assertEqual(parsed["range_wait_timeouts"], 1)
        self.assertEqual(parsed["coast_boundary_hits_with_more"], 1)
        self.assertEqual(parsed["load_more_footer_shown"], 1)
        self.assertEqual(parsed["claims_by_reason"], {
            "fling": 1, "chain": 1, "boundary": 1,
        })
        self.assertEqual(parsed["append_to_boundary_ms"], {
            "count": 2, "p50": 400.0, "max": 450.0,
        })

    def test_shared_page_intervals_require_exact_uuid_and_numeric_contract(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        parsed = capture.named_page_intervals(
            self.page_export(image), 12, image, "suggestions"
        )
        self.assertEqual(parsed["contacts"][0]["travel"], 180)
        self.assertEqual(parsed["coasts"][0]["direction"], 1)
        self.assertEqual(parsed["coasts"][0]["release_velocity_pt_s"], 1_250)
        self.assertEqual(parsed["coasts"][0]["deceleration_rate_ppm"], 998_000)
        self.assertEqual(parsed["coasts"][0]["travel"], 720)
        self.assertEqual(parsed["version"], 4)
        self.assertEqual(parsed["boundaries"], [])
        self.assertEqual(parsed["resets"], [])
        self.assertEqual(parsed["reset_wait_timeouts"], [])
        self.assertNotIn("identifier", json.dumps(parsed))
        with self.assertRaisesRegex(capture.CaptureError, "marker image"):
            capture.named_page_intervals(
                self.page_export(image), 12, "00112233-4455-6677-8899-AABBCCDDEEFF",
                "suggestions",
            )

    def test_shared_page_intervals_preserve_a_contact_without_a_coast(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"

        parsed = capture.named_page_intervals(
            self.page_export(image, coast=False), 12, image, "suggestions"
        )

        self.assertEqual(parsed["contacts"][0]["travel"], 180)
        self.assertEqual(parsed["coasts"], [])

    def test_missing_contact_is_attributed_to_its_gesture_not_list_position(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        parsed = capture.named_page_intervals(
            self.page_export(image, coast=False),
            12,
            image,
            "suggestions",
            gesture_windows={
                1: {"start_ns": 9, "end_ns": 21},
                2: {"start_ns": 30, "end_ns": 40},
            },
        )

        self.assertEqual(parsed["contacts"][0]["index"], 1)
        self.assertEqual(parsed["missing_contact_gestures"], [2])
        self.assertEqual(parsed["coasts"], [])

    def test_shared_coast_boundary_is_attributed_by_signpost_identity(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"

        parsed = capture.named_page_intervals(
            self.page_export(image, boundary=True), 12, image, "suggestions"
        )

        self.assertEqual(parsed["boundaries"], [{
            "coast_index": 1,
            "time_ns": 25,
        }])

    def test_driver_reset_is_an_exact_target_authored_numeric_marker(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"

        parsed = capture.named_page_intervals(
            self.page_export(image, reset=True), 12, image, "suggestions"
        )

        self.assertEqual(parsed["resets"], [{
            "gesture_index": 1,
            "time_ns": 9,
            "from_offset_pt": -2_400,
            "to_offset_pt": 1_200,
            "waited_ms": 1_302,
            "timed_out": 0,
        }])

    def test_driver_range_prime_is_preserved_as_report_only_geometry(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"

        parsed = capture.named_page_intervals(
            self.page_export(image, range_prime=True), 12, image, "suggestions"
        )

        self.assertEqual(parsed["range_primes"], [{
            "gesture_index": 0,
            "time_ns": 5,
            "before_maximum_pt": 591,
            "after_maximum_pt": 735,
        }])

    def test_driver_reset_reads_xctrace_unsigned_negative_offset(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"

        parsed = capture.named_page_intervals(
            self.page_export(
                image, reset=True, reset_from="18,446,744,073,709,551,500"
            ),
            12,
            image,
            "suggestions",
        )

        self.assertEqual(parsed["resets"][0]["from_offset_pt"], -116)

    def test_driver_reset_timeout_is_an_exact_numeric_marker(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"

        parsed = capture.named_page_intervals(
            self.page_export(image, reset_timeout=True), 12, image, "suggestions"
        )

        self.assertEqual(parsed["reset_wait_timeouts"], [{
            "gesture_index": 1,
            "time_ns": 8,
            "waited_ms": 2_001,
        }])

    def test_native_drag_rate_hold_parses_numeric_release_diagnostic(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"

        parsed = capture.named_page_intervals(
            self.page_export(image, hold=True, hold_reason=3),
            12,
            image,
            "suggestions",
        )

        self.assertEqual(parsed["holds"], [{
            "coast_index": 1,
            "start_ns": 20,
            "end_ns": 145,
            "reason": 3,
            "held_ms": 125,
        }])

    def test_native_drag_rate_hold_without_a_coast_is_dropped(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"

        parsed = capture.named_page_intervals(
            self.page_export(image, hold=True, hold_reason=2, coast=False),
            12,
            image,
            "suggestions",
        )

        self.assertNotIn("holds", parsed)

    def test_native_drag_rate_hold_rejects_unknown_reasons(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"

        with self.assertRaisesRegex(capture.CaptureError, "hold end metadata"):
            capture.named_page_intervals(
                self.page_export(image, hold=True, hold_reason=8),
                12,
                image,
                "suggestions",
            )

    def test_timed_out_driver_reset_requires_its_timeout_marker(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        with self.assertRaisesRegex(capture.CaptureError, "no matching timeout"):
            capture.named_page_intervals(
                self.page_export(image, reset=True, reset_timed_out=True),
                12,
                image,
                "suggestions",
            )

        parsed = capture.named_page_intervals(
            self.page_export(
                image,
                reset=True,
                reset_timed_out=True,
                reset_timeout=True,
            ),
            12,
            image,
            "suggestions",
        )
        self.assertEqual(parsed["resets"][0]["timed_out"], 1)

    def test_scoped_marker_image_is_resolved_across_instruments_references(self):
        image = "aabbccdd-1122-3344-5566-001122334455"
        cols = ("time", "process", "event-type", "name", "subsystem", "category", "emit-location")
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(ET.SubElement(node.find("schema"), "col"), "mnemonic").text = col
        node.append(ET.fromstring(f"""<row><event-time>10</event-time><process><pid>3</pid></process>
            <event-type>Event</event-type><string>Other</string><string>{capture.SUBSYSTEM}</string>
            <string>DynamicTracing</string><return-location id="a"><uuid>{image}</uuid></return-location></row>"""))
        node.append(ET.fromstring(f"""<row><event-time>20</event-time><process><pid>12</pid></process>
            <event-type>Event</event-type><string>SuggestionsDragBegan</string><string>{capture.SUBSYSTEM}</string>
            <string>DynamicTracing</string><return-location ref="a"/></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)
        images = set()
        self.assertEqual(capture.named_events(ET.tostring(root), 12, images), [{"time_ns": 20, "kind": "began"}])
        self.assertEqual(images, {image.upper()})

    def test_perf_completion_accepts_an_exact_duplicate_terminal_export(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        cols = (
            "time", "process", "event-type", "name", "subsystem",
            "category", "emit-location",
        )
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(
                ET.SubElement(node.find("schema"), "col"), "mnemonic"
            ).text = col
        for stamp, name in (
            ("10", "PerfReady"),
            ("20", "PerfPlanComplete"),
            ("20", "PerfPlanComplete"),
        ):
            node.append(ET.fromstring(f"""<row><event-time>{stamp}</event-time>
                <process><pid>12</pid></process><event-type>Event</event-type>
                <string>{name}</string><string>{capture.PAGE_SUBSYSTEM}</string>
                <string>DynamicTracing</string>
                <return-location><uuid>{image}</uuid></return-location></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)

        self.assertEqual(
            capture.named_perf_events(ET.tostring(root), 12, image),
            [
                {"time_ns": 10, "kind": "ready"},
                {"time_ns": 20, "kind": "complete"},
            ],
        )

    def test_only_fixed_names_on_the_target_leave_the_trace(self):
        cols = ("time", "process", "event-type", "name", "subsystem", "category", "message")
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(ET.SubElement(node.find("schema"), "col"), "mnemonic").text = col
        row = ET.fromstring(f"""<row><event-time>90</event-time><process id="1"><pid>12</pid></process>
            <event-type id="2">Event</event-type><string>ArtworkReceived</string>
            <string id="3">{capture.SUBSYSTEM}</string><string id="4">DynamicTracing</string>
            <string>private data must stay local</string></row>""")
        node.append(row)
        for pid, name in [(12, "Unrecognized"), (34, "PublicationNotice"), (12, "PublicationReceived")]:
            proc = '<process ref="1"/>' if pid == 12 else '<process><pid>34</pid></process>'
            node.append(ET.fromstring(f"""<row><event-time>95</event-time>{proc}<event-type ref="2"/>
                <string>{name}</string><string ref="3"/><string ref="4"/><sentinel/></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)
        self.assertEqual(capture.named_events(ET.tostring(root), 12),
                         [{"time_ns": 90, "kind": "artwork"}, {"time_ns": 95, "kind": "publication"}])
        root.append(node)
        with self.assertRaises(capture.CaptureError):
            capture.named_events(ET.tostring(root), 12)

    def test_inapp_receipt_is_reconstructed_from_fixed_signposts(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        cols = (
            "time", "process", "event-type", "name", "subsystem", "category",
            "message", "emit-location",
        )
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(ET.SubElement(node.find("schema"), "col"), "mnemonic").text = col
        for stamp, name, message in (
            ("10", "PerfTouchGestureBegan",
             "index=1 direction=1 start_mach=14,000,000 thermal=0 low_power=0"),
            ("20", "PerfTouchGestureEnded", "index=1 end_mach=15,000,000"),
        ):
            node.append(ET.fromstring(f"""<row><event-time>{stamp}</event-time>
                <process><pid>12</pid></process><event-type>Event</event-type>
                <string>{name}</string><string>{capture.PAGE_SUBSYSTEM}</string>
                <string>DynamicTracing</string><string>{message}</string>
                <return-location><uuid>{image}</uuid></return-location></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)
        receipt = capture.named_perf_receipt(
            ET.tostring(root), 12, image, "suggestions"
        )
        self.assertEqual(receipt["gestures"], [{
            "index": 1,
            "direction": "forward",
            "start_mach": 14_000_000,
            "end_mach": 15_000_000,
            "moved": True,
        }])
        self.assertEqual(receipt["conditions"], [{"thermal": 0, "low_power": False}])

    def test_inapp_receipt_prefers_move_marker_and_falls_back_to_press_plan(self):
        image = "AABBCCDD-1122-3344-5566-001122334455"
        cols = (
            "time", "process", "event-type", "name", "subsystem", "category",
            "message", "emit-location",
        )
        plan = {
            "workload": "deep-flicks",
            "dwell_duration": 0.02,
            "gestures": [{
                "direction": "reverse",
                "start_y": 0.07,
                "end_y": 0.94,
                "velocity": 4_500,
                "press_duration": 0.005,
                "hold_duration": 0,
            }],
        }

        def receipt(marker):
            node = ET.fromstring("<node><schema/></node>")
            for col in cols:
                ET.SubElement(
                    ET.SubElement(node.find("schema"), "col"), "mnemonic"
                ).text = col
            rows = [
                (
                    "10",
                    "PerfTouchGestureBegan",
                    "index=1 direction=18,446,744,073,709,551,615 "
                    "start_mach=14,000,000 thermal=0 low_power=0",
                ),
            ]
            if marker:
                rows.append(("25000010", "PerfTouchMoveStarted", "index=1"))
            rows.append((
                "30000020",
                "PerfTouchGestureEnded",
                "index=1 end_mach=15,000,000",
            ))
            for stamp, name, message in rows:
                node.append(ET.fromstring(f"""<row><event-time>{stamp}</event-time>
                    <process><pid>12</pid></process><event-type>Event</event-type>
                    <string>{name}</string><string>{capture.PAGE_SUBSYSTEM}</string>
                    <string>DynamicTracing</string><string>{message}</string>
                    <return-location><uuid>{image}</uuid></return-location></row>"""))
            root = ET.Element("trace-query-result")
            root.append(node)
            return capture.named_perf_receipt(
                ET.tostring(root), 12, image, "songs", plan
            )

        exact = receipt(True)
        self.assertEqual(exact["version"], 3)
        self.assertEqual(exact["gestures"][0]["move_started_ns"], 25_000_010)
        self.assertEqual(exact["gestures"][0]["move_start_source"], "signpost")
        self.assertEqual(exact["gestures"][0]["direction"], "reverse")

        fallback = receipt(False)
        self.assertEqual(fallback["version"], 3)
        self.assertEqual(fallback["gestures"][0]["move_started_ns"], 25_000_010)
        self.assertEqual(fallback["gestures"][0]["move_start_source"], "fallback")
