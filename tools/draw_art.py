#!/usr/bin/env python3
"""Pixel art the demo scripts draw with, painted from code (D-232).

    python3 tools/draw_art.py            # write every image below
    python3 tools/draw_art.py --check    # fail when a committed PNG differs from its painter

Each painter returns rows of RGB tuples at art resolution: 320x180 for a backdrop, a sheet of
equal frames for a sprite. The PNGs are committed beside the script that names them, so a
compile reads them without Python, and `--check` keeps them equal to the code that paints them.
Painters are deterministic: any texture comes from a seeded `random.Random`.
"""
from __future__ import annotations

import argparse
import random
import struct
import sys
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_examples import png  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
W, H = 320, 180

RGB = tuple[int, int, int]
CLEAR: RGB | None = None


class Canvas:
    """A grid of colours; None is transparent (sprites only)."""

    def __init__(self, w: int, h: int, fill: RGB | None):
        self.w, self.h = w, h
        self.px: list[list[RGB | None]] = [[fill] * w for _ in range(h)]

    def put(self, x: int, y: int, c: RGB | None) -> None:
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y][x] = c

    def get(self, x: int, y: int) -> RGB | None:
        return self.px[y][x] if 0 <= x < self.w and 0 <= y < self.h else None

    def rect(self, x: int, y: int, w: int, h: int, c: RGB | None) -> None:
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                self.put(xx, yy, c)

    def hline(self, x0: int, x1: int, y: int, c: RGB) -> None:
        for x in range(min(x0, x1), max(x0, x1) + 1):
            self.put(x, y, c)

    def vline(self, x: int, y0: int, y1: int, c: RGB) -> None:
        for y in range(min(y0, y1), max(y0, y1) + 1):
            self.put(x, y, c)

    def line(self, x0: int, y0: int, x1: int, y1: int, c: RGB) -> None:
        dx, dy = abs(x1 - x0), -abs(y1 - y0)
        sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
        err = dx + dy
        while True:
            self.put(x0, y0, c)
            if x0 == x1 and y0 == y1:
                return
            e2 = 2 * err
            if e2 >= dy:
                err += dy
                x0 += sx
            if e2 <= dx:
                err += dx
                y0 += sy

    def ellipse(self, cx: int, cy: int, rx: int, ry: int, c: RGB) -> None:
        for y in range(cy - ry, cy + ry + 1):
            for x in range(cx - rx, cx + rx + 1):
                if ((x - cx) / max(rx, 0.5)) ** 2 + ((y - cy) / max(ry, 0.5)) ** 2 <= 1.0:
                    self.put(x, y, c)

    def dither_band(self, y0: int, y1: int, top: RGB, bottom: RGB) -> None:
        """Rows y0..y1-1 shade from `top` to `bottom` through a 2x2 checker in the middle third."""
        n = y1 - y0
        for i, y in enumerate(range(y0, y1)):
            for x in range(self.w):
                t = i / max(n - 1, 1)
                if t < 1 / 3:
                    c = top
                elif t > 2 / 3:
                    c = bottom
                else:
                    c = top if (x + y) % 2 else bottom
                self.put(x, y, c)

    def rows(self) -> list[list[RGB | None]]:
        return self.px


# A 5x7 capital font, enough for signs. Each glyph is seven rows of five bits.
FONT = {
    "A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
    "H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
    "I": ["11111", "00100", "00100", "00100", "00100", "00100", "11111"],
    "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
    "V": ["10001", "10001", "10001", "10001", "10001", "01010", "00100"],
    " ": ["00000"] * 7,
}


def text(cv: Canvas, x: int, y: int, words: str, c: RGB, shadow: RGB | None = None) -> int:
    """Draws `words` with its top-left at x, y; returns the width drawn."""
    for i, ch in enumerate(words):
        glyph = FONT[ch]
        for gy, row in enumerate(glyph):
            for gx, bit in enumerate(row):
                if bit == "1":
                    if shadow is not None:
                        cv.put(x + i * 6 + gx + 1, y + gy + 1, shadow)
                    cv.put(x + i * 6 + gx, y + gy, c)
    return len(words) * 6 - 1


