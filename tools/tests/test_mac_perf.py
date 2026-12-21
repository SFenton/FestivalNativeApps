"""Offline native Mac probe policy, capture and rejection fixtures."""

import copy
import gzip
import hashlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

from tools import mac_perf, mac_perf_score
from tools.mac_perf_score import BUDGET_NS, EvidenceError, compare, grade, nearest_rank, numeric, preflight, read_json, valid_origin


def table(columns, rows):
    schema = "".join(f"<col><mnemonic>{key}</mnemonic></col>" for key in columns)
    body = "".join("<row>" + "".join("<sentinel/>" if value is None else f"<{key}>{value}</{key}>"
                                      for key, value in zip(columns, row)) + "</row>" for row in rows)
    return f'<trace-query-result><node><schema>{schema}</schema>{body}</node></trace-query-result>'


def capture(root, intervals=300, slow=0, gap=False, start_ns=100_000_000):
    root.mkdir()
    pid = 4242
    metadata = {
        "version": 1, "pid": pid, "page": "songs", "identifier": "fst.songs.list", "viewport": [1040, 680],
        "host": {"model": "Macmini9,1", "memory_bytes": 8 * 1024 ** 3, "cpu": "Apple M1"},
        "display": {"external": True, "connection": "DisplayPort", "fixed": True, "refresh_hz": 120, "vrr": False},
        "mode": "probe", "driver": "appkit-trackpad-v1", "thermal": "nominal", "low_power": False, "pressure": 1,
        "pressure_after": 1, "swap_before": 0, "swap_after": 0, "occluded": False, "fixture": True,
        "origin": "http://127.0.0.1:8765", "nonfixture_network": False,
        "executable": "/tmp/FestivalDesktop.app/Contents/MacOS/FestivalDesktop",
        "build": {"configuration": "Release", "optimized": True, "probe": True},
    }
    (root / "capture-metadata.json").write_text(json.dumps(metadata))
    (root / "trace-toc.xml").write_text('<trace-toc><run number="1"><info><target><process pid="4242"/></target></info>'
                                         '<data><table schema="coreanimation-lifetime-interval" target-pid="SINGLE"/></data></run></trace-toc>')
    (root / "time-info.xml").write_text(table(["mabs-epoch", "mct-epoch", "timebase-info", "update-time"],
                                              [("1000000000", "0", "1/1", "0")]))
    events, receipt, rows = [], [], []
    for phase_index, phase in enumerate(("contact", "coast") * 6):
        gesture = phase_index // 2 + 1
        start = start_ns + phase_index * 900_000_000
        frames = [start]
        count = intervals // 6 + int(gesture <= intervals % 6)
        for index in range(count):
            delta = 8_333_333
            if gesture == 6 and index >= count - slow:
                delta = BUDGET_NS + 1
            if gap and index == count // 2:
                delta = 30_000_000
            frames.append(frames[-1] + delta)
        end = frames[-1] + 1
        for i, frame in enumerate(frames):
            rows.append((frame - 2_000_000, 2_000_000, len(rows) + 1, "SINGLE"))
        events.extend([(start, f"AKPerf{phase.title()}Began", gesture), (end, f"AKPerf{phase.title()}Ended", gesture)])
        direction = 1 if gesture % 2 else -1
        travel = 434 if phase == "contact" else 470
        offset = (100 if direction == 1 else 1004) if phase == "contact" else receipt[-1]["end_offset"]
        receipt.append({"index": gesture, "phase": phase, "start_mach": start + 1_000_000_000,
                        "end_mach": end + 1_000_000_000, "travel": travel, "velocity": travel * 1e9 / (end - start),
                        "native_phases": [1, 4, 8] if phase == "contact" else [256, 1024, 2048],
                        "start_offset": offset, "end_offset": offset + direction * travel, "scroll_limit": 1200,
                        "direction": direction, "occluded": False})
    events.append((end + 1, "AKPerfComplete", 0))
    (root / "receipt.json").write_text(json.dumps({
        "version": 1, "page": "songs", "pid": pid, "windows": receipt, "error": None,
        "conditions": {"thermal": "nominal", "low_power": False},
    }))
    (root / "coreanimation-lifetime-interval.xml").write_text(table(["start", "duration", "swap-id", "target-pid"], rows))
    signposts(root, events)


def signposts(root, events):
    columns = ["time", "process", "event-type", "name", "subsystem", "message"]
    rows = [(stamp, f'<process><pid>4242</pid></process>', "Event", name,
             "com.sfenton.festivalscoretracker.mac.perf", f"index={index}") for stamp, name, index in events]
    schema = "".join(f"<col><mnemonic>{key}</mnemonic></col>" for key in columns)
    body = ""
    for stamp, process, event, name, subsystem, message in rows:
        body += f"<row><time>{stamp}</time>{process}<event-type>{event}</event-type><name>{name}</name><subsystem>{subsystem}</subsystem><message>{message}</message></row>"
    (root / "os-signpost.xml").write_text(f"<trace-query-result><node><schema>{schema}</schema>{body}</node></trace-query-result>")


def venue_capture(root, mode="probe", **kwargs):
    """Create a qualified venue fixture from the legacy capture helper."""
    capture(root, **kwargs)
    executable = "a" * 64
    manifest = root / "build-manifest.json"
    manifest.write_text(json.dumps({"bundle": {"executable_sha256": executable}}))
    metadata_file = root / "capture-metadata.json"
    metadata = json.loads(metadata_file.read_text())
    display = {"id": 1, "refresh_hz": 120.0, "external": True}
    profiler = {"external": [{"connection": "DisplayPort", "refresh_hz": 120.0, "vrr": False}]}
    metadata.update(venue="m1", mode=mode, ordinal=1, requested_page="songs", executable_sha256=executable,
                    display_before=display, display_after=display, profiler_before=profiler, profiler_after=profiler)
    metadata["build"].update(kind="release-equivalent", debug=False,
                             manifest_sha256=hashlib.sha256(manifest.read_bytes()).hexdigest())
    if mode == "probe":
        metadata.update(campaign_id="123456789abc4def8abcdef012345678", attempt=1)
    metadata_file.write_text(json.dumps(metadata))
    (root / "ready.json").write_text(json.dumps({"pid": metadata["pid"], "page": metadata["page"],
                                                  "driver": metadata["driver"],
                                                  "build": {"debug": False, "driver": True}}))
    receipt_file = root / "receipt.json"
    receipt = json.loads(receipt_file.read_text())
    sample = {"window_screen_id": 1, "scroll_screen_id": 1, "maximum_fps": 120,
              "minimum_refresh_interval": 1 / 120, "maximum_refresh_interval": 1 / 120,
              "cg_refresh_hz": 120.0, "active_displays": 1, "mirrored": False}
    receipt["screen_proof"] = {"samples": [dict(sample, at="ready"), dict(sample, at="end")],
                               "changed": False, "parameter_changes": 0}
    receipt_file.write_text(json.dumps(receipt))
    frame_file = root / "coreanimation-lifetime-interval.xml"
    tree = ET.parse(frame_file)
    node = tree.getroot().find("node")
    for key in ("display-id", "lifetime-id", "hitch-duration"):
        ET.SubElement(ET.SubElement(node.find("schema"), "col"), "mnemonic").text = key
    for index, row in enumerate(node.findall("row"), 1):
        ET.SubElement(row, "display-id").text = "1"
        ET.SubElement(row, "lifetime-id").text = str(index)
        ET.SubElement(row, "sentinel")
    tree.write(frame_file, encoding="unicode")
    return root


def strip(path):
    """Copy evidence and remove venue-only fields, preserving legacy keys."""
    destination = Path(tempfile.mkdtemp(prefix=path.name + "-strip-", dir=path.parent))
    shutil.copytree(path, destination, dirs_exist_ok=True)
    file = destination / "capture-metadata.json"
    metadata = json.loads(file.read_text())
    for key in ("venue", "ordinal", "campaign_id", "attempt", "executable_sha256",
                "display_before", "display_after", "profiler_before", "profiler_after"):
        metadata.pop(key, None)
    for key in ("kind", "debug", "manifest_sha256"):
        metadata["build"].pop(key, None)
    file.write_text(json.dumps(metadata))
    return destination


