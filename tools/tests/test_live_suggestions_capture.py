"""Verify retail identity and the privacy boundary of the live Suggestions host."""

import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET
import json
from pathlib import Path
import tempfile

from tools import live_suggestions_capture as capture
from tools import live_scroll_observation
from tools.live_flick_score import PAGES


class ReportTests(unittest.TestCase):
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
        self.assertEqual(capture.validated_gesture_plan(plan), plan)
        plan["gestures"][0]["end_y"] = 0.8
        with self.assertRaisesRegex(capture.CaptureError, "out of bounds"):
            capture.validated_gesture_plan(plan)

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

    def test_running_pid_must_come_from_the_installed_container(self):
        app = {"bundleIdentifier": capture.RETAIL, "url": self.container}
        processes = [{"processIdentifier": 27, "executable": self.container.replace("ABC", "OLD") + "FestivalMobile"}]

        def metadata(_, noun, *flags):
            if noun == "apps":
                return {"apps": [app]}
            self.assertEqual((noun, flags), ("processes", ()))
            return {"runningProcesses": processes}

        with patch.object(capture, "device_info", side_effect=metadata):
            with self.assertRaisesRegex(capture.CaptureError, "no attachable PID"):
                capture.installed_identity("A")
            processes.append({"processIdentifier": 42, "executable": self.container + "FestivalMobile"})
            self.assertEqual(capture.installed_identity("A"), (app, 42))

    def test_explicit_setup_starts_only_the_stopped_retail_bundle(self):
        app = {"bundleIdentifier": capture.RETAIL, "url": self.container}
        running = {"runningProcesses": [{"processIdentifier": 42, "executable": self.container + "FestivalMobile"}]}
        replies = [{"apps": [app]}, {"runningProcesses": []}, running, {"apps": [app]}, running]
        with patch.object(capture, "device_info", side_effect=replies), patch.object(capture, "checked") as launch:
            for _ in range(2):
                self.assertEqual(capture.installed_identity("A", launch_if_stopped=True), (app, 42))
            launch.assert_called_once()
            command = launch.call_args.args[0]
            self.assertEqual(command[-1], capture.RETAIL)
            self.assertNotIn("--terminate-existing", command)


class MarkerTests(unittest.TestCase):
    def test_host_page_codes_match_shared_native_route_order(self):
        self.assertEqual(tuple(capture.PAGE_CODES), PAGES)
        self.assertEqual(PAGES, live_scroll_observation.ROUTES)

    def page_export(self, image="AABBCCDD-1122-3344-5566-001122334455"):
        cols = (
            "time", "process", "event-type", "name", "subsystem", "category",
            "identifier", "message", "emit-location",
        )
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(ET.SubElement(node.find("schema"), "col"), "mnemonic").text = col
        rows = (
            ("10", "Begin", "NativePageDrag", "7", "route=15"),
            ("20", "End", "NativePageDrag", "7", "route=15 completed=1 travel=180"),
            ("20", "Begin", "NativePageCoast", "8",
             "route=15 velocity=1,250 rate=998,000"),
            ("30", "End", "NativePageCoast", "8",
             "route=15 completed=1 direction=1 travel=720"),
        )
        for stamp, event_type, name, identifier, message in rows:
            node.append(ET.fromstring(f"""<row><event-time>{stamp}</event-time>
                <process><pid>12</pid></process><event-type>{event_type}</event-type>
                <string>{name}</string><string>{capture.PAGE_SUBSYSTEM}</string>
                <string>DynamicTracing</string><string>{identifier}</string>
                <string>{message}</string><return-location><uuid>{image}</uuid></return-location></row>"""))
        root = ET.Element("trace-query-result")
        root.append(node)
        return ET.tostring(root)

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
        self.assertNotIn("identifier", json.dumps(parsed))
        with self.assertRaisesRegex(capture.CaptureError, "marker image"):
            capture.named_page_intervals(
                self.page_export(image), 12, "00112233-4455-6677-8899-AABBCCDDEEFF",
                "suggestions",
            )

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
