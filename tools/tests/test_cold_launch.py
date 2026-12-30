"""Pure helpers of ``tools/cold_launch.py``."""
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import cold_launch  # noqa: E402


class ColdLaunchTests(unittest.TestCase):
    """Timeline parsing, summaries and scenario environments."""

    def test_parse_skips_partial_lines(self):
        self.assertEqual(cold_launch.parse_timeline("1.5\ta\n20.0\tb c\n3"), [(1.5, "a"), (20.0, "b c")])

    def test_summary_uses_first_occurrence_and_orders_by_median(self):
        table = cold_launch.summarize([[(10, "a"), (30, "b"), (90, "a")], [(20, "a"), (50, "b")], [(60, "a")]])
        self.assertEqual(list(table), ["a", "b"])
        self.assertEqual(table["a"], {"n": 3, "median": 20, "min": 10, "max": 60})
        self.assertEqual(table["b"]["n"], 2)

    def test_scenarios(self):
        self.assertEqual(cold_launch.scenario_env("statistics"), {"FST_DEBUG_TAB": "statistics"})
        self.assertEqual(cold_launch.scenario_env("compete@200"),
                         {"FST_DEBUG_TAB": "songs", "FST_DEBUG_LAUNCH_SWITCH": "compete@200"})

    def test_settled_needs_page_and_sync(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "t.tsv"
            self.assertFalse(cold_launch.settled(path))
            path.write_text("1\tfront.content X\n2\treveal X\n")
            self.assertFalse(cold_launch.settled(path))
            path.write_text("1\tfront.content X\n2\treveal X\n3\tsongs.sync.settled\n")
            self.assertTrue(cold_launch.settled(path))
            path.write_text("1\tswitch compete\n2\treveal UKSongsViewController\n3\tsongs.sync.settled\n4\tfront.content Y\n")
            self.assertFalse(cold_launch.settled(path))


if __name__ == "__main__":
    unittest.main()