def to_rgba(cv: Canvas) -> bytes:
    out = bytearray()
    for row in cv.rows():
        for c in row:
            out += bytes((*c, 255)) if c is not None else bytes((0, 0, 0, 0))
    return bytes(out)


# =============================================================================
# The Pip-Spitting Green (P50-06): a harvest-fair lawn by the harbour. Tamsin toes the chalk
# line on the left, the pegs run right toward the harbour wall, and the fairgoers crowd by the
# tents. Marks and the pegs sit where the script's room block puts them.
# =============================================================================

SKY = [(74, 128, 190), (98, 152, 204), (126, 176, 214), (156, 198, 224), (186, 216, 232)]
CLOUD, CLOUD_SHADE = (242, 245, 248), (206, 218, 230)
HILL_FAR, HILL_NEAR = (104, 146, 128), (80, 126, 88)
SEA, SEA_LIGHT, SEA_DEEP = (52, 112, 162), (128, 186, 222), (40, 90, 138)
STONE, STONE_DARK, STONE_TOP, MORTAR = (152, 148, 140), (126, 122, 116), (182, 178, 168), (92, 88, 84)
IRON = (52, 56, 62)
GRASS, GRASS_ALT, GRASS_DEEP = (88, 152, 64), (98, 164, 72), (76, 136, 56)
TUFT_DARK, TUFT_LIGHT = (62, 116, 46), (132, 188, 86)
WORN = (122, 146, 74)
SOIL = (30, 46, 32)
TENT_RED, TENT_BLUE, CANVAS, DOORWAY = (196, 58, 52), (58, 96, 168), (240, 226, 196), (64, 42, 38)
HAY, HAY_DARK = (216, 180, 90), (170, 132, 58)
POLE, POLE_LIGHT = (112, 78, 48), (150, 110, 70)
CLOTH, CLOTH_EDGE, INK = (244, 232, 200), (178, 52, 48), (140, 36, 36)
CHALK = (238, 238, 230)
ROPE = (200, 174, 122)
WOOD, WOOD_TOP, SHADOW = (150, 106, 60), (198, 152, 98), (60, 96, 42)
FLAG = (214, 52, 46)
BUNTING = [(214, 52, 46), (246, 200, 64), (58, 96, 168), (88, 168, 92), (244, 238, 226)]
BOAT, SAIL = (92, 62, 44), (238, 232, 214)


