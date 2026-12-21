"""Reject false-positive comparison evidence without launching either native app."""
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

if sys.platform == "win32":
    raise unittest.SkipTest("Apple capture uses POSIX build locks")

from tools import apple_parity as parity


class AppleParityTests(unittest.TestCase):
    """Exercise the same gates applied to private captures."""

    def setUp(self):
        """Model one completed driver run with the actual near-zero window offset."""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.args = parity.drive("songs", "http://127.0.0.1:8765", self.root)
        self.frame = self.root / "songs.frame"
        self.frame.write_text("{{0, -5.684e-14}, {951, 669}}\n")
        self.tree = self.root / "songs.ax"
        self.tree.write_text("Window, 0x10, {{0.0, -0.0}, {951.0, 669.0}}\nfst.songs.list")
        self.record()

    def record(self, *, result="drive OK", name="songs"):
        """Write fixture metadata and completion markers."""
        data = {"command": self.args, "fixture": parity.fixture(name)}
        (self.root / "songs.log").write_text(json.dumps(data) + "\nhost step done: ok\n" + result)

    def test_requires_open_duo_window_and_inner_framebuffer(self):
        """A correct app frame alone cannot prove the inner panel is lit."""
        with patch.object(parity, "check_image") as check:
            self.assertIn("fst.songs.list", parity.verify_duo("songs", self.root))
            check.assert_called_once_with(self.root / "songs.png", inner=True)
        with patch.object(parity, "png_size", return_value=(1398, 2034)):
            with self.assertRaisesRegex(ValueError, "panel"):
                parity.verify_duo("songs", self.root)
        self.tree.write_text("Window, 0x10, {{0, 0}, {1210, 834}}")
        with self.assertRaisesRegex(ValueError, "window"):
            parity.verify_duo("songs", self.root)

    def test_rejects_failed_run_wrong_account_and_debug_geometry(self):
        """An old screenshot must not rescue a failed or spoofed driver run."""
        self.record(result="drive FAILED")
        with self.assertRaisesRegex(ValueError, "unsuccessful"):
            parity.verify_duo("songs", self.root)
        self.record(name="player-history")
        with self.assertRaisesRegex(ValueError, "fixture"):
            parity.verify_duo("songs", self.root)
        self.args[5:5] = ["--env", "FST_DEBUG_DUO_WINDOW=unfolded-landscape"]
        self.record()
        with self.assertRaisesRegex(ValueError, "override"):
            parity.verify_duo("songs", self.root)

    def test_capture_uses_only_numeric_loopback(self):
        """Never inherit or send fixture data to a non-loopback service."""
        for origin in ("https://example.org", "http://localhost:80", "http://127.0.0.1:0"):
            with self.assertRaises(ValueError):
                parity.drive("songs", origin, self.root)

    def test_ready_content_order_and_visible_metric_are_required(self):
        """File presence, raw wire levels, reversed rows and loading states are insufficient."""
        mac = "fst.songs.row.fixture-orbit\nfst.songs.row.fixture-pulse"
        parity.check_landmarks("songs", mac, mac)
        with self.assertRaisesRegex(ValueError, "out of order"):
            parity.check_landmarks("songs", mac, "\n".join(reversed(mac.splitlines())))
        with self.assertRaisesRegex(ValueError, "unsettled"):
            parity.check_landmarks("songs", mac + "\nAXBusyIndicator", mac)
        levels = "\n".join(f"Difficulty {n} of 7" for n in (3, 4, 5, 2))
        with self.assertRaisesRegex(ValueError, "Difficulty"):
            parity.check_landmarks("difficulty-meter", "Lead: 2", levels)

    def test_notification_fixture_state_not_just_rows_or_badge(self):
        """Only an unread capture may satisfy an explicitly unread fixture."""
        mac_unread = (
            "fst.notifications.new | AXHeading | New |  | false\n"
            "fst.notifications.row.fixture-notif-1 | AXButton | Unread. Fixture Pulse | Unread | false\n"
            "fst.notifications.row.fixture-notif-2 | AXButton | Unread. Fixture Pulse | Unread | false"
        )
        duo_unread = (
            "CollectionView, identifier: 'fst.notifications.list'\n"
            "StaticText, label: 'New'\n"
            "Button, identifier: 'fst.notifications.row.fixture-notif-1', label: 'Fixture Pulse'\n"
            "Button, identifier: 'fst.notifications.row.fixture-notif-2', label: 'Fixture Pulse'"
        )
        mac_read = (
            "fst.notifications.row.fixture-notif-1 | AXButton | Fixture Pulse | Read | false\n"
            "fst.notifications.row.fixture-notif-2 | AXButton | Fixture Pulse | Read | false"
        )
        duo_read = duo_unread.replace("StaticText, label: 'New'\n", "")
        fixture = {**parity.fixture("notifications"), "notification_state": "unread"}
        with patch.object(parity, "fixture", return_value=fixture):
            parity.check_landmarks("notifications", mac_unread, duo_unread)
            for mac, duo in (
                (mac_read, duo_unread),
                (mac_unread, duo_read),
                (mac_read, duo_read),
                (mac_unread.replace("| Unread |", "| Read |", 1), duo_unread),
            ):
                for extra in ("fst.notifications.page\n", "Notifications, 2 unread\n"):
                    with self.subTest(mac=mac, duo=duo, extra=extra):
                        with self.assertRaises(ValueError):
                            parity.check_landmarks("notifications", extra + mac, extra + duo)

        fixture["notification_state"] = "all-read"
        with patch.object(parity, "fixture", return_value=fixture):
            parity.check_landmarks("notifications", mac_read, duo_read)

    def notification_trees(self):
        """Return realistic, scoped unread trees and their all-read counterparts."""
        mac = [
            "fst.notifications.page | AXGroup | Notifications |  | false",
            "fst.notifications.new | AXHeading | New |  | false",
            "fst.notifications.row.fixture-notif-1 | AXButton | Unread. Fixture | Pulse | Unread | false",
            "fst.notifications.row.fixture-notif-2 | AXButton | Unread. Fixture Pulse | Unread | false",
        ]
        duo = [
            "Window, 0x10, {{0, 0}, {951, 669}}",
            "  StaticText, label: 'Item Shop: New'",
            "  Button, label: 'Notifications, 2 unread'",
            "  CollectionView, 0x11, {{1, 2}, {500, 600}}, identifier: 'fst.notifications.list'",
            "    StaticText, 0x12, {{1, 2}, {500, 30}}, label: 'New'",
            "    Button, 0x13, {{1, 32}, {500, 50}}, identifier: 'fst.notifications.row.fixture-notif-1', label: 'Fixture'",
            "    Button, 0x14, {{1, 82}, {500, 50}}, identifier: 'fst.notifications.row.fixture-notif-2', label: 'Fixture'",
            "  Toolbar, 0x15, {{0, 0}, {100, 30}}",
        ]
        read_mac = [mac[0]] + [
            line.replace("Unread. ", "").replace(" | Unread |", " | Read |")
            for line in mac[2:]
        ]
        read_duo = duo[:4] + duo[5:]
        return mac, duo, read_mac, read_duo

    def check_notification_trees(self, mac, duo, state):
        """Apply an explicit fixture intent to a pair of line arrays."""
        fixture = {**parity.fixture("notifications"), "notification_state": state}
        with patch.object(parity, "fixture", return_value=fixture):
            parity.check_landmarks("notifications", "\n".join(mac), "\n".join(duo))

    def test_notification_real_tree_scope_and_decoys(self):
        """Only headings inside the notification list establish displayed state."""
        mac, duo, read_mac, read_duo = self.notification_trees()
        self.check_notification_trees(mac, duo, "unread")
        self.check_notification_trees(read_mac, read_duo, "all-read")
        for state, left, right in (
            ("all-read", read_mac, duo),
            ("unread", mac, read_duo),
            ("unread", mac, read_duo + ["    StaticText, label: 'New'"]),
            ("unread", mac, ["StaticText, label: 'New'"] + read_duo),
        ):
            with self.subTest(state=state, right=right):
                with self.assertRaises(ValueError):
                    self.check_notification_trees(left, right, state)

        flat = [
            "CollectionView, identifier: 'fst.notifications.list'",
            "Button, identifier: 'fst.notifications.row.fixture-notif-1'",
            "Button, identifier: 'fst.notifications.row.fixture-notif-2'",
        ]
        for boundary in ("Toolbar,", "Window,", "NavigationBar,", "CollectionView,",
                         "Path to element:", "Query chain:"):
            with self.subTest(boundary=boundary):
                with self.assertRaises(ValueError):
                    self.check_notification_trees(
                        mac, flat + [boundary, "StaticText, label: 'New'"], "unread"
                    )

    def test_notification_mixed_feed_fails_both_intents(self):
        """A New/Older mixture cannot represent either supported state."""
        mac, duo, read_mac, read_duo = self.notification_trees()
        mixed_mac = mac[:3] + [
            "fst.notifications.older | AXHeading | Older |  | false",
            read_mac[-1],
        ]
        mixed_duo = duo[:6] + ["    StaticText, label: 'Older'"] + duo[6:]
        for state, left, right in (
            ("unread", mixed_mac, duo),
            ("unread", mac, mixed_duo),
            ("all-read", mixed_mac, read_duo),
            ("all-read", read_mac, mixed_duo),
        ):
            with self.subTest(state=state, left=left, right=right):
                with self.assertRaises(ValueError):
                    self.check_notification_trees(left, right, state)

    def test_notification_heading_and_row_order_multiplicity_and_roles(self):
        """Extra, duplicated, reordered or noninteractive nodes cannot be hidden."""
        mac, duo, _, _ = self.notification_trees()
        mac_cases = {
            "late heading": [mac[0], *mac[2:], mac[1]],
            "duplicate heading": mac[:2] + [mac[1]] + mac[2:],
            "reversed rows": mac[:2] + mac[2:][::-1],
            "duplicate row": mac + [mac[2]],
            "extra row": mac + [mac[3].replace("fixture-notif-2", "fixture-notif-3")],
            "wrong row role": mac[:2] + [mac[2].replace("AXButton", "AXStaticText")] + mac[3:],
        }
        duo_cases = {
            "late heading": duo[:4] + duo[5:7] + [duo[4]] + duo[7:],
            "duplicate heading": duo[:5] + [duo[4]] + duo[5:],
            "reversed rows": duo[:5] + duo[5:7][::-1] + duo[7:],
            "duplicate row": duo[:7] + [duo[5]] + duo[7:],
            "extra row": duo[:7] + [duo[6].replace("fixture-notif-2", "fixture-notif-3")] + duo[7:],
            "wrong row role": duo[:5] + [duo[5].replace("Button,", "StaticText,")] + duo[6:],
            "extra non-button row": duo[:7] + [
                duo[6].replace("Button,", "StaticText,").replace("fixture-notif-2", "fixture-notif-3")
            ] + duo[7:],
        }
        for side, cases in (("Mac", mac_cases), ("Duo", duo_cases)):
            for case, tree in cases.items():
                with self.subTest(side=side, case=case):
                    with self.assertRaises(ValueError):
                        self.check_notification_trees(
                            tree if side == "Mac" else mac,
                            tree if side == "Duo" else duo,
                            "unread",
                        )

    def test_notification_state_requires_explicit_declaration(self):
        """Valid-looking trees never supply missing or unsupported intent."""
        mac, duo, _, _ = self.notification_trees()
        fixture = parity.fixture("notifications")
        for state in (None, "mixed", "loaded", ""):
            with self.subTest(state=state):
                with patch.object(parity, "fixture", return_value={**fixture, "notification_state": state}):
                    with self.assertRaisesRegex(ValueError, "undeclared notification state"):
                        parity.check_landmarks("notifications", "\n".join(mac), "\n".join(duo))
        with patch.object(parity, "fixture", return_value={
            key: value for key, value in fixture.items() if key != "notification_state"
        }):
            with self.assertRaisesRegex(ValueError, "undeclared notification state"):
                parity.check_landmarks("notifications", "\n".join(mac), "\n".join(duo))

    def test_notification_malformed_or_unsettled_trees_rejected(self):
        """Incomplete nodes, missing scopes and contradictory row values fail closed."""
        mac, duo, _, _ = self.notification_trees()
        mac_cases = {
            "four-field row": mac[:2] + [mac[2].rsplit(" | ", 1)[0].replace(" | Pulse", "")] + mac[3:],
            "four-field heading": [mac[0], "fst.notifications.new | AXHeading | New | false"] + mac[2:],
            "four-field older": mac[:3] + ["fst.notifications.older | AXHeading | Older | false"] + mac[3:],
            "prefix and read": mac[:2] + [mac[2].replace(" | Unread |", " | Read |")] + mac[3:],
            "no prefix and unread": mac[:2] + [mac[2].replace("Unread. ", "")] + mac[3:],
            "empty value": mac[:2] + [mac[2].replace(" | Unread |", " |  |")] + mac[3:],
        }
        duo_cases = {
            "missing list": duo[:3] + duo[4:],
            "duplicate list": duo[:4] + [duo[3]] + duo[4:],
            "activity indicator": duo[:5] + ["    ActivityIndicator, label: 'Loading'"] + duo[5:],
            "loading label": duo[:5] + ["    StaticText, label: 'Loading Notifications'"] + duo[5:],
        }
        for side, cases in (("Mac", mac_cases), ("Duo", duo_cases)):
            for case, tree in cases.items():
                with self.subTest(side=side, case=case):
                    with self.assertRaises(ValueError):
                        self.check_notification_trees(
                            tree if side == "Mac" else mac,
                            tree if side == "Duo" else duo,
                            "unread",
                        )

    def test_notification_all_read_symmetry_and_older(self):
        """All-read rejects either contaminated arm while allowing optional Older."""
        mac, duo, read_mac, read_duo = self.notification_trees()
        for left, right in ((mac, read_duo), (read_mac, duo), (mac, duo)):
            with self.subTest(left=left, right=right):
                with self.assertRaises(ValueError):
                    self.check_notification_trees(left, right, "all-read")
        for mixed_rows in (read_mac[:2] + [mac[3]], read_mac[:1] + [mac[2], read_mac[2]]):
            with self.subTest(mixed_rows=mixed_rows):
                with self.assertRaises(ValueError):
                    self.check_notification_trees(mixed_rows, read_duo, "all-read")
        wrong_role_new = read_mac[:1] + [mac[1].replace("AXHeading", "AXStaticText")] + read_mac[1:]
        with self.assertRaises(ValueError):
            self.check_notification_trees(wrong_role_new, read_duo, "all-read")
        older_mac = read_mac[:1] + ["fst.notifications.older | AXHeading | Older |  | false"] + read_mac[1:]
        older_duo = read_duo[:4] + ["    StaticText, label: 'Older'"] + read_duo[4:]
        for left, right in ((older_mac, older_duo), (older_mac, read_duo), (read_mac, older_duo)):
            with self.subTest(left=left, right=right):
                self.check_notification_trees(left, right, "all-read")
        for left, right in (
            (read_mac + [older_mac[1]], read_duo),
            (older_mac[:2] + [older_mac[1]] + older_mac[2:], read_duo),
            (read_mac, read_duo[:6] + [older_duo[4]] + read_duo[6:]),
            (read_mac, older_duo[:5] + [older_duo[4]] + older_duo[5:]),
        ):
            with self.subTest(left=left, right=right):
                with self.assertRaises(ValueError):
                    self.check_notification_trees(left, right, "all-read")

    def test_notification_fixture_is_scoped(self):
        """Only notifications gains intent; the other drives do not gain a reset."""
        fixture = parity.fixture("notifications")
        self.assertEqual(fixture.get("notification_state"), "unread")
        for name in parity.LANDMARKS:
            if name == "notifications":
                continue
            with self.subTest(name=name):
                self.assertNotIn("notification_state", parity.fixture(name))
                self.assertNotIn("FST_UI_TEST_CLEAR_PROFILE=1", parity.drive(
                    name, "http://127.0.0.1:9", self.root
                ))

    def test_notification_legacy_receipt_rejected(self):
        """An unannotated legacy receipt cannot satisfy declared unread intent."""
        fixture = parity.fixture("notifications")
        declared = {**fixture, "notification_state": "unread"}
        args = parity.drive("notifications", "http://127.0.0.1:8765", self.root)
        legacy = {key: value for key, value in fixture.items() if key != "notification_state"}
        (self.root / "notifications.log").write_text(json.dumps({
            "command": args, "fixture": legacy,
        }) + "\nhost step done: ok\ndrive OK")
        with patch.object(parity, "fixture", return_value=declared):
            with self.assertRaisesRegex(ValueError, "mismatched fixture"):
                parity.verify_duo("notifications", self.root)

    def test_all_inventory_entries_have_a_real_comparison_owner(self):
        """An added page or control cannot silently disappear from the paired pass."""
        inventory = json.loads((parity.ROOT / "contracts/product.json").read_text())
        self.assertEqual(set(parity.LANDMARKS), {item["id"] for item in inventory["pages"] + inventory["controls"]})
        self.assertTrue(set(parity.OWNERS.values()) <= parity.LANDMARKS.keys() - parity.OWNERS.keys())

    def test_seen_reset_is_explicit_and_scoped_to_notifications(self):
        """Only the opted-in notifications drive gains the reset environment pair."""
        origin = "http://127.0.0.1:9"
        default = parity.drive("notifications", origin, self.root)
        opted_in = parity.drive("notifications", origin, self.root, reset_seen=True)
        pair = ["--env", "FST_UI_TEST_CLEAR_PROFILE=1"]
        self.assertEqual(opted_in.count(pair[1]), 1)
        index = opted_in.index(pair[1]) - 1
        self.assertEqual(opted_in[index:index + 2], pair)
        self.assertLess(index, opted_in.index("--steps"))
        self.assertEqual(opted_in[:index] + opted_in[index + 2:], default)
        for name in parity.LANDMARKS:
            with self.subTest(name=name):
                self.assertFalse(any("CLEAR_PROFILE" in arg for arg in parity.drive(name, origin, self.root)))
                if name != "notifications":
                    with self.assertRaises(ValueError):
                        parity.drive(name, origin, self.root, reset_seen=True)

    def test_capture_records_reset_only_for_notifications(self):
        """Capture logs the exact command without starting a mock or driver process."""
        with patch.object(parity.subprocess, "Popen") as popen, patch.object(parity.subprocess, "run") as run:
            server = popen.return_value.__enter__.return_value
            server.stdout.readline.return_value = "listening on 127.0.0.1:9\n"
            for name in ("notifications", "settings"):
                with self.subTest(name=name):
                    parity.capture_duo(self.root, name)
                    receipt = json.loads((self.root / f"{name}.log").read_text().splitlines()[0])
                    command = receipt["command"]
                    self.assertEqual(command, run.call_args.args[0])
                    self.assertEqual(command.count("FST_UI_TEST_CLEAR_PROFILE=1"), int(name == "notifications"))
                    self.assertEqual(receipt["fixture"], parity.fixture(name))
            self.assertEqual(popen.call_count, 2)
            self.assertEqual(run.call_count, 2)
            self.assertEqual(server.terminate.call_count, 2)

    def test_notification_receipt_requires_reset_with_matching_fixture(self):
        """Reject legacy commands at the target gate, not the fixture gate."""
        origin = "http://127.0.0.1:9"
        log = self.root / "notifications.log"
        receipt = {
            "command": parity.drive("notifications", origin, self.root),
            "fixture": parity.fixture("notifications"),
        }
        log.write_text(json.dumps(receipt) + "\n")
        with self.assertRaisesRegex(ValueError, "wrong target"):
            parity.verify_duo("notifications", self.root)
        receipt["command"] = parity.drive("notifications", origin, self.root, reset_seen=True)
        log.write_text(json.dumps(receipt) + "\n")
        with self.assertRaisesRegex(ValueError, "unsuccessful driver"):
            parity.verify_duo("notifications", self.root)