class CaptureTests(unittest.TestCase):
    def test_dynamic_markers_are_separate_from_the_standard_signpost_table(self):
        run = ET.fromstring('<run><data><table schema="os-signpost" target-pid="SINGLE"/>'
                            '<table schema="os-signpost" target-pid="SINGLE" '
                            f'dynamic-tracing-enabled-subsystems="{mac_perf.SIGNPOST}"/></data></run>')
        self.assertIn("@dynamic-tracing-enabled-subsystems", mac_perf.table_selector(run, "os-signpost", 42))
        run.find("data/table[2]").set("dynamic-tracing-enabled-subsystems", "unrelated")
        with self.assertRaises(EvidenceError):
            mac_perf.table_selector(run, "os-signpost", 42)

    def test_fixture_origin_is_explicit_numeric_and_nonfixture_is_never_allowed(self):
        for raw in ("http://127.0.0.1:8765", "http://127.2.3.4:1", "http://[::1]:65535"):
            self.assertEqual(mac_perf.fixture_origin(raw), raw)
            self.assertTrue(valid_origin(raw))
        for raw in ("https://festivalscoretracker.com", "http://localhost:8765", "http://127.0.0.1",
                    "http://127.0.0.1:0", "http://127.0.0.1:65536", "http://192.168.1.1:80",
                    "http://127.0.0.1:80/path", "http://user@127.0.0.1:80", "http://127.0.0.1:80?x=1"):
            with self.subTest(raw=raw):
                with self.assertRaises(EvidenceError):
                    mac_perf.fixture_origin(raw)
                self.assertFalse(valid_origin(raw))

    def test_probe_environment_clears_inherited_fixture_and_network_overrides(self):
        root = Path("/tmp/fst-mac-perf-example")
        env = mac_perf.probe_environment({"FST_API_BASE_URL": "https://wrong", "FST_DEBUG_PROFILE": "wrong",
                                          "SIMCTL_CHILD_FST_DEBUG_SONG": "wrong", "FST_ARTWORK_DISK_ROOT": "/wrong",
                                          "FST_SONGS_DISK_ROOT": "/wrong", "KEEP": "1"},
                                         "http://127.0.0.1:8765", root, "songs")
        self.assertEqual(env["CFFIXED_USER_HOME"], str(root))
        self.assertEqual(env["HOME"], str(root))
        self.assertEqual(env["FST_MAC_PERF_ROOT"], str(root))
        self.assertEqual(env["FST_API_BASE_URL"], "http://127.0.0.1:8765")
        self.assertEqual(env["FST_DEBUG_FIRST_RUN"], "off")
        self.assertEqual(env["FST_DEBUG_WHATS_NEW"], "off")
        self.assertEqual(env["KEEP"], "1")
        self.assertNotIn("SIMCTL_CHILD_FST_DEBUG_SONG", env)
        self.assertNotIn("FST_DEBUG_PROFILE", env)
        self.assertNotIn("FST_ARTWORK_DISK_ROOT", env)
        self.assertNotIn("FST_SONGS_DISK_ROOT", env)

    def test_probe_build_is_release_optimized_but_never_distribution(self):
        command = mac_perf.build_command()
        self.assertIn("Release", command)
        self.assertIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG FST_PERF_MAC_DRIVER", command)
        self.assertIn("CODE_SIGN_ENTITLEMENTS=", command)
        self.assertIn("ENABLE_HARDENED_RUNTIME=NO", command)
        self.assertIn("CODE_SIGN_IDENTITY=-", command)
        self.assertTrue(str(mac_perf.DERIVED).endswith("mac-perf"))

    def test_displayport_fixed_and_internal_rejection(self):
        data = {"SPDisplaysDataType": [{"spdisplays_ndrvs": [
            {"_name": "internal", "spdisplays_connection_type": "spdisplays_internal"},
            {"_name": "external", "spdisplays_connection_type": "spdisplays_displayport",
             "_spdisplays_resolution": "1920 x 1080 @ 120Hz", "spdisplays_vrr": "spdisplays_no"},
        ]}]}
        with patch.object(mac_perf, "run") as run:
            run.return_value.stdout = json.dumps(data)
            self.assertEqual(mac_perf.display_snapshot(), [
                {"name": "external", "connection": "DisplayPort", "refresh_hz": 120, "fixed": True,
                 "vrr": False, "external": True}])

    def test_preflight_does_not_certify_the_local_internal_display(self):
        machine = {"model": "Macmini9,1", "memory_bytes": 8 * 1024 ** 3, "cpu": "Apple M1"}
        display = {"external": True, "refresh_hz": 120}
        external = [{"connection": "DisplayPort", "fixed": True, "vrr": False, "refresh_hz": 120}]
        self.assertTrue(mac_perf.qualifies(machine, display, external, {"pressure": 1, "swap": 0}))
        self.assertFalse(mac_perf.qualifies(machine, display, external + [{"connection": "HDMI"}], {"pressure": 1, "swap": 0}))
        self.assertFalse(mac_perf.qualifies(machine, display, [dict(external[0], refresh_hz=60)], {"pressure": 1, "swap": 0}))
        self.assertFalse(mac_perf.qualifies(machine, dict(display, external=False), [], {"pressure": 1, "swap": 0}))
        self.assertFalse(mac_perf.qualifies(dict(machine, model="Mac17,7"), display, external, {"pressure": 1, "swap": 0}))
        for page in ("player-history", "song-paths", "song-band-leaderboard"):
            env = mac_perf.probe_environment({}, "http://127.0.0.1:8765", Path("/tmp/fst-mac-perf-example"), page)
            self.assertEqual(env["FST_DEBUG_SONG"], "fixture-pulse")
            self.assertNotIn("FST_DEBUG_ROUTE", env)


class ScoreTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def fixture(self, name="capture", **kwargs):
        path = self.root / name
        capture(path, **kwargs)
        return path

    def mutate(self, path, name, mutate):
        file = path / name
        data = json.loads(file.read_text())
        mutate(data)
        file.write_text(json.dumps(data))

    def frame_fields(self, path, fields):
        document = path / "coreanimation-lifetime-interval.xml"
        rows = [tuple(item.text for item in row) for row in ET.parse(document).findall("node/row")]
        keys = ["start", "duration", "swap-id", "target-pid", *fields]
        document.write_text(table(keys, [(*row, *fields.values()) for row in rows]))

    def cli(self, *args):
        stdout, stderr = io.StringIO(), io.StringIO()
        with redirect_stdout(stdout), redirect_stderr(stderr):
            code = mac_perf.main(list(args))
        self.assertEqual(stderr.getvalue(), "")
        return code, json.loads(stdout.getvalue())

    def malformed_gzip(self, path, name, kind):
        plain = path / name
        raw = gzip.compress(plain.read_bytes(), mtime=0)
        corrupt_crc = bytearray(raw)
        corrupt_crc[-8] ^= 1
        values = {
            "header": b"not gzip",
            "truncated-header": raw[:5],
            "truncated-body": raw[:-5],
            "deflate": raw[:10] + b"\x07" + raw[-8:],
            "crc": bytes(corrupt_crc),
        }
        plain.unlink()
        (path / (name + ".gz")).write_bytes(values[kind])

    def clock_fields(self, path, **fields):
        document = path / "time-info.xml"
        xml = ET.parse(document)
        row = xml.find("node/row")
        for name, value in fields.items():
            row.find(name).text = value
        xml.write(document, encoding="unicode")

    def signpost_field(self, path, field, value):
        document = path / "os-signpost.xml"
        xml = ET.parse(document)
        xml.find("node/row").find(field).text = value
        xml.write(document, encoding="unicode")

    def process_cli(self, *args):
        process = subprocess.run([sys.executable, "-B", str(Path(mac_perf.__file__).resolve()), *map(str, args)],
                                 cwd=Path(mac_perf.__file__).resolve().parent.parent,
                                 env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"),
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
        self.assertEqual(process.stderr, b"")
        return process.returncode, json.loads(process.stdout)

    def test_malformed_motion_clock_fields_are_inconclusive(self):
        huge = int("9" * 400)
        for field in ("start_mach", "end_mach"):
            for index, value in enumerate((None, True, False, "1", 1.5, [], {}, -1, 0, huge, -huge,
                                           10**300, 2**64)):
                with self.subTest(field=field, index=index):
                    path = self.fixture(f"{field}-{index}")
                    self.mutate(path, "receipt.json", lambda data: data["windows"][0].update({field: value}))
                    self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-motion-clock"}))

    def test_malformed_calibration_fields_are_inconclusive(self):
        for field, values in {
            "mabs-epoch": (None, "-1", "1.5", "true", "\u0661", "9" * 400, "9" * 5000, str(2**64)),
            "mct-epoch": (None, "-1", "1.5", "true", "\u0661", "9" * 400, str(2**64)),
            "timebase-info": (None, "", "1", "1/1/1", "1/0", "0/1", "1/-1", "-1/1", "1/1.5", "1.5/1",
                              "1/ 1", "1/\u0661", "9" * 400 + "/1", "1/" + "9" * 400,
                              "9" * 5000 + "/1", "1/" + "9" * 5000,
                              str(2**32) + "/1", "1/" + str(2**32), "1/" + str(2**32 - 1)),
            "update-time": (None, "1", "-1", "0.0", "true", "9" * 400),
        }.items():
            for index, value in enumerate(values):
                with self.subTest(field=field, index=index):
                    path = self.fixture(f"{field}-{index}")
                    self.clock_fields(path, **{field: value})
                    self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-motion-clock"}))

    def test_clock_values_preserve_integer_precision_and_large_valid_numbers(self):
        for index, start in enumerate((2**53 + 1, 2**64 - 1 - 12_000_000_000)):
            with self.subTest(index=index):
                path = self.fixture(f"large-{index}", start_ns=start)
                self.assertEqual(grade(path)[0], 0)
        for index, ratio in enumerate(("125/125", f"{2**32 - 1}/{2**32 - 1}", "2/1", "3/2")):
            with self.subTest(ratio=ratio):
                path = self.fixture(f"ratio-{index}")
                self.clock_fields(path, **{"timebase-info": ratio})
                if ratio in ("2/1", "3/2"):
                    numerator, denominator = map(int, ratio.split("/"))

                    def scaled(receipt):
                        for window in receipt["windows"]:
                            for field in ("start_mach", "end_mach"):
                                window[field] = 1_000_000_000 + (window[field] - 1_000_000_000) * denominator // numerator

                    self.mutate(path, "receipt.json", scaled)
                self.assertEqual(grade(path)[0], 0)
        path = self.fixture("normalized")
        self.clock_fields(path, **{"mabs-epoch": " " + "0" * 5000 + "1000000000 ", "mct-epoch": " 0 ",
                                    "timebase-info": "0" * 5000 + "1/" + "0" * 5000 + "1",
                                    "update-time": " 0 "})
        self.assertEqual(grade(path)[0], 0)
        path = self.fixture("absent-continuous")
        document = path / "time-info.xml"
        xml = ET.parse(document)
        row = xml.find("node/row")
        row.remove(row.find("mct-epoch"))
        schema = xml.find("node/schema")
        schema.remove([col for col in schema if col.findtext("mnemonic") == "mct-epoch"][0])
        xml.write(document, encoding="unicode")
        self.assertEqual(grade(path)[0], 0)
        path = self.fixture("continuous-max")
        self.clock_fields(path, **{"mct-epoch": str(2**64 - 1)})
        self.assertEqual(grade(path)[0], 0)
        self.assertTrue(numeric(10**300))
        self.assertTrue(numeric(2**64))

    def test_malformed_signpost_clock_fields_are_inconclusive(self):
        for index, value in enumerate((None, "-1", "1.5", "bad", " 1", "\u0661", "9" * 400, "9" * 5000,
                                       str(2**64))):
            with self.subTest(field="time", index=index):
                path = self.fixture(f"time-{index}")
                self.signpost_field(path, "time", value)
                self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-marker-time"}))
        for index, value in enumerate(("9" * 400, "9" * 5000, str(2**64), "1,000,000,000,000,000,000,000")):
            with self.subTest(field="index", index=index):
                path = self.fixture(f"index-{index}")
                self.signpost_field(path, "message", "index=" + value)
                self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-marker-index"}))

    def test_clock_failures_exit_two_in_grade_rescore_and_compare(self):
        baseline = self.fixture("baseline")
        for name, reason in (("end", "invalid-motion-clock"), ("ratio", "invalid-motion-clock"),
                             ("epoch", "invalid-motion-clock"), ("signpost", "invalid-marker-time"),
                             ("index", "invalid-marker-index")):
            with self.subTest(name=name):
                path = self.fixture(name)
                if name == "end":
                    self.mutate(path, "receipt.json", lambda data: data["windows"][0].update(end_mach=int("9" * 400)))
                elif name == "ratio":
                    self.clock_fields(path, **{"timebase-info": "9" * 400 + "/1"})
                elif name == "epoch":
                    self.clock_fields(path, **{"mabs-epoch": "9" * 400})
                elif name == "signpost":
                    self.signpost_field(path, "time", "9" * 5000)
                else:
                    self.signpost_field(path, "message", "index=" + "9" * 5000)
                expected = {"status": "inconclusive", "reason": reason}
                self.assertEqual(grade(path), (2, expected))
                self.assertEqual(self.process_cli("rescore", path), (2, expected))
                for first, second, arm in ((baseline, path, "candidate"), (path, baseline, "baseline")):
                    code, report = self.process_cli("compare", first, second)
                    self.assertEqual((code, report["status"], report[arm]), (2, "inconclusive", expected))

    def test_malformed_gzip_is_inconclusive_in_grade(self):
        names = ("os-signpost.xml", "time-info.xml", "coreanimation-lifetime-interval.xml")
        kinds = ("header", "truncated-header", "truncated-body", "deflate", "crc")
        for name in names:
            for kind in kinds:
                with self.subTest(name=name, kind=kind):
                    path = self.fixture(f"{name}-{kind}")
                    self.malformed_gzip(path, name, kind)
                    self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-" + name}))

    def test_valid_gzip_still_grades(self):
        path = self.fixture()
        for name in ("os-signpost.xml", "time-info.xml", "coreanimation-lifetime-interval.xml"):
            plain = path / name
            (path / (name + ".gz")).write_bytes(gzip.compress(plain.read_bytes(), mtime=0))
            plain.unlink()
        self.assertEqual(grade(path)[0], 0)

    def test_out_of_range_json_numbers_are_inconclusive_in_grade(self):
        huge = int("9" * 400)
        for value in (huge, -huge, float("inf"), float("-inf"), float("nan"), True, "1"):
            self.assertFalse(numeric(value))
        for value in (10**300, 0, 1, 1.5):
            self.assertTrue(numeric(value))
        fields = (("viewport", "invalid-viewport"), ("swap_before", "host-pressure-or-thermal"),
                  ("swap_after", "host-pressure-or-thermal"), ("travel", "incomplete-motion"),
                  ("velocity", "incomplete-motion"), ("start_offset", "invalid-native-travel"),
                  ("end_offset", "invalid-native-travel"), ("scroll_limit", "invalid-native-travel"))
        for field, reason in fields:
            for index, value in enumerate((huge, -huge)):
                with self.subTest(field=field, index=index):
                    path = self.fixture(f"{field}-{index}")
                    if field == "viewport":
                        self.mutate(path, "capture-metadata.json", lambda data: data.update(viewport=[value, 680]))
                    elif field.startswith("swap_"):
                        self.mutate(path, "capture-metadata.json", lambda data: data.update({field: value}))
                    else:
                        self.mutate(path, "receipt.json", lambda data: data["windows"][0].update({field: value}))
                    self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": reason}))
        path = self.fixture("exponent")
        metadata = path / "capture-metadata.json"
        metadata.write_text(metadata.read_text().replace("[1040, 680]", "[1e400, 680]"))
        self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-viewport"}))

    def test_json_integer_conversion_limits_are_inconclusive(self):
        path = self.fixture()
        metadata = path / "capture-metadata.json"
        metadata.write_text(metadata.read_text().replace("[1040, 680]", "[" + "9" * 5000 + ", 680]"))
        code, report = grade(path)
        self.assertEqual((code, report["status"]), (2, "inconclusive"))
        self.assertIn(report["reason"], ("invalid-capture-metadata.json", "invalid-viewport"))
        self.assertEqual(self.cli("rescore", str(path)), (code, report))
        with patch("tools.mac_perf_score.json.loads", side_effect=lambda raw, parse_int: parse_int("invalid")):
            self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-capture-metadata.json"}))

    def assert_json_failure(self, baseline, path, name, reason):
        expected = {"status": "inconclusive", "reason": reason}
        self.assertEqual(grade(path), (2, expected))
        self.assertEqual(self.process_cli("rescore", path), (2, expected))
        for first, second, arm in ((baseline, path, "candidate"), (path, baseline, "baseline")):
            with self.subTest(file=name, arm=arm):
                code, report = self.process_cli("compare", first, second)
                self.assertEqual((code, report["status"], report[arm]), (2, "inconclusive", expected))

    def test_actual_malformed_json_and_wrong_shapes_remain_distinct(self):
        baseline = self.fixture("baseline")
        for name, shape_reason in (("capture-metadata.json", "invalid-metadata"), ("receipt.json", "invalid-receipt")):
            for index, raw in enumerate((b'{"unfinished":', b"\xff", b"[" * 5000)):
                with self.subTest(file=name, index=index):
                    path = self.fixture(f"{name}-{index}")
                    (path / name).write_bytes(raw)
                    self.assert_json_failure(baseline, path, name, "invalid-" + name)
            for index, value in enumerate(([], None, "receipt")):
                with self.subTest(file=name, shape=value):
                    path = self.fixture(f"{name}-shape-{index}")
                    (path / name).write_text(json.dumps(value))
                    self.assertEqual(read_json(path / name), value)
                    self.assert_json_failure(baseline, path, name, shape_reason)

        path = self.fixture("deep-valid")
        raw = "[" * 5000 + "0" + "]" * 5000
        (path / "receipt.json").write_text(raw)
        try:
            parsed = json.loads(raw)
        except RecursionError:
            self.assert_json_failure(baseline, path, "receipt.json", "invalid-receipt.json")
        else:
            self.assertIsInstance(parsed, list)
            parsed = read_json(path / "receipt.json")
            for _ in range(5000):
                self.assertIsInstance(parsed, list)
                self.assertEqual(len(parsed), 1)
                parsed = parsed[0]
            self.assertEqual(parsed, 0)
            self.assert_json_failure(baseline, path, "receipt.json", "invalid-receipt")

    def test_controlled_json_decoder_failures_are_file_specific_and_narrow(self):
        baseline = self.fixture("baseline")
        decoder = json.loads
        for name in ("capture-metadata.json", "receipt.json"):
            for index, error in enumerate((RecursionError("controlled decoder recursion"),
                                           ValueError("Exceeds the limit (4300 digits) for integer string conversion"),
                                           ValueError("integer digit limit"))):
                with self.subTest(file=name, index=index):
                    path = self.fixture(f"{name}-{index}")
                    self.mutate(path, name, lambda data: data.update(controlled=True))

                    def controlled(raw, **kwargs):
                        if '"controlled": true' in raw:
                            raise error
                        return decoder(raw, **kwargs)

                    with patch("tools.mac_perf_score.json.loads", side_effect=controlled):
                        with self.assertRaises(EvidenceError) as caught:
                            read_json(path / name)
                        self.assertEqual(str(caught.exception), "invalid-" + name)
                        self.assertIs(caught.exception.__cause__, error)
                        expected = {"status": "inconclusive", "reason": "invalid-" + name}
                        self.assertEqual(grade(path), (2, expected))
                        self.assertEqual(self.cli("rescore", str(path)), (2, expected))
                        for first, second, arm in ((baseline, path, "candidate"), (path, baseline, "baseline")):
                            code, report = self.cli("compare", str(first), str(second))
                            self.assertEqual((code, report["status"], report[arm]), (2, "inconclusive", expected))
        path = self.fixture("unrelated")
        with patch("tools.mac_perf_score.json.loads", side_effect=ValueError("unrelated decoder failure")):
            with self.assertRaisesRegex(ValueError, "unrelated decoder failure"):
                read_json(path / "receipt.json")

    def test_actual_json_integer_digit_limit_is_inconclusive(self):
        baseline = self.fixture("baseline")
        limit = getattr(sys, "get_int_max_str_digits", lambda: 0)()
        for name, field_reason in (("capture-metadata.json", "invalid-viewport"), ("receipt.json", "invalid-motion-clock")):
            with self.subTest(file=name):
                path = self.fixture(name)
                file = path / name
                data = file.read_text()
                if name == "capture-metadata.json":
                    data = data.replace("[1040, 680]", "[" + "9" * 5000 + ", 680]")
                else:
                    old = json.loads(data)["windows"][0]["end_mach"]
                    data = data.replace(f'"end_mach": {old}', '"end_mach": ' + "9" * 5000, 1)
                file.write_text(data)
                reason = "invalid-" + name if limit and limit < 5000 else field_reason
                self.assert_json_failure(baseline, path, name, reason)

    def test_legitimate_json_files_still_grade_and_compare(self):
        baseline = self.fixture("baseline")
        candidate = self.fixture("candidate", start_ns=200_000_000)
        for path in (baseline, candidate):
            for name in ("capture-metadata.json", "receipt.json"):
                self.assertIsInstance(read_json(path / name), dict)
            code, report = self.process_cli("rescore", path)
            self.assertEqual((code, report["status"]), (0, "pass"))
        code, report = self.process_cli("compare", baseline, candidate)
        self.assertEqual((code, report["status"]), (0, "pass"))

    def test_malformed_evidence_cli_returns_two_without_tracebacks(self):
        baseline = self.fixture("baseline")
        for kind in ("truncated-body", "deflate"):
            with self.subTest(kind=kind):
                path = self.fixture(kind)
                self.malformed_gzip(path, "os-signpost.xml", kind)
                expected = {"status": "inconclusive", "reason": "invalid-os-signpost.xml"}
                self.assertEqual(self.cli("rescore", str(path)), (2, expected))
                code, report = self.cli("compare", str(baseline), str(path))
                self.assertEqual((code, report["status"], report["candidate"]), (2, "inconclusive", expected))
        path = self.fixture("numeric")
        self.mutate(path, "receipt.json", lambda data: data["windows"][0].update(travel=int("9" * 400)))
        self.assertEqual(self.cli("rescore", str(path)),
                         (2, {"status": "inconclusive", "reason": "incomplete-motion"}))

    def test_299_is_inconclusive_300_and_exact_boundary_pass(self):
        short = self.fixture("short", intervals=299)
        self.assertEqual(grade(short), (2, {"status": "inconclusive", "reason": "insufficient-contact-intervals"}))
        exact = self.fixture("exact", intervals=300, slow=1)
        self.assertEqual(grade(exact)[0], 0)
        self.assertEqual(grade(exact)[1]["phases"]["contact"]["p99_ns"], 8_333_333)
        self.assertEqual(nearest_rank([8_383_300] * 300), 8_383_300)
        self.assertEqual(nearest_rank([8_383_300] * 296 + [8_383_301] * 4), 8_383_301)

    def test_one_phase_miss_does_not_cross_join_windows(self):
        path = self.fixture(slow=4)
        code, report = grade(path)
        self.assertEqual(code, 1)
        self.assertEqual(report["phases"]["contact"]["p99_ns"], BUDGET_NS + 1)
        self.assertEqual(report["phases"]["coast"]["p99_ns"], BUDGET_NS + 1)

    def test_physical_lifetimes_not_virtual_mirrors_or_reused_swap_ids(self):
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda data: data.update(driver="appkit-clip-v1"))
        self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "wrong-driver"}))
        self.mutate(path, "capture-metadata.json", lambda data: data.update(mode="smoke"))
        self.mutate(path, "receipt.json", self.remove_native_fields)
        document = path / "coreanimation-lifetime-interval.xml"
        rows = []
        for index, row in enumerate(ET.parse(document).findall("node/row")):
            start, duration = int(row[0].text), int(row[1].text)
            # macOS pairs a virtual summary with a physical lifetime whose start can
            # precede zero, encoded as an unsigned 64-bit time.
            rows.append((0, start + duration, 2 * index, 42, 4294967295, "SINGLE"))
            rows.append((2**64 - 1000, start + duration + 1000, 2 * index + 1, 42, 1, "SINGLE"))
        keys = ["start", "duration", "lifetime-id", "swap-id", "display-id", "target-pid"]
        document.write_text(table(keys, rows))
        code, result = grade(path)
        self.assertEqual((code, result["status"], result["reason"]), (2, "inconclusive", "diagnostic-only"))
        self.assertEqual(result["phases"]["coast"]["intervals"], 300)
        self.assertEqual(result["phases"]["contact"]["p99_ns"], 8_333_333)
        document.write_text(table(keys, rows + [(1, 2, 0, 5, 2, "SINGLE")]))
        self.assertEqual(grade(path)[1]["reason"], "ambiguous-display")

    def test_wrong_pid_missing_ambiguous_and_malformed_frames_fail(self):
        path = self.fixture()
        (path / "trace-toc.xml").write_text('<trace-toc><run number="1"><info><target><process pid="777"/></target></info></run></trace-toc>')
        self.assertEqual(grade(path)[1]["reason"], "wrong-target-pid")
        path = self.fixture("frames")
        frame = path / "coreanimation-lifetime-interval.xml"
        frame.write_text(frame.read_text().replace("<swap-id>2</swap-id>", "<swap-id>1</swap-id>"))
        self.assertEqual(grade(path)[1]["reason"], "duplicate-frame-id")
        frame.write_text("<not-xml>")
        self.assertEqual(grade(path)[0], 2)
        path = self.fixture("gap", gap=True)
        self.assertEqual(grade(path)[1]["reason"], "ambiguous-frame-gap")

    def test_optional_frame_fields_fail_closed_but_absent_sentinels_and_zero_are_valid(self):
        for field in ("render-start", "render-duration", "hitch-duration"):
            for index, value in enumerate(("bad", "-1", "", "1.5", str(2**64), "1" * 5000)):
                with self.subTest(field=field, value=value):
                    path = self.fixture(f"{field}-{index}")
                    self.frame_fields(path, {field: value})
                    self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-frame-fields"}))
            for index, value in enumerate((None, "0", "123")):
                with self.subTest(field=field, value=value):
                    path = self.fixture(f"{field}-valid-{index}")
                    self.frame_fields(path, {field: value})
                    self.assertEqual(grade(path)[0], 0)
        path = self.fixture("all-fields")
        self.frame_fields(path, {"render-start": "123", "render-duration": "456", "hitch-duration": None})
        self.assertEqual(grade(path)[0], 0)

    def test_truncated_frame_columns_and_bad_virtual_optional_fields_are_inconclusive(self):
        path = self.fixture("truncated")
        document = path / "coreanimation-lifetime-interval.xml"
        rows = [tuple(item.text for item in row) for row in ET.parse(document).findall("node/row")]
        document.write_text(table(["start", "duration", "swap-id", "target-pid", "render-start"],
                                  [(*row, "1") for row in rows]))
        document.write_text(document.read_text().replace("<render-start>1</render-start>", "", 1))
        self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-frame-fields"}))
        path = self.fixture("virtual")
        document = path / "coreanimation-lifetime-interval.xml"
        rows = [tuple(item.text for item in row) for row in ET.parse(document).findall("node/row")]
        keys = ["start", "duration", "swap-id", "target-pid", "display-id", "lifetime-id", "hitch-duration"]
        document.write_text(table(keys, [(*row, "1", index, "0") for index, row in enumerate(rows)]
                                  + [("1", "2", "99", "SINGLE", "4294967295", "99", "bad")]))
        self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-frame-fields"}))

    def test_optional_frame_references_preserve_sentinels_and_reject_malformed_values(self):
        path = self.fixture()
        self.frame_fields(path, {"render-start": None})
        document = path / "coreanimation-lifetime-interval.xml"
        xml = ET.parse(document)
        root = xml.getroot()
        sentinel = root.find("node/row/sentinel")
        sentinel.set("id", "optional")
        for row in root.findall("node/row")[1:]:
            field = row[-1]
            row.remove(field)
            ET.SubElement(row, "render-start", {"ref": "optional"})
        xml.write(document)
        self.assertEqual(grade(path)[0], 0)
        sentinel.tag = "render-start"
        sentinel.text = "bad"
        xml.write(document)
        self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-frame-fields"}))

    def test_truncated_signpost_row_is_inconclusive_even_with_complete_schema(self):
        path = self.fixture()
        xml = path / "os-signpost.xml"
        xml.write_text(xml.read_text().replace("<row>", "<row><time>1</time></row><row>", 1))
        self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "invalid-signpost-row"}))

    def test_incomplete_motion_signpost_mismatch_and_missing_artifacts_reject(self):
        path = self.fixture()
        self.mutate(path, "receipt.json", lambda data: data["windows"][0].update(travel=0))
        self.assertEqual(grade(path)[1]["reason"], "incomplete-motion")
        path = self.fixture("signposts")
        (path / "os-signpost.xml").write_text((path / "os-signpost.xml").read_text().replace("AKPerfCoastEnded", "AKPerfCoastWrong"))
        self.assertEqual(grade(path)[1]["reason"], "unpaired-motion-marker")
        path = self.fixture("clock")
        (path / "time-info.xml").unlink()
        self.assertEqual(grade(path)[1]["reason"], "missing-or-ambiguous-time-info.xml")

    @staticmethod
    def remove_native_fields(receipt):
        for window in receipt["windows"]:
            for field in ("native_phases", "start_offset", "end_offset", "scroll_limit"):
                window.pop(field)

    def test_only_observed_native_momentum_can_qualify(self):
        path = self.fixture()
        for samples in ([1, 4, 8], [256, 2048], [256, 1024, 0], [256, 1028, 2048]):
            self.mutate(path, "receipt.json", lambda data: data["windows"][1].update(native_phases=samples))
            self.assertEqual(grade(path)[1]["reason"], "invalid-native-phases")
        self.mutate(path, "receipt.json", self.remove_native_fields)
        self.assertEqual(grade(path)[1]["reason"], "invalid-motion-window")
        self.mutate(path, "capture-metadata.json", lambda data: data.update(driver="appkit-wheel-v1"))
        self.assertEqual(grade(path)[1]["reason"], "wrong-driver")
        self.mutate(path, "capture-metadata.json", lambda data: data.update(mode="smoke"))
        self.assertEqual(grade(path)[1]["reason"], "diagnostic-only")

    def test_native_displacement_and_velocity_are_independently_checked(self):
        for field, value, reason in [("end_offset", 1200, "invalid-native-travel"),
                                     ("velocity", 450, "invalid-native-velocity")]:
            path = self.fixture(field)
            self.mutate(path, "receipt.json", lambda data: data["windows"][1].update({field: value}))
            self.assertEqual(grade(path)[1]["reason"], reason)

    def test_clamped_wheel_motion_cannot_score_idle_frames(self):
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda data: data.update(mode="smoke", driver="appkit-wheel-v1"))
        self.mutate(path, "receipt.json", self.remove_native_fields)
        self.mutate(path, "receipt.json", lambda data: data["windows"][1].update(travel=304.5))
        self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "incomplete-motion"}))
        self.mutate(path, "capture-metadata.json", lambda data: data.update(page="search", identifier="fst.global-search.results"))

        def compact(receipt):
            receipt["page"] = "search"
            for window in receipt["windows"]:
                window["travel"] = 160 if window["phase"] == "contact" else 370

        self.mutate(path, "receipt.json", compact)
        self.assertEqual(grade(path)[1]["reason"], "diagnostic-only")
        self.mutate(path, "receipt.json", lambda data: data["windows"][0].update(travel=159))
        self.assertEqual(grade(path)[1]["reason"], "incomplete-motion")

    def test_capture_requires_full_alternating_plan_and_pid_attribution(self):
        path = self.fixture()
        self.mutate(path, "receipt.json", lambda data: data["windows"][2].update(direction=1))
        self.assertEqual(grade(path)[1]["reason"], "incomplete-motion")
        self.mutate(path, "receipt.json", lambda data: data["windows"].pop())
        self.assertEqual(grade(path)[1]["reason"], "invalid-motion-count")
        path = self.fixture("unattributed")
        (path / "trace-toc.xml").unlink()
        self.assertEqual(grade(path)[1]["reason"], "frame-lifetimes-not-target-scoped")

    def test_preflight_rejects_wrong_host_mode_display_and_pressure(self):
        path = self.fixture()
        data = json.loads((path / "capture-metadata.json").read_text())
        for field, value in (("mode", "smoke"), ("driver", "trackpad"), ("thermal", "fair"), ("low_power", True), ("pressure", 2),
                             ("pressure_after", 2), ("pressure_after", None), ("pressure_after", True),
                             ("viewport", []), ("viewport", [600, 0]), ("viewport", [True, 480]),
                             ("swap_after", 1), ("occluded", True), ("fixture", False), ("origin", "http://localhost:8765"),
                             ("identifier", "wrong")):
            with self.subTest(field=field):
                with self.assertRaises(EvidenceError):
                    preflight(dict(data, **{field: value}))
        for field, value in (("model", "Mac17,7"), ("memory_bytes", 16 * 1024 ** 3), ("cpu", "Apple M5 Max")):
            with self.subTest(field=field):
                with self.assertRaises(EvidenceError):
                    preflight(dict(data, host=dict(data["host"], **{field: value})))
        for field, value in (("connection", "HDMI"), ("refresh_hz", 60), ("fixed", False), ("vrr", True), ("external", False)):
            with self.subTest(field=field):
                with self.assertRaises(EvidenceError):
                    preflight(dict(data, display=dict(data["display"], **{field: value})))
        preflight(data)

    def test_adverse_or_missing_motion_samples_cannot_certify_a_nominal_start(self):
        path = self.fixture()
        for sample in ({"thermal": "serious", "low_power": False}, {"thermal": "nominal", "low_power": True}, None):
            with self.subTest(sample=sample):
                self.mutate(path, "receipt.json", lambda data: data.update(conditions=sample))
                self.assertEqual(grade(path), (2, {"status": "inconclusive", "reason": "host-pressure-or-thermal"}))

    def test_filter_receipt_must_identify_the_requested_disclosure(self):
        path = self.fixture()
        page = "songs-filter-sub:score.individual"
        self.mutate(path, "capture-metadata.json", lambda data: data.update(
            page=page, requested_page=page, identifier="fst.songs.filter.form"))
        self.mutate(path, "receipt.json", lambda data: data.update(page=page))
        self.assertEqual(grade(path)[0], 0)
        for other in ("songs-filter-sub", "songs-filter-sub:score.global", "songs-filter-sub:unknown"):
            self.mutate(path, "receipt.json", lambda data: data.update(page=other))
            self.assertEqual(grade(path)[1]["reason"], "invalid-surface")
        self.mutate(path, "receipt.json", lambda data: data.update(page=page))
        self.mutate(path, "capture-metadata.json", lambda data: data.update(requested_page="songs-filter-sub:year"))
        self.assertEqual(grade(path)[1]["reason"], "wrong-requested-surface")

    def test_ab_requires_independent_captures_not_two_paths_to_one_run(self):
        baseline = self.fixture("baseline")
        duplicate = self.fixture("duplicate")
        for candidate in (baseline, duplicate):
            self.assertEqual(compare(baseline, candidate), (2, {"status": "inconclusive", "reason": "duplicate-ab-capture"}))

    def test_ab_requires_matching_surface_conditions_and_grades_candidate(self):
        baseline = self.fixture("baseline")
        candidate = self.fixture("candidate", slow=4, start_ns=200_000_000)
        code, report = compare(baseline, candidate)
        self.assertEqual(code, 1)
        self.assertEqual(report["baseline"]["status"], "pass")
        self.mutate(candidate, "capture-metadata.json", lambda data: data.update(viewport=[560, 430]))
        self.assertEqual(compare(baseline, candidate)[1]["reason"], "mismatched-ab-conditions")
        self.mutate(candidate, "capture-metadata.json", lambda data: data.update(viewport=[1040, 680]))
        self.mutate(candidate, "capture-metadata.json", lambda data: data.update(origin="http://127.0.0.1:9999"))
        self.assertEqual(compare(baseline, candidate)[1]["reason"], "mismatched-ab-conditions")


