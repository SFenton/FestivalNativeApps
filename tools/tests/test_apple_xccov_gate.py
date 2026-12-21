"""Check the scoped iOS coverage gate joins only real executable source lines."""

import io
import json
import time
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from tools.apple_xccov_gate import (
    TARGET_SOURCES, collect_result, device_identity, entirely_macos_guarded, line_hits, main,
    union_lines, validate_result_devices,
)


class XcodeCoverageTests(unittest.TestCase):
    """Reject misleading target percentages and incomplete source lists."""

    def test_union_accepts_exact_ninety_percent(self):
        """A device pair covers nine of ten lines even when neither does alone."""
        iphone = {"UI.swift": {line: line <= 5 for line in range(1, 11)}}
        ipad = {"UI.swift": {line: 6 <= line <= 9 for line in range(1, 11)}}
        self.assertEqual(union_lines([iphone, ipad]), (9, 10))

    def test_changed_source_and_executable_lines_fail(self):
        """Cross-build drift cannot produce a false pass."""
        with self.assertRaisesRegex(ValueError, "different production source"):
            union_lines([{"A.swift": {1: True}}, {"B.swift": {1: True}}])
        with self.assertRaisesRegex(ValueError, "executable lines differ"):
            union_lines([{"A.swift": {1: True}}, {"A.swift": {2: True}}])

    def test_archive_must_agree_with_xcode_report(self):
        """Compiler specialization totals may exceed unique lines, never trail them."""
        source = Path("/fixture/UI.swift")
        archive = {str(source): [
            {"line": 1, "isExecutable": True, "executionCount": 2},
            {"line": 2, "isExecutable": True, "executionCount": 0},
        ]}
        self.assertEqual(line_hits(archive, source, covered=1, executable=2), {
            1: True, 2: False,
        })
        self.assertEqual(line_hits(archive, source, covered=2, executable=3), {
            1: True, 2: False,
        })
        with self.assertRaisesRegex(ValueError, "exceed"):
            line_hits(archive, source, covered=0, executable=1)

    def test_scoped_results_require_distinct_paths_and_consistent_devices(self):
        """Phone shards cannot stand in for a phone/tablet pair or change device IDs."""
        first = Path("/fixture/iphone.xcresult")
        second = Path("/fixture/ipad.xcresult")
        third = Path("/fixture/iphone-shard-2.xcresult")
        with self.assertRaisesRegex(ValueError, "at least 2 distinct"):
            validate_result_devices([first], [("iPhone", "phone")], "paired")
        with self.assertRaisesRegex(ValueError, "distinct Xcode"):
            validate_result_devices(
                [first, first], [("iPhone", "phone"), ("iPad", "tablet")], "paired"
            )
        with self.assertRaisesRegex(ValueError, "iPhone and iPad"):
            validate_result_devices(
                [first, second], [("iPhone", "one"), ("iPhone", "one")], "paired"
            )
        with self.assertRaisesRegex(ValueError, "distinct iPhone"):
            validate_result_devices(
                [first, second], [("iPhone", "same"), ("iPad", "same")], "paired"
            )
        with self.assertRaisesRegex(ValueError, "same simulator"):
            validate_result_devices(
                [first, third], [("iPhone", "phone"), ("iPhone", "other")], "iphone"
            )
        with self.assertRaisesRegex(ValueError, "requires only iPhone"):
            validate_result_devices([second], [("iPad", "tablet")], "iphone")
        validate_result_devices([first], [("iPhone", "phone")], "iphone")
        validate_result_devices(
            [first, third], [("iPhone", "phone"), ("iPhone", "phone")], "iphone"
        )
        validate_result_devices(
            [first, second, third],
            [("iPhone", "phone"), ("iPad", "tablet"), ("iPhone", "phone")],
            "paired",
        )

    def test_iphone_shards_union_exact_ninety_without_certifying_pair(self):
        """The explicit phone scope joins disjoint hits while retaining the 90% bar."""
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "contracts").mkdir()
            (root / "contracts/coverage-rules.json").write_text(
                json.dumps({"thresholds": {"ux": 90}}), encoding="utf-8"
            )
            (root / "UI.swift").write_text("test", encoding="utf-8")
            first, second = root / "first.xcresult", root / "second.xcresult"
            start = time.time() + 10
            first_hits = {"UI.swift": {line: line <= 5 for line in range(1, 11)}}
            second_hits = {"UI.swift": {line: 6 <= line <= 9 for line in range(1, 11)}}
            with (
                patch("tools.apple_xccov_gate.collect_result", side_effect=[
                    (first_hits, start, ("iPhone", "phone")),
                    (second_hits, start, ("iPhone", "phone")),
                ]),
                patch("sys.stdout", new_callable=io.StringIO) as output,
            ):
                self.assertEqual(main([
                    "--root", str(root), "--scope", "iphone",
                    "--result", str(first), "--result", str(second),
                ]), 0)
                self.assertIn("ios.iphone.ui-and-app-ux: 9/10 lines = 90.00%", output.getvalue())
            with (
                patch(
                    "tools.apple_xccov_gate.collect_result",
                    return_value=(first_hits, start, ("iPhone", "phone")),
                ),
                patch("sys.stderr", new_callable=io.StringIO) as errors,
                patch("sys.stdout", new_callable=io.StringIO),
            ):
                self.assertEqual(main([
                    "--root", str(root), "--scope", "iphone", "--result", str(first),
                ]), 1)
                self.assertIn("below 90%", errors.getvalue())

    def test_target_source_patterns_reach_nested_feature_files(self):
        """FestivalUI/app globs must not stop at their target's top-level files.

        Regression: the real product nests every `FestivalUI` file under
        `Features/**`, `App/**`, `Common/**`, `Design/**` or `Background/**`,
        so a non-recursive `FestivalUI/*.swift` pattern matched zero files.
        """
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            nested = root / "apple/Sources/FestivalUI/Features/Deep/NewControl.swift"
            nested.parent.mkdir(parents=True)
            nested.write_text("production code\n", encoding="utf-8")
            top = root / "apple/Apps/iOS/AppDelegate.swift"
            top.parent.mkdir(parents=True)
            top.write_text("production code\n", encoding="utf-8")
            self.assertEqual(
                {p.resolve() for p in root.glob(TARGET_SOURCES["FestivalUI"])},
                {nested.resolve()},
            )
            self.assertEqual(
                {p.resolve() for p in root.glob(TARGET_SOURCES["FestivalMobile.app"])},
                {top.resolve()},
            )

    def test_rejects_missing_identity_and_coverage_target(self):
        """A passing but incomplete Xcode report cannot count as UX evidence."""
        summary = {
            "result": "Passed", "passedTests": 1, "startTime": 1,
            "devicesAndConfigurations": [{
                "device": {
                    "platform": "iOS Simulator", "modelName": "iPad Pro 11-inch",
                    "deviceId": "ipad-1",
                },
            }],
        }
        self.assertEqual(device_identity(summary), ("iPad", "ipad-1"))
        with self.assertRaisesRegex(ValueError, "exactly one device"):
            device_identity(dict(summary, devicesAndConfigurations=[]))
        with TemporaryDirectory() as temporary:
            result = Path(temporary) / "result.xcresult"
            result.mkdir()
            with patch("tools.apple_xccov_gate.xcode_json", side_effect=[
                summary, {"targets": [{"name": "FestivalMobile.app", "files": []}]},
            ]):
                with self.assertRaisesRegex(ValueError, "missing FestivalUI coverage"):
                    collect_result(result, Path(temporary))

    def test_require_active_ui_files_without_mac_only_sources(self):
        """Mac-only files may be omitted, but iOS must include the promoted renderer."""
        summary = {
            "result": "Passed", "passedTests": 1, "startTime": 1,
            "devicesAndConfigurations": [{
                "device": {
                    "platform": "iOS Simulator", "modelName": "iPhone 18 Pro", "deviceId": "phone",
                },
            }],
        }
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            result = root / "result.xcresult"
            result.mkdir()
            ui = root / "apple/Sources/FestivalUI/UIKit/NewView.swift"
            mac = root / "apple/Sources/FestivalUI/Mac/MacAppModel.swift"
            app = root / "apple/Apps/iOS/App.swift"
            for path in (ui, mac, app):
                path.parent.mkdir(parents=True)
                path.touch()
            mac.write_text("#if os(macOS)\nlet a = 1\n#endif\n", encoding="utf-8")
            target = {"name": "FestivalUI", "files": []}
            report = {"targets": [target, {"name": "FestivalMobile.app", "files": [
                {"path": str(app), "coveredLines": 0, "executableLines": 0}
            ]}]}
            with patch("tools.apple_xccov_gate.xcode_json", side_effect=[summary, report]):
                with self.assertRaisesRegex(ValueError, "source mismatch.*UIKit/NewView.swift"):
                    collect_result(result, root)
            target["files"].append({"path": str(ui), "coveredLines": 0, "executableLines": 0})
            with patch("tools.apple_xccov_gate.xcode_json", side_effect=[
                summary, report, {str(ui.resolve()): []}, {str(app.resolve()): []},
            ]):
                self.assertEqual(
                    collect_result(result, root),
                    ({
                        ui.relative_to(root).as_posix(): {},
                        app.relative_to(root).as_posix(): {},
                    }, 1, ("iPhone", "phone")),
                )

    def test_only_entirely_guarded_appkit_files_may_be_absent_on_ios(self):
        """New native Mac files are optional only when there is no iOS branch."""
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            native = root / "apple/Sources/FestivalUI/Mac/AppKit/Features/Songs/AKSongs.swift"
            shared = root / "apple/Sources/FestivalUI/Mac/Legacy.swift"
            active = root / "apple/Sources/FestivalUI/UIKit/Active.swift"
            for path in (native, shared, active):
                path.parent.mkdir(parents=True, exist_ok=True)
            native.write_text('#if os(macOS)\nimport AppKit\n#if DEBUG\nlet a = 1\n#else\nlet a = 2\n#endif\n#endif\n', encoding="utf-8")
            self.assertTrue(entirely_macos_guarded(native))
            for text in (
                'import AppKit\n#if os(macOS)\nlet a = 1\n#endif',
                '#if os(macOS)\nlet a = 1\n#endif\nlet b = 2',
                '#if os(macOS)\nlet a = 1\n#else\nlet a = 2\n#endif',
                '#if os(macOS)\n#if DEBUG\nlet a = 1\n#endif',
                '#if os(iOS) || os(macOS)\nlet a = 1\n#endif',
                '#if os(macOS)\nlet a = 1\n#endif\n/* open',
            ):
                native.write_text(text, encoding="utf-8")
                self.assertFalse(entirely_macos_guarded(native), text)
            native.write_text('/* outer /* nested */ */\n#if os(macOS)\nlet a = #"""\n#endif\n"""#\n#endif\n// end', encoding="utf-8")
            self.assertTrue(entirely_macos_guarded(native))
            for path in (shared, active):
                path.write_text('#if os(macOS)\nlet a = 1\n#endif', encoding="utf-8")
                self.assertFalse(entirely_macos_guarded(path))
            probe = root / "apple/Sources/FestivalUI/Mac/AppKit/Perf/AKMacPerf.swift"
            probe.parent.mkdir(parents=True)
            probe.write_text("#if os(macOS) && FST_PERF_MAC_DRIVER\nlet a = 1\n#endif\n")
            self.assertTrue(entirely_macos_guarded(probe))
            probe.write_text("#if os(macOS) && FST_PERF_MAC_DRIVER\n#else\nlet a = 2\n#endif\n")
            self.assertFalse(entirely_macos_guarded(probe))
            probe.unlink()
            for name in ("MacAppModel.swift", "MacDebugHooks.swift"):
                path = root / "apple/Sources/FestivalUI/Mac" / name
                path.write_text('#if os(macOS)\nlet a = 1\n#endif', encoding="utf-8")
                self.assertTrue(entirely_macos_guarded(path), name)
                path.write_text('#if os(macOS)\nlet a = 1\n#endif\nlet iOS = 2', encoding="utf-8")
                self.assertFalse(entirely_macos_guarded(path), name)
            native.unlink()
            native.write_text('#if os(macOS)\nimport AppKit\n#endif', encoding="utf-8")
            result = root / "result.xcresult"
            result.mkdir()
            app = root / "apple/Apps/iOS/App.swift"
            app.parent.mkdir(parents=True)
            app.touch()
            summary = {"result": "Passed", "passedTests": 1, "startTime": 1,
                       "devicesAndConfigurations": [{"device": {
                           "platform": "iOS Simulator", "modelName": "iPhone 18", "deviceId": "phone"}}]}
            targets = {"targets": [
                {"name": "FestivalUI", "files": []},
                {"name": "FestivalMobile.app", "files": [
                    {"path": str(app), "coveredLines": 0, "executableLines": 0}]},
            ]}
            with patch("tools.apple_xccov_gate.xcode_json", side_effect=[summary, targets]):
                with self.assertRaisesRegex(ValueError, "source mismatch.*UIKit/Active.swift"):
                    collect_result(result, root)
            native.write_text('#if os(macOS)\nimport AppKit\n#endif\nlet ios = 1', encoding="utf-8")
            targets["targets"][0]["files"] = [
                {"path": str(active), "coveredLines": 0, "executableLines": 0},
                {"path": str(shared), "coveredLines": 0, "executableLines": 0},
            ]
            with patch("tools.apple_xccov_gate.xcode_json", side_effect=[
                summary, targets, {str(active): []}, {str(shared): []},
            ]):
                with self.assertRaisesRegex(ValueError, "source mismatch.*AKSongs.swift"):
                    collect_result(result, root)


if __name__ == "__main__":
    unittest.main()