class X11OfflineTests(unittest.TestCase):
    """Exercise isolated-arm gates without starting a process or sending a signal."""

    def setUp(self):
        """Trap accidental real process and signal operations."""
        for target in ("tools.apple_parity.subprocess.Popen", "tools.apple_parity.subprocess.run",
                       "os.kill", "os.killpg"):
            guard = patch(target, side_effect=AssertionError("real OS operation"))
            guard.start()
            self.addCleanup(guard.stop)

    def arm(self, signature="sample()", labels=(), kinds=(), cases=()):
        """Construct a minimal artifact-free arm."""
        suite = parity.ArmSuite("FestivalUITests.Example", "Example", True)
        selector = parity.Selector(suite.id, signature, "canonical", labels, kinds, cases)
        arm = parity.Arm("toy", "toy", (suite,), (selector,), None, frozenset(),
                         frozenset(), (), (), parity.Timeouts(), "toy/1",
                         "one-selector-per-process")
        return arm, selector

    def envelope(self, signature, cases=()):
        """Build a synthetic Swift Testing log in the observed event grammar."""
        verdict = f" with {len(cases)} test cases" if cases else ""
        return "\n".join([
            "◇ Test run started.",
            "↳ Testing Library Version: 2503",
            "↳ Target Platform: arm64e-apple-macos14.0",
            "2026-01-02 12:34:56.123 test[123:456] fixture diagnostic",
            "◇ Suite Example started.",
            f"◇ Test {signature} started.",
            *cases,
            f"✔ Test {signature}{verdict} passed after 0.001 seconds.",
            "✔ Suite Example passed after 0.001 seconds.",
            "✔ Test run with 1 test in 1 suite passed after 0.001 seconds.",
        ]) + "\n"

    def test_per_label_cases_and_raw_suffix(self):
        """A raw value can contain delimiters other than the declared label delimiter."""
        signature = "sample(a:b:)"
        cases = (("left to middle", "false"),
                 ("left to sample(a:b:) started. tail", "true"))
        arm, selector = self.arm(signature, ("a", "b"), ("raw", "bool"), cases)
        lines = [parity.render(selector, case) for case in cases]
        parity.validate_arm(arm)
        grade = parity.grade_selector_log(self.envelope(signature, lines), selector, arm, exit=0)
        self.assertEqual(grade["failures"], [])
        self.assertEqual(grade["cases_seen"], [list(case) for case in cases])
        grade = parity.grade_selector_log(self.envelope(signature, lines[::-1]), selector, arm, exit=0)
        self.assertTrue(grade["failures"])

    def test_collision_and_duplicate_cases_rejected(self):
        """Rendering must be injective even for one label."""
        for labels, cases in (
            (("input",), (("x, input → y",), ("other",))),
            (("a", "b"), (("x, b → y", "z"), ("other", "value"))),
            (("a",), (("same",), ("same",))),
        ):
            with self.subTest(cases=cases):
                signature = "sample(" + "".join(label + ":" for label in labels) + ")"
                arm, _ = self.arm(signature, labels, ("raw",) * len(labels), cases)
                with self.assertRaises(ValueError):
                    parity.validate_arm(arm)

    def test_infrastructure_precedes_failure(self):
        """Unsupported output and zero matches are infrastructure even with test failures."""
        arm, selector = self.arm()
        for extra in ("warning: No matching test cases were run", "\x1b[32mtext",
                      "◇\ufe0e Test other() started.", "◇\ufe0f Test other() started."):
            with self.subTest(extra=extra):
                with self.assertRaises(parity.ArmInfrastructureError):
                    parity.grade_selector_log(
                        self.envelope("sample()") + "✘ recorded an issue\n" + extra,
                        selector, arm, exit=1,
                    )

    def test_runtime_refuses_without_profile_before_spawn(self):
        """Direct runtime calls enforce the empty approval list before process creation."""
        arm, _ = self.arm()
        with tempfile.TemporaryDirectory() as temporary:
            fake = unittest.mock.Mock()
            fake.root = Path(temporary)
            self.assertEqual(parity.APPROVED_ISOLATION_SHA256, frozenset())
            with tempfile.TemporaryFile(dir=temporary) as sink:
                with self.assertRaises(parity.ArmRefusal):
                    parity.mac_exec([parity.SWIFT, "test", "list"], env={}, sink=sink,
                                    timeout=1, arm=arm, phase="runtime", _os=fake)
            fake.popen.assert_not_called()

    def test_environment_scrubs_overrides(self):
        """Render and Git overrides cannot leak into child processes."""
        import os

        injected = {"FST_DEBUG_WINDOW_SIZE": "1", "TEST_RUNNER_FST_API_BASE_URL": "1",
                    "GIT_DIR": "1", "GIT_ALTERNATE_OBJECT_DIRECTORIES": "1",
                    "DYLD_INSERT_LIBRARIES": "1", "SWT_X": "1",
                    "FORCE_COLOR": "1", "CLICOLOR_FORCE": "1"}
        arm, _ = self.arm()
        with patch.dict(os.environ, injected):
            env, stripped = parity.mac_env(arm)
        for name in injected:
            self.assertNotIn(name, env)
            self.assertIn(name, stripped)
        self.assertEqual(stripped, sorted(set(stripped)))
        for key, value in parity.FIXED_ENV.items():
            self.assertEqual(env[key], value)

    def test_synthetic_out_of_group_lineage(self):
        """Wait for escaped descendants but never send them individual signals."""
        class FakeOS:
            """Provide bounded process snapshots and a simulated clock."""

            def __init__(self, root, exits):
                self.root = root
                self.exits = exits
                self.clock = 0.0
                self.calls = []
                self.proc = unittest.mock.Mock(pid=4100, returncode=None)

            def popen(self, *args, **kwargs):
                self.calls.append(("popen", args))
                return self.proc

            def ps(self, timeout):
                self.calls.append(("ps", timeout))
                root_state = "S" if self.clock == 0 else "Z"
                rows = (f"4100 100 4100 501 {root_state} Sun Dec 20 12:00:00 2026 root\n")
                if not self.exits or self.clock < 0.5:
                    rows += "4101 4100 4200 501 S Sun Dec 20 12:00:01 2026 child\n"
                return rows

            def monotonic(self):
                return self.clock

            def sleep(self, seconds):
                self.clock += seconds
                if self.clock > 30:
                    raise AssertionError("unbounded cleanup")

            def killpg(self, pid, sig):
                self.calls.append(("killpg", pid, sig))

            def reap(self, proc, timeout):
                self.calls.append(("reap", timeout))
                proc.returncode = 0
                return 0

        arm, _ = self.arm()
        for exits in (True, False):
            with self.subTest(exits=exits), tempfile.TemporaryDirectory() as temporary:
                api = FakeOS(Path(temporary), exits)
                with tempfile.TemporaryFile(dir=temporary) as sink:
                    if exits:
                        result = parity.mac_exec([parity.SWIFT, "--version"], env={}, sink=sink,
                                                 timeout=1, arm=arm, phase="compile", _os=api)
                        self.assertEqual(result.hygiene["escaped"], [])
                        self.assertGreaterEqual(api.clock, 0.5)
                    else:
                        with self.assertRaises(parity.ArmInfrastructureError) as failure:
                            parity.mac_exec([parity.SWIFT, "--version"], env={}, sink=sink,
                                            timeout=1, arm=arm, phase="compile", _os=api)
                        self.assertEqual([row["pid"] for row in failure.exception.hygiene["escaped"]],
                                         [4101])
                    self.assertFalse(any(call[0] == "killpg" for call in api.calls))
                    self.assertLessEqual(api.clock, arm.timeouts.natural_exit + 3 * arm.timeouts.grace + 10)

    def test_synthetic_receipt_round_trip_and_tampering(self):
        """Require a complete receipt before crediting rejection of modified records."""
        import copy

        arm, selector = self.arm()
        profile_hash = "1" * 64
        binaries = {
            key: {"path": path, "realpath": path, "sha256": "c" * 64, "version": "fixture"}
            for key, path in (("git", parity.GIT), ("swift", parity.SWIFT),
                              ("xcodebuild", parity.XCODEBUILD),
                              ("sandbox-exec", parity.SANDBOX_EXEC), ("ps", parity.PS))
        }
        with tempfile.TemporaryDirectory() as temporary, patch.object(
            parity, "APPROVED_ISOLATION_SHA256", frozenset({profile_hash})
        ):
            root = Path(temporary)
            runs = root / "toy.runs"
            runs.mkdir()
            (root / "toy").mkdir()
            name = parity._run_name(1, selector)
            (runs / name).mkdir()

            def put(name, value):
                """Store JSON or text in the synthetic archive."""
                (runs / name).write_text(json.dumps(value) if not isinstance(value, str) else value)

            def digest(name):
                """Hash the archived bytes."""
                return parity._digest((runs / name).read_bytes())

            put("toolchain.txt", "Swift fixture\nXcode fixture\n")
            put("build.log", "Build complete\n")
            put("list.log", "FestivalUITests.Example/sample()\n")
            put(name + ".log", self.envelope("sample()"))
            put("manifest-0.json", {"binaries": binaries})
            seed = {"revision": "a" * 40, "dependency_tree_sha256": "b" * 64}
            put("seed.json", {**seed, "binaries": {"git": binaries["git"]}})
            pin = {
                "bin_subpath": "out/Products/Debug",
                "products": {"tree_sha256": "e" * 64, "entries": 1, "required": {}},
                "toolchain_sha256": digest("toolchain.txt"), "testing_library": "2503",
                "seed": seed, "manifest_sha256": digest("manifest-0.json"),
                "developer_dir": parity.DEVELOPER_DIR, "binaries": binaries,
                "isolation": {"profile_sha256": profile_hash},
            }
            put("pin.json", pin)
            discovered = parity.discover_selectors((runs / "list.log").read_text(), arm)
            commands = parity._commands(arm, root / "toy.build", discovered)
            command = [parity.SANDBOX_EXEC, "-p", "<profile>", *commands["selectors"]["sample()"]]
            grade = parity.grade_selector_log((runs / (name + ".log")).read_text(),
                                              selector, arm, exit=0)
            record = {
                "index": 1, "suite": selector.suite, "signature": selector.signature,
                "role": selector.role, "discovered_id": discovered["sample()"][0],
                "filter": discovered["sample()"][1], "exit": 0, "timed_out": False,
                **grade, "log_sha256": digest(name + ".log"), "files": {},
                "manifest_sha256": digest("manifest-0.json"), "pin_ok": True,
                "hygiene": {"reaped": [], "escaped": [], "survivors": [], "reap_timeout": False},
                "argv": parity._argv(command, root / "toy.build", True),
            }
            put("runs.json", [record])
            receipt = parity._receipt(root, arm, require_json=False, stripped=[])
            (root / "toy.json").write_text(json.dumps(receipt))
            self.assertEqual(parity.arm_receipt(root, arm), receipt)
            self.assertEqual(receipt["binaries"], pin["binaries"])
            for field, value in (("exit", 1), ("timed_out", True),
                                 ("failures", ["failed"]), ("argv", ["--changed"])):
                with self.subTest(field=field):
                    changed = copy.deepcopy(record)
                    changed[field] = value
                    put("runs.json", [changed])
                    with self.assertRaises(ValueError):
                        parity.arm_receipt(root, arm)
            put("runs.json", [record])