def green_backdrop() -> Canvas:
    rng = random.Random(1906)
    cv = Canvas(W, H, SOIL)
    # Sky in five bands, dithered where they meet.
    bands = [(0, 12), (12, 24), (24, 36), (36, 47), (47, 58)]
    for i, (y0, y1) in enumerate(bands):
        cv.rect(0, y0, W, y1 - y0, SKY[i])
        if i + 1 < len(SKY):
            for x in range(W):
                cv.put(x, y1 - 1, SKY[i] if x % 2 else SKY[i + 1])
    # Clouds: puffs drawn in shade, then again in white one row higher, so each keeps a soft
    # shaded underside.
    for cx, cy, size in ((44, 14, 9), (150, 8, 7), (236, 18, 10), (300, 6, 6)):
        puffs = ((0, 0, size), (-size + 2, 2, size - 3), (size - 1, 2, size - 2), (size // 2, -3, size - 4), (-size // 2, -2, size - 4))
        for colour, lift in ((CLOUD_SHADE, 0), (CLOUD, 1)):
            for dx, dy, r in puffs:
                cv.ellipse(cx + dx, cy + dy - lift, r, max(r // 2, 2), colour)
    # Hills to the west, falling to the sea in the east.
    for x in range(W):
        far = 46 + int(5 * abs(((x / 37.0) % 2) - 1)) + (x - 150) // 6 if x > 150 else 46 + int(5 * abs(((x / 37.0) % 2) - 1))
        near = 54 + int(3 * abs(((x / 23.0) % 2) - 1)) + max(0, (x - 170) // 4)
        for y in range(max(far, 0), 62):
            cv.put(x, y, HILL_FAR)
        for y in range(min(near, 62), 62):
            cv.put(x, y, HILL_NEAR)
    # The sea beyond the harbour, with glints.
    for y in range(52, 62):
        for x in range(206, W):
            if cv.get(x, y) in (HILL_FAR, HILL_NEAR) and x < 214:
                continue
            cv.put(x, y, SEA if y < 58 else SEA_DEEP)
    cv.hline(206, W - 1, 52, SEA_LIGHT)
    for _ in range(22):
        x, y = rng.randrange(212, W - 4), rng.randrange(54, 61)
        cv.hline(x, x + rng.randrange(1, 4), y, SEA_LIGHT)
    # A fishing boat under sail.
    cv.hline(281, 296, 50, BOAT)
    cv.hline(283, 294, 51, BOAT)
    cv.vline(289, 33, 49, POLE)
    for i in range(14):
        cv.hline(290, 290 + i // 2, 35 + i, SAIL)
    # The harbour wall: coping, two courses of dressed stone per row, and a mooring bollard.
    wall_x, wall_top, wall_bottom = 232, 60, 84
    cv.rect(wall_x, wall_top, W - wall_x, wall_bottom - wall_top, STONE)
    cv.rect(wall_x - 2, wall_top - 2, W - wall_x + 2, 3, STONE_TOP)
    for row, y in enumerate(range(wall_top + 1, wall_bottom, 6)):
        cv.hline(wall_x, W - 1, y + 5, MORTAR)
        offset = 0 if row % 2 else 5
        for x in range(wall_x + offset, W, 10):
            cv.vline(x, y, y + 4, MORTAR)
            cv.rect(x + 1, y + 3, 9, 2, STONE_DARK)
    cv.rect(302, 52, 4, 6, IRON)
    cv.hline(301, 306, 52, (88, 92, 98))
    # The lawn: mown stripes, darker toward the front, with tufts.
    for y in range(62, 126):
        band = ((y - 62) // 7) % 2
        base = GRASS_ALT if band else GRASS
        if y >= 112:
            base = GRASS_DEEP
        for x in range(0, wall_x if y < wall_bottom else W):
            cv.put(x, y, base)
    # The quay in front of the wall: a kerb, then cobbles out to the lawn.
    quay_x = wall_x - 2
    for y in range(wall_bottom, 102):
        for x in range(quay_x, W):
            cv.put(x, y, STONE_DARK if (x + (y // 3) * 2) % 4 == 0 or y % 3 == 0 else STONE)
    cv.vline(quay_x, wall_bottom, 101, MORTAR)
    cv.hline(quay_x, W - 1, 102, MORTAR)
    for _ in range(420):
        x, y = rng.randrange(0, W), rng.randrange(63, 124)
        if cv.get(x, y) not in (GRASS, GRASS_ALT, GRASS_DEEP):
            continue
        if rng.random() < 0.7:
            cv.put(x, y, TUFT_DARK)
            cv.put(x + 1, y - 1, TUFT_DARK)
        else:
            cv.put(x, y, TUFT_LIGHT)
    # Trampled grass where the fairgoers stand.
    cv.ellipse(34, 104, 22, 5, WORN)
    for _ in range(30):
        cv.put(rng.randrange(14, 56), rng.randrange(100, 109), TUFT_DARK)
    # Two fair tents and the hay bales between the tents and the chalk.
    def tent(x0: int, x1: int, peak: int, eave: int, foot: int, colour: RGB) -> None:
        mid = (x0 + x1) // 2
        for y in range(peak, eave):
            half = (y - peak) * (x1 - x0) // (2 * max(eave - peak, 1))
            for x in range(mid - half, mid + half + 1):
                cv.put(x, y, colour if (x // 4) % 2 else CANVAS)
        for y in range(eave, foot):
            for x in range(x0, x1 + 1):
                cv.put(x, y, colour if (x // 4) % 2 else CANVAS)
        for x in range(x0, x1 + 1):
            if x % 4 == 2:
                cv.put(x, eave, colour)
                cv.put(x, eave + 1, colour)
        cv.rect(mid - 5, eave + 8, 11, foot - eave - 8, DOORWAY)
        cv.vline(mid, peak - 8, peak, POLE)
        for i in range(4):
            cv.hline(mid + 1, mid + 5 - i, peak - 8 + i, BUNTING[1])
    tent(46, 76, 46, 58, 82, TENT_BLUE)
    tent(2, 40, 38, 52, 84, TENT_RED)
    for bx, by in ((80, 78), (90, 80)):
        cv.rect(bx, by, 10, 6, HAY)
        cv.hline(bx, bx + 9, by + 2, HAY_DARK)
        cv.vline(bx + 3, by, by + 5, HAY_DARK)
    # The fair's banner between two poles, with bunting out to the tents and the wall.
    left_pole, right_pole = 104, 188
    for px in (left_pole, right_pole):
        cv.rect(px, 22, 2, 46, POLE)
        cv.vline(px, 22, 67, POLE_LIGHT)
    cv.rect(left_pole + 3, 26, right_pole - left_pole - 4, 13, CLOTH)
    cv.hline(left_pole + 3, right_pole - 2, 26, CLOTH_EDGE)
    cv.hline(left_pole + 3, right_pole - 2, 38, CLOTH_EDGE)
    width = len("HARVEST FAIR") * 6 - 1
    text(cv, (left_pole + right_pole) // 2 - width // 2 + 1, 29, "HARVEST FAIR", INK)

    def bunting(x0: int, y0: int, x1: int, y1: int, sag: int, start: int) -> None:
        points = []
        for i in range(x1 - x0 + 1):
            t = i / (x1 - x0)
            y = round(y0 + (y1 - y0) * t + sag * 4 * t * (1 - t))
            points.append((x0 + i, y))
            cv.put(x0 + i, y, POLE)
        for n, (x, y) in enumerate(points[3::7]):
            colour = BUNTING[(start + n) % len(BUNTING)]
            for row in range(4):
                cv.hline(x - 1 + row // 2, x + 1 - row // 2, y + 1 + row, colour)

    bunting(20, 30, left_pole, 23, 6, 0)
    bunting(right_pole + 1, 23, 260, 30, 5, 2)
    # The chalk line Tamsin toes, the measuring rope, and the pegs out to the last flag.
    for y in range(86, 105):
        if rng.random() > 0.08:
            cv.put(68, y, CHALK)
            cv.put(69, y, CHALK)
    for _ in range(10):
        cv.put(rng.randrange(65, 73), rng.randrange(86, 106), CHALK)
    # The measuring rope; the pegs along it are a sprite with two looks (`pegs_sheet`).
    cv.hline(72, 213, 99, ROPE)
    # The front of the lawn, then the dark under the message band.
    cv.rect(0, 124, W, 2, GRASS_DEEP)
    return cv


PEGS_X, PEGS_Y, PEGS_W, PEGS_H = 88, 82, 128, 18
EARTH = (104, 78, 50)


def pegs_sheet() -> Canvas:
    """Two frames over the area `area Pegs: 88 82 128 18`: the pegs where the judge set them,
    then moved nearer the chalk, the old holes left in the turf. The flagged peg is the last."""
    cv = Canvas(PEGS_W * 2, PEGS_H, CLEAR)
    layouts = (
        ((92, 112, 132, 152, 172, 192), 212, ()),
        ((92, 108, 124, 140, 156, 172), 188, (112, 132, 152, 192, 212)),
    )
    for f, (stakes, flag_x, holes) in enumerate(layouts):
        ox = f * PEGS_W - PEGS_X
        for x in holes:
            cv.hline(ox + x, ox + x + 1, 98 - PEGS_Y, EARTH)
        for x in stakes:
            cv.rect(ox + x, 93 - PEGS_Y, 2, 6, WOOD)
            cv.hline(ox + x, ox + x + 1, 93 - PEGS_Y, WOOD_TOP)
            cv.put(ox + x + 2, 98 - PEGS_Y, SHADOW)
            cv.put(ox + x + 2, 97 - PEGS_Y, SHADOW)
        # The last peg carries the flag: past it takes the prize.
        cv.rect(ox + flag_x, 84 - PEGS_Y, 2, 15, WOOD)
        cv.vline(ox + flag_x, 84 - PEGS_Y, 98 - PEGS_Y, WOOD_TOP)
        cv.put(ox + flag_x + 2, 98 - PEGS_Y, SHADOW)
        for i in range(5):
            cv.hline(ox + flag_x + 2, ox + flag_x + 7 - i, 84 - PEGS_Y + i, FLAG)
    return cv


SOCK_W, SOCK_H = 16, 28
SOCK, SOCK_STRIPE, SOCK_RING = (232, 112, 40), (242, 238, 228), (70, 70, 76)
MAST, MAST_LIGHT = (110, 112, 120), (168, 170, 178)


def windsock_sheet() -> Canvas:
    """Three 16x28 frames: hanging limp, then two frames streaming east in the breeze."""
    cv = Canvas(SOCK_W * 3, SOCK_H, CLEAR)
    for f in range(3):
        ox = f * SOCK_W
        cv.vline(ox + 3, 3, SOCK_H - 1, MAST)
        cv.vline(ox + 4, 3, SOCK_H - 1, MAST_LIGHT)
        cv.hline(ox + 2, ox + 5, SOCK_H - 1, MAST)
        cv.put(ox + 3, 2, SOCK_RING)
        cv.put(ox + 4, 2, SOCK_RING)
        if f == 0:
            # Limp: the sock hangs down the mast.
            for y in range(4, 15):
                width = 3 if y < 9 else 2
                colour = SOCK_STRIPE if (y - 4) // 3 % 2 else SOCK
                cv.hline(ox + 5, ox + 4 + width, y, colour)
            cv.vline(ox + 5, 3, 5, SOCK_RING)
        else:
            # Flying: the sock streams out to the right, its tail flicking between frames.
            for x in range(5, 16):
                top = 3 + (x - 5) // 5
                bottom = 8 - (x - 5) // 4
                if f == 2 and x >= 12:
                    top, bottom = top + 1, bottom + 1
                colour = SOCK_STRIPE if (x - 5) // 3 % 2 else SOCK
                cv.vline(ox + x, top, max(bottom, top), colour)
            cv.vline(ox + 5, 3, 8, SOCK_RING)
    return cv


ART = {
    "proofs/scripts/art/spitting_contest/pip-spitting-green.png": green_backdrop,
    "proofs/scripts/art/spitting_contest/windsock.png": windsock_sheet,
    "proofs/scripts/art/spitting_contest/pegs.png": pegs_sheet,
}


def encode(cv: Canvas) -> bytes:
    """An opaque picture as `build_examples.png` writes it; one with transparency as RGBA."""
    if all(c is not None for row in cv.rows() for c in row):
        return png(to_rgba(cv), cv.w, cv.h)

    def chunk(tag: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF)
    rgba = to_rgba(cv)
    rows = bytearray()
    for y in range(cv.h):
        rows.append(0)
        rows += rgba[y * cv.w * 4:(y + 1) * cv.w * 4]
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", cv.w, cv.h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="fail when a committed PNG differs from its painter")
    args = parser.parse_args()
    stale = []
    for rel, painter in ART.items():
        data = encode(painter())
        path = ROOT / rel
        if args.check:
            if not path.exists() or path.read_bytes() != data:
                stale.append(rel)
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        print(f"wrote {rel} ({len(data):,} bytes)")
    if stale:
        print("these images differ from their painters; run `python3 tools/draw_art.py`:", *stale, sep="\n  ", file=sys.stderr)
        return 1
    if args.check:
        print(f"{len(ART)} images match their painters")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
