"""Tests for non-vacuous CI selection of native Swift evidence."""

import tempfile
import unittest
from pathlib import Path

from tools import swift_test_selection as selection


class SwiftTestSelectionTests(unittest.TestCase):
    def test_suite_must_exist_and_declare_tests(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with self.assertRaisesRegex(ValueError, "missing Swift suite"):
                selection.suite_source(root, "AKNativeEvidenceTests")
            path = root / "apple/Tests/FestivalUITests/AKNativeEvidenceTests.swift"
            path.parent.mkdir(parents=True)
            path.write_text("struct AKNativeEvidenceTests {}\n")
            with self.assertRaisesRegex(ValueError, "declares no @Test"):
                selection.suite_source(root, "AKNativeEvidenceTests")
            path.write_text("struct AKNativeEvidenceTests { @Test func native() {} }\n")
            self.assertEqual(selection.suite_source(root, "AKNativeEvidenceTests"), path)
            self.assertEqual(selection.suite_filter(root, "AKNativeEvidenceTests"), "AKNativeEvidenceTests")
            path.write_text("@MainActor\n@Test func akNativeFirst() {}\n"
                            "@Test(.serialized, arguments: [1])\nfunc akNativeSecond() {}\n")
            self.assertEqual(selection.suite_filter(root, "AKNativeEvidenceTests"), "akNativeFirst|akNativeSecond")

    def test_success_requires_a_positive_test_summary(self):
        self.assertIsNone(selection.selection_error("Test run with 4 tests in 1 suite passed after 0.2 seconds."))
        self.assertIsNone(selection.selection_error("Executed 2 tests, with 0 failures (0 unexpected) in 0.2 seconds"))
        self.assertIsNone(selection.selection_error("Executed 2 tests, with 0 failures, 0 skipped in 0.2 seconds"))
        for text in ("", "warning: No matching test cases were run",
                     "Test run with 0 tests in 0 suites passed after 0.0 seconds.",
                     "Executed 0 tests, with 0 failures (0 unexpected) in 0.0 seconds"):
            with self.subTest(text=text):
                self.assertIsNotNone(selection.selection_error(text))

    def test_empty_auxiliary_xctest_runner_does_not_mask_swift_testing(self):
        empty = "Executed 0 tests, with 0 failures (0 unexpected) in 0.0 seconds\n"
        completed = "Test run with 4 tests in 1 suite passed after 0.2 seconds."
        self.assertIsNone(selection.selection_error(empty + completed))
        self.assertIsNotNone(selection.selection_error(empty + "Test run with 0 tests in 0 suites passed."))
        self.assertIsNotNone(selection.selection_error("Executed 1 test, with 1 failure\n" + completed))

    def test_failed_or_skipped_evidence_is_not_success(self):
        for text in ("Test run with 4 tests in 1 suite failed after 0.2 seconds.",
                     "Executed 2 tests, with 1 failure (1 unexpected) in 0.2 seconds",
                     "✔ Test native() skipped after 0.2 seconds.",
                     "Test run with 4 tests in 1 suite passed after 0.2 seconds, 1 skipped."):
            with self.subTest(text=text):
                self.assertIsNotNone(selection.selection_error(text))

    def test_truncated_appkit_target_cannot_hide_behind_another_passing_target(self):
        log = ("◇ Test run started.\n◇ Test search() started.\n"
               "◇ Test run started.\n✔ Test run with 4 tests in 1 suite passed after 0.2 seconds.")
        self.assertIn("before completing", selection.selection_error(log))


if __name__ == "__main__":
    unittest.main()