class X11AdditionalOfflineTests(unittest.TestCase):
    """Cover additional contract boundaries using only private synthetic inputs."""

    setUp = X11OfflineTests.setUp
    arm = X11OfflineTests.arm
    envelope = X11OfflineTests.envelope

    def test_commands_and_discovery_inventory(self):
        """One anchored filter is generated for every declared selector."""
        import re

        arm = parity.MAC_ARM
        text = "\n".join(s.suite + "/" + s.signature for s in arm.selectors) + "\n"
        found = parity.discover_selectors(text, arm)
        self.assertEqual(len(found), 18)
        commands = parity._commands(arm, Path("/synthetic/build"), found)
        self.assertEqual(commands["toolchain"], [[parity.SWIFT, "--version"],
                                                [parity.XCODEBUILD, "-version"]])
        self.assertEqual(commands["build"][-3:], ["--build-tests", "--jobs", "4"])
        self.assertEqual(commands["list"][:3], [parity.SWIFT, "test", "list"])
        for selector in arm.selectors:
            ident, pattern = found[selector.signature]
            self.assertEqual(pattern, "^" + __import__("re").escape(ident) + "(?:/|$)")
            self.assertEqual(pattern.count("|"), 1)
            self.assertEqual(commands["selectors"][selector.signature][-2:], ["--filter", pattern])
        first, second = [found[s.signature][0] for s in arm.selectors[:2]]
        for bad in ("^" + re.escape(first) + re.escape("(?:/|$)"),
                    "^(?:" + re.escape(first) + "|" + re.escape(second) + ")(?:/|$)"):
            with self.subTest(filter=bad):
                self.assertNotEqual(bad, found[arm.selectors[0].signature][1])
                self.assertFalse(bad.endswith("(?:/|$)") and bad.count("|") == 1
                                 and bad[1:-7] == re.escape(first))
        for mutation in (text + text.splitlines()[0] + "\n",
                         "\n".join(text.splitlines()[1:]) + "\n",
                         text + parity.PAGE_SUITE + "/extra()\n",
                         text + parity.PAGE_SUITE + "/pairedPage(_:)X\n",
                         text + "not an identifier\n"):
            with self.subTest(mutation=mutation[-100:]), self.assertRaises(ValueError):
                parity.discover_selectors(mutation, arm)

    def test_grader_rejects_event_mutations(self):
        """A syntactically complete log is not enough when event order changes."""
        arm, selector = self.arm()
        good = self.envelope("sample()")
        self.assertEqual(parity.grade_selector_log(good, selector, arm, exit=0)["failures"], [])
        for old, new in (
            ("✔ Suite Example passed after 0.001 seconds.\n", ""),
            ("◇ Suite Example started.\n◇ Test sample() started.",
             "◇ Test sample() started.\n◇ Suite Example started."),
            ("✔ Test run with 1 test in 1 suite", "✔ Test run with 2 tests in 1 suite"),
            ("✔ Suite Example passed", "⚠ Suite Example passed"),
        ):
            with self.subTest(old=old):
                result = parity.grade_selector_log(good.replace(old, new), selector, arm, exit=0)
                self.assertTrue(result["failures"])
        for bad in (good.replace("2503", "2504"), good.replace("◇ Test run started.\n", ""),
                    good.replace("◇ Test run started.\n", "◇ Test run started.\n" * 2),
                    good.replace("↳ Testing Library Version: 2503\n", ""),
                    good + "Fetching package\n"):
            with self.subTest(bad=bad), self.assertRaises(parity.ArmInfrastructureError):
                parity.grade_selector_log(bad, selector, arm, exit=0)

    def test_named_grader_and_arm_validation_regressions(self):
        """Grade the observed quoted tuple cases and reject each malformed event."""
        from dataclasses import replace

        suite = parity.ArmSuite("FestivalCoreTests.FirstRunPathSampleTests",
                                '"FirstRunPathSample"', False)
        values = ("(height: 0.0, staffTop: 50.0, count: 0)",
                  "(height: 93.0, staffTop: 50.0, count: 0)",
                  "(height: 94.0, staffTop: 50.0, count: 1)",
                  "(height: 152.0, staffTop: 50.0, count: 2)",
                  "(height: 260.0, staffTop: 50.0, count: 3)")
        selector = parity.Selector(suite.id, "wholeStaffCount(input:)", "canonical",
                                   ("input",), ("raw",), tuple((v,) for v in values))
        base, _ = self.arm()
        arm = replace(base, suites=(suite,), selectors=(selector,))
        parity.validate_arm(arm)
        lines = [
            "◇ Test case passing 1 argument input → (height: 0.0, staffTop: 50.0, count: 0) to wholeStaffCount(input:) started.",
            "◇ Test case passing 1 argument input → (height: 93.0, staffTop: 50.0, count: 0) to wholeStaffCount(input:) started.",
            "◇ Test case passing 1 argument input → (height: 94.0, staffTop: 50.0, count: 1) to wholeStaffCount(input:) started.",
            "◇ Test case passing 1 argument input → (height: 152.0, staffTop: 50.0, count: 2) to wholeStaffCount(input:) started.",
            "◇ Test case passing 1 argument input → (height: 260.0, staffTop: 50.0, count: 3) to wholeStaffCount(input:) started.",
        ]
        good = self.envelope(selector.signature, lines).replace("Suite Example", 'Suite "FirstRunPathSample"')
        result = parity.grade_selector_log(good, selector, arm, exit=0)
        self.assertEqual(result["failures"], [])
        self.assertEqual(result["cases_seen"], [[value] for value in values])
        self.assertEqual(len({case[0] for case in result["cases_seen"]}), 5)
        verdict = f"✔ Test {selector.signature} with 5 test cases"
        mutations = {
            "missing case": good.replace(lines[0] + "\n", ""),
            "duplicate case": good.replace(lines[0], lines[0] + "\n" + lines[0]),
            "extra case": good.replace(lines[0], lines[0] + "\n" + lines[0].replace(values[0], "extra")),
            "reordered cases": good.replace(lines[0] + "\n" + lines[1], lines[1] + "\n" + lines[0]),
            "wrong verdict count": good.replace(verdict, verdict.replace("5", "4")),
            "wrong argument count": good.replace("passing 1 argument ", "passing 2 arguments ", 1),
            "wrong argument wording": good.replace("passing 1 argument ", "passing 1 arguments ", 1),
            "other signature": good.replace(" to wholeStaffCount(input:) started.", " to other(input:) started.", 1),
            "case after verdict": good.replace(lines[0] + "\n", "").replace(
                '✔ Suite "FirstRunPathSample" passed', lines[0] + '\n✔ Suite "FirstRunPathSample" passed'),
            "extra verdict": good + "✔ Test other() passed after 0.001 seconds.\n",
        }
        for forbidden in ("skipped", "known issue", "recorded an issue", "✘",
                          "Some test targets reported failures"):
            mutations[forbidden] = good + forbidden + "\n"
        for name, text in mutations.items():
            with self.subTest(name=name):
                self.assertTrue(parity.grade_selector_log(text, selector, arm, exit=0)["failures"])
        self.assertTrue(parity.grade_selector_log(good, selector, arm, exit=1)["failures"])
        plain, plain_selector = self.arm()
        nonparameterized = self.envelope("sample()").replace(
            "✔ Test sample() passed", lines[0] + "\n✔ Test sample() passed")
        self.assertTrue(parity.grade_selector_log(nonparameterized, plain_selector, plain, exit=0)["failures"])
        for kinds, labels, cases in (
            (("string",), ("input",), (('a"b',), ("valid",))),
            (("string",), ("input",), (("a\\b",), ("valid",))),
            (("raw",), ("input",), (("only",),)),
            ((), ("input",), (("one",), ("two",))),
            (("raw",), ("input",), ()),
            ((), (), (("one",), ("two",))),
            (("raw", "raw"), ("a", "b"), (("x, b → y", "z"), ("u", "v"))),
        ):
            with self.subTest(kinds=kinds, labels=labels, cases=cases):
                malformed, _ = self.arm("sample(input:)", labels, kinds, cases)
                with self.assertRaises(ValueError):
                    parity.validate_arm(malformed)
        with patch.object(parity, "decompose", return_value=None):
            with self.assertRaisesRegex(ValueError, "non-round-tripping"):
                parity.validate_arm(arm)

    def test_artifact_pairs_and_decorative_ax(self):
        """Validate PNG, UTF-8, pair inventory, symlinks, and empty decorative AX."""
        from dataclasses import replace

        base, selector = self.arm()
        selector = replace(selector, stems=frozenset({"artwork-background", "ordinary"}))
        arm = replace(base, selectors=(selector,), artifact=r"^ak-paired-([a-z0-9-]+)\.(png|ax\.txt)$",
                      empty_ax_stems=frozenset({"artwork-background"}))
        png = b"\x89PNG\r\n\x1a\n" + b"\x00\x00\x00\rIHDR" + b"\x00\x00\x00\x01" * 2
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary)
            files = {"ak-paired-artwork-background.png": png,
                     "ak-paired-artwork-background.ax.txt": b"",
                     "ak-paired-ordinary.png": png,
                     "ak-paired-ordinary.ax.txt": b"node"}
            for name, value in files.items():
                (folder / name).write_bytes(value)
            self.assertEqual(parity.grade_artifacts(folder, selector, arm)["failures"], [])
            for name, value in (("ak-paired-artwork-background.ax.txt", b"node"),
                                ("ak-paired-ordinary.ax.txt", b""),
                                ("ak-paired-ordinary.ax.txt", b"\xff"),
                                ("ak-paired-ordinary.png", b"bad"),
                                ("ak-paired-ordinary.png", png[:16] + b"\0" * 8)):
                with self.subTest(name=name, value=value):
                    (folder / name).write_bytes(value)
                    self.assertTrue(parity.grade_artifacts(folder, selector, arm)["failures"])
                    (folder / name).write_bytes(files[name])
            target = folder / "ak-paired-ordinary.ax.txt"
            target.unlink()
            self.assertTrue(parity.grade_artifacts(folder, selector, arm)["failures"])
            target.symlink_to(folder / "ak-paired-artwork-background.ax.txt")
            self.assertTrue(parity.grade_artifacts(folder, selector, arm)["failures"])
            target.unlink()
            target.write_bytes(files[target.name])
            (folder / "extra").mkdir()
            self.assertTrue(parity.grade_artifacts(folder, selector, arm)["failures"])
            (folder / "extra").rmdir()
            for name in ("extra.txt", "ak-paired-wrong.png", "ak-paired-wrong.ax.txt"):
                with self.subTest(name=name):
                    (folder / name).write_bytes(png if name.endswith(".png") else b"node")
                    self.assertTrue(parity.grade_artifacts(folder, selector, arm)["failures"])
                    (folder / name).unlink()
            (folder / "ak-paired-wrong.png").write_bytes(png)
            (folder / "ak-paired-wrong.ax.txt").write_bytes(b"node")
            self.assertTrue(parity.grade_artifacts(folder, selector, arm)["failures"])
            (folder / "ak-paired-wrong.png").unlink()
            (folder / "ak-paired-wrong.ax.txt").unlink()
            empty = folder / "artifact-free"
            empty.mkdir()
            self.assertEqual(parity.grade_artifacts(empty, base.selectors[0], base)["failures"], [])
            (empty / "unexpected").write_text("x")
            self.assertTrue(parity.grade_artifacts(empty, base.selectors[0], base)["failures"])

    def test_profile_refusals(self):
        """Only approved, private, immutable regular profile files are admitted."""
        import os

        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            root, output = base / "repo", base / "output"
            root.mkdir()
            output.mkdir()
            profile = base / "profile"
            profile.write_text("(version 1)")
            profile.chmod(0o600)
            approved = parity._digest(profile.read_bytes())
            with patch.object(parity, "APPROVED_ISOLATION_SHA256", frozenset({approved})):
                self.assertEqual(parity._profile(profile, output, root)[1], approved)
                for bad in (None, root / "missing", output / "missing", base / "missing"):
                    with self.subTest(bad=bad), self.assertRaises(parity.ArmRefusal):
                        parity._profile(bad, output, root)
                link = base / "link"
                link.symlink_to(profile)
                with self.assertRaises(parity.ArmRefusal):
                    parity._profile(link, output, root)
                os.chmod(profile, 0o622)
                with self.assertRaises(parity.ArmRefusal):
                    parity._profile(profile, output, root)
                profile.chmod(0o600)
                profile.write_text("changed")
                with self.assertRaises(parity.ArmRefusal):
                    parity._profile(profile, output, root)

    def test_seed_shape_refusals_before_execution(self):
        """Only one checkout and one mirror are accepted outside the repository."""
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            root, output, seed = (base.resolve() / name for name in ("repo", "output", "seed"))
            root.mkdir()
            output.mkdir()
            (seed / "checkouts/FentonPlatform").mkdir(parents=True)
            mirror = seed / "repositories/FentonPlatform-one"
            mirror.mkdir(parents=True)
            (seed / "workspace-state.json").write_text("{}")
            self.assertEqual(parity._seed_refusals(seed, output, root), (seed, mirror))
            for bad_seed, bad_output in ((None, output), (root, output),
                                         (output, output), (seed, root)):
                with self.subTest(seed=bad_seed, output=bad_output):
                    with self.assertRaises(parity.ArmRefusal):
                        parity._seed_refusals(bad_seed, bad_output, root)
            extra = seed / "repositories/FentonPlatform-two"
            extra.mkdir()
            with self.assertRaises(parity.ArmRefusal):
                parity._seed_refusals(seed, output, root)
            extra.rmdir()
            extra = seed / "checkouts/extra"
            extra.mkdir()
            with self.assertRaises(parity.ArmRefusal):
                parity._seed_refusals(seed, output, root)

    def test_lineage_identity_zombies_and_signal_errors(self):
        """Never adopt recycled or older children and only signal the owned group."""
        import errno
        import signal

        def row(pid, parent, group, state="S", second="00", uid=501):
            """Produce a synthetic ps row with a command containing spaces."""
            return (f"{pid} {parent} {group} {uid} {state} "
                    f"Sun Dec 20 12:00:{second} 2026 command with spaces\n")

        root = row(4100, 100, 4100)
        child = row(4101, 4100, 4200, second="01")
        known = {}
        parsed = parity._parse_ps(root + child)
        self.assertEqual(parsed[4101]["command"], "command with spaces")
        self.assertEqual(set(parity._lineage(parsed, 4100, known)), {4100, 4101})
        for replacement in (row(4101, 1, 4200, second="02"),
                            row(4101, 1, 4200, second="01", uid=502)):
            descendant = row(4102, 4101, 4200, second="03")
            actual = parity._lineage(parity._parse_ps(root + replacement + descendant), 4100, known)
            self.assertEqual(set(actual), {4100})
        earlier = parity._parse_ps(row(4100, 100, 4100, second="02") + child)
        self.assertEqual(set(parity._lineage(earlier, 4100, {})), {4100})
        for state in ("Z", "Z+", "Zs"):
            rows = parity._parse_ps(root + row(4101, 4100, 4100, state=state))
            self.assertEqual(parity._alive(rows, 4100), {})
        api = unittest.mock.Mock()
        hygiene = parity._hygiene()
        api.killpg.side_effect = ProcessLookupError(errno.ESRCH, "gone")
        parity._signal(api, 4100, signal.SIGTERM, hygiene)
        self.assertEqual(hygiene["reaped"], [{"signal": "no members"}])
        api.killpg.side_effect = PermissionError(errno.EPERM, "denied")
        with self.assertRaises(parity.ArmInfrastructureError):
            parity._signal(api, 4100, signal.SIGTERM, hygiene)

    def test_runtime_prefix_and_compile_command_with_fake_os(self):
        """Only runtime commands receive the approved sandbox profile payload."""
        class FakeOS:
            """Record calls while returning a synthetic zombie process."""

            def __init__(self, root):
                self.root = root
                self.commands = []
                self.proc = unittest.mock.Mock(pid=4100, returncode=None)

            def monotonic(self):
                return 0

            def popen(self, command, **kwargs):
                self.commands.append(command)
                return self.proc

            def ps(self, timeout):
                return "4100 100 4100 501 Z Sun Dec 20 12:00:00 2026 fake\n"

            def reap(self, proc, timeout):
                proc.returncode = 0
                return 0

        arm, _ = self.arm()
        profile = b"(version 1)"
        with tempfile.TemporaryDirectory() as temporary, patch.object(
            parity, "APPROVED_ISOLATION_SHA256", frozenset({parity._digest(profile)})
        ):
            api = FakeOS(Path(temporary))
            with tempfile.TemporaryFile(dir=temporary) as sink:
                for command, expected in (([parity.SWIFT, "test"], "runtime"),
                                          ([parity.SWIFT, "test", "list"], "runtime"),
                                          ([parity.SWIFT, "build"], "compile"),
                                          ([parity.SWIFT, "--version"], "compile"),
                                          ([parity.GIT, "status"], "compile"),
                                          ([parity.XCODEBUILD, "-version"], "compile"),
                                          (["python3", "--version"], "compile")):
                    with self.subTest(command=command):
                        self.assertEqual(parity.classify(command), expected)
                for command in ([], ["unknown"], [parity.SWIFT, "unknown"]):
                    with self.subTest(command=command), self.assertRaises(ValueError):
                        parity.mac_exec(command, env={}, sink=sink, timeout=1,
                                        arm=arm, phase="compile", _os=api)
                for command, phase in (([parity.SWIFT, "test", "list"], "compile"),
                                       ([parity.SWIFT, "build"], "runtime")):
                    with self.subTest(command=command), self.assertRaises(parity.ArmRefusal):
                        parity.mac_exec(command, env={}, sink=sink, timeout=1,
                                        arm=arm, phase=phase, profile=profile, _os=api)
                self.assertEqual(api.commands, [])
                parity.mac_exec([parity.SWIFT, "--version"], env={}, sink=sink, timeout=1,
                                arm=arm, phase="compile", _os=api)
                parity.mac_exec([parity.SWIFT, "test", "list"], env={}, sink=sink, timeout=1,
                                arm=arm, phase="runtime", profile=profile, _os=api)
            self.assertEqual(api.commands[0], [parity.SWIFT, "--version"])
            self.assertEqual(api.commands[1], [parity.SANDBOX_EXEC, "-p", profile.decode(),
                                               parity.SWIFT, "test", "list"])

    def test_manifest_and_product_mutations(self):
        """Changes are attributed, and every product byte contributes to its pin."""
        import copy

        before = {"binaries": {"swift": {"version": "one"}}, "apple": {"sha256": "a"}}
        for path in ("apple", "binaries"):
            after = copy.deepcopy(before)
            after[path] = {"changed": True}
            with self.subTest(path=path), self.assertRaisesRegex(parity.ArmInfrastructureError, path):
                parity._check_manifest(before, after)
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary)
            binary = folder / "FestivalUITests.xctest/Contents/MacOS/FestivalUITests"
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"fixture")
            binary.chmod(0o700)
            pin = parity.product_pin(folder, parity.MAC_ARM)
            other = folder / "libFixture.dylib"
            other.write_bytes(b"one")
            pin2 = parity.product_pin(folder, parity.MAC_ARM)
            self.assertNotEqual(pin["tree_sha256"], pin2["tree_sha256"])
            other.write_bytes(b"two")
            self.assertNotEqual(pin2["tree_sha256"], parity.product_pin(folder, parity.MAC_ARM)["tree_sha256"])
            binary.unlink()
            with self.assertRaises(parity.ArmInfrastructureError):
                parity.product_pin(folder, parity.MAC_ARM)

    def test_accounting_and_cli_seam(self):
        """The declared MAC arm's counts and CLI safety seam remain explicit."""
        import ast
        import inspect
        import io
        from contextlib import redirect_stderr

        self.assertEqual(parity._totals(parity.MAC_ARM),
                         {"selectors": 18, "canonical": 17, "alias": 1, "cases": 41,
                          "canonical_cases": 40, "promoted_stems": 47, "promoted_files": 94})
        tree = ast.parse(inspect.getsource(parity.main))
        self.assertFalse(any(keyword.arg == "_os" for node in ast.walk(tree)
                             if isinstance(node, ast.Call) for keyword in node.keywords))
        with tempfile.TemporaryDirectory() as temporary:
            for args in (["mac", temporary], ["compare", temporary, "--seed", temporary],
                         ["compare", temporary, "--isolation-profile", temporary],
                         ["duo", temporary, "--seed", temporary],
                         ["duo", temporary, "--isolation-profile", temporary],
                         ["duo", temporary, "--seed", temporary, "--isolation-profile", temporary],
                         ["compare", temporary, "--seed", temporary, "--isolation-profile", temporary],
                         ["compare", temporary, "--seed", temporary, "--require-isolated-mac"],
                         ["compare", temporary, "--isolation-profile", temporary, "--require-isolated-mac"],
                         ["compare", temporary, "--seed", temporary, "--isolation-profile", temporary,
                          "--require-isolated-mac"],
                         ["duo", temporary, "--seed", temporary, "--require-isolated-mac"],
                         ["duo", temporary, "--isolation-profile", temporary, "--require-isolated-mac"],
                         ["duo", temporary, "--seed", temporary, "--isolation-profile", temporary,
                          "--require-isolated-mac"],
                         ["duo", temporary, "--require-isolated-mac"],
                         ["mac", temporary, "--only", "songs"]):
                with self.subTest(args=args), patch.object(sys, "argv", ["apple_parity", *args]):
                    with redirect_stderr(io.StringIO()):
                        with self.assertRaises(SystemExit) as failure:
                            parity.main()
                    self.assertEqual(failure.exception.code, 2)
                    self.assertEqual(list(Path(temporary).iterdir()), [])

    def test_source_selector_inventory_and_page_order(self):
        """The arm tracks annotated Swift test functions and product page order."""
        import re

        directory = parity.ROOT / "apple/Tests/FestivalUITests"
        sources = {
            parity.PAGE_SUITE: (directory / "AKDuoPageParityTests.swift").read_text(),
            parity.CONTROL_SUITE: (directory / "AKDuoControlParityTests.swift").read_text(),
        }
        for suite, source in sources.items():
            observed = set()
            for name, parameters in re.findall(
                r"@Test(?:\(arguments:[^\n]*\))?\s+func\s+(\w+)\(([^)]*)\)", source
            ):
                if not parameters.strip():
                    observed.add(name + "()")
                else:
                    labels = []
                    for parameter in parameters.split(","):
                        declaration = parameter.split(":", 1)[0].split()
                        labels.append(declaration[0] + ":")
                    observed.add(name + "(" + "".join(labels) + ")")
            expected = {selector.signature for selector in parity.MAC_ARM.selectors if selector.suite == suite}
            self.assertEqual(observed, expected)
        page_source = sources[parity.PAGE_SUITE]
        page_array = re.search(r"private let akDuoPageIDs = \[(.*?)\]", page_source, re.S)
        self.assertIsNotNone(page_array)
        pages = re.findall(r'"([^"]+)"', page_array.group(1))
        product = json.loads((parity.ROOT / "contracts/product.json").read_text())
        self.assertEqual(pages, [page["id"] for page in product["pages"]])
        self.assertEqual(pages, list(parity.PAGE_IDS))
        self.assertEqual([case[0] for case in parity.MAC_ARM.selectors[0].cases], pages)
        self.assertIn("@Test(arguments: [true, false])", sources[parity.CONTROL_SUITE])
        self.assertRegex(page_source, r'func rivalDetailPairedPage\(\).*?\{\s*try await pairedPage\("rival-detail"\)')
        parity.validate_arm(parity.MAC_ARM)

    def test_receipt_rejects_binary_and_archive_tampering(self):
        """Credit each negative only after an unmodified receipt passes."""
        import copy

        arm, selector = self.arm()
        profile_hash = "1" * 64
        binaries = {
            key: {"path": path, "realpath": path, "sha256": "c" * 64, "version": "fixture"}
            for key, path in (("git", parity.GIT), ("swift", parity.SWIFT),
                              ("xcodebuild", parity.XCODEBUILD),
                              ("sandbox-exec", parity.SANDBOX_EXEC), ("ps", parity.PS))
        }
        with tempfile.TemporaryDirectory() as temporary, patch.object(
            parity, "APPROVED_ISOLATION_SHA256", frozenset({profile_hash})
        ):
            root = Path(temporary)
            runs = root / "toy.runs"
            runs.mkdir()
            (root / "toy").mkdir()
            name = parity._run_name(1, selector)
            (runs / name).mkdir()

            def put(filename, value):
                """Write one synthetic archive member."""
                (runs / filename).write_text(value if isinstance(value, str) else json.dumps(value))

            def digest(filename):
                """Hash one synthetic archive member."""
                return parity._digest((runs / filename).read_bytes())

            put("toolchain.txt", "Swift fixture\n")
            put("build.log", "Build complete\n")
            list_text = "FestivalUITests.Example/sample()\n"
            put("list.log", list_text)
            put(name + ".log", self.envelope("sample()"))
            put("manifest-0.json", {"binaries": binaries})
            seed = {"revision": "a" * 40, "dependency_tree_sha256": "b" * 64}
            put("seed.json", {**seed, "binaries": {"git": binaries["git"]}})
            pin = {"bin_subpath": "out/Products/Debug",
                   "products": {"tree_sha256": "e" * 64, "entries": 1, "required": {}},
                   "toolchain_sha256": digest("toolchain.txt"), "testing_library": "2503",
                   "seed": seed, "manifest_sha256": digest("manifest-0.json"),
                   "developer_dir": parity.DEVELOPER_DIR, "binaries": binaries,
                   "isolation": {"profile_sha256": profile_hash}}
            put("pin.json", pin)
            found = parity.discover_selectors(list_text, arm)
            commands = parity._commands(arm, root / "toy.build", found)
            command = [parity.SANDBOX_EXEC, "-p", "<profile>", *commands["selectors"]["sample()"]]
            record = {"index": 1, "suite": selector.suite, "signature": selector.signature,
                      "role": selector.role, "discovered_id": found["sample()"][0],
                      "filter": found["sample()"][1], "exit": 0, "timed_out": False,
                      **parity.grade_selector_log(self.envelope("sample()"), selector, arm, exit=0),
                      "log_sha256": digest(name + ".log"), "files": {},
                      "manifest_sha256": digest("manifest-0.json"), "pin_ok": True,
                      "hygiene": {"reaped": [], "escaped": [], "survivors": [], "reap_timeout": False},
                      "argv": parity._argv(command, root / "toy.build", True)}
            put("runs.json", [record])
            receipt = parity._receipt(root, arm, require_json=False, stripped=[])
            receipt_path = root / "toy.json"
            receipt_path.write_text(json.dumps(receipt))
            self.assertEqual(parity.arm_receipt(root, arm), receipt)
            self.assertEqual(receipt["binaries"], pin["binaries"])
            import re
            ident = found["sample()"][0]
            for bad_filter in ("^" + re.escape(ident) + re.escape("(?:/|$)"),
                               "^(?:" + re.escape(ident) + "|Other/other\\(\\))(?:/|$)"):
                with self.subTest(filter=bad_filter):
                    changed = copy.deepcopy(record)
                    changed["filter"] = bad_filter
                    changed["argv"][-1] = bad_filter
                    put("runs.json", [changed])
                    altered = copy.deepcopy(receipt)
                    altered["selectors"] = [changed]
                    receipt_path.write_text(json.dumps(altered))
                    with self.assertRaisesRegex(ValueError, "selector receipt differs"):
                        parity.arm_receipt(root, arm)
                    put("runs.json", [record])
                    receipt_path.write_text(json.dumps(receipt))
                    self.assertEqual(parity.arm_receipt(root, arm), receipt)
            for mutate in ("missing", "altered"):
                with self.subTest(receipt_binaries=mutate):
                    changed = copy.deepcopy(receipt)
                    if mutate == "missing":
                        del changed["binaries"]
                    else:
                        changed["binaries"]["swift"]["sha256"] = "d" * 64
                    receipt_path.write_text(json.dumps(changed))
                    with self.assertRaises(ValueError):
                        parity.arm_receipt(root, arm)
                    receipt_path.write_text(json.dumps(receipt))
                    self.assertEqual(parity.arm_receipt(root, arm), receipt)
            for mutate in ("missing", "altered"):
                with self.subTest(pin_binaries=mutate):
                    changed = copy.deepcopy(pin)
                    if mutate == "missing":
                        del changed["binaries"]["swift"]
                    else:
                        changed["binaries"]["swift"]["sha256"] = "d" * 64
                    put("pin.json", changed)
                    altered_receipt = copy.deepcopy(receipt)
                    altered_receipt["pin_sha256"] = digest("pin.json")
                    altered_receipt["binaries"] = changed["binaries"]
                    receipt_path.write_text(json.dumps(altered_receipt))
                    with self.assertRaises(ValueError):
                        parity.arm_receipt(root, arm)
                    put("pin.json", pin)
                    receipt_path.write_text(json.dumps(receipt))
                    self.assertEqual(parity.arm_receipt(root, arm), receipt)
            for field, value in (("exit", 1), ("timed_out", True),
                                 ("failures", ["failed"]), ("argv", ["--changed"]),
                                 ("events", {}), ("target_platform", "other"),
                                 ("cases_seen", [["other"]])):
                for location in ("runs", "receipt"):
                    with self.subTest(field=field, location=location):
                        changed = copy.deepcopy(record)
                        changed[field] = value
                        altered_receipt = copy.deepcopy(receipt)
                        altered_receipt["selectors"] = [changed]
                        if location == "runs":
                            put("runs.json", [changed])
                        else:
                            receipt_path.write_text(json.dumps(altered_receipt))
                        with self.assertRaises(ValueError):
                            parity.arm_receipt(root, arm)
                        put("runs.json", [record])
                        receipt_path.write_text(json.dumps(receipt))
                        self.assertEqual(parity.arm_receipt(root, arm), receipt)
            for extra in ("\x1b[0m", "◇\ufe0e unobserved", "◇\ufe0f unobserved",
                          "warning: No matching test cases were run"):
                with self.subTest(list_extra=extra):
                    put("list.log", list_text + extra + "\n")
                    altered_receipt = copy.deepcopy(receipt)
                    altered_receipt["list_sha256"] = digest("list.log")
                    receipt_path.write_text(json.dumps(altered_receipt))
                    with self.assertRaises(ValueError):
                        parity.arm_receipt(root, arm)
                    put("list.log", list_text)
                    receipt_path.write_text(json.dumps(receipt))
                    self.assertEqual(parity.arm_receipt(root, arm), receipt)


