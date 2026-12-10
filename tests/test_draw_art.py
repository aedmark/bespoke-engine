"""The demos' drawn art stays equal to the code that paints it, and rebuilds its packages (D-232)."""

import importlib.util
import re
import struct
import unittest
import zlib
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
                self.assertTrue(draw_art.pngs_match(path.read_bytes(), draw_art.encode(painter())), f"{rel} differs from its painter; run `python3 tools/draw_art.py`")

    def test_pngs_match_ignores_zlib_stream_differences(self):
        ref = (ROOT / "scenarios/scripts/art/night_watch/gatehouse.png").read_bytes()
        meta, raw = draw_art._png_chunks(ref)
        reencoded = bytearray(b"\x89PNG\r\n\x1a\n")
        for tag, body in meta:
            if tag == b"IEND":
                idat = zlib.compress(raw, 1)
                reencoded += struct.pack(">I", len(idat)) + b"IDAT" + idat + struct.pack(">I", zlib.crc32(b"IDAT" + idat) & 0xFFFFFFFF)
            reencoded += struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF)
        alt = bytes(reencoded)
        self.assertNotEqual(alt, ref)
        self.assertTrue(draw_art.pngs_match(alt, ref))
        bad_raw = bytearray(b"\x89PNG\r\n\x1a\n")
        for tag, body in meta:
            if tag == b"IEND":
                idat = zlib.compress(raw[:-1] + bytes([raw[-1] ^ 1]), 9)
                bad_raw += struct.pack(">I", len(idat)) + b"IDAT" + idat + struct.pack(">I", zlib.crc32(b"IDAT" + idat) & 0xFFFFFFFF)
            bad_raw += struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF)
        self.assertFalse(draw_art.pngs_match(bytes(bad_raw), ref))

    def test_painters_are_deterministic(self):
        for rel, painter in draw_art.ART.items():
            with self.subTest(image=rel):
                self.assertEqual(draw_art.encode(painter()), draw_art.encode(painter()))

    def test_every_image_reaches_its_demo(self):
        # Packages and bundled examples both need to pick up repainted art. The two CLI-only
        # scenarios read their images directly from the repository when they compile.
        build = (ROOT / "build.zig").read_text(encoding="utf-8")
        examples_spec = importlib.util.spec_from_file_location("build_examples", ROOT / "tools" / "build_examples.py")
        examples = importlib.util.module_from_spec(examples_spec)
        assert examples_spec.loader is not None
        examples_spec.loader.exec_module(examples)
        studio_bundled = {
            f"{ex['root']}/{path}"
            for ex in examples.manifest()
            for path, _ in examples.example_files(ex)
        }
        scripts = Path("scenarios/scripts")
        cli_only = ("night_watch", "guard_patrol")
        cli_art = {
            (scripts / image).as_posix()
            for scenario in cli_only
            for image in re.findall(
                r'^image [^\n]+? from "([^"\n]+)"',
                (ROOT / scripts / f"{scenario}.bespoke").read_text(encoding="utf-8"),
                re.MULTILINE,
            )
        }
        cli_art_dirs = tuple(f"{scripts.as_posix()}/art/{scenario}/" for scenario in cli_only)
        for rel in draw_art.ART:
            with self.subTest(image=rel):
                if rel.startswith("proofs/") or rel.startswith("scenarios/scripts/art/tavern_heist/"):
                    self.assertIn(f'"{rel}"', build)
                elif rel.startswith(cli_art_dirs):
                    self.assertIn(rel, cli_art)
                else:
                    self.assertIn(rel, studio_bundled)

    def test_a_backdrop_is_one_art_frame(self):
        for rel, painter in draw_art.ART.items():
            canvas = painter()
            # A layer image (D-279) is a full frame too, but only its meaning colours are painted;
            # the rest stays transparent so the backdrop shows through. Its name ends in
            # `_layers.png`, or `-layers.png` in a folder that names files with hyphens.
            if canvas.w == draw_art.W and canvas.h == draw_art.H and not rel.endswith(("_layers.png", "-layers.png")):
                with self.subTest(image=rel):
                    self.assertTrue(all(c is not None for row in canvas.rows() for c in row), "a backdrop is opaque")


if __name__ == "__main__":
    unittest.main()
