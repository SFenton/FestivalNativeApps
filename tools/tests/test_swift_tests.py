"""Tests for tools/swift_tests.py."""

import unittest

from tools import swift_tests

START = "◇ Test run started.\n"
PASS = "✔ Test run with 6 tests in 1 suite passed after 0.1 seconds.\n"
FAIL = "✘ Test run with 1 test in 0 suites failed after 0.1 seconds with 1 issue.\n"


class SwiftTestsTests(unittest.TestCase):
    """A bundle that ends early must not read as success."""

    def test_every_bundle_finished(self):
        self.assertIsNone(swift_tests.problem([START, PASS, START, FAIL]))

    def test_a_bundle_without_a_summary_is_incomplete(self):
        self.assertIn("1 of 2", swift_tests.problem([START, PASS, START]))

    def test_no_bundle_is_incomplete(self):
        self.assertIn("no test bundle", swift_tests.problem([]))

    def test_the_width_is_capped_and_options_pass_through(self):
        command = swift_tests.command(["--enable-code-coverage"])
        self.assertIn("--experimental-maximum-parallelization-width", command)
        self.assertEqual(command[-1], "--enable-code-coverage")