class X11MacReceiptContainmentTests(unittest.TestCase):
    """Exercise a complete synthetic Mac archive without external processes."""

    setUp = X11OfflineTests.setUp

    def test_receipt_rejects_archive_file_outside_folder(self):
        """A valid receipt cannot follow an archive member outside its folder."""
        arm = parity.MAC_ARM
        profile_hash = "1" * 64
        binaries = {
            key: {"path": path, "realpath": path, "sha256": "c" * 64, "version": "fixture"}
            for key, path in (("git", parity.GIT), ("swift", parity.SWIFT),
                              ("xcodebuild", parity.XCODEBUILD),
                              ("sandbox-exec", parity.SANDBOX_EXEC), ("ps", parity.PS))
        }
        with tempfile.TemporaryDirectory() as temporary, patch.object(
            parity, "APPROVED_ISOLATION_SHA256", frozenset({profile_hash})
        ):
            base = Path(temporary)
            root = base / "archive"
            runs = root / "mac.runs"
            runs.mkdir(parents=True)
            promoted = root / "mac"
            promoted.mkdir()

            def put(name, value):
                """Write one archive record."""
                (runs / name).write_text(value if isinstance(value, str) else json.dumps(value))

            def digest(name):
                """Hash one archive record."""
                return parity._digest((runs / name).read_bytes())

            put("toolchain.txt", "Swift fixture\n")
            put("build.log", "Build complete\n")
            put("list.log", "\n".join(s.suite + "/" + s.signature for s in arm.selectors) + "\n")
            put("manifest-0.json", {"binaries": binaries})
            seed = {"revision": "a" * 40, "dependency_tree_sha256": "b" * 64}
            put("seed.json", {**seed, "binaries": {"git": binaries["git"]}})
            pin = {
                "bin_subpath": "out/Products/Debug",
                "products": {"tree_sha256": "e" * 64, "entries": 1,
                             "required": {name: "f" * 64 for name in arm.required_products}},
                "toolchain_sha256": digest("toolchain.txt"), "testing_library": "2503",
                "seed": seed, "manifest_sha256": digest("manifest-0.json"),
                "developer_dir": parity.DEVELOPER_DIR, "binaries": binaries,
                "isolation": {"profile_sha256": profile_hash},
            }
            put("pin.json", pin)
            found = parity.discover_selectors((runs / "list.log").read_text(), arm)
            commands = parity._commands(arm, root / "mac.build", found)
            records = []
            png = b"\x89PNG\r\n\x1a\n" + b"\x00\x00\x00\rIHDR" + b"\x00\x00\x00\x01" * 2
            for index, selector in enumerate(arm.selectors, 1):
                name = parity._run_name(index, selector)
                directory = runs / name
                directory.mkdir()
                suite = next(s for s in arm.suites if s.id == selector.suite)
                cases = [parity.render(selector, case) for case in selector.cases]
                verdict = f" with {len(cases)} test cases" if cases else ""
                log = "\n".join([
                    "◇ Test run started.", "↳ Testing Library Version: 2503",
                    "↳ Target Platform: arm64e-apple-macos14.0",
                    "2026-01-02 12:34:56.123 test[123:456] fixture diagnostic",
                    f"◇ Suite {suite.log_name} started.",
                    f"◇ Test {selector.signature} started.", *cases,
                    f"✔ Test {selector.signature}{verdict} passed after 0.001 seconds.",
                    f"✔ Suite {suite.log_name} passed after 0.001 seconds.",
                    "✔ Test run with 1 test in 1 suite passed after 0.001 seconds.",
                ]) + "\n"
                put(name + ".log", log)
                for stem in selector.stems:
                    for extension, content in (
                        ("png", png),
                        ("ax.txt", b"" if stem in arm.empty_ax_stems else b"node"),
                    ):
                        filename = f"ak-paired-{stem}.{extension}"
                        (directory / filename).write_bytes(content)
                        if selector.role == "canonical":
                            (promoted / filename).write_bytes(content)
                artifacts = parity.grade_artifacts(directory, selector, arm)
                self.assertEqual(artifacts["failures"], [])
                command = [parity.SANDBOX_EXEC, "-p", "<profile>",
                           *commands["selectors"][selector.signature]]
                records.append({
                    "index": index, "suite": selector.suite, "signature": selector.signature,
                    "role": selector.role, "discovered_id": found[selector.signature][0],
                    "filter": found[selector.signature][1], "exit": 0, "timed_out": False,
                    **parity.grade_selector_log(log, selector, arm, exit=0),
                    "log_sha256": digest(name + ".log"), "files": artifacts["files"],
                    "manifest_sha256": digest("manifest-0.json"), "pin_ok": True,
                    "hygiene": {"reaped": [], "escaped": [], "survivors": [], "reap_timeout": False},
                    "argv": parity._argv(command, root / "mac.build", True),
                })
            put("runs.json", records)
            receipt = parity._receipt(root, arm, require_json=False, stripped=[])
            (root / "mac.json").write_text(json.dumps(receipt))
            self.assertEqual(parity.mac_receipt(root), receipt)
            self.assertEqual(len(receipt["selectors"]), 18)
            self.assertTrue(receipt["aliases"][0]["passed"])
            self.assertTrue(receipt["aliases"][0]["compare"]["png_equal"])
            self.assertTrue(receipt["aliases"][0]["compare"]["ax_equal"])

            external = base / "external-seed.json"
            external.write_bytes((runs / "seed.json").read_bytes())
            (runs / "seed.json").unlink()
            (runs / "seed.json").symlink_to(external)
            with self.assertRaises(ValueError):
                parity.mac_receipt(root)


