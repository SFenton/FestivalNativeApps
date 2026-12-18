"""``FstUia``'s ``assertmarquee:<sel>|moving|…`` verdict on saved captures (issue #718).

A lockstep song header's shorter line (song-header R2) scrolls the longer line's distance, so its column stays blank
for seconds of each 8 s cycle: on the hosted runner three captures 1.2 s apart all landed in that gap and the Song
Details artist "did not scroll". The ``moving`` check now keeps capturing for a whole cycle until the line moves. The
crops in ``fixtures/marquee-artist-*`` come from a local 300% run of ``song-header-title``'s Song Details artist
(synthetic fixture text, no artwork).

Run: ``python -m unittest discover -s tools/windows/tests`` from the repo root. Builds ``FstUia`` once (``dotnet``).
"""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from tools.windows import uiwin as u

_FIXTURES = Path(__file__).resolve().parent / "fixtures"
_BLANK = "marquee-artist-blank-300.png"


@unittest.skipUnless(sys.platform == "win32" and shutil.which("dotnet"), "FstUia needs Windows and dotnet")
class MarqueeMotionTests(unittest.TestCase):
    """Replays the moving-marquee sampler through the offline ``marqueereplay`` command."""

    exe: Path

    @classmethod
    def setUpClass(cls):
        cls.exe = u.driver_exe()

    def replay(self, *images: str) -> dict:
        with tempfile.TemporaryDirectory() as tmp:
            req, resp = Path(tmp) / "req.json", Path(tmp) / "resp.json"
            req.write_text(json.dumps({"command": "marqueereplay", "images": [str(_FIXTURES / i) for i in images]}),
                           encoding="utf-8")
            subprocess.run([str(self.exe), "--request", str(req), "--response", str(resp)], timeout=60, check=False)
            data = json.loads(resp.read_text(encoding="utf-8"))
        self.assertTrue(data["ok"], data.get("error"))
        return data["result"]

    def test_blank_gap_longer_than_three_captures_still_scrolls(self):
        result = self.replay(_BLANK, _BLANK, _BLANK, "marquee-artist-entering-300.png", "marquee-artist-scrolling-a-300.png")
        self.assertTrue(result["moving"], result)
        self.assertEqual(result["frames"], 4)

    def test_scrolling_line_stops_after_three_captures(self):
        result = self.replay("marquee-artist-scrolling-a-300.png", _BLANK, "marquee-artist-scrolling-b-300.png",
                             "marquee-artist-entering-300.png")
        self.assertTrue(result["moving"], result)
        self.assertEqual(result["frames"], 3)

    def test_line_that_never_moves_fails_after_a_whole_cycle(self):
        result = self.replay(*["marquee-artist-scrolling-a-300.png"] * 10)
        self.assertFalse(result["moving"], result)
        self.assertEqual(result["changed"], 0)
        self.assertEqual(result["frames"], 8)


if __name__ == "__main__":
    unittest.main()
