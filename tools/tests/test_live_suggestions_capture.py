"""Verify retail identity and the privacy boundary of the live Suggestions host."""

import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

from tools import live_suggestions_capture as capture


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