class X11SeedSupplementTests(unittest.TestCase):
    """Additional offline checks for the seed, manifest, and source contracts."""

    def make_seed(self, base):
        """Create a synthetic private seed and package pin."""
        root, seed, scratch = base / "repo", base / "seed", base / "output/scratch"
        (root / "apple").mkdir(parents=True)
        location, revision = "https://example.invalid/FentonPlatform.git", "a" * 40
        (root / "apple/Package.resolved").write_text(json.dumps({"pins": [{
            "identity": "fentonplatform", "location": location, "state": {"revision": revision}
        }]}))
        ck = seed / "checkouts/FentonPlatform"
        mirror = seed / "repositories/FentonPlatform-528d0be1"
        (ck / ".git/objects/info").mkdir(parents=True)
        (mirror / "objects/info").mkdir(parents=True)
        (ck / "file.swift").write_text("synthetic")
        core = {"core.repositoryformatversion": "0", "core.filemode": "true",
                "core.ignorecase": "true", "core.precomposeunicode": "true",
                "core.symlinks": "true", "core.fsmonitor": "false", "core.longpaths": "true"}
        outside = "/outside/repositories/" + mirror.name
        checkout_config = {**core, "core.bare": "false", "core.logallrefupdates": "true",
                           "remote.origin.url": outside, "remote.origin.fetch": "+refs/*:refs/*",
                           "branch.main.remote": "origin", "branch.main.merge": "refs/heads/main"}
        mirror_config = {**core, "core.bare": "true", "remote.origin.url": location,
                         "remote.origin.fetch": "+refs/*:refs/*", "remote.origin.tagopt": "--tags",
                         "remote.origin.mirror": "true"}
        (ck / ".git/config").write_text(json.dumps(list(checkout_config.items())))
        (mirror / "config").write_text(json.dumps(list(mirror_config.items())))
        (ck / ".git/objects/info/alternates").write_text(outside + "/objects\n")
        workspace = {"version": 7, "object": {"dependencies": [{
            "packageRef": {"identity": "fentonplatform", "kind": "remoteSourceControl",
                           "location": location},
            "state": {"name": "sourceControlCheckout", "checkoutState": {"revision": revision}},
            "subpath": "FentonPlatform"}], "artifacts": [], "prebuilts": []}}
        (seed / "workspace-state.json").write_text(json.dumps(workspace))
        (seed / "out").mkdir()
        (seed / "debug").write_text("ignored")
        scratch.mkdir(parents=True)
        binary = base / "git"
        binary.write_bytes(b"synthetic git")
        return root, seed, scratch, ck, mirror, binary, revision

    def fake_capture(self, revision, calls, *, bad_probe=None):
        """Implement synthetic git probes without spawning a process."""
        def capture(cmd, env, arm, api, folder, timeout):
            calls.append((list(cmd), dict(env), folder))
            args = cmd[1:]
            output = ""
            if args[:2] == ["config", "--no-includes"]:
                config = Path(args[args.index("--file") + 1])
                self.assertEqual(args[-2:], ["--list", "--null"])
                output = "".join(k + "\n" + v + "\0" for k, v in json.loads(config.read_text()))
            elif args[:2] == ["config", "--file"]:
                config = Path(args[2])
                pairs = json.loads(config.read_text())
                config.write_text(json.dumps([[k, args[-1] if k == "remote.origin.url" else v]
                                              for k, v in pairs]))
            elif args == ["--version"]:
                output = "git synthetic\n"
            elif "--absolute-git-dir" in args:
                output = str(Path(args[args.index("--git-dir") + 1]).resolve()) + "\n"
            elif "rev-parse" in args and "HEAD" in args:
                output = ("bad" if bad_probe == "HEAD" else revision) + "\n"
            elif "status" in args:
                output = " M file.swift\n" if bad_probe == "status" else ""
            elif ("cat-file" in args and bad_probe == "cat-file") or (
                    "fsck" in args and bad_probe == "fsck"):
                raise parity.ArmInfrastructureError("synthetic probe exited 1")
            return parity.ExecResult(0, False, parity._hygiene(), output)
        return capture

    def run_seed(self, root, seed, scratch, binary, revision, *, bad_probe=None):
        """Run the real seed logic against a simulated git implementation."""
        calls = []
        api = type("SyntheticOS", (), {"root": root})()
        with patch.object(parity, "GIT", str(binary)), patch.object(
            parity, "_capture", side_effect=self.fake_capture(revision, calls, bad_probe=bad_probe)
        ):
            result = parity.prepare_seed(seed, scratch, env={"FIXTURE": "1"}, arm=parity.MAC_ARM, _os=api)
        return result, calls

    def test_seed_synthetic_copy_rewrite_and_exact_probes(self):
        """Copy only seed inputs, rewrite local references, and retain source bytes."""
        with tempfile.TemporaryDirectory() as temporary:
            root, seed, scratch, ck, mirror, binary, revision = self.make_seed(Path(temporary))
            before = parity._tree(seed)
            result, calls = self.run_seed(root, seed, scratch, binary, revision)
            self.assertEqual(parity._tree(seed), before)
            self.assertEqual({p.name for p in scratch.iterdir()},
                             {"checkouts", "repositories", "workspace-state.json"})
            self.assertEqual(result["ignored_entries"], 2)
            copied_mirror = scratch / "repositories" / mirror.name
            config = dict(json.loads((scratch / "checkouts/FentonPlatform/.git/config").read_text()))
            self.assertEqual(config["remote.origin.url"], str(copied_mirror.resolve()))
            self.assertEqual((scratch / "checkouts/FentonPlatform/.git/objects/info/alternates").read_text(),
                             str(copied_mirror.resolve() / "objects") + "\n")
            self.assertEqual(result["rewrites"], {"origin": "repositories/" + mirror.name,
                                                  "alternates": "repositories/" + mirror.name + "/objects"})
            self.assertNotIn(str(seed), json.dumps(result))
            self.assertEqual(result["binaries"]["git"]["sha256"], parity._digest(binary.read_bytes()))
            self.assertEqual(result["binaries"]["git"]["version"], "git synthetic")
            commands = [call[0][1:] for call in calls]
            self.assertEqual(len(commands), 11)
            self.assertTrue(all(call[1] == {"FIXTURE": "1"} for call in calls))
            self.assertTrue(all(c[:2] == ["config", "--no-includes"] for c in commands[:3]))
            self.assertEqual(commands[3][:2], ["config", "--file"])
            self.assertEqual([cmd[-1] for cmd in commands[4:]], [
                "--absolute-git-dir", "HEAD", revision + "^{tree}", "-uall",
                revision + "^{commit}", revision, "--version"])
            self.assertEqual(commands[9][-5:], ["fsck", "--full", "--no-reflogs", "--no-dangling", revision])

    def test_seed_synthetic_refuses_bad_contents_and_probes(self):
        """Reject unsafe seed inputs before reporting successful verification."""
        def mutate(case, ck, mirror, seed):
            config = ck / ".git/config"
            pairs = json.loads(config.read_text())
            alternate = ck / ".git/objects/info/alternates"
            if case in {"duplicate", "remote", "include", "hooks", "monitor", "bare", "origin",
                        "wrong-local-origin"}:
                extra = {"duplicate": ("remote.origin.url", "/duplicate"),
                         "remote": ("remote.other.url", "x"), "include": ("include.path", "x"),
                         "hooks": ("core.hooksPath", "x"), "monitor": ("core.fsmonitor", "true"),
                         "bare": ("core.bare", "true"),
                         "origin": ("remote.origin.url", "https://invalid.example/not-local"),
                         "wrong-local-origin": ("remote.origin.url", "/outside/repositories/wrong")}[case]
                if case in {"monitor", "bare", "origin", "wrong-local-origin"}:
                    pairs = [p for p in pairs if p[0] != extra[0]]
                config.write_text(json.dumps(pairs + [extra]))
            elif case in {"mirror-origin", "mirror-bare"}:
                path = mirror / "config"
                pairs = json.loads(path.read_text())
                key, value = (("core.bare", "false") if case == "mirror-bare"
                              else ("remote.origin.url", "/local"))
                path.write_text(json.dumps([[k, value if k == key else v] for k, v in pairs]))
            elif case in {"two-alternates", "wrong-alternates"}:
                alternate.write_text("bad\nbad\n" if case == "two-alternates" else "/bad/objects\n")
            elif case == "http-alternates":
                (ck / ".git/objects/info/http-alternates").write_text("bad")
            elif case == "mirror-alternates":
                (mirror / "objects/info/alternates").write_text("bad")
            elif case in {"config-link", "mirror-config-link", "alt-link"}:
                path = {"config-link": config, "mirror-config-link": mirror / "config",
                        "alt-link": alternate}[case]
                path.unlink()
                path.symlink_to("/nonexistent")
            elif case == "escaping-link":
                (ck / "escape").symlink_to("/tmp")
            elif case == "gitfile":
                import shutil
                shutil.rmtree(ck / ".git")
                (ck / ".git").write_text("gitdir: /outside")
            else:
                workspace_path = seed / "workspace-state.json"
                workspace = json.loads(workspace_path.read_text())
                dep = workspace["object"]["dependencies"][0]
                if case == "version":
                    workspace["version"] = 6
                elif case == "revision":
                    dep["state"]["checkoutState"]["revision"] = "bad"
                elif case == "location":
                    dep["packageRef"]["location"] = "bad"
                elif case == "extra-dependency":
                    workspace["object"]["dependencies"].append(dep.copy())
                else:
                    workspace["object"][case] = ["bad"]
                workspace_path.write_text(json.dumps(workspace))

        cases = ("duplicate", "remote", "include", "hooks", "monitor", "bare", "origin",
                 "wrong-local-origin", "mirror-origin", "mirror-bare", "two-alternates", "wrong-alternates", "http-alternates",
                 "mirror-alternates", "config-link", "mirror-config-link", "alt-link", "escaping-link",
                 "gitfile", "version", "revision", "location", "extra-dependency", "artifacts", "prebuilts",
                 "HEAD", "status", "cat-file", "fsck")
        for case in cases:
            with self.subTest(case=case), tempfile.TemporaryDirectory() as temporary:
                root, seed, scratch, ck, mirror, binary, revision = self.make_seed(Path(temporary))
                if case not in {"HEAD", "status", "cat-file", "fsck"}:
                    mutate(case, ck, mirror, seed)
                import io
                from contextlib import redirect_stderr, redirect_stdout
                stdout, stderr = io.StringIO(), io.StringIO()
                with redirect_stdout(stdout), redirect_stderr(stderr):
                    with self.assertRaises(parity.ArmInfrastructureError) as error:
                        self.run_seed(root, seed, scratch, binary, revision, bad_probe=case)
                self.assertNotIn(str(seed), json.dumps(error.exception.seed_probes))
                self.assertNotIn(str(seed.resolve()), str(error.exception))
                self.assertNotIn(str(seed.resolve()), stdout.getvalue() + stderr.getvalue())
        for case in cases:
            with self.subTest(archived_case=case):
                full = X11FullArmFilesystemTests()
                try:
                    full.setUp()
                    ck = full.seed / "checkouts/FentonPlatform"
                    mirror = full.seed / "repositories/FentonPlatform-528d0be1"
                    if case in {"HEAD", "status", "cat-file", "fsck"}:
                        full.bad_seed = case
                    else:
                        mutate(case, ck, mirror, full.seed)
                    stdout, stderr = io.StringIO(), io.StringIO()
                    with redirect_stdout(stdout), redirect_stderr(stderr):
                        self.assertEqual(full.run_arm(), 1)
                    failure_dir = full.folder / "mac.failed"
                    failure = json.loads((failure_dir / "runs/failure.json").read_text())
                    self.assertEqual((failure["phase"], failure["completed"]), ("seed", 0))
                    self.assertIn("seed_probes", failure)
                    private = str(full.seed.resolve()).encode()
                    self.assertNotIn(private, (stdout.getvalue() + stderr.getvalue()).encode())
                    for path in failure_dir.rglob("*"):
                        if path.is_file() and not path.is_symlink():
                            self.assertNotIn(private, path.read_bytes(), str(path))
                    self.assertFalse(any(len(cmd) > 1 and cmd[1] == "build"
                                         for cmd, _, _ in full.calls))
                finally:
                    full.doCleanups()

    def test_seed_rejects_nonlocal_origin_with_local_suffix(self):
        """A remote URL must not qualify as a local checkout origin."""
        with tempfile.TemporaryDirectory() as temporary:
            root, seed, scratch, ck, mirror, binary, revision = self.make_seed(Path(temporary))
            config = ck / ".git/config"
            pairs = json.loads(config.read_text())
            config.write_text(json.dumps([[k, "https://example.invalid/repositories/" + mirror.name
                                          if k == "remote.origin.url" else v] for k, v in pairs]))
            with self.assertRaises(parity.ArmInfrastructureError):
                self.run_seed(root, seed, scratch, binary, revision)

    def test_seed_confinement_rejects_symlinks_before_git(self):
        """Unsafe copied config and alternates entries never reach a probe."""
        for item in (".git/config", ".git/objects/info/alternates", "mirror-config", "escape"):
            with self.subTest(item=item), tempfile.TemporaryDirectory() as temporary:
                root, seed, scratch, ck, mirror, binary, revision = self.make_seed(Path(temporary))
                path = mirror / "config" if item == "mirror-config" else ck / item
                if path.exists():
                    path.unlink()
                path.symlink_to("/tmp")
                api = type("SyntheticOS", (), {"root": root})()
                with patch.object(parity, "GIT", str(binary)), \
                     patch.object(parity, "_capture", side_effect=AssertionError("unexpected probe")) as capture:
                    with self.assertRaises(parity.ArmInfrastructureError):
                        parity.prepare_seed(seed, scratch, env={}, arm=parity.MAC_ARM, _os=api)
                    capture.assert_not_called()

    def test_product_full_tree_mutations_and_invalid_layouts(self):
        """All product tree variants contribute to the product pin."""
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            binary = root / "FestivalUITests.xctest/Contents/MacOS/FestivalUITests"
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"executable")
            binary.chmod(0o700)
            for name in ("PackageFrameworks/X.framework/X", "libX.dylib", "module.o",
                         "X.swiftmodule", "Other.xctest/Contents/MacOS/Other", "Extras.bundle/data"):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"original")
                if name.endswith("/Other"):
                    path.chmod(0o700)
            expected = parity.product_pin(root, parity.MAC_ARM)
            for name in ("PackageFrameworks/X.framework/X", "libX.dylib", "module.o",
                         "X.swiftmodule", "Other.xctest/Contents/MacOS/Other", "Extras.bundle/data"):
                path = root / name
                path.write_bytes(b"mutated")
                with self.subTest(name=name):
                    self.assertNotEqual(parity.product_pin(root, parity.MAC_ARM), expected)
                path.write_bytes(b"original")
            (root / "Other.xctest/Contents/MacOS/Other").unlink()
            with self.assertRaises(parity.ArmInfrastructureError):
                parity.product_pin(root, parity.MAC_ARM)
            binary.unlink()
            with self.assertRaises(parity.ArmInfrastructureError):
                parity.product_pin(root, parity.MAC_ARM)
        with tempfile.TemporaryDirectory() as empty, self.assertRaises(parity.ArmInfrastructureError):
            parity.product_pin(Path(empty), parity.MAC_ARM)

    def test_source_each_control_capture_and_owner_stems(self):
        """Each control selector's literals equal its declared capture stems."""
        import re
        source = (parity.ROOT / "apple/Tests/FestivalUITests/AKDuoControlParityTests.swift").read_text()
        functions = list(re.finditer(r"(?m)^\s*(?:@Test\s+)?func\s+(\w+)\(", source))
        bodies = {m.group(1): source[m.start():functions[i + 1].start() if i + 1 < len(functions) else len(source)]
                  for i, m in enumerate(functions)}
        for selector in parity.MAC_ARM.selectors:
            if selector.suite != parity.CONTROL_SUITE:
                continue
            name = selector.signature.split("(", 1)[0]
            body = bodies[name]
            captures = set()
            for call in re.findall(r"akDuoParityCapture\([^,\n]+,\s*(.*?),\s*controls:", body, re.S):
                captures.update(re.findall(r'"([^"]+)"', call))
            captures.update(re.findall(r'akJourneyBitmap\([^,\n]+,\s*name:\s*"paired-([^"]+)"', body))
            with self.subTest(selector=name):
                self.assertEqual(captures, set(selector.stems))
        self.assertIn('akJourneyBitmap(window, name: "paired-\\(page)"',
                      (parity.ROOT / "apple/Tests/FestivalUITests/AKDuoPageParityTests.swift").read_text())
        self.assertEqual(parity.MAC_ARM.required_promoted_stems,
                         frozenset(parity.OWNERS.get(name, name) for name in parity.LANDMARKS))
        self.assertEqual(len(parity.MAC_ARM.required_promoted_stems), 40)

    def test_seed_command_flags_environment_and_capture_sink(self):
        """Command construction and selector environments are independently bounded."""
        import os
        import re
        injected = {key: "host-value" for key in (
            "FST_DEBUG_WINDOW_SIZE", "TEST_RUNNER_FST_API_BASE_URL", "GIT_DIR",
            "GIT_ALTERNATE_OBJECT_DIRECTORIES", "DYLD_INSERT_LIBRARIES", "SWT_X",
            "FORCE_COLOR", "CLICOLOR_FORCE")}
        with tempfile.TemporaryDirectory() as temporary, patch.dict(os.environ, injected, clear=True):
            root = Path(temporary)
            plain, stripped = parity.mac_env(parity.MAC_ARM)
            self.assertEqual(stripped, sorted(injected))
            self.assertTrue(all(k not in plain for k in injected))
            self.assertTrue(all(plain[k] == v for k, v in parity.FIXED_ENV.items()))
            environments = []
            for index in range(len(parity.MAC_ARM.selectors)):
                out = root / str(index)
                out.mkdir()
                env, names = parity.mac_env(parity.MAC_ARM, out=out)
                self.assertEqual(names, stripped)
                self.assertEqual(list(out.iterdir()), [])
                self.assertTrue(all(env[k] == str(out) for k in parity.MAC_ARM.render_env))
                environments.append(env)
            self.assertEqual(len({e["FST_AK_RENDER_OUT"] for e in environments}), 18)
            self.assertFalse(any(k.startswith("FST_AK_") for k in plain))
            text = "\n".join(s.suite + "/" + s.signature for s in parity.MAC_ARM.selectors)
            found = parity.discover_selectors(text, parity.MAC_ARM)
            commands = parity._commands(parity.MAC_ARM, root, found)
            flags = ["--package-path", "apple", "--scratch-path", str(root / "scratch"),
                     "--cache-path", str(root / "cache"), "--config-path", str(root / "config"),
                     "--security-path", str(root / "security"), "--disable-dependency-cache",
                     "--disable-automatic-resolution"]
            self.assertEqual(commands["build"], [parity.SWIFT, "build", *flags, "--build-tests", "--jobs", "4"])
            self.assertEqual(commands["list"], [parity.SWIFT, "test", "list", *flags, "--skip-build",
                                                 "--disable-xctest", "--enable-swift-testing"])
            for selector in parity.MAC_ARM.selectors:
                self.assertEqual(commands["selectors"][selector.signature],
                    [parity.SWIFT, "test", *flags, "--skip-build", "--disable-xctest",
                     "--enable-swift-testing", "--no-parallel", "--filter",
                     "^" + re.escape(selector.suite + "/" + selector.signature) + "(?:/|$)"])
            never = {"--enable-code-coverage", "--verbose", "--skip-update", "--fix",
                     "--parallel", "--show-bin-path"}
            for command in commands["toolchain"] + [commands["build"], commands["list"]] + list(
                    commands["selectors"].values()):
                self.assertFalse(never.intersection(command))
            before = set(root.iterdir())
            result = parity.ExecResult(0, False, parity._hygiene(), "synthetic")
            with patch.object(parity, "mac_exec", return_value=result) as execute:
                self.assertEqual(parity._capture([parity.GIT, "--version"], plain, parity.MAC_ARM,
                                                  object(), root, 1), result)
            self.assertEqual(set(root.iterdir()), before)
            self.assertEqual(execute.call_args.kwargs["phase"], "compile")

    def test_seed_manifest_real_inputs_and_exclusions(self):
        """Input manifests detect file, checkout, Git and interpreter changes."""
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            root, scratch = base / "repo", base / "output/scratch"
            for directory in ("apple", "tools", "contracts/fixtures"):
                (root / directory).mkdir(parents=True)
            checkout = scratch / "checkouts/FentonPlatform"
            checkout.mkdir(parents=True)
            for name in ("apple/source.swift", "tools/mock_service.py", "tools/apple_parity.py",
                         "contracts/product.json", "contracts/fixtures/a.json"):
                (root / name).write_text("baseline")
            (checkout / "dependency.swift").write_text("baseline")
            executable = base / "python3"
            executable.write_bytes(b"binary")
            state = {"head": "head1", "status": "", "version": "Python one"}
            api = type("SyntheticOS", (), {"root": root})()

            def capture(cmd, env, arm, api, folder, timeout):
                if cmd[0] == str(executable):
                    output = state["version"]
                elif "status" in cmd:
                    output = state["status"]
                else:
                    output = state["head"]
                return parity.ExecResult(0, False, parity._hygiene(), output)

            with patch.object(parity.shutil, "which", return_value=str(executable)), \
                 patch.object(parity, "_capture", side_effect=capture):
                def manifest():
                    return parity.input_manifest(root, scratch, {"PATH": str(base)}, api)
                initial = manifest()
                for name in ("apple/source.swift", "tools/mock_service.py", "tools/apple_parity.py",
                             "contracts/product.json", "contracts/fixtures/a.json"):
                    path = root / name
                    path.write_text("changed")
                    with self.subTest(path=name), self.assertRaises(parity.ArmInfrastructureError):
                        parity._check_manifest(initial, manifest())
                    path.write_text("baseline")
                (checkout / "dependency.swift").write_text("changed")
                with self.assertRaisesRegex(parity.ArmInfrastructureError, "seed"):
                    parity._check_manifest(initial, manifest())
                (checkout / "dependency.swift").write_text("baseline")
                for field in ("head", "status", "version"):
                    saved = state[field]
                    state[field] = "changed"
                    with self.subTest(field=field), self.assertRaises(parity.ArmInfrastructureError):
                        parity._check_manifest(initial, manifest())
                    state[field] = saved
                executable.write_bytes(b"changed")
                with self.assertRaisesRegex(parity.ArmInfrastructureError, "interpreter"):
                    parity._check_manifest(initial, manifest())
                executable.write_bytes(b"binary")
                other_executable = base / "other-python3"
                other_executable.write_bytes(b"binary")
                with patch.object(parity.shutil, "which", return_value=str(other_executable)):
                    with self.assertRaisesRegex(parity.ArmInfrastructureError, "interpreter"):
                        parity._check_manifest(initial, manifest())
                for name in ("apple/.build/temp", "apple/DerivedData/temp", "apple/default.profraw"):
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text("ignored")
                parity._check_manifest(initial, manifest())
                (root / "contracts/fixtures/a.json").unlink()
                with self.assertRaisesRegex(parity.ArmInfrastructureError, "fixtures are empty"):
                    manifest()