class VenueScoreTests(unittest.TestCase):
    LEGACY_REASONS = {
        "invalid-capture-metadata.json", "invalid-ready.json", "invalid-build-manifest.json",
        "invalid-receipt", "invalid-receipt.json", "frame-lifetimes-not-target-scoped",
        "invalid-trace-toc", "no-target-frames", "invalid-os-signpost.xml",
        "missing-or-ambiguous-time-info.xml", "missing-or-ambiguous-coreanimation-lifetime-interval.xml",
        "missing-window-frames", "ambiguous-frame-gap",
        "insufficient-contact-intervals", "insufficient-coast-intervals", "invalid-target-pid",
        "ambiguous-display",
    }
    observed = set()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.counter = 0
        self.reference = None

    def tearDown(self):
        self.temp.cleanup()
        self.assertTrue(all(reason in mac_perf_score.VENUE_REASONS or reason == "ambiguous-display"
                            or reason.startswith(mac_perf_score.VENUE_REASON_PREFIXES) or reason in self.LEGACY_REASONS
                            for reason in self.observed))

    def fixture(self, mode="probe", **kwargs):
        self.counter += 1
        return venue_capture(self.root / str(self.counter), mode, **kwargs)

    def mutate(self, path, name, mutation):
        file = path / name
        data = json.loads(file.read_text())
        mutation(data)
        file.write_text(json.dumps(data))

    def manifest(self, path, mutation):
        self.mutate(path, "build-manifest.json", mutation)
        digest = hashlib.sha256((path / "build-manifest.json").read_bytes()).hexdigest()
        self.mutate(path, "capture-metadata.json", lambda m: m["build"].update(manifest_sha256=digest))

    def frames(self, path):
        file = path / "coreanimation-lifetime-interval.xml"
        tree = ET.parse(file)
        return file, tree, tree.getroot().find("node")

    def report(self, path, reason=None, venue="m1", sweep=True):
        code, report = grade(path, venue=venue)
        if reason is not None:
            self.assertEqual((code, report["status"], report["reason"]), (2, "inconclusive", reason))
            self.assertNotIn("page", report)
            self.observed.add(reason)
            if sweep and venue == "m1":
                if self.reference is None:
                    self.reference = self.fixture()
                self.assert_no_escape(path, self.reference, reason)
        if venue == "m1":
            self.assert_strip_property(path, code, report)
        return code, report

    def gate(self, report, gate):
        reason = next(check["reason"] for check in report["venue"]["checks"] if check["gate"] == gate)
        if reason is not None:
            self.observed.add(reason)
        return reason

    def assert_no_escape(self, path, good, reason):
        _, report = self.report(path, reason, sweep=False)
        if (reason == "not-venue-evidence"
                and isinstance(json.loads((path / "capture-metadata.json").read_text()), dict)):
            for left, right in ((path, good), (good, path)):
                code, compared = compare(left, right, venue="m1")
                self.assertEqual((code, compared), (2, {"status": "inconclusive", "reason": reason}))
            self.observed.add(reason)
            return report
        for left, right, key in ((path, good, "baseline"), (good, path, "candidate")):
            code, compared = compare(left, right, venue="m1")
            self.assertEqual((code, compared["reason"]), (2, "inconclusive-arm"))
            self.observed.add(compared["reason"])
            self.assertEqual(compared[key], report)
        return report

    def assert_strip_property(self, path, code, report):
        checks = report.get("venue", {}).get("checks")
        if report.get("venue", {}).get("mode") != "probe" or checks is None:
            return
        if code not in (0, 1) and any(check["reason"] is not None for check in checks):
            return
        old_code, original = grade(strip(path))
        if code in (0, 1):
            self.assertEqual((code, report["page"], report["status"], report["phases"]),
                             (old_code, original["page"], original["status"], original["phases"]))
        if all(check["reason"] is None for check in checks):
            self.assertEqual((code, report.get("reason")), (old_code, original.get("reason")))

    def test_raw_hitches_and_legacy_result_shapes(self):
        path = self.fixture(slow=4)
        file, tree, node = self.frames(path)
        for phase_index in (10, 11):
            for ordinal, value in enumerate((0, 1, 99, None), 46):
                row = node.findall("row")[phase_index * 51 + ordinal + 1]
                field = row.find("sentinel")
                if value is not None:
                    field.tag = "hitch-duration"
                    field.text = str(value)
        row = node.findall("row")[10 * 51 + 47]
        physical = int(row.findtext("start")) + int(row.findtext("duration"))
        row.find("start").text = str(2**64 - 1000)
        row.find("duration").text = str(physical + 1000)
        virtual = copy.deepcopy(row)
        virtual.find("display-id").text = "4294967295"
        virtual.find("hitch-duration").text = "777"
        node.append(virtual)
        tree.write(file, encoding="unicode")
        code, result = self.report(path)
        self.assertEqual((code, result["status"]), (1, "miss"))
        self.assertEqual([check["reason"] for check in result["venue"]["checks"]], [None] * 6)
        self.assertEqual(len(result["hitches"]), 8)
        for phase in ("contact", "coast"):
            selected = [item for item in result["hitches"] if item["phase"] == phase]
            self.assertEqual([item["gesture"] for item in selected], [6] * 4)
            self.assertEqual([item["ordinal"] for item in selected], [46, 47, 48, 49])
            self.assertEqual([item["gap_ns"] for item in selected], [BUDGET_NS + 1] * 4)
            self.assertEqual([item.get("trace_hitch_ns") for item in selected], [0, 1, 99, None])
            self.assertNotIn("trace_hitch_ns", selected[-1])
            self.assertEqual(result["raw"][phase], {"intervals": 300, "p99_ns": BUDGET_NS + 1,
                            "worst_ns": BUDGET_NS + 1, "over_budget": 4, "gaps_over_25ms": 0,
                            "meets_min_intervals": True})
            phase_index = 10 if phase == "contact" else 11
            start = 100_000_000 + phase_index * 900_000_000
            self.assertEqual([item["end_presented_ns"] for item in selected],
                             [start + 46 * 8_333_333 + n * (BUDGET_NS + 1) for n in range(1, 5)])
        legacy = strip(path)
        _, original = grade(legacy)
        for key in ("venue", "raw", "hitches", "would_be"):
            self.assertNotIn(key, original)
        self.assertEqual((result["page"], result["status"], result["phases"]),
                         (original["page"], original["status"], original["phases"]))

    def test_pooling_precedence_empty_pools_and_frame_gap_boundary(self):
        path = self.fixture(gap=True)
        _, report = self.report(path, "ambiguous-frame-gap")
        for phase in ("contact", "coast"):
            self.assertEqual(report["raw"][phase], {"intervals": 300, "p99_ns": 30_000_000,
                             "worst_ns": 30_000_000, "over_budget": 6, "gaps_over_25ms": 6,
                             "meets_min_intervals": True})
        self.assertEqual(len(report["hitches"]), 12)
        for phase_index, hitch in enumerate(report["hitches"]):
            self.assertEqual((hitch["gesture"], hitch["phase"], hitch["ordinal"], hitch["gap_ns"]),
                             (phase_index // 2 + 1, ("contact", "coast")[phase_index % 2], 25, 30_000_000))
            self.assertEqual(hitch["end_presented_ns"],
                             100_000_000 + phase_index * 900_000_000 + 25 * 8_333_333 + 30_000_000)
        for name, kwargs, missing, expected in (
            ("gap-first", {"gap": True}, 10, "ambiguous-frame-gap"),
            ("missing-first", {"gap": True}, 0, "missing-window-frames"),
            ("missing-insufficient", {"intervals": 299}, 0, "missing-window-frames"),
        ):
            with self.subTest(name=name):
                path = self.fixture(**kwargs)
                file, tree, node = self.frames(path)
                rows = node.findall("row")
                size = 50 if kwargs.get("intervals") == 299 and missing == 0 else 51
                for row in rows[missing * 51:missing * 51 + size]:
                    node.remove(row)
                tree.write(file, encoding="unicode")
                _, report = self.report(path, expected)
                self.assertIn("raw", report)
        path = self.fixture()
        file, tree, node = self.frames(path)
        rows = node.findall("row")
        for phase in range(0, 12, 2):
            for row in rows[phase * 51:(phase + 1) * 51]:
                node.remove(row)
        tree.write(file, encoding="unicode")
        _, report = self.report(path, "missing-window-frames")
        self.assertEqual(report["raw"]["contact"], {"intervals": 0, "p99_ns": None, "worst_ns": None,
                         "over_budget": 0, "gaps_over_25ms": 0, "meets_min_intervals": False})
        for excess, expected in ((0, 0), (1, 2)):
            path = self.fixture()
            file, tree, node = self.frames(path)
            rows = node.findall("row")
            for position, shift in ((11, 16_666_667 + excess), (12, 11_111_111), (13, 5_555_555)):
                field = rows[position].find("start")
                field.text = str(int(field.text) + shift)
            tree.write(file, encoding="unicode")
            code, report = self.report(path, "ambiguous-frame-gap" if excess else None)
            self.assertEqual(code, expected)
            self.assertEqual(report["raw"]["contact"]["gaps_over_25ms"], excess)

    def test_legacy_property_on_probe_vectors(self):
        for kwargs in ({}, {"slow": 4}, {"intervals": 299}, {"gap": True},
                       {"intervals": 300, "slow": 1}, {"intervals": 298}, {"intervals": 301},
                       {"start_ns": 200_000_000}):
            path = self.fixture(**kwargs)
            code, report = self.report(path)
            self.assert_strip_property(path, code, report)
        self.assertEqual(mac_perf_score.VENUE_REASONS, frozenset({
            "invalid-venue", "not-venue-evidence", "rehearsal-only", "mismatched-venue", "inconclusive-arm",
            "display-changed", "screen-interval-mismatch", "trace-display-missing", "trace-display-unbound"}))
        self.assertEqual(mac_perf_score.VENUE_REASON_PREFIXES, (
            "identity-invalid:", "venue-incomplete:", "venue-schema:", "build-untruthful:",
            "profiler-omission:", "profiler-conflict:", "screen-proof-missing:", "screen-proof-conflict:"))

    def test_identity_build_and_profiler_truth_table(self):
        rows = (
            ("identity", "page", "global-search"), ("identity", "requested_page", "search"),
            ("identity", "ordinal", True), ("identity", "ordinal", 0), ("identity", "ordinal", -1),
            ("identity", "ordinal", 39), ("identity", "ordinal", "1"), ("identity", "ordinal", None),
            ("identity", "campaign_id", "a" * 31 + "\n"), ("identity", "attempt", True),
            ("build", "configuration", "Debug"), ("build", "optimized", False), ("build", "probe", False),
            ("build", "kind", "debug"), ("build", "debug", True), ("build", "manifest_sha256", "a" * 64 + "\n"),
            ("build", "executable_sha256", "a" * 64 + "\n"),
        )
        for gate, field, value in rows:
            with self.subTest(gate=gate, field=field, value=value):
                path = self.fixture()
                if gate == "build" and field in ("configuration", "optimized", "probe", "kind", "debug", "manifest_sha256"):
                    self.mutate(path, "capture-metadata.json", lambda m: m["build"].update({field: value}))
                else:
                    self.mutate(path, "capture-metadata.json", lambda m: m.update({field: value}))
                if field == "executable_sha256":
                    self.manifest(path, lambda m: m["bundle"].update(executable_sha256=value))
                _, report = self.report(path, "identity-invalid:" + field if gate == "identity" else "build-untruthful:" + field)
                self.assertEqual(self.gate(report, gate), report["reason"])
        for field, expected in (("pid", "ready-pid"), ("page", "ready-page"), ("driver", "ready-driver"),
                                ("build", "ready-build")):
            path = self.fixture()
            self.mutate(path, "ready.json", lambda m: m.pop(field))
            self.report(path, "build-untruthful:" + expected)
        for page in ("songs", "songs-filter-sub:intensity"):
            for value in (True, 0, None):
                path = self.fixture()
                self.mutate(path, "capture-metadata.json",
                            lambda m: m.update(page=page, requested_page=page, ordinal=value))
                self.mutate(path, "ready.json", lambda m: m.update(page=page))
                self.mutate(path, "receipt.json", lambda m: m.update(page=page))
                self.report(path, "identity-invalid:ordinal")
            path = self.fixture()
            def remove_ordinal(m):
                m.update(page=page, requested_page=page)
                m.pop("ordinal")
            self.mutate(path, "capture-metadata.json", remove_ordinal)
            self.mutate(path, "ready.json", lambda m: m.update(page=page))
            self.mutate(path, "receipt.json", lambda m: m.update(page=page))
            self.report(path, "identity-invalid:ordinal")
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda m: m.pop("pid"))
        self.report(path, "build-untruthful:ready-pid")
        for value in ([], None, 1):
            path = self.fixture()
            (path / "ready.json").write_text(json.dumps(value))
            self.report(path, "build-untruthful:ready-pid")
            path = self.fixture()
            (path / "build-manifest.json").write_text(json.dumps(value))
            digest = hashlib.sha256((path / "build-manifest.json").read_bytes()).hexdigest()
            self.mutate(path, "capture-metadata.json", lambda m: m["build"].update(manifest_sha256=digest))
            self.report(path, "build-untruthful:manifest-bundle")
        path = self.fixture()
        self.manifest(path, lambda m: m["bundle"].update(executable_sha256="b" * 64))
        self.report(path, "build-untruthful:manifest-executable")
        for field, value, expected in (("connection", None, "omission:connection"), ("refresh_hz", None, "omission:refresh"),
                                       ("vrr", None, "omission:vrr"), ("connection", "HDMI", "conflict:connection"),
                                       ("refresh_hz", 60.0, "conflict:refresh"), ("vrr", True, "conflict:vrr")):
            path = self.fixture()
            self.mutate(path, "capture-metadata.json",
                        lambda m: m["profiler_before"]["external"][0].update({field: value}))
            self.report(path, "profiler-" + expected)
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda m: m["profiler_before"].update(external=[]))
        self.report(path, "profiler-omission:display")
        for field in ("profiler_before", "profiler_after"):
            path = self.fixture()
            self.mutate(path, "capture-metadata.json", lambda m: m[field].update(external=[1]))
            self.report(path, "venue-schema:" + field)
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda m: m["display_before"].update(external=False))
        self.report(path, "profiler-conflict:external")
        path = self.fixture()
        self.mutate(path, "ready.json", lambda m: m["build"].update(debug=True))
        self.mutate(path, "capture-metadata.json", lambda m: m["profiler_before"]["external"][0].update(refresh_hz=60))
        _, report = self.report(path, "build-untruthful:ready-debug")
        self.assertEqual(self.gate(report, "profiler"), "profiler-conflict:refresh")
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda m: m.update(build=[]))
        self.report(path, "build-untruthful:build")
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda m: m["build"].update(extra=1))
        self.report(path, "build-untruthful:build")
        path = self.fixture()
        (path / "build-manifest.json").write_text('{"bundle":{"executable_sha256":"' + "a" * 64 + '"}} ')
        self.report(path, "build-untruthful:manifest")
        path = self.fixture()
        self.manifest(path, lambda m: m.update(bundle={}))
        self.report(path, "build-untruthful:manifest-bundle")

    def test_screen_and_trace_truth_table(self):
        fields = (
            ("at", 1, "missing:at"), ("window_screen_id", 0, "missing:window_screen_id"),
            ("scroll_screen_id", 0, "missing:scroll_screen_id"), ("maximum_fps", True, "missing:maximum_fps"),
            ("minimum_refresh_interval", float("nan"), "missing:minimum_refresh_interval"),
            ("maximum_refresh_interval", 0, "missing:maximum_refresh_interval"), ("cg_refresh_hz", "120", "missing:cg_refresh_hz"),
            ("active_displays", True, "missing:active_displays"), ("mirrored", 0, "missing:mirrored"),
            ("at", "wrong", "conflict:at"), ("maximum_fps", 119, "conflict:maximum_fps"),
            ("cg_refresh_hz", 60.0, "conflict:cg_refresh_hz"), ("active_displays", 2, "conflict:active_displays"),
            ("mirrored", True, "conflict:mirrored"), ("scroll_screen_id", 2, "conflict:scroll_screen_id"),
        )
        for field, value, suffix in fields:
            with self.subTest(field=field, value=value):
                path = self.fixture()
                self.mutate(path, "receipt.json", lambda r: r["screen_proof"]["samples"][0].update({field: value}))
                self.report(path, "screen-proof-" + suffix)
        for value in (None, [], 1):
            path = self.fixture()
            self.mutate(path, "receipt.json", lambda r: r.update(screen_proof=value))
            self.report(path, "screen-proof-missing:screen_proof")
        for field in ("changed", "parameter_changes"):
            path = self.fixture()
            self.mutate(path, "receipt.json", lambda r: r["screen_proof"].pop(field))
            self.report(path, "screen-proof-missing:" + field)
        for index in (0, 1):
            for field in ("at", "window_screen_id", "scroll_screen_id", "maximum_fps", "minimum_refresh_interval",
                          "maximum_refresh_interval", "cg_refresh_hz", "active_displays", "mirrored"):
                with self.subTest(sample=index, absent=field):
                    path = self.fixture()
                    self.mutate(path, "receipt.json", lambda r: r["screen_proof"]["samples"][index].pop(field))
                    self.report(path, "screen-proof-missing:" + field)
        for field, value in (("changed", 0), ("parameter_changes", -1)):
            path = self.fixture()
            self.mutate(path, "receipt.json", lambda r: r["screen_proof"].update({field: value}))
            self.report(path, "screen-proof-missing:" + field)
        for field, value in (("changed", True), ("parameter_changes", 1)):
            path = self.fixture()
            self.mutate(path, "receipt.json", lambda r: r["screen_proof"].update({field: value}))
            self.report(path, "screen-proof-conflict:" + field)
        path = self.fixture()
        self.mutate(path, "receipt.json", lambda r: r["screen_proof"]["samples"][0].update(extra=1))
        self.report(path, "screen-proof-conflict:samples")
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda m: (m["display_before"].update(id=2),
                                                              m["display_after"].update(id=2)))
        self.report(path, "screen-proof-conflict:display_id")
        for samples in ([], [1], [1, 2, 3], [{}], [{}, {}, {}]):
            path = self.fixture()
            self.mutate(path, "receipt.json", lambda r: r["screen_proof"].update(samples=samples))
            self.report(path, "screen-proof-missing:samples")
        for intervals, expected in (((1 / 119.98, 1 / 119.98), "screen-interval-mismatch"),
                                    ((1 / 120, 1 / 121), "screen-interval-mismatch")):
            path = self.fixture()
            self.mutate(path, "receipt.json", lambda r: r["screen_proof"]["samples"][0].update(
                minimum_refresh_interval=intervals[0], maximum_refresh_interval=intervals[1]))
            self.report(path, expected)
        for kind, expected in (("absent", "trace-display-missing"), ("sentinel", "trace-display-missing"),
                               ("only-virtual", "trace-display-unbound"), ("unbound", "trace-display-unbound"),
                               ("two", "ambiguous-display"), ("invalid", "ambiguous-display")):
            path = self.fixture()
            file, tree, node = self.frames(path)
            rows = node.findall("row")
            if kind == "absent":
                for col in list(node.find("schema")):
                    if col.findtext("mnemonic") == "display-id":
                        node.find("schema").remove(col)
                for row in rows:
                    row.remove(row.find("display-id"))
            elif kind == "sentinel":
                rows[0].find("display-id").tag = "sentinel"
                rows[0].find("sentinel").text = None
            elif kind == "only-virtual":
                for row in rows:
                    row.find("display-id").text = "4294967295"
            elif kind == "unbound":
                for row in rows:
                    row.find("display-id").text = "2"
            elif kind == "two":
                rows[0].find("display-id").text = "2"
            else:
                rows[0].find("display-id").text = "4294967296"
            tree.write(file, encoding="unicode")
            self.report(path, expected)

    def test_retryable_a_and_invalid_marker(self):
        for key in ("pressure_after", "display_after"):
            path = self.fixture()
            self.mutate(path, "capture-metadata.json", lambda m: m.pop(key))
            self.report(path, "venue-incomplete:" + key)
        for filename in ("ready.json", "build-manifest.json", "receipt.json", "trace-toc.xml",
                         "coreanimation-lifetime-interval.xml"):
            path = self.fixture()
            (path / filename).unlink()
            expected = {"trace-toc.xml": "frame-lifetimes-not-target-scoped",
                        "coreanimation-lifetime-interval.xml": "no-target-frames"}.get(filename, "invalid-" + filename)
            if filename == "coreanimation-lifetime-interval.xml":
                expected = "missing-or-ambiguous-coreanimation-lifetime-interval.xml"
            self.report(path, expected)
        for value in (None, "", "M1", "smoke", True, [], {}):
            path = self.fixture()
            self.mutate(path, "capture-metadata.json", lambda m: m.update(venue=value))
            self.report(path, "invalid-venue")
        for value in (None, "", "smoke", True, [], {}):
            path = self.fixture()
            self.mutate(path, "capture-metadata.json", lambda m: m.update(mode=value))
            self.report(path, "invalid-venue")
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda m: m.pop("mode"))
        self.report(path, "invalid-venue")
        for filename, content in (("ready.json", "{"), ("build-manifest.json", "{"), ("receipt.json", "{")):
            path = self.fixture()
            (path / filename).write_text(content)
            self.report(path, "invalid-" + filename)
        path = self.fixture()
        self.mutate(path, "receipt.json", lambda r: r.update(error="x"))
        self.report(path, "invalid-receipt")
        path = self.fixture(mode="rehearsal")
        (path / "ready.json").unlink()
        _, report = self.report(path, "rehearsal-only")
        self.assertEqual(report["would_be"], {"exit": 2, "reason": "invalid-ready.json"})
        self.assertNotIn("checks", report["venue"])

    def test_schemas_and_private_deep_json_and_decimal_length(self):
        good = self.fixture()
        for field in ("display_before", "display_after", "profiler_before", "profiler_after"):
            for value in (10**400, -(10**400), 2**53 + 1, -(2**53 + 1), True, float("nan"), float("inf")):
                path = self.fixture()
                def change(m):
                    target = m[field] if field.startswith("display") else m[field]["external"][0]
                    target["refresh_hz"] = value
                self.mutate(path, "capture-metadata.json", change)
                self.assert_no_escape(path, good, "venue-schema:" + field)
        for field in ("display_before", "display_after"):
            path = self.fixture()
            self.mutate(path, "capture-metadata.json", lambda m: m[field].pop("refresh_hz"))
            self.assert_no_escape(path, good, "venue-schema:" + field)
        path = self.fixture()
        self.mutate(path, "capture-metadata.json", lambda m: m["profiler_before"]["external"][0].pop("vrr"))
        self.assert_no_escape(path, good, "venue-schema:profiler_before")
        self.assertFalse(mac_perf_score._same({"k": 1}, {"k": True}))
        self.assertTrue(mac_perf_score._same({"k": 1}, {"k": 1.0}))
        self.assertFalse(mac_perf_score._same(float("nan"), float("nan")))

    def test_malformed_display_ids_reject_grade_and_both_compare_orders(self):
        good = self.fixture()
        for field in ("display_before", "display_after"):
            for value in (0, "1", True):
                with self.subTest(field=field, value=value):
                    path = self.fixture()
                    self.mutate(path, "capture-metadata.json", lambda m: m[field].update(id=value))
                    self.assert_no_escape(path, good, "venue-schema:" + field)

    def test_required_display_and_profiler_fields_are_not_optional(self):
        good = self.fixture()
        absent = object()
        for field in ("display_before", "display_after"):
            for key, values in (("id", (None,)), ("refresh_hz", ("120", True)),
                                ("external", (0, "true"))):
                for value in (absent, *values):
                    with self.subTest(field=field, key=key, value="absent" if value is absent else value):
                        path = self.fixture()
                        def change(m):
                            if value is absent:
                                m[field].pop(key)
                            else:
                                m[field][key] = value
                        self.mutate(path, "capture-metadata.json", change)
                        self.assert_no_escape(path, good, "venue-schema:" + field)
        for field in ("profiler_before", "profiler_after"):
            for key, values in (("external", (None, 1)), ("connection", (1,)),
                                ("refresh_hz", ("120", True)), ("vrr", (0,))):
                for value in (absent, *values):
                    with self.subTest(field=field, key=key, value="absent" if value is absent else value):
                        path = self.fixture()
                        def change(m):
                            target = m[field] if key == "external" else m[field]["external"][0]
                            if value is absent:
                                target.pop(key)
                            else:
                                target[key] = value
                        self.mutate(path, "capture-metadata.json", change)
                        self.assert_no_escape(path, good, "venue-schema:" + field)

    def test_portable_forced_recursion_and_real_parsed_wrong_shapes(self):
        good = self.fixture()
        files = ("capture-metadata.json", "ready.json", "build-manifest.json", "receipt.json")
        deep = "[" * 5000 + "null" + "]" * 5000
        original = json.loads

        def force_recursion(value, *args, **kwargs):
            if isinstance(value, str) and value.startswith("[" * 100):
                raise RecursionError("forced venue recursion")
            return original(value, *args, **kwargs)

        def wrong_shape(filename):
            return {"capture-metadata.json": "not-venue-evidence",
                    "ready.json": "build-untruthful:ready-pid",
                    "build-manifest.json": "build-untruthful:manifest-bundle",
                    "receipt.json": "invalid-receipt"}[filename]

        def write_raw(path, filename, raw):
            (path / filename).write_text(raw)
            if filename == "build-manifest.json":
                digest = hashlib.sha256((path / filename).read_bytes()).hexdigest()
                self.mutate(path, "capture-metadata.json", lambda m: m["build"].update(manifest_sha256=digest))

        for filename in files:
            with self.subTest(filename=filename, kind="forced"):
                path = self.fixture()
                write_raw(path, filename, deep)
                with patch.object(mac_perf_score.json, "loads", side_effect=force_recursion):
                    self.assert_no_escape(path, good, "invalid-" + filename)
                    if filename == "capture-metadata.json":
                        for left, right, arm in ((path, good, "baseline"), (good, path, "candidate")):
                            code, compared = compare(left, right)
                            self.assertEqual((code, compared["reason"]), (2, "inconclusive-arm"))
                            self.assertEqual(compared[arm], {"status": "inconclusive",
                                                             "reason": "invalid-capture-metadata.json"})
                        legacy = strip(good)
                        (legacy / filename).write_text(deep)
                        self.assertEqual(grade(legacy), (2, {"status": "inconclusive",
                                                           "reason": "invalid-capture-metadata.json"}))
            for raw in ("[]", "null", "1"):
                with self.subTest(filename=filename, raw=raw):
                    path = self.fixture()
                    write_raw(path, filename, raw)
                    self.assert_no_escape(path, good, wrong_shape(filename))
            with self.subTest(filename=filename, kind="real-deep"):
                path = self.fixture()
                write_raw(path, filename, deep)
                try:
                    original(deep)
                except RecursionError:
                    expected = "invalid-" + filename
                else:
                    expected = wrong_shape(filename)
                self.assert_no_escape(path, good, expected)
            with self.subTest(filename=filename, kind="real-decimal"):
                path = self.fixture()
                raw = "1" + "0" * 5000
                write_raw(path, filename, raw)
                try:
                    value = original(raw)
                except ValueError as error:
                    self.assertIn("limit", str(error))
                    expected = "invalid-" + filename
                else:
                    self.assertIs(type(value), int)
                    expected = wrong_shape(filename)
                self.assert_no_escape(path, good, expected)

    def test_implicit_compare_marker_and_legacy_exception_precedence(self):
        good = self.fixture()
        marked = self.fixture()
        self.mutate(marked, "capture-metadata.json", lambda m: m.update(viewport=[10**400, 800]))
        viewport = (2, {"status": "inconclusive", "reason": "invalid-viewport"})
        for venue in (None, "m1"):
            code, report = grade(marked, venue=venue)
            self.assertEqual((code, report["status"], report["reason"]),
                             (2, "inconclusive", "invalid-viewport"))
            self.assertEqual([check["reason"] for check in report["venue"]["checks"]], [None] * 6)
            for left, right, arm in ((marked, good, "baseline"), (good, marked, "candidate")):
                code, compared = compare(left, right, venue=venue)
                self.assertEqual((code, compared["reason"]), (2, "inconclusive-arm"))
                self.assertEqual(compared[arm], report)
        for raw in ("[" * 5000 + "null" + "]" * 5000, "1" + "0" * 5000):
            with self.subTest(raw=raw[:8]):
                try:
                    json.loads(raw)
                except (RecursionError, ValueError) as error:
                    failure = type(error)
                else:
                    failure = None
                bad = self.fixture()
                (bad / "capture-metadata.json").write_text(raw)
                for left, right, arm in ((bad, good, "baseline"), (good, bad, "candidate")):
                    if failure is None:
                        expected = "not-venue-evidence"
                    else:
                        expected = "invalid-capture-metadata.json"
                    code, compared = compare(left, right)
                    self.assertEqual((code, compared["reason"]), (2, "inconclusive-arm"))
                    self.assertEqual(compared[arm], {"status": "inconclusive", "reason": expected})
                    self.assertEqual(compare(left, right, venue="m1"), (code, compared))
                if failure is not None:
                    legacy = strip(good)
                    (legacy / "capture-metadata.json").write_text(raw)
                    reason = "invalid-capture-metadata.json"
                    self.assertEqual(grade(legacy), (2, {"status": "inconclusive", "reason": reason}))
                    self.assertEqual(compare(legacy, legacy), (2, {
                        "status": "inconclusive", "reason": "mismatched-ab-surfaces",
                        "baseline": {"status": "inconclusive", "reason": reason},
                        "candidate": {"status": "inconclusive", "reason": reason}}))
                unmarked = strip(good)
                unknown = strip(good)
                (unknown / "capture-metadata.json").write_text(raw)
                for left, right in ((unmarked, unknown), (unknown, unmarked)):
                    self.assertEqual(compare(left, right)[1]["reason"], "mismatched-ab-surfaces")
                    if failure is not None:
                        arm = "baseline" if left == unknown else "candidate"
                        self.assertEqual(compare(left, right)[1][arm],
                                         {"status": "inconclusive", "reason": "invalid-capture-metadata.json"})
                first = strip(good)
                self.mutate(first, "capture-metadata.json", lambda m: m.update(viewport=[10**400, 800]))
                second = strip(good)
                (second / "capture-metadata.json").write_text(raw)
                reason = "invalid-capture-metadata.json" if failure is not None else "invalid-metadata"
                other = (2, {"status": "inconclusive", "reason": reason})
                for left, right in ((first, second), (second, first)):
                    baseline, candidate = (viewport, other) if left == first else (other, viewport)
                    self.assertEqual(compare(left, right), (2, {
                        "status": "inconclusive", "reason": "mismatched-ab-surfaces",
                        "baseline": baseline[1], "candidate": candidate[1]}))

    def test_api_compare_rehearsal_surface_order_and_reason_inventory(self):
        good = self.fixture()
        bad = self.fixture()
        self.mutate(bad, "capture-metadata.json", lambda m: m.update(ordinal=39))
        self.assert_no_escape(bad, good, "identity-invalid:ordinal")
        self.report(strip(good), "not-venue-evidence")
        (good / "capture-metadata.json").read_text()
        for venue in ("x", "", False):
            with self.assertRaisesRegex(ValueError, "unsupported-venue"):
                grade(good, venue=venue)
            with self.assertRaisesRegex(ValueError, "unsupported-venue"):
                compare(good, bad, venue=venue)
        legacy = strip(self.fixture())
        for left, right in ((good, legacy), (legacy, good)):
            self.assertEqual(compare(left, right)[1]["reason"], "mismatched-venue")
            self.assertEqual(compare(left, right, venue="m1")[1]["reason"], "not-venue-evidence")
        self.observed.add("mismatched-venue")
        self.observed.add("not-venue-evidence")
        candidate = self.fixture(slow=4, start_ns=200_000_000)
        self.assertEqual(compare(good, candidate, venue="m1")[0], 1)
        rehearsal = self.fixture(mode="rehearsal")
        self.mutate(rehearsal, "capture-metadata.json", lambda m: m.update(host={"model": "Mac17,7"}, campaign_id="x"))
        for field in ("display_before", "display_after"):
            self.mutate(rehearsal, "capture-metadata.json", lambda m: m[field].update(refresh_hz=60.0))
        for field in ("profiler_before", "profiler_after"):
            self.mutate(rehearsal, "capture-metadata.json", lambda m: m[field]["external"][0].update(refresh_hz=60.0))
        def proof(r):
            for sample in r["screen_proof"]["samples"]:
                sample.update(maximum_fps=60, cg_refresh_hz=60.0,
                              minimum_refresh_interval=1 / 60, maximum_refresh_interval=1 / 60)
        self.mutate(rehearsal, "receipt.json", proof)
        _, report = self.report(rehearsal, "rehearsal-only")
        self.assertEqual(report["would_be"], {"exit": 0, "reason": None})
        self.assertEqual(self.gate(report, "identity"), "identity-invalid:campaign_id")
        self.assertEqual(self.gate(report, "profiler"), "profiler-conflict:refresh")
        self.assertEqual(self.gate(report, "screen"), "screen-proof-conflict:maximum_fps")
        self.assertIsNone(self.gate(report, "display"))
        self.assertIsNone(self.gate(report, "trace"))
        self.assertNotIn("phases", report)
        self.assertIn("raw", report)
        self.assertEqual(compare(good, rehearsal, venue="m1")[1]["candidate"], report)
        literal = ("songs", "suggestions", "leaderboards", "rivals", "compete", "shop", "settings", "song-detail",
                   "song-leaderboard", "player-profile", "search", "notifications", "song-paths", "full-rankings",
                   "full-combo-rankings", "band-rankings", "song-band-leaderboard", "statistics", "all-rivals",
                   "rival-detail", "rivalry", "player-bands", "band-detail", "player-history", "privacy-policy",
                   "songs-filter", "songs-sort", "suggestions-filter", "songs-filter-sub:year",
                   "songs-filter-sub:duration", "songs-filter-sub:shop", "songs-filter-sub:double-bass",
                   "songs-filter-sub:score.global", "songs-filter-sub:score.individual", "songs-filter-sub:season",
                   "songs-filter-sub:percentile", "songs-filter-sub:stars", "songs-filter-sub:intensity")
        self.assertEqual(mac_perf_score.SURFACES_38, literal)
        self.assertEqual(len(literal), 38)
        self.assertEqual(set(literal), {mac_perf_score.canonical(k) for k in mac_perf_score.SURFACES})
        self.assertNotIn("global-search", literal)
        self.assertTrue(all(reason in mac_perf_score.VENUE_REASONS or reason == "ambiguous-display"
                            or reason.startswith(mac_perf_score.VENUE_REASON_PREFIXES) or reason in self.LEGACY_REASONS
                            for reason in self.observed))


if __name__ == "__main__":
    unittest.main()
