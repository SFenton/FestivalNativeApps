"""Passive per-page evidence must not mix pages, pool short drags or credit idle frames."""

import unittest
import xml.etree.ElementTree as ET

from tools.live_scroll_observation import coverage, decode_drags, grade


class ObservationTests(unittest.TestCase):
    def setUp(self):
        self.budget = 8_333_333
        self.frames = [{"presented_ns": self.budget * n, "swap_id": str(n), "render_ms": None,
                        "hitch_ms": 0.0, "hitch_type": None} for n in range(1, 1500)]
        self.swaps = [{"swap-id": f["swap_id"], "hid-time": str(f["presented_ns"] - 150_000),
                       "timestamp": str(f["presented_ns"])} for f in self.frames]

    def drag(self, start, end, route=2, token="12", travel=600):
        return [(start * self.budget, token, route, "Begin", False, 0),
                (end * self.budget, token, route, "End", True, travel)]

    def test_idle_unknown_and_insufficient_pages_do_not_share_samples(self):
        self.assertEqual(grade([], self.frames, []), {})
        events = self.drag(10, 340) + self.drag(400, 730, route=3) + self.drag(800, 1130, travel=-620)
        pages = grade(events, self.frames, self.swaps)
        self.assertEqual({k: p["status"] for k, p in pages.items()}, {2:"inconclusive", 3:"inconclusive"})

    def test_three_separate_qualified_windows_include_a_reversal(self):
        events = self.drag(10, 340) + self.drag(400, 730) + self.drag(800, 1130, travel=-620)
        self.assertEqual(grade(events, self.frames, [])[2]["status"], "inconclusive")
        pages = grade(events, self.frames, self.swaps)
        self.assertEqual(pages[2]["status"], "pass")
        self.assertEqual(coverage(pages)["status"], "incomplete")
        self.assertNotIn("full-rankings", coverage(pages)["not_observed"])
        self.assertIn("songs", coverage(pages)["not_observed"])
        self.assertEqual([w["interval_count"] for w in pages[2]["windows"]], [329] * 3)
        self.assertEqual(sum(w["late_count"] for w in pages[2]["windows"]), 0)
        events += self.drag(1200, 1210)
        self.assertEqual(grade(events, self.frames, self.swaps)[2]["status"], "inconclusive")

    def test_missing_cancellation_or_overlapping_route_disqualifies(self):
        events = self.drag(10, 340) + self.drag(400, 730) + self.drag(800, 1130, travel=-620)
        self.assertIn("unpaired-end", grade(events[1:], self.frames, [])[2]["issues"])
        self.assertIn("unpaired-begin", grade(events[:-1], self.frames, [])[2]["issues"])
        plus = sorted(events + self.drag(100, 110, route=3, token="13"))
        self.assertEqual({v["status"] for v in grade(plus, self.frames, []).values()}, {"inconclusive"})
        cancelled = [*events[:-1], (*events[-1][:4], False, -620)]
        self.assertIn("cancelled-or-no-travel", grade(cancelled, self.frames, [])[2]["issues"])

    def test_scoped_xcode_formatted_negative_travel_preserves_reversal(self):
        image = "DF95C146-E59B-3D3D-A044-558D4253E5A5"
        cols = ("time", "process", "event-type", "name", "subsystem", "category", "identifier", "message", "emit-location")
        node = ET.fromstring("<node><schema/></node>")
        for col in cols:
            ET.SubElement(ET.SubElement(node.find("schema"), "col"), "mnemonic").text = col
        node.append(ET.fromstring(f"""<row><event-time>42</event-time><process><pid>12</pid></process>
            <event-type>End</event-type><string>NativePageDrag</string><string>com.sfenton.fst.page-scroll</string>
            <string>DynamicTracing</string><uint64>4</uint64>
            <os-log-metadata fmt="route=2 completed=1 travel=18,446,744,073,709,551,015"/>
            <return-location><uuid>{image}</uuid></return-location></row>"""))
        raw = ET.Element("trace-query-result")
        raw.append(node)
        encoded = ET.tostring(raw)
        self.assertEqual(decode_drags(encoded, 12, image), [(42, "4", 2, "End", True, -601)])
        self.assertEqual(decode_drags(encoded, 13, image), [])
        with self.assertRaises(ValueError):
            decode_drags(encoded, 12, "00000000-0000-0000-0000-000000000000")