class X11LockSyntheticTests(unittest.TestCase):
    """Run the real arm orchestration with private, simulated OS primitives."""

    def setUp(self):
        from contextlib import ExitStack
        from dataclasses import replace

        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        temp = self.stack.enter_context(tempfile.TemporaryDirectory())
        self.base = Path(temp)
        self.root, self.folder, self.seed = (self.base / name for name in ("repo", "output", "seed"))
        for path in (self.root, self.folder):
            path.mkdir()
        (self.seed / "checkouts/FentonPlatform").mkdir(parents=True)
        (self.seed / "repositories/FentonPlatform-one").mkdir(parents=True)
        (self.seed / "workspace-state.json").write_text("{}")
        self.profile = self.base / "profile"
        self.profile.write_text("(version 1)")
        self.profile.chmod(0o600)
        self.stack.enter_context(patch.object(
            parity, "APPROVED_ISOLATION_SHA256", frozenset({parity._digest(self.profile.read_bytes())})))
        suite = parity.ArmSuite("FestivalUITests.Example", "Example", False)
        selectors = tuple(parity.Selector(suite.id, name, "canonical") for name in ("first()", "second()"))
        self.arm = parity.Arm("toy", "toy", (suite,), selectors, None, frozenset(), frozenset(),
                              (), (), replace(parity.Timeouts(), natural_exit=1, grace=1, poll=0.25),
                              "toy/1", "one-selector-per-process")
        self.events = []
        self.locked = False
        self.scenario = None
        self.selector_count = 0
        self.clock = 0.0
        self.fake = self
        self.binaries = {
            key: {"path": path, "realpath": path, "sha256": "c" * 64, "version": "fixture"}
            for key, path in (("git", parity.GIT), ("swift", parity.SWIFT),
                              ("xcodebuild", parity.XCODEBUILD), ("sandbox-exec", parity.SANDBOX_EXEC),
                              ("ps", parity.PS))
        }
        self.stack.enter_context(patch.object(parity.ios_sim, "build_lock", side_effect=lambda: self))
        self.stack.enter_context(patch.object(parity, "prepare_seed", side_effect=self.prepare_seed))
        self.stack.enter_context(patch.object(parity, "input_manifest", return_value={"fixture": 1}))
        self.stack.enter_context(patch.object(parity, "_version", side_effect=self.version))
        self.stack.enter_context(patch.object(parity, "_recheck_binaries", side_effect=lambda pins: pins))
        self.stack.enter_context(patch.object(parity, "product_pin", side_effect=lambda *args: {
            "tree_sha256": "e" * 64, "entries": 1,
            "required": {name: "d" * 64 for name in self.arm.required_products}}))
        original_quarantine = parity._quarantine

        def quarantine(*args):
            self.events.append(("quarantine", self.locked))
            return original_quarantine(*args)

        self.stack.enter_context(patch.object(parity, "_quarantine", side_effect=quarantine))

    def __enter__(self):
        self.events.append(("lock-enter",))
        if self.scenario == "lock-interrupt":
            raise KeyboardInterrupt
        self.locked = True
        return self

    def __exit__(self, *exc):
        self.events.append(("lock-exit",))
        self.locked = False

    def prepare_seed(self, *args, **kwargs):
        if self.scenario == "seed-interrupt":
            raise KeyboardInterrupt
        if self.scenario == "seed":
            raise parity.ArmInfrastructureError("synthetic seed failure")
        return {"revision": "a" * 40, "dependency_tree_sha256": "b" * 64,
                "binaries": {"git": self.binaries["git"]}}

    def version(self, path, *args):
        return self.binaries[Path(path).name]

    def monotonic(self):
        return self.clock

    def sleep(self, seconds):
        self.clock += seconds
        if self.clock > 100:
            raise AssertionError("unbounded synthetic clock")

    def ps(self, timeout):
        self.events.append(("ps", timeout))
        return "4100 100 4100 501 Z Sun Dec 20 12:00:00 2026 synthetic\n"

    def killpg(self, pid, sig):
        self.events.append(("killpg", pid, sig))

    def reap(self, proc, timeout):
        self.events.append(("reap", timeout))
        proc.returncode = 0
        return 0

    def popen(self, command, **kwargs):
        self.events.append(("popen", tuple(command)))
        self.assertTrue(self.locked)
        cmd = command[3:] if command[0] == parity.SANDBOX_EXEC else command
        stream = kwargs["stdout"]
        text = ""
        if "--version" in cmd or "-version" in cmd:
            text = "fixture version\n"
        elif "build" in cmd:
            if self.scenario == "build":
                text = "Fetching forbidden\n"
            else:
                scratch = Path(cmd[cmd.index("--scratch-path") + 1])
                (scratch / "debug").symlink_to("out/Products/Debug")
                text = "Build complete\n"
        elif "list" in cmd:
            text = "".join(s.suite + "/" + s.signature + "\n" for s in self.arm.selectors)
            if not self.arm.suites[0].exact:
                text += self.arm.suites[0].id + "/unrelated()\n"
        else:
            selector = self.arm.selectors[self.selector_count]
            self.selector_count += 1
            if (self.scenario == "infra" and self.selector_count == 2
                    or self.scenario == "infra5" and self.selector_count == 5):
                text = "No matching test cases were run\n"
            else:
                suite = next(s for s in self.arm.suites if s.id == selector.suite)
                cases = [parity.render(selector, case) for case in selector.cases]
                count = f"with {len(cases)} test cases " if cases else ""
                text = "\n".join(["◇ Test run started.", "↳ Testing Library Version: 2503",
                                  "↳ Target Platform: synthetic", f"◇ Suite {suite.log_name} started.",
                                  f"◇ Test {selector.signature} started.", *cases,
                                  f"✔ Test {selector.signature} {count}passed after 0.001 seconds.",
                                  f"✔ Suite {suite.log_name} passed after 0.001 seconds.",
                                  "✔ Test run with 1 test in 1 suite passed after 0.001 seconds."]) + "\n"
                if (self.scenario == "test" and self.selector_count == 1
                        or self.scenario == "test5" and self.selector_count == 5):
                    text += "recorded an issue\n"
                if self.arm.artifact:
                    directory = Path(kwargs["env"][self.arm.render_env[0]])
                    png = b"\x89PNG\r\n\x1a\n" + b"\x00\x00\x00\rIHDR" + b"\x00\x00\x00\x01" * 2
                    for stem in selector.stems:
                        (directory / f"ak-paired-{stem}.png").write_bytes(png)
                        (directory / f"ak-paired-{stem}.ax.txt").write_bytes(
                            b"" if stem in self.arm.empty_ax_stems else b"node")
        try:
            stream.write(text)
        except TypeError:
            stream.write(text.encode())
        stream.flush()
        return unittest.mock.Mock(pid=4100, returncode=None)

    def run_arm(self):
        return parity.run_arm(self.folder, self.arm, seed=self.seed,
                              isolation_profile=self.profile, _os=self.fake)

    def test_terra_toy_full_arm_and_receipt_ignore_legacy_sentinels(self):
        """A non-exact two-selector arm completes without legacy inventory globals."""
        sentinel = object()
        with patch.object(parity, "OWNERS", sentinel), patch.object(parity, "PAGES", sentinel, create=True), \
             patch.object(parity, "LANDMARKS", sentinel):
            code = self.run_arm()
            detail = (self.folder / "toy.failed/runs/failure.json")
            self.assertEqual(code, 0, detail.read_text() if detail.exists() else "")
            receipt = parity.arm_receipt(self.folder, self.arm)
        self.assertEqual(receipt["aliases"], [])
        self.assertEqual(receipt["order"], ["first()", "second()"])
        self.assertEqual(set(p.name for p in self.folder.iterdir()), {"toy", "toy.runs", "toy.json"})
        self.assertEqual(list((self.folder / "toy").iterdir()), [])
        self.assertEqual([e[0] for e in self.events].count("lock-enter"), 1)

    def test_terra_mac_full_arm_sentinels_and_totals(self):
        """The production arm uses its frozen table, not mutable legacy globals."""
        self.arm = parity.MAC_ARM
        totals = parity._totals(self.arm)
        sentinel = object()
        with patch.object(parity, "OWNERS", sentinel), patch.object(parity, "PAGES", sentinel, create=True), \
             patch.object(parity, "LANDMARKS", sentinel):
            code = self.run_arm()
            detail = (self.folder / "mac.failed/runs/failure.json")
            self.assertEqual(code, 0, detail.read_text() if detail.exists() else "")
            receipt = parity.arm_receipt(self.folder, self.arm)
        self.assertEqual(receipt["totals"], totals)
        self.assertEqual(self.selector_count, 18)
        self.assertTrue(receipt["aliases"][0]["passed"])

    def test_synthetic_comparison_and_archive_refusals(self):
        """Compare complete synthetic archives before testing individual corruptions."""
        import copy
        import shutil

        self.arm = parity.MAC_ARM
        self.assertEqual(self.run_arm(), 0)
        runs = self.folder / "mac.runs"
        promoted = self.folder / "mac"
        duo = self.folder / "duo"
        duo.mkdir()
        records_path = runs / "runs.json"
        records = json.loads(records_path.read_text())
        png = b"\x89PNG\r\n\x1a\n" + b"\x00\x00\x00\rIHDR" + b"\x00\x00\x00\x01" * 2
        mac_trees, duo_trees = {}, {}
        for name, landmarks in parity.LANDMARKS.items():
            owner = parity.OWNERS.get(name, name)
            for side, trees in ((0, mac_trees), (1, duo_trees)):
                trees.setdefault(owner, []).extend(
                    item[side] if isinstance(item, tuple) else item for item in landmarks)
        mac_trees["notifications"] = [
            "fst.notifications.new | AXHeading | New |  | false",
            "fst.notifications.row.fixture-notif-1 | AXButton | Unread. Fixture | Unread | false",
            "fst.notifications.row.fixture-notif-2 | AXButton | Unread. Fixture | Unread | false",
        ]
        duo_trees["notifications"] = [
            "  CollectionView, identifier: 'fst.notifications.list'",
            "    StaticText, label: 'New'",
            "    Button, identifier: 'fst.notifications.row.fixture-notif-1', label: 'Fixture'",
            "    Button, identifier: 'fst.notifications.row.fixture-notif-2', label: 'Fixture'",
        ]
        duo_trees["artwork-background"].append("fst.songs.row.fixture-pulse")
        duo_trees["songs-section-index"].append(
            "identifier: 'fst.songs.section-index.adjustable', value: M")
        for index, selector in enumerate(self.arm.selectors, 1):
            directory = runs / parity._run_name(index, selector)
            for stem in selector.stems:
                ax = "\n".join(mac_trees.get(stem, ["node"])).encode()
                path = directory / f"ak-paired-{stem}.ax.txt"
                path.write_bytes(ax)
                if selector.role == "canonical":
                    (promoted / path.name).write_bytes(ax)
            records[index - 1]["files"] = parity.grade_artifacts(directory, selector, self.arm)["files"]
        records_path.write_text(json.dumps(records))
        receipt_path = self.folder / "mac.json"

        def rearchive():
            """Serialize a freshly recomputed synthetic receipt."""
            receipt = parity._receipt(self.folder, self.arm, require_json=False, stripped=[])
            receipt_path.write_text(json.dumps(receipt))
            return receipt

        original = rearchive()
        for owner, lines in duo_trees.items():
            stem = duo / owner
            stem.with_suffix(".png").write_bytes(png)
            stem.with_suffix(".frame").write_text("{{0, 0}, {951, 669}}")
            stem.with_suffix(".ax").write_text(
                "Window, 0x10, {{0, 0}, {951, 669}}\n" + "\n".join(lines))
            command = parity.drive(owner, "http://127.0.0.1:8765", duo,
                                   reset_seen=owner in parity.SEEN_RESET)
            stem.with_suffix(".log").write_text(
                json.dumps({"command": command, "fixture": parity.fixture(owner)})
                + "\nhost step done: ok\ndrive OK\n")
        with patch.object(parity, "check_image"):
            for required in (False, True):
                result = parity.compare(self.folder, require_isolated_mac=required)
                self.assertEqual(set(result), set(parity.LANDMARKS))
                self.assertEqual({name: row.get("reason") for name, row in result.items()
                                  if row["status"] != "landmarks-matched"}, {})
            import io
            from contextlib import redirect_stderr, redirect_stdout
            stdout = io.StringIO()
            with patch.object(sys, "argv", ["parity", "compare", str(self.folder)]), redirect_stdout(stdout):
                self.assertEqual(parity.main(), 0)
            self.assertEqual(json.loads(stdout.getvalue()), json.loads(json.dumps(result)))
            self.assertEqual(parity.mac_receipt(self.folder), original)

            alias_index = next(i for i, s in enumerate(self.arm.selectors) if s.role == "alias")
            alias = self.arm.selectors[alias_index]
            alias_dir = runs / parity._run_name(alias_index + 1, alias)
            for extension, content in (("png", png + b"different"), ("ax.txt", b"different")):
                (alias_dir / f"ak-paired-rival-detail.{extension}").write_bytes(content)
            records[alias_index]["files"] = parity.grade_artifacts(alias_dir, alias, self.arm)["files"]
            records_path.write_text(json.dumps(records))
            unequal = rearchive()
            self.assertTrue(unequal["aliases"][0]["passed"])
            self.assertFalse(unequal["aliases"][0]["compare"]["png_equal"])
            self.assertFalse(unequal["aliases"][0]["compare"]["ax_equal"])
            self.assertEqual(parity.mac_receipt(self.folder), unequal)
            self.assertTrue(all(row["status"] == "landmarks-matched"
                                for row in parity.compare(self.folder, require_isolated_mac=True).values()))

            for field, value in (("schema", "wrong"), ("order", []),
                                 ("stripped_env_keys", ["FST_SECRET=value"])):
                changed = copy.deepcopy(unequal)
                changed[field] = value
                receipt_path.write_text(json.dumps(changed))
                with self.subTest(receipt=field), self.assertRaises(ValueError):
                    parity.compare(self.folder, require_isolated_mac=True)
                receipt_path.write_text(json.dumps(unequal))
            changed = copy.deepcopy(unequal)
            changed["aliases"][0]["passed"] = False
            receipt_path.write_text(json.dumps(changed))
            with self.assertRaisesRegex(ValueError, "aliases"):
                parity.mac_receipt(self.folder)
            receipt_path.write_text(json.dumps(unequal))

            changed = copy.deepcopy(records)
            changed[0]["cases_seen"] = list(reversed(changed[0]["cases_seen"]))
            records_path.write_text(json.dumps(changed))
            changed_receipt = copy.deepcopy(unequal)
            changed_receipt["selectors"] = changed
            receipt_path.write_text(json.dumps(changed_receipt))
            with self.assertRaisesRegex(ValueError, "grade"):
                parity.compare(self.folder, require_isolated_mac=True)
            records_path.write_text(json.dumps(records))
            receipt_path.write_text(json.dumps(unequal))

            for field, value in (("reaped", [{"pid": 1}]), ("escaped", [{"pid": 1}]),
                                 ("survivors", [{"pid": 1}]), ("reap_timeout", True),
                                 ("extra", [])):
                changed = copy.deepcopy(records)
                changed[0]["hygiene"][field] = value
                records_path.write_text(json.dumps(changed))
                with self.subTest(hygiene=field), self.assertRaisesRegex(ValueError, "hygiene"):
                    parity.mac_receipt(self.folder)
                records_path.write_text(json.dumps(records))

            artifact = alias_dir / "ak-paired-rival-detail.ax.txt"
            saved = artifact.read_bytes()
            artifact.write_bytes(b"")
            with self.assertRaisesRegex(ValueError, "artifacts"):
                parity.mac_receipt(self.folder)
            artifact.write_bytes(saved)
            self.assertEqual(parity.mac_receipt(self.folder), unequal)

            for name, contents, error in (
                ("seed.json", b'{"revision":"wrong","dependency_tree_sha256":"b"}', "seed pin"),
                ("manifest-0.json", b'{"changed":true}', "manifest pin"),
                ("toolchain.txt", b"changed", "toolchain pin"),
                ("build.log", b"Fetching synthetic dependency\n", "fetch"),
            ):
                path = runs / name
                saved = path.read_bytes()
                path.write_bytes(contents)
                with self.subTest(archive=name), self.assertRaisesRegex(ValueError, error):
                    parity.mac_receipt(self.folder)
                path.write_bytes(saved)
                self.assertEqual(parity.mac_receipt(self.folder), unequal)

            for field, value, error in (
                ("manifest_sha256", "0" * 64, "selector pin"),
                ("pin_ok", False, "selector pin"),
                ("log_sha256", "0" * 64, "selector log"),
                ("filter", "wrong", "selector receipt"),
            ):
                changed = copy.deepcopy(records)
                changed[0][field] = value
                records_path.write_text(json.dumps(changed))
                with self.subTest(record=field), self.assertRaisesRegex(ValueError, error):
                    parity.mac_receipt(self.folder)
                records_path.write_text(json.dumps(records))
                self.assertEqual(parity.mac_receipt(self.folder), unequal)

            promoted_file = next(promoted.iterdir())
            saved = promoted_file.read_bytes()
            promoted_file.write_bytes(b"tampered")
            with self.assertRaisesRegex(ValueError, "promoted content"):
                parity.mac_receipt(self.folder)
            promoted_file.write_bytes(saved)
            extra = promoted / "extra"
            extra.write_text("extra")
            with self.assertRaisesRegex(ValueError, "promoted inventory"):
                parity.mac_receipt(self.folder)
            extra.unlink()
            for suffix in (".build", ".stage", ".failed", ".log", ".json.tmp"):
                marker = self.folder / ("mac" + suffix)
                marker.touch()
                with self.subTest(marker=suffix), self.assertRaisesRegex(ValueError, "staging or failure"):
                    parity.mac_receipt(self.folder)
                marker.unlink()
            self.assertEqual(parity.mac_receipt(self.folder), unequal)

            opened = []
            real_open = Path.open

            def confined_open(path, *args, **kwargs):
                """Reject archive file opens outside the synthetic folder."""
                self.assertTrue(path.resolve().is_relative_to(self.folder.resolve()), str(path))
                opened.append(path)
                return real_open(path, *args, **kwargs)

            with patch.object(Path, "open", confined_open):
                self.assertEqual(parity.mac_receipt(self.folder), unequal)
            self.assertTrue(opened)
            for location in (runs, promoted, alias_dir):
                external = self.base / "outside"
                external.write_text("outside")
                link = location / "escape"
                link.symlink_to(external)
                with self.subTest(location=location.name), patch.object(Path, "open", confined_open), \
                     self.assertRaisesRegex(ValueError, "escapes"):
                    parity.mac_receipt(self.folder)
                link.unlink()
            self.assertEqual(parity.mac_receipt(self.folder), unequal)

            legacy = self.base / "legacy"
            legacy.mkdir()
            shutil.copytree(promoted, legacy / "mac")
            shutil.copytree(duo, legacy / "duo")
            (legacy / "mac.log").write_text(
                "with 23 test cases passed\nTest run with 41 tests in 2 suites passed\n")
            (legacy / "mac.json").write_text(json.dumps(parity._mac_receipt_legacy(legacy)))
            self.assertTrue(all(row["status"] == "landmarks-matched"
                                for row in parity.compare(legacy).values()))
            with self.assertRaisesRegex(ValueError, "legacy"):
                parity.compare(legacy, require_isolated_mac=True)
            for command in ("duo", "compare"):
                for flag in ("--seed", "--isolation-profile"):
                    stdout, stderr = io.StringIO(), io.StringIO()
                    with self.subTest(command=command, flag=flag), \
                         patch.object(sys, "argv", ["parity", command, str(legacy), flag, str(self.seed)]), \
                         redirect_stdout(stdout), redirect_stderr(stderr), self.assertRaises(SystemExit) as result:
                        parity.main()
                    self.assertEqual(result.exception.code, 2)
                    self.assertEqual(stdout.getvalue(), "")
            stdout = io.StringIO()
            with patch.object(sys, "argv", ["parity", "compare", str(legacy), "--require-isolated-mac"]), \
                 redirect_stdout(stdout), self.assertRaisesRegex(ValueError, "legacy"):
                parity.main()
            self.assertEqual(stdout.getvalue(), "")

    def test_manifest_changes_stop_at_correct_boundary(self):
        """Manifest changes after build or a selector abort before later selectors."""
        cases = [(2, 0, "apple")] + [
            (5, 3, name) for name in ("mock_service.py", "fixtures", "product.json", "apple_parity.py",
                                      "head", "porcelain", "seed", "interpreter")
        ]
        for changed_call, completed, key in cases:
            with self.subTest(changed_call=changed_call, key=key), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.arm = parity.MAC_ARM
                self.selector_count = 0
                calls = []

                def manifest(*args):
                    calls.append(len(calls) + 1)
                    return {key: "changed" if len(calls) == changed_call else "baseline"}

                with patch.object(parity, "input_manifest", side_effect=manifest):
                    self.assertEqual(self.run_arm(), 1)
                failure = json.loads((self.folder / "mac.failed/runs/failure.json").read_text())
                self.assertEqual(failure["completed"], completed)
                self.assertIn(key, failure["reason"])
                self.assertEqual(self.selector_count, completed)
                self.assertEqual(len(calls), changed_call)

    def test_terra_failure_layout_and_lock_scope(self):
        """Failures quarantine while the same lock is held and preserve selector history."""
        for scenario, completed, phase in (("seed", 0, "seed"), ("build", 0, "build"),
                                           ("test", 2, "selector"), ("infra", 1, "selector")):
            with self.subTest(scenario=scenario), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.events.clear()
                self.selector_count = 0
                self.scenario = scenario
                self.assertEqual(self.run_arm(), 1)
                failed = self.folder / "toy.failed"
                self.assertEqual({p.name for p in self.folder.iterdir()}, {"toy.failed"})
                self.assertEqual({p.name for p in failed.iterdir()}, {"runs"})
                record = json.loads((failed / "runs/failure.json").read_text())
                self.assertEqual((record["completed"], record["phase"]), (completed, phase))
                self.assertEqual(len(json.loads((failed / "runs/runs.json").read_text())), completed)
                self.assertTrue(record["build_removed"])
                self.assertIn(("quarantine", True), [e for e in self.events if e[0] == "quarantine"])
                self.assertLess(self.events.index(("quarantine", True)), self.events.index(("lock-exit",)))

    def test_terra_interrupts_and_reserved_paths(self):
        """A failed lock or an existing reserved name produces no partial arm."""
        self.scenario = "lock-interrupt"
        with self.assertRaises(KeyboardInterrupt):
            self.run_arm()
        self.assertEqual(list(self.folder.iterdir()), [])
        self.scenario = None
        for path in parity._paths(self.folder, self.arm).values():
            path.touch()
            self.events.clear()
            self.assertEqual(self.run_arm(), 2)
            self.assertEqual(self.events, [])
            path.unlink()

    def test_terra_interrupt_during_arm_quarantines_under_lock(self):
        self.scenario = "seed-interrupt"
        with self.assertRaises(KeyboardInterrupt):
            self.run_arm()
        self.assertEqual({p.name for p in self.folder.iterdir()}, {"toy.failed"})
        failure = json.loads((self.folder / "toy.failed/runs/failure.json").read_text())
        self.assertEqual((failure["class"], failure["phase"], failure["completed"]),
                         ("interrupted", "seed", 0))
        self.assertIn(("quarantine", True), [e for e in self.events if e[0] == "quarantine"])

    def test_terra_rename_and_receipt_interrupt_quarantine_under_lock(self):
        """Failures after the first rename and in receipt writing cannot escape quarantine."""
        import os
        original_rename = os.rename
        original_open = Path.open
        for scenario in ("rename", "receipt-interrupt"):
            with self.subTest(scenario=scenario), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.selector_count = 0
                self.events.clear()

                def rename(src, dst):
                    if scenario == "rename" and Path(dst).name == "toy":
                        raise OSError("synthetic rename failure")
                    return original_rename(src, dst)

                def open_path(path, *args, **kwargs):
                    if scenario == "receipt-interrupt" and path.name == "toy.json.tmp":
                        class InterruptingFile:
                            def __enter__(self):
                                self.stream = original_open(path, *args, **kwargs)
                                return self

                            def write(self, text):
                                self.stream.write(text[:8])
                                self.stream.flush()
                                raise KeyboardInterrupt

                            def __exit__(self, *exc):
                                self.stream.close()

                        return InterruptingFile()
                    return original_open(path, *args, **kwargs)

                with patch.object(os, "rename", side_effect=rename), patch.object(Path, "open", open_path), \
                     patch.object(parity, "_receipt", return_value={"synthetic": True}):
                    if scenario == "rename":
                        self.assertEqual(self.run_arm(), 1)
                    else:
                        with self.assertRaises(KeyboardInterrupt):
                            self.run_arm()
                self.assertEqual({p.name for p in self.folder.iterdir()}, {"toy.failed"})
                self.assertIn(("quarantine", True), [e for e in self.events if e[0] == "quarantine"])

    def test_terra_registered_toy_cli_and_compare_refusal(self):
        """Registered arm options dispatch without enabling the OS seam through CLI."""
        import io
        from contextlib import redirect_stderr
        with patch.dict(parity.ARM_COMMANDS, {"toy": self.arm}), \
             patch.object(parity, "ROOT", self.root), \
             patch.object(parity, "run_arm", return_value=0) as run, \
             patch.object(sys, "argv", ["parity", "toy", str(self.folder), "--seed", str(self.seed),
                                        "--isolation-profile", str(self.profile)]):
            self.assertEqual(parity.main(), 0)
            self.assertNotIn("_os", run.call_args.kwargs)
        with patch.object(sys, "argv", ["parity", "compare", str(self.folder), "--seed", str(self.seed)]), \
             redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as result:
            parity.main()
        self.assertEqual(result.exception.code, 2)

    def test_terra_x11_source_has_no_signal_or_environment_seam(self):
        """New functions expose only the single group-signal call and no environment-selected seam."""
        import ast
        source = Path(parity.__file__).read_text()
        tree = ast.parse(source)
        # Top-level function names from the cdbdc1cf... verifier preimage.
        old = {"capture_duo", "check_image", "check_landmarks", "check_notification_nodes",
               "check_notification_state", "compare", "drive", "duo_notification_nodes",
               "fixture", "mac_notification_nodes", "mac_receipt", "main",
               "notification_error", "verify_duo"}
        new = [node for node in tree.body if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
               and node.name not in old]
        signals = [(fn.name, call.func.attr) for fn in new for call in ast.walk(fn)
                   if isinstance(call, ast.Call) and isinstance(call.func, ast.Attribute)
                   and call.func.attr in {"kill", "killpg", "terminate", "send_signal", "pthread_kill"}]
        self.assertEqual(signals, [("_signal", "killpg")])
        sites = [(fn.name, ast.unparse(node.func), ast.unparse(kw.value))
                 for fn in new for node in ast.walk(fn) if isinstance(node, ast.Call)
                 for kw in node.keywords if kw.arg == "_os"]
        self.assertEqual(sites, [("_capture", "mac_exec", "api"),
                                 ("run_arm", "prepare_seed", "api"),
                                 ("run_arm", "mac_exec", "api"),
                                 ("run_arm", "mac_exec", "api"),
                                 ("run_arm", "mac_exec", "api")])
        for fn in new:
            for node in ast.walk(fn):
                if isinstance(node, (ast.If, ast.IfExp, ast.While)):
                    expr = ast.unparse(node.test)
                    if "_os" in expr or "_real_os" in expr:
                        self.assertNotIn("environ", expr, fn.name)
                        self.assertNotIn("getenv", expr, fn.name)

    def test_terra_real_receipt_write_interrupt_quarantines_under_lock(self):
        """A late interrupt after a real receipt must quarantine while locked."""
        original_open = Path.open
        receipt_calls = []
        original_receipt = parity._receipt

        def receipt(*args, **kwargs):
            result = original_receipt(*args, **kwargs)
            receipt_calls.append(result)
            return result

        def open_path(path, *args, **kwargs):
            if path.name != "toy.json.tmp":
                return original_open(path, *args, **kwargs)

            class InterruptingFile:
                def __enter__(self):
                    self.stream = original_open(path, *args, **kwargs)
                    return self

                def write(self, text):
                    self.stream.write(text[:8])
                    self.stream.flush()
                    raise KeyboardInterrupt

                def __exit__(self, *exc):
                    self.stream.close()

            return InterruptingFile()

        with patch.object(parity, "_receipt", side_effect=receipt), \
             patch.object(Path, "open", open_path):
            with self.assertRaises(KeyboardInterrupt):
                self.run_arm()
        self.assertEqual(len(receipt_calls), 1)
        self.assertEqual({p.name for p in self.folder.iterdir()}, {"toy.failed"})
        record = json.loads((self.folder / "toy.failed/runs/failure.json").read_text())
        self.assertEqual((record["class"], record["phase"], record["completed"]),
                         ("interrupted", "receipt", 2))
        self.assertIn(("quarantine", True), [e for e in self.events if e[0] == "quarantine"])
        self.assertLess(self.events.index(("quarantine", True)), self.events.index(("lock-exit",)))

    def test_mac_real_receipt_interrupt_preserves_promoted_artifacts(self):
        """A real Mac receipt interrupted after promotion retains all archived evidence."""
        self.arm = parity.MAC_ARM
        original_open = Path.open
        observed = []
        test = self

        def open_path(path, *args, **kwargs):
            if path.name != "mac.json.tmp":
                return original_open(path, *args, **kwargs)

            class InterruptingFile:
                def __enter__(self):
                    self.stream = original_open(path, *args, **kwargs)
                    return self

                def write(self, text):
                    receipt = json.loads(text)
                    test.assertTrue(test.locked)
                    test.assertEqual({p.name for p in test.folder.iterdir()},
                                     {"mac", "mac.runs", "mac.json.tmp"})
                    observed.append(receipt)
                    self.stream.write(text[:8])
                    self.stream.flush()
                    raise KeyboardInterrupt

                def __exit__(self, *exc):
                    self.stream.close()

            return InterruptingFile()

        with patch.object(Path, "open", open_path):
            with self.assertRaises(KeyboardInterrupt):
                self.run_arm()
        self.assertEqual(len(observed), 1)
        receipt = observed[0]
        self.assertEqual(receipt["order"], [selector.signature for selector in self.arm.selectors])
        self.assertEqual(len(receipt["selectors"]), 18)
        self.assertEqual(receipt["totals"], parity._totals(self.arm))
        failed = self.folder / "mac.failed"
        self.assertEqual({p.name for p in self.folder.iterdir()}, {"mac.failed"})
        self.assertEqual({p.name for p in failed.iterdir()}, {"runs", "promoted"})
        promoted = failed / "promoted"
        self.assertTrue(receipt["promoted"])
        self.assertEqual({p.name for p in promoted.iterdir()}, set(receipt["promoted"]))
        for name, digest in receipt["promoted"].items():
            self.assertEqual(parity._digest((promoted / name).read_bytes()), digest)
        runs = failed / "runs"
        self.assertEqual(len(json.loads((runs / "runs.json").read_text())), 18)
        record = json.loads((runs / "failure.json").read_text())
        self.assertEqual((record["class"], record["phase"], record["completed"]),
                         ("interrupted", "receipt", 18))
        self.assertIn(("quarantine", True), self.events)
        self.assertLess(self.events.index(("quarantine", True)), self.events.index(("lock-exit",)))

    def test_terra_cleanup_failure_and_self_check_are_quarantined(self):
        """A removal error is explicit; a self-check error must undo both renames."""
        import shutil
        original = shutil.rmtree
        for scenario in ("rmtree", "self-check"):
            with self.subTest(scenario=scenario), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.selector_count = 0
                self.events.clear()

                def remove(path, *args, **kwargs):
                    if scenario == "rmtree" and Path(path).name == "toy.build":
                        raise OSError("synthetic cleanup failure")
                    return original(path, *args, **kwargs)

                with patch.object(shutil, "rmtree", side_effect=remove), \
                     patch.object(parity, "_receipt", return_value={"synthetic": True}), \
                     patch.object(parity, "arm_receipt", return_value={"different": True}):
                    self.assertEqual(self.run_arm(), 1)
                failed = self.folder / "toy.failed/runs/failure.json"
                record = json.loads(failed.read_text())
                if scenario == "rmtree":
                    self.assertFalse(record["build_removed"])
                    self.assertTrue((self.folder / "toy.build").exists())
                else:
                    self.assertEqual(record["phase"], "receipt")
                    self.assertEqual({p.name for p in self.folder.iterdir()}, {"toy.failed"})
                self.assertIn(("quarantine", True), [e for e in self.events if e[0] == "quarantine"])

    def test_terra_mac_continues_after_test_failure_but_stops_on_infrastructure(self):
        """A selector-five failure distinguishes test failure from infrastructure abort."""
        self.arm = parity.MAC_ARM
        for scenario, expected in (("test5", 18), ("infra5", 4)):
            with self.subTest(scenario=scenario), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.selector_count = 0
                self.scenario = scenario
                self.events.clear()
                self.assertEqual(self.run_arm(), 1)
                runs = self.folder / "mac.failed/runs"
                failure = json.loads((runs / "failure.json").read_text())
                self.assertEqual(failure["completed"], expected)
                self.assertEqual(len(json.loads((runs / "runs.json").read_text())), expected)
                self.assertEqual(failure["index"], 5)
                self.assertEqual(failure["class"], "test" if scenario == "test5" else "infrastructure")


