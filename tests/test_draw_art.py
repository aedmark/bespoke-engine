"""The demos' drawn art stays equal to the code that paints it, and rebuilds its packages (D-232)."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("draw_art", ROOT / "tools" / "draw_art.py")
draw_art = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(draw_art)


class DrawArtTests(unittest.TestCase):
    def test_every_committed_image_matches_its_painter(self):
        for rel, painter in draw_art.ART.items():
            with self.subTest(image=rel):
                path = ROOT / rel
                self.assertTrue(path.exists(), f"{rel} is missing; run `python3 tools/draw_art.py`")
                self.assertEqual(path.read_bytes(), draw_art.encode(painter()), f"{rel} differs from its painter; run `python3 tools/draw_art.py`")

    def test_painters_are_deterministic(self):
        for rel, painter in draw_art.ART.items():
            with self.subTest(image=rel):
                self.assertEqual(draw_art.encode(painter()), draw_art.encode(painter()))

    def test_every_image_is_an_input_of_its_package(self):
        # A painted image the build does not list would leave a stale package after a redraw.
        build = (ROOT / "build.zig").read_text(encoding="utf-8")
        for rel in draw_art.ART:
            with self.subTest(image=rel):
                self.assertIn(f'"{rel}"', build)

    def test_a_backdrop_is_one_art_frame(self):
        for rel, painter in draw_art.ART.items():
            canvas = painter()
            if canvas.w == draw_art.W and canvas.h == draw_art.H:
                with self.subTest(image=rel):
                    self.assertTrue(all(c is not None for row in canvas.rows() for c in row), "a backdrop is opaque")


if __name__ == "__main__":
    unittest.main()