class X11FullArmFilesystemTests(unittest.TestCase):
    """Exercise the Mac arm with real temporary seed, manifests and products."""

    __enter__ = X11LockSyntheticTests.__enter__
    __exit__ = X11LockSyntheticTests.__exit__
    prepare_seed = X11LockSyntheticTests.prepare_seed
    version = X11LockSyntheticTests.version
    monotonic = X11LockSyntheticTests.monotonic
    sleep = X11LockSyntheticTests.sleep
    ps = X11LockSyntheticTests.ps
    killpg = X11LockSyntheticTests.killpg
    reap = X11LockSyntheticTests.reap
    run_arm = X11LockSyntheticTests.run_arm

    def setUp(self):
        """Replace only external processes and host primitives with fixtures."""
        real_seed = parity.prepare_seed
        real_manifest = parity.input_manifest
        real_version = parity._version
        real_recheck = parity._recheck_binaries
        real_product = parity.product_pin
        X11LockSyntheticTests.setUp(self)
        helper = X11SeedSupplementTests()
        fixture = self.base / "fixture"
        fixture.mkdir()
        self.root, self.seed, _, _, _, git, self.revision = helper.make_seed(fixture)
        for directory in ("tools", "contracts/fixtures"):
            (self.root / directory).mkdir(parents=True)
        for name in ("apple/source.swift", "tools/mock_service.py", "tools/apple_parity.py",
                     "contracts/product.json", "contracts/fixtures/input.json"):
            (self.root / name).write_text("baseline")
        self.arm = parity.MAC_ARM
        self.calls = []
        self.git_calls = []
        self.fake_git = helper.fake_capture(self.revision, self.git_calls)
        self.mutation = None
        self.list_text = None
        self.probe_change = None
        self.bad_seed = None
        self.f9_layout = False
        self.seed_phase = True
        self.stack.enter_context(patch.object(parity, "prepare_seed", real_seed))
        self.stack.enter_context(patch.object(parity, "input_manifest", real_manifest))
        self.stack.enter_context(patch.object(parity, "_version", real_version))
        self.stack.enter_context(patch.object(parity, "_recheck_binaries", real_recheck))
        self.stack.enter_context(patch.object(parity, "product_pin", real_product))
        for name in ("swift", "xcodebuild", "sandbox-exec", "ps", "python3"):
            path = fixture / name
            path.write_bytes(("synthetic " + name).encode())
        (fixture / "other").mkdir()
        (fixture / "other/python3").write_bytes(b"synthetic python3")
        for constant, path in (("GIT", git), ("SWIFT", fixture / "swift"),
                               ("XCODEBUILD", fixture / "xcodebuild"),
                               ("SANDBOX_EXEC", fixture / "sandbox-exec"),
                               ("PS", fixture / "ps")):
            self.stack.enter_context(patch.object(parity, constant, str(path)))
        self.stack.enter_context(patch.object(
            parity.shutil, "which", side_effect=lambda *args, **kwargs: str(
                fixture / ("other/python3" if self.probe_change == "realpath" else "python3"))))
        self.stack.enter_context(patch.dict(parity.os.environ, {
            "PATH": str(fixture), "HOME": str(fixture), "FST_DEBUG_WINDOW_SIZE": "never-forward",
            "TEST_RUNNER_FST_API_BASE_URL": "never-forward", "GIT_DIR": "never-forward",
            "GIT_ALTERNATE_OBJECT_DIRECTORIES": "never-forward",
            "DYLD_INSERT_LIBRARIES": "never-forward", "SWT_X": "never-forward",
            "FORCE_COLOR": "1", "CLICOLOR_FORCE": "1"}, clear=True))

    def popen(self, command, **kwargs):
        """Produce synthetic tool output and temporary product files."""
        self.assertTrue(self.locked)
        self.calls.append((list(command), dict(kwargs["env"]), kwargs["cwd"]))
        cmd = command[3:] if command[0] == parity.SANDBOX_EXEC else command
        if cmd[0] == parity.GIT:
            if self.bad_seed and self.seed_phase:
                helper = X11SeedSupplementTests()
                capture = helper.fake_capture(self.revision, self.git_calls, bad_probe=self.bad_seed)
                result = capture(cmd, kwargs["env"], self.arm, self, self.folder, 1)
            else:
                result = self.fake_git(cmd, kwargs["env"], self.arm, self, self.folder, 1)
            output = result.captured or ""
            if self.probe_change == "head" and cmd[1:] == ["rev-parse", "HEAD"]:
                output = "changed"
            if self.probe_change == "porcelain" and cmd[1:2] == ["status"]:
                output = " M apple/source.swift"
            kwargs["stdout"].write(output.encode())
            kwargs["stdout"].flush()
            return unittest.mock.Mock(pid=4100, returncode=None)
        if Path(cmd[0]).name == "python3":
            kwargs["stdout"].write(b"Python changed\n" if self.probe_change == "version"
                                   else b"Python synthetic\n")
            kwargs["stdout"].flush()
            return unittest.mock.Mock(pid=4100, returncode=None)
        if cmd[1:3] == ["test", "list"] and self.list_text is not None:
            kwargs["stdout"].write(self.list_text)
            kwargs["stdout"].flush()
            return unittest.mock.Mock(pid=4100, returncode=None)
        if cmd[1:2] == ["test"] and "--filter" in cmd:
            directory = Path(kwargs["env"][self.arm.render_env[0]])
            self.assertEqual(list(directory.iterdir()), [])
        if len(cmd) > 1 and cmd[1] == "build":
            self.seed_phase = False
            scratch = Path(cmd[cmd.index("--scratch-path") + 1])
            product = scratch / "out/Products/Debug"
            self.product = product
            for name in self.arm.required_products:
                binary = product / name
                binary.parent.mkdir(parents=True, exist_ok=True)
                binary.write_bytes(b"synthetic executable")
                binary.chmod(0o700)
            names = ("PackageFrameworks/X.framework/X", "libX.dylib", "module.o",
                     "X.swiftmodule", "Other.xctest/Contents/MacOS/Other", "Extras.bundle/data")
            if self.f9_layout:
                modules = ("FentonAppleCore", "FentonAppleTelemetry", "FentonUIKit",
                           "FestivalAppSupport", "FestivalCore", "FestivalCoreTests",
                           "FestivalDesign", "FestivalDesignTests", "FestivalUI", "FestivalUITests")
                names = tuple(name + ".o" for name in (
                    "FentonAppleCore", "FentonAppleTelemetry", "FentonUIKit", "FestivalAppSupport",
                    "FestivalCore", "FestivalDesign", "FestivalUI"))
                names += tuple("lib" + name + ".a" for name in ("FestivalCore", "FestivalDesign", "FestivalUI"))
                names += tuple(name + ".swiftmodule/" + suffix for name in modules for suffix in (
                    "arm64-apple-macos.swiftdoc", "arm64-apple-macos.swiftmodule",
                    "arm64-apple-macos.abi.json", "Project/arm64-apple-macos.swiftsourceinfo"))
                names += tuple(name + ".xctest/Contents/MacOS/" + name
                               for name in ("FestivalCoreTests", "FestivalDesignTests"))
                names += tuple("FestivalApple_" + name + ".bundle/Contents/Info.plist"
                               for name in ("FestivalCoreTests", "FestivalUI", "FestivalUITests"))
                contents = "FestivalUITests.xctest/Contents/"
                names += (contents + "Info.plist", contents + "_CodeSignature/CodeResources")
                for bundle, resource in (("FestivalUI", "Assets.car"), ("FestivalUITests", "pulse.png")):
                    prefix = contents + "Resources/FestivalApple_" + bundle + ".bundle/Contents/"
                    names += (prefix + "Info.plist", prefix + "Resources/" + resource)
                    names += tuple(prefix + "_CodeSignature/" + item for item in
                                   ("CodeDirectory", "CodeRequirements", "CodeResources", "CodeSignature"))
                (product / "PackageFrameworks").mkdir(parents=True)
            for name in names:
                path = product / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"synthetic product")
                if ".xctest/Contents/MacOS/" in name:
                    path.chmod(0o700)
            if self.f9_layout:
                self.assertEqual(len(list(product.iterdir())), 27)
                files = [p for p in (product / "FestivalUITests.xctest").rglob("*") if p.is_file()]
                self.assertEqual(len(files), 15)
        proc = X11LockSyntheticTests.popen(self, command, **kwargs)
        if self.mutation is not None:
            self.mutation(cmd)
        return proc

    def test_full_arm_exact_commands_environment_and_real_inputs(self):
        """Run all selectors with physical pins and exact sandboxed invocations."""
        import re

        before = parity._tree(self.seed)
        self.list_text = "\n".join(
            [s.suite + "/" + s.signature for s in self.arm.selectors]
            + ["FestivalUITests.freeFunction()", "FestivalUITests.OtherSuite/unrelated()"]) + "\n"
        code = self.run_arm()
        failure = self.folder / "mac.failed/runs/failure.json"
        self.assertEqual(code, 0, failure.read_text() if failure.exists() else "")
        self.assertEqual(parity._tree(self.seed), before)
        self.assertEqual(self.selector_count, 18)
        self.assertEqual([e[0] for e in self.events].count("lock-enter"), 1)
        self.assertEqual([e[0] for e in self.events].count("lock-exit"), 1)
        self.assertEqual(self.events[0], ("lock-enter",))
        self.assertEqual(self.events[-1], ("lock-exit",))
        build = self.folder.resolve() / "mac.build"
        flags = ["--package-path", "apple", "--scratch-path", str(build / "scratch"),
                 "--cache-path", str(build / "cache"), "--config-path", str(build / "config"),
                 "--security-path", str(build / "security"), "--disable-dependency-cache",
                 "--disable-automatic-resolution"]
        runtime = [call for call in self.calls if call[0][0] == parity.SANDBOX_EXEC]
        self.assertEqual(len(runtime), 19)
        prefix = [parity.SANDBOX_EXEC, "-p", self.profile.read_text(), parity.SWIFT, "test"]
        self.assertEqual(runtime[0][0], prefix + ["list", *flags, "--skip-build",
                                                 "--disable-xctest", "--enable-swift-testing"])
        for index, (selector, (cmd, env, cwd)) in enumerate(zip(self.arm.selectors, runtime[1:]), 1):
            pattern = "^" + re.escape(selector.suite + "/" + selector.signature) + "(?:/|$)"
            self.assertEqual(cmd, prefix + flags + ["--skip-build", "--disable-xctest",
                             "--enable-swift-testing", "--no-parallel", "--filter", pattern])
            self.assertEqual(cwd, self.root.resolve())
            directory = self.folder.resolve() / "mac.stage/runs" / parity._run_name(index, selector)
            self.assertEqual({key: env[key] for key in self.arm.render_env},
                             {key: str(directory) for key in self.arm.render_env})
        for cmd, env, cwd in self.calls:
            self.assertEqual(cwd, self.root.resolve())
            expected = {"PATH": str(self.base / "fixture"), "HOME": str(self.base / "fixture"),
                        **parity.FIXED_ENV}
            if cmd[0] == parity.SANDBOX_EXEC and "--filter" in cmd:
                expected.update({key: env[key] for key in self.arm.render_env})
            self.assertEqual(env, expected)
            if cmd[0] != parity.SANDBOX_EXEC or cmd[4:6] == ["test", "list"]:
                self.assertFalse(any(key in env for key in self.arm.render_env))
        self.assertEqual(self.calls[0][0], [parity.SWIFT, "--version"])
        self.assertEqual(self.calls[1][0], [parity.XCODEBUILD, "-version"])
        all_commands = [call[0] for call in self.calls]
        build_command = [parity.SWIFT, "build", *flags, "--build-tests", "--jobs", "4"]
        build_index = all_commands.index(build_command)
        list_index = all_commands.index(runtime[0][0])
        self.assertGreater(build_index, 12)
        self.assertGreater(list_index, build_index)
        self.assertEqual([all_commands.index(command) for command, _, _ in runtime],
                         sorted(all_commands.index(command) for command, _, _ in runtime))
        never = {"--enable-code-coverage", "--verbose", "--skip-update", "--fix",
                 "--parallel", "--show-bin-path", "--disable-sandbox"}
        self.assertTrue(all(not never.intersection(command) for command in all_commands))
        receipt = parity.arm_receipt(self.folder, self.arm)
        self.assertEqual(len(receipt["order"]), 18)
        self.assertEqual(receipt["stripped_env_keys"], sorted([
            "FST_DEBUG_WINDOW_SIZE", "TEST_RUNNER_FST_API_BASE_URL", "GIT_DIR",
            "GIT_ALTERNATE_OBJECT_DIRECTORIES", "DYLD_INSERT_LIBRARIES", "SWT_X",
            "FORCE_COLOR", "CLICOLOR_FORCE"]))
        self.assertNotIn(str(self.seed), (self.folder / "mac.runs/seed.json").read_text())
        scratch = build / "scratch"
        ck = scratch / "checkouts/FentonPlatform"
        mirror = scratch / "repositories/FentonPlatform-528d0be1"
        config = ck / ".git/config"
        commands = [call[0] for call in self.git_calls[:11]]
        config_read = lambda path: [parity.GIT, "config", "--no-includes", "--file",
                                    str(path), "--list", "--null"]
        checkout = [parity.GIT, "--git-dir", str(ck / ".git"), "--work-tree", str(ck)]
        bare = [parity.GIT, "--git-dir", str(mirror)]
        self.assertEqual(commands, [
            config_read(config), config_read(mirror / "config"), config_read(config),
            [parity.GIT, "config", "--file", str(config), "remote.origin.url", str(mirror)],
            checkout + ["rev-parse", "--absolute-git-dir"], checkout + ["rev-parse", "HEAD"],
            checkout + ["cat-file", "-e", self.revision + "^{tree}"],
            checkout + ["status", "--porcelain=v1", "-uall"],
            bare + ["cat-file", "-e", self.revision + "^{commit}"],
            bare + ["fsck", "--full", "--no-reflogs", "--no-dangling", self.revision],
            [parity.GIT, "--version"]])
        self.assertEqual(all_commands[2:13], commands)
        seed_record = json.loads((self.folder / "mac.runs/seed.json").read_text())
        self.assertEqual(seed_record["ignored_entries"], 2)
        self.assertEqual(seed_record["rewrites"], {
            "origin": "repositories/FentonPlatform-528d0be1",
            "alternates": "repositories/FentonPlatform-528d0be1/objects"})

    def test_retained_f9_shaped_product_passes_full_arm(self):
        """Exercise all selectors with the retained F9 top-level product inventory."""
        self.f9_layout = True
        self.assertEqual(self.run_arm(), 0)
        self.assertEqual(self.selector_count, 18)
        pin = json.loads((self.folder / "mac.runs/pin.json").read_text())
        self.assertGreater(pin["products"]["entries"], 27)
        self.assertEqual(parity.arm_receipt(self.folder, self.arm)["totals"], parity._totals(self.arm))

    def test_discovery_refuses_before_first_selector(self):
        """Real-shaped invalid list output never reaches a selector."""
        lines = [s.suite + "/" + s.signature for s in self.arm.selectors]
        for case in ("duplicate", "missing", "extra", "ambiguous", "invalid"):
            with self.subTest(case=case), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.selector_count = 0
                self.seed_phase = True
                mutated = lines.copy()
                if case == "duplicate":
                    mutated.append(lines[0])
                elif case == "missing":
                    mutated.pop(0)
                elif case == "extra":
                    mutated.append(parity.PAGE_SUITE + "/extra()")
                elif case == "ambiguous":
                    mutated.append(parity.PAGE_SUITE + "/pairedPage(_:)X")
                else:
                    mutated.append("not an identifier")
                self.list_text = "\n".join(mutated + ["FestivalUITests.FreeTests/unrelated()"]) + "\n"
                self.assertEqual(self.run_arm(), 1)
                failure = json.loads((self.folder / "mac.failed/runs/failure.json").read_text())
                self.assertEqual((failure["phase"], failure["completed"]), ("list", 0))
                self.assertEqual(self.selector_count, 0)

    def test_bad_product_layouts_stop_before_discovery(self):
        """Missing or malformed products and debug links stop after the build."""
        import shutil

        for case in ("required", "sibling", "empty", "missing-debug", "wrong-debug"):
            with self.subTest(case=case), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.selector_count = 0
                self.seed_phase = True
                self.probe_change = None

                def mutate(cmd):
                    if cmd[1:2] != ["build"]:
                        return
                    if case == "required":
                        (self.product / self.arm.required_products[0]).unlink()
                    elif case == "sibling":
                        (self.product / "Other.xctest/Contents/MacOS/Other").unlink()
                    elif case == "empty":
                        shutil.rmtree(self.product)
                        self.product.mkdir()
                    else:
                        debug = self.product.parents[2] / "debug"
                        debug.unlink()
                        if case == "wrong-debug":
                            debug.symlink_to("elsewhere")

                self.mutation = mutate
                try:
                    self.assertEqual(self.run_arm(), 1)
                    failure = json.loads((self.folder / "mac.failed/runs/failure.json").read_text())
                    self.assertEqual((failure["phase"], failure["completed"]), ("build", 0))
                    self.assertEqual(self.selector_count, 0)
                    self.assertFalse(any(cmd[4:6] == ["test", "list"] for cmd, _, _ in self.calls))
                finally:
                    self.mutation = None
                    self.calls.clear()

    def test_physical_manifest_and_product_changes_stop_at_boundary(self):
        """Physical input and product changes abort at M1 or after selector three."""
        files = ("apple/source.swift", "tools/mock_service.py", "tools/apple_parity.py",
                 "contracts/product.json", "contracts/fixtures/input.json")
        products = ("PackageFrameworks/X.framework/X", "libX.dylib", "module.o",
                    "X.swiftmodule", "Other.xctest/Contents/MacOS/Other", "Extras.bundle/data")
        cases = [("build", files[0], "apple")] + [
            ("selector", name, "files") for name in files[1:]
        ] + [("selector", name, "product") for name in products] + [
            ("selector", name, key) for name, key in
            (("dependency", "seed"), ("head", "git.HEAD"), ("porcelain", "git.status"),
             ("version", "interpreter"), ("realpath", "interpreter"))
        ] + [
             ("selector", name, "binaries." + name) for name in
             ("git", "swift", "xcodebuild", "sandbox-exec", "ps")
        ]
        for phase, name, key in cases:
            with self.subTest(name=name), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.selector_count = 0
                self.seed_phase = True
                self.probe_change = None
                changed = []

                def mutate(cmd):
                    if changed or (phase == "build" and cmd[1:2] != ["build"]) or (
                            phase == "selector" and self.selector_count != 3):
                        return
                    if name in {"head", "porcelain", "version", "realpath"}:
                        self.probe_change = name
                    else:
                        if name == "dependency":
                            path = self.folder.resolve() / "mac.build/scratch/checkouts/FentonPlatform/file.swift"
                        elif name in products:
                            path = self.product / name
                        elif name in {"git", "swift", "xcodebuild", "sandbox-exec", "ps"}:
                            path = self.base / "fixture" / name
                        else:
                            path = self.root / name
                        changed.append((path, path.read_bytes()))
                        path.write_bytes(b"changed")
                    if not changed:
                        changed.append((None, None))

                self.mutation = mutate
                try:
                    self.assertEqual(self.run_arm(), 1)
                    failure = json.loads((self.folder / "mac.failed/runs/failure.json").read_text())
                    completed = 0 if phase == "build" else 3
                    self.assertEqual(failure["completed"], completed)
                    self.assertEqual(self.selector_count, completed)
                    self.assertIn(key, failure["reason"])
                finally:
                    self.mutation = None
                    for path, original in changed:
                        if path is not None and path.exists():
                            path.write_bytes(original)

    def test_seed_probe_failure_is_quarantined_without_seed_path(self):
        """A failed real seed check records redacted diagnostics before build."""
        import io
        from contextlib import redirect_stderr, redirect_stdout

        for case in ("HEAD", "status", "cat-file", "fsck"):
            with self.subTest(case=case), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.seed_phase = True
                self.calls.clear()
                self.bad_seed = case
                stdout, stderr = io.StringIO(), io.StringIO()
                with redirect_stdout(stdout), redirect_stderr(stderr):
                    self.assertEqual(self.run_arm(), 1)
                failure_path = self.folder / "mac.failed/runs/failure.json"
                text = failure_path.read_text()
                failure = json.loads(text)
                self.assertEqual((failure["phase"], failure["completed"]), ("seed", 0))
                self.assertIn("seed_probes", failure)
                self.assertNotIn(str(self.seed.resolve()), text)
                self.assertNotIn(str(self.seed.resolve()), stdout.getvalue() + stderr.getvalue())
                for path in (self.folder / "mac.failed").rglob("*"):
                    if path.is_file() and not path.is_symlink():
                        self.assertNotIn(str(self.seed.resolve()).encode(), path.read_bytes(), str(path))
                self.assertFalse(any(len(cmd) > 1 and cmd[1] == "build" for cmd, _, _ in self.calls))

    def test_seed_confines_links_before_opening_external_target(self):
        """Copied config and alternates links are refused before target reads."""
        original_open = Path.open
        external = self.base / "outside-secret"
        external.write_text("private sentinel")
        for name in ("checkouts/FentonPlatform/.git/config",
                     "checkouts/FentonPlatform/.git/objects/info/alternates",
                     "repositories/FentonPlatform-528d0be1/config"):
            with self.subTest(name=name), tempfile.TemporaryDirectory(dir=self.base) as out:
                self.folder = Path(out)
                self.seed_phase = True
                target = self.seed / name
                original = target.read_bytes()
                target.unlink()
                target.symlink_to(external)
                opened = []

                def checked_open(path, *args, **kwargs):
                    if path.resolve() == external.resolve():
                        opened.append(str(path))
                        raise AssertionError("external target opened")
                    return original_open(path, *args, **kwargs)

                try:
                    with patch.object(Path, "open", checked_open):
                        self.assertEqual(self.run_arm(), 1)
                    failure = json.loads((self.folder / "mac.failed/runs/failure.json").read_text())
                    self.assertEqual((failure["phase"], failure["completed"]), ("seed", 0))
                    self.assertNotIn(str(self.seed.resolve()), json.dumps(failure))
                    self.assertEqual(opened, [])
                finally:
                    target.unlink()
                    target.write_bytes(original)

    def test_precheck_refusals_do_not_lock_spawn_or_write(self):
        """Unsafe seed, folder and profile forms refuse before any mutation."""
        import shutil

        cases = ("missing-seed", "seed-in-root", "seed-in-folder", "folder-in-root",
                 "missing-entry", "two-mirrors", "extra-checkout", "missing-profile",
                 "profile-in-root", "profile-in-folder", "profile-symlink", "profile-writable",
                 "profile-unapproved", "reserved-output")
        for case in cases:
            with self.subTest(case=case), tempfile.TemporaryDirectory(dir=self.base) as temp:
                scope = Path(temp)
                folder = scope / "out"
                folder.mkdir()
                seed = scope / "seed"
                shutil.copytree(self.seed, seed)
                profile = self.profile
                if case == "missing-seed":
                    seed = None
                elif case == "seed-in-root":
                    seed = self.root / "private-seed"
                    shutil.copytree(self.seed, seed)
                elif case == "seed-in-folder":
                    seed = folder / "seed"
                    shutil.copytree(self.seed, seed)
                elif case == "folder-in-root":
                    folder = self.root / "private-output"
                    folder.mkdir()
                elif case == "missing-entry":
                    (seed / "workspace-state.json").unlink()
                elif case == "two-mirrors":
                    (seed / "repositories/FentonPlatform-second").mkdir()
                elif case == "extra-checkout":
                    (seed / "checkouts/Other").mkdir()
                elif case == "missing-profile":
                    profile = None
                elif case in {"profile-in-root", "profile-in-folder"}:
                    profile = (self.root if case == "profile-in-root" else folder) / "profile"
                    profile.write_bytes(self.profile.read_bytes())
                    profile.chmod(0o600)
                elif case == "profile-symlink":
                    profile = scope / "profile-link"
                    profile.symlink_to(self.profile)
                elif case == "profile-writable":
                    profile = scope / "profile"
                    profile.write_bytes(self.profile.read_bytes())
                    profile.chmod(0o666)
                elif case == "profile-unapproved":
                    profile = scope / "profile"
                    profile.write_text("unapproved")
                    profile.chmod(0o600)
                else:
                    (folder / "mac.json").write_text("reserved")
                before = parity._tree(self.base)
                self.events.clear()
                self.calls.clear()
                self.assertEqual(parity.run_arm(folder, self.arm, seed=seed,
                                                isolation_profile=profile, _os=self), 2)
                self.assertEqual(self.events, [])
                self.assertEqual(self.calls, [])
                self.assertEqual(parity._tree(self.base), before)
                if case == "seed-in-root":
                    shutil.rmtree(seed)
                elif case == "folder-in-root":
                    folder.rmdir()
                elif case == "profile-in-root":
                    profile.unlink()


class X11HygieneSyntheticTests(unittest.TestCase):
    """Exercise cleanup against a simulated monotonic clock and process table."""

    def setUp(self):
        from dataclasses import replace
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        arm, _ = X11OfflineTests.arm(self)
        self.arm = replace(arm, timeouts=replace(arm.timeouts, natural_exit=1, grace=1, poll=0.25))
        self.clock = 0.0
        self.calls = []
        self.mode = ""
        self.samples = 0
        self.proc = unittest.mock.Mock(pid=4100, returncode=None)

    def popen(self, *args, **kwargs):
        return self.proc

    def monotonic(self):
        return self.clock

    def sleep(self, seconds):
        self.clock += seconds
        if self.clock > 20:
            raise AssertionError("unbounded cleanup")

    def ps(self, timeout):
        import subprocess
        self.calls.append(("ps", timeout))
        self.samples += 1
        if self.mode == "ps-timeout":
            self.clock += timeout
            raise subprocess.TimeoutExpired("synthetic-ps", timeout)
        if self.mode == "interrupt" and self.samples == 1:
            raise KeyboardInterrupt
        if self.mode == "vanished":
            return ""
        root = "4100 100 4100 501 {} Sun Dec 20 12:00:00 2026 root\n".format(
            "S" if self.mode == "timeout" else "Z")
        child = "4101 4100 4100 501 S Sun Dec 20 12:00:01 2026 child\n"
        stranger = "4999 1 4999 501 S Sun Dec 20 12:00:01 2026 same uid private path\n"
        if self.mode in {"timeout", "interrupt"}:
            return root + child + stranger
        if self.mode == "term-grace":
            term_time = next((call[2] for call in self.calls if call[0] == "term-time"), None)
            escaped = "4102 4100 4200 501 S Sun Dec 20 12:00:02 2026 escaped\n"
            if term_time is None:
                return root + child + escaped + stranger
            elapsed = self.clock - term_time
            return root + (child if elapsed < 0.25 else "") + (escaped if elapsed < 0.5 else "") + stranger
        if self.mode == "group-exits" and self.clock < 0.5:
            return root + child + stranger
        return root + stranger

    def killpg(self, pid, sig):
        import signal
        self.calls.append(("killpg", pid, sig))
        if sig == signal.SIGTERM:
            self.calls.append(("term-time", pid, self.clock))

    def reap(self, proc, timeout):
        import subprocess
        self.calls.append(("reap", timeout))
        if self.mode == "reap-timeout":
            self.clock += timeout
            raise subprocess.TimeoutExpired("synthetic-wait", timeout)
        proc.returncode = 0
        return 0

    def execute(self, timeout=1):
        with tempfile.TemporaryFile(dir=self.root) as sink:
            return parity.mac_exec([parity.SWIFT, "--version"], env={}, sink=sink, timeout=timeout,
                                   arm=self.arm, phase="compile", _os=self)

    def test_terra_group_exit_waits_without_signals(self):
        self.mode = "group-exits"
        result = self.execute()
        self.assertEqual(result.hygiene, parity._hygiene())
        self.assertGreaterEqual(self.clock, 0.5)
        self.assertFalse(any(c[0] == "killpg" for c in self.calls))
        self.assertEqual(self.proc.returncode, 0)

    def test_terra_timeout_and_interrupt_signal_before_reap(self):
        import signal
        for mode in ("timeout", "interrupt"):
            with self.subTest(mode=mode):
                self.mode, self.clock, self.samples, self.calls = mode, 0.0, 0, []
                error = KeyboardInterrupt if mode == "interrupt" else parity.ArmInfrastructureError
                with self.assertRaises(error):
                    self.execute()
                actions = [c for c in self.calls if c[0] in {"killpg", "reap"}]
                self.assertEqual(actions[:2], [("killpg", 4100, signal.SIGTERM),
                                               ("killpg", 4100, signal.SIGKILL)])
                self.assertEqual(actions[-1][0], "reap")
                self.assertFalse(any(c[0] == "killpg" for c in actions[actions.index(actions[-1]) + 1:]))
                self.assertLessEqual(self.clock, 1 + self.arm.timeouts.natural_exit
                                     + 3 * self.arm.timeouts.grace + 10)

    def test_terra_reap_and_ps_timeout_are_bounded(self):
        for mode in ("reap-timeout", "ps-timeout"):
            with self.subTest(mode=mode):
                self.mode, self.clock, self.samples, self.calls = mode, 0.0, 0, []
                with self.assertRaises(parity.ArmInfrastructureError) as failure:
                    self.execute()
                if mode == "reap-timeout":
                    self.assertTrue(failure.exception.hygiene["reap_timeout"])
                reaped = next(i for i, call in enumerate(self.calls) if call[0] == "reap")
                self.assertFalse(any(c[0] == "killpg" for c in self.calls[reaped + 1:]))
                self.assertTrue(all(0 < c[1] <= 10 for c in self.calls if c[0] == "ps"))
                self.assertLessEqual(self.clock, 1 + self.arm.timeouts.natural_exit
                                     + 3 * self.arm.timeouts.grace + 10)

    def test_terra_root_vanish_and_escape_during_term_grace(self):
        import signal
        self.mode = "vanished"
        with self.assertRaises(parity.ArmInfrastructureError):
            self.execute()
        self.assertFalse(any(c[0] == "killpg" for c in self.calls))
        self.mode, self.clock, self.samples, self.calls = "term-grace", 0.0, 0, []
        with self.assertRaises(parity.ArmInfrastructureError) as failure:
            self.execute()
        self.assertEqual(failure.exception.hygiene["escaped"], [])
        self.assertEqual([c for c in self.calls if c[0] == "killpg"],
                         [("killpg", 4100, signal.SIGTERM)])
        self.assertGreaterEqual(self.clock, 1.5)
