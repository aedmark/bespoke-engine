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
    "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    "C": ["01111", "10000", "10000", "10000", "10000", "10000", "01111"],
    "D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
    "G": ["01111", "10000", "10000", "10011", "10001", "10001", "01111"],
    "H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
    "I": ["11111", "00100", "00100", "00100", "00100", "00100", "11111"],
    "J": ["00111", "00010", "00010", "00010", "10010", "10010", "01100"],
    "K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
    "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
    "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
    "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
    "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
    "Q": ["01110", "10001", "10001", "10001", "10101", "10010", "01101"],
    "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
    "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    "V": ["10001", "10001", "10001", "10001", "10001", "01010", "00100"],
    "W": ["10001", "10001", "10001", "10101", "10101", "11011", "10001"],
    "X": ["10001", "10001", "01010", "00100", "01010", "10001", "10001"],
    "Y": ["10001", "10001", "01010", "00100", "00100", "00100", "00100"],
    "Z": ["11111", "00001", "00010", "00100", "01000", "10000", "11111"],
    "0": ["01110", "10011", "10101", "10101", "11001", "10001", "01110"],
    "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
    "2": ["01110", "10001", "00001", "00110", "01000", "10000", "11111"],
    "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
    "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
    "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
    "6": ["01110", "10000", "11110", "10001", "10001", "10001", "01110"],
    "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
    "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
    "9": ["01110", "10001", "10001", "01111", "00001", "00001", "01110"],
    "-": ["00000", "00000", "00000", "11111", "00000", "00000", "00000"],
    ":": ["00000", "00100", "00100", "00000", "00100", "00100", "00000"],
    ".": ["00000", "00000", "00000", "00000", "00000", "00100", "00100"],
    "'": ["00100", "00100", "00000", "00000", "00000", "00000", "00000"],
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


# =============================================================================
# The Word Foundry (P50-20): an abandoned foundry. A cold forge on the left, then the bellows,
# the hearth with its kettle, the pattern book on its lectern, and the crucible on its stand;
# the Foundry Lexicon board above them shows in chalk the words Maren has learned. The board's
# words and the crucible are sprites whose looks the script picks.
# =============================================================================

BEAM, BEAM_LIGHT = (58, 40, 30), (86, 62, 44)
BRICK, BRICK_DARK, BRICK_MORTAR = (98, 56, 42), (82, 46, 36), (50, 34, 28)
SOOT = (40, 30, 26)
STONE_GREY, STONE_GREY_DARK, ASH = (104, 100, 96), (80, 76, 72), (120, 116, 110)
VOID = (18, 14, 14)
LEATHER, LEATHER_DARK, BOARD_WOOD = (122, 72, 40), (92, 52, 28), (150, 110, 64)
IRON_DARK, IRON_MID, IRON_LIGHT = (40, 42, 46), (70, 74, 80), (112, 118, 126)
EMBER_RED, EMBER_ORANGE = (196, 58, 30), (238, 128, 40)
PAGE, PAGE_LINE = (232, 224, 204), (150, 140, 120)
SLATE, SLATE_DUST = (46, 56, 54), (70, 82, 78)
FRAME_WOOD = (112, 80, 48)
CHALK_YELLOW, CHALK_WHITE = (232, 212, 140), (236, 236, 226)
FLAG_STONE, FLAG_STONE_DARK, FLAG_JOINT = (74, 68, 62), (64, 58, 54), (46, 42, 40)
WINDOW_LIGHT, WINDOW_GLOW = (150, 160, 170), (118, 112, 106)
BARREL, BARREL_BAND = (112, 72, 40), (60, 60, 64)
BOARD = (98, 6, 134, 40)        # x, y, w, h of the lexicon board's area
WORD_ROWS = (12, 24, 36)        # the rows the chalk words sit on
WORD_X, WORD_W = 156, 66        # where they start, and each chalk sprite's width


def foundry_backdrop() -> Canvas:
    rng = random.Random(1144)
    cv = Canvas(W, H, VOID)
    # The back wall: running-bond brick under a soot shadow that darkens toward the forge.
    for y in range(0, 88):
        for x in range(W):
            course = y // 4
            joint = y % 4 == 3 or (x + (course % 2) * 4) % 8 == 7
            colour = BRICK_MORTAR if joint else (BRICK_DARK if (x // 8 + course) % 3 == 0 else BRICK)
            cv.put(x, y, colour)
    # Soot over the forge, shaded with an ordered 4x4 pattern so it fades evenly.
    bayer = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))
    for y in range(0, 88):
        for x in range(0, 110):
            density = max(0.0, 0.85 - x / 110 - y / 260)
            if bayer[y % 4][x % 4] / 16 < density:
                cv.put(x, y, SOOT)
    # Ceiling beams and a hanging chain.
    cv.rect(0, 0, W, 5, BEAM)
    cv.hline(0, W - 1, 4, BEAM_LIGHT)
    for x in range(0, W, 40):
        cv.rect(x, 5, 4, 3, BEAM)
    for y in range(5, 30):
        cv.put(246 + (y % 2), y, IRON_MID)
    cv.rect(244, 30, 5, 3, IRON_DARK)
    # The cold forge: a stone base, a dark firebox mouth with old ash, and a brick hood up to
    # the chimney.
    cv.rect(4, 60, 72, 28, STONE_GREY)
    for y in range(60, 88, 5):
        cv.hline(4, 75, y, STONE_GREY_DARK)
    cv.rect(18, 50, 44, 26, VOID)
    for x in range(18, 62):
        cv.put(x, 49 + (1 if (x - 18) in (0, 43) else 0), STONE_GREY_DARK)
    cv.rect(20, 70, 40, 6, ASH)
    for _ in range(18):
        cv.put(rng.randrange(20, 60), rng.randrange(70, 76), STONE_GREY_DARK)
    for y in range(8, 50):
        inset = max(0, (50 - y) // 3) if y > 26 else 8
        cv.hline(10 + inset, 70 - inset, y, BRICK_DARK if (y // 4) % 2 else BRICK)
        cv.put(10 + inset, y, BRICK_MORTAR)
        cv.put(70 - inset, y, BRICK_MORTAR)
    cv.hline(8, 72, 50, STONE_GREY_DARK)
    # Bellows (area 84 62 24 20): leather between two boards, the nozzle toward the forge.
    # Lying on its side: two boards opening from the nozzle, folded leather between them, and
    # the handles at the wide end.
    mid = 72
    for x in range(90, 106):
        half = 2 + (x - 90) // 2
        cv.vline(x, mid - half + 1, mid + half - 1, LEATHER_DARK if (x - 90) % 3 == 0 else LEATHER)
        cv.put(x, mid - half, BOARD_WOOD)
        cv.put(x, mid + half, BOARD_WOOD)
    cv.hline(84, 89, mid, IRON_MID)
    cv.hline(84, 89, mid + 1, IRON_DARK)
    cv.hline(106, 108, mid - 9, BOARD_WOOD)
    cv.hline(106, 108, mid + 9, BOARD_WOOD)
    # The cold hearth (area 122 56 30 30): a brick surround, an iron grate over ash and a few
    # live embers, and the kettle on its hook.
    cv.rect(122, 70, 30, 18, BRICK_DARK)
    cv.rect(126, 72, 22, 12, VOID)
    cv.rect(127, 80, 20, 4, ASH)
    for x in range(127, 147, 3):
        cv.vline(x, 74, 83, IRON_DARK)
    for x, y in ((131, 81), (138, 82), (143, 80), (135, 79)):
        cv.put(x, y, EMBER_RED)
        cv.put(x + 1, y, EMBER_ORANGE)
    cv.vline(137, 50, 59, IRON_MID)
    cv.hline(134, 140, 50, IRON_MID)
    cv.ellipse(137, 63, 5, 4, IRON_DARK)
    cv.hline(134, 140, 59, IRON_MID)
    cv.put(132, 62, IRON_MID)
    cv.put(131, 61, IRON_MID)
    cv.put(135, 61, IRON_LIGHT)
    # The pattern book (area 168 58 20 30) open on an iron lectern.
    cv.vline(177, 66, 87, IRON_MID)
    cv.vline(178, 66, 87, IRON_DARK)
    cv.hline(172, 183, 87, IRON_DARK)
    for i in range(6):
        cv.hline(169 + i // 3, 186 - i // 3, 60 + i, PAGE if i < 5 else PAGE_LINE)
    cv.vline(177, 60, 65, PAGE_LINE)
    for y in (61, 63):
        cv.hline(170, 175, y, PAGE_LINE)
        cv.hline(179, 185, y, PAGE_LINE)
    cv.hline(168, 187, 66, LEATHER_DARK)
    # The crucible's stand stays painted; the crucible is a sprite (area 208 64 20 20).
    for x in (210, 225):
        cv.vline(x, 80, 87, IRON_DARK)
    cv.hline(209, 226, 80, IRON_MID)
    # The Foundry Lexicon: a slate board in a wooden frame, its three headings in chalk. The
    # learned words are sprites on WORD_ROWS.
    bx, by, bw, bh = BOARD
    cv.rect(bx, by, bw, bh, FRAME_WOOD)
    cv.rect(bx + 2, by + 2, bw - 4, bh - 4, SLATE)
    for _ in range(60):
        cv.put(rng.randrange(bx + 3, bx + bw - 3), rng.randrange(by + 3, by + bh - 3), SLATE_DUST)
    for row, heading in zip(WORD_ROWS, ("POWER", "ELEMENT", "FORM")):
        text(cv, bx + 6, row, heading, CHALK_YELLOW)
    cv.hline(bx + 4, bx + bw - 5, by + bh - 2, BOARD_WOOD)
    # A high window on the right, and barrels below it.
    cv.rect(266, 12, 34, 28, BEAM)
    cv.rect(268, 14, 30, 24, WINDOW_LIGHT)
    cv.vline(282, 14, 37, BEAM)
    cv.hline(268, 297, 25, BEAM)
    for x in range(268, 298):
        for y in range(14, 38):
            if (x + y) % 5 == 0:
                cv.put(x, y, WINDOW_GLOW)
    for bx0 in (258, 280, 300):
        cv.rect(bx0, 66, 16, 22, BARREL)
        for y in (69, 77, 84):
            cv.hline(bx0, bx0 + 15, y, BARREL_BAND)
        cv.vline(bx0, 66, 87, LEATHER_DARK)
    # The floor: worn flagstones, lit from the window on the right.
    for y in range(88, 126):
        for x in range(W):
            row = (y - 88) // 6
            joint = (y - 88) % 6 == 5 or (x + row * 7) % 18 == 0
            colour = FLAG_JOINT if joint else (FLAG_STONE if (x // 18 + row) % 2 else FLAG_STONE_DARK)
            cv.put(x, y, colour)
    for _ in range(70):
        x, y = rng.randrange(0, W), rng.randrange(89, 125)
        if cv.get(x, y) != FLAG_JOINT:
            cv.put(x, y, FLAG_JOINT)
    # The workbench behind the Bench mark, and the anvil beside the Anvil mark.
    cv.rect(98, 82, 34, 3, BOARD_WOOD)
    cv.vline(100, 85, 92, FRAME_WOOD)
    cv.vline(129, 85, 92, FRAME_WOOD)
    cv.rect(104, 79, 6, 3, IRON_MID)
    cv.rect(118, 80, 2, 2, IRON_LIGHT)
    cv.rect(228, 82, 22, 4, IRON_MID)
    cv.hline(224, 249, 82, IRON_LIGHT)
    cv.rect(234, 86, 10, 4, IRON_DARK)
    cv.rect(230, 90, 18, 3, IRON_MID)
    cv.rect(0, 124, W, 2, FLAG_JOINT)
    return cv


def chalk_words(words: str) -> Canvas:
    """A learned row of the lexicon: frame 0 blank, frame 1 the words in chalk."""
    cv = Canvas(WORD_W * 2, 7, CLEAR)
    text(cv, WORD_W, 0, words, CHALK_WHITE)
    rng = random.Random(words)
    for _ in range(6):
        x, y = rng.randrange(WORD_W, WORD_W * 2), rng.randrange(0, 7)
        if cv.get(x, y) is not None:
            cv.put(x, y, SLATE_DUST)
    return cv


CRUCIBLE_W, CRUCIBLE_H = 20, 18
MOLTEN, MOLTEN_HOT, STEEL, STEEL_LIGHT = (240, 120, 32), (255, 214, 96), (96, 116, 140), (196, 214, 232)


def crucible_sheet() -> Canvas:
    """Three 20x18 frames over `area Crucible: 208 64 20 18`: cold, glowing, tempered."""
    cv = Canvas(CRUCIBLE_W * 3, CRUCIBLE_H, CLEAR)
    for f in range(3):
        ox = f * CRUCIBLE_W
        # The bowl: a heavy iron cup wider at the rim, resting on the stand at the bottom.
        for i, y in enumerate(range(6, 17)):
            inset = i // 3
            cv.hline(ox + 2 + inset, ox + 17 - inset, y, IRON_DARK if i % 4 == 3 else IRON_MID)
        cv.hline(ox + 1, ox + 18, 5, IRON_LIGHT)
        if f == 0:
            cv.hline(ox + 3, ox + 16, 6, STONE_GREY_DARK)
        elif f == 1:
            cv.hline(ox + 3, ox + 16, 6, MOLTEN)
            for x in range(ox + 5, ox + 15, 3):
                cv.put(x, 6, MOLTEN_HOT)
            for x, y in ((ox + 6, 3), (ox + 10, 1), (ox + 14, 2), (ox + 8, 4), (ox + 12, 4)):
                cv.put(x, y, MOLTEN_HOT if (x + y) % 2 else MOLTEN)
        else:
            cv.hline(ox + 3, ox + 16, 6, STEEL)
            for y in range(7, 14, 2):
                cv.put(ox + 5, y, STEEL_LIGHT)
            cv.hline(ox + 6, ox + 12, 6, STEEL_LIGHT)
    return cv


# =============================================================================
# The Saltmarket (P50-12): a warm timber-and-sandstone harbour market split by three arched
# ways between Broker Quince's stall on the west and the inner counting desk on the east.
# The lost logbook sits on the desk as a sprite whose look empties once Tamsin takes it.
# =============================================================================

SM_DARK = (38, 26, 18)
SM_WALL, SM_WALL_DARK, SM_MORTAR = (164, 134, 94), (138, 108, 72), (96, 72, 48)
SM_STONE_LIGHT = (192, 166, 122)
SM_TIMBER, SM_TIMBER_LIGHT = (82, 52, 30), (118, 78, 44)
SM_TEAL, SM_TEAL_DARK = (38, 114, 118), (24, 78, 84)
SM_GOLD, SM_GOLD_DARK = (214, 174, 82), (168, 126, 48)
SM_COBBLE, SM_COBBLE_ALT, SM_JOINT = (146, 120, 84), (130, 104, 70), (88, 68, 44)
SM_SALT, SM_SALT_SHADE = (234, 228, 212), (192, 182, 162)
SM_SACK, SM_SACK_DARK = (176, 144, 98), (132, 102, 64)
SM_NET = (172, 152, 114)
SM_CORK = (196, 118, 62)
SM_BOOK, SM_BOOK_DARK = (128, 46, 36), (86, 28, 22)
SM_PAPER, SM_PAPER_LINE = (236, 226, 198), (156, 140, 112)
SM_SKY, SM_SEA = (148, 186, 206), (68, 124, 154)
SM_LANTERN = (248, 214, 104)
LOGBOOK_W, LOGBOOK_H = 22, 14


def saltmarket_backdrop() -> Canvas:
    rng = random.Random(1212)
    cv = Canvas(W, H, SM_DARK)
    # Warm sandstone market walls (y=0..60) with dressed stone courses.
    for y in range(0, 62):
        for x in range(W):
            course = y // 6
            joint = y % 6 == 5 or (x + (course % 2) * 8) % 16 == 0
            c = SM_MORTAR if joint else (SM_WALL_DARK if (x // 16 + course) % 3 == 0 else SM_WALL)
            cv.put(x, y, c)
    # West harbour opening behind Entrance (69, 94): a glimpse of coastal sky and sea masts.
    cv.rect(6, 16, 48, 40, SM_SKY)
    cv.rect(6, 42, 48, 14, SM_SEA)
    cv.hline(6, 53, 42, SM_SALT)
    cv.vline(22, 20, 44, SM_TIMBER)
    cv.vline(38, 24, 44, SM_TIMBER)
    for i in range(10):
        cv.hline(23, 23 + i // 2, 24 + i, SM_SALT)
    # Stone arch frame around the west harbour view.
    cv.rect(4, 14, 52, 3, SM_STONE_LIGHT)
    cv.rect(4, 14, 3, 44, SM_STONE_LIGHT)
    cv.rect(53, 14, 3, 44, SM_STONE_LIGHT)
    # Overhead striped market awning and SALTMARKET timber signboard.
    cv.rect(0, 0, W, 6, SM_TIMBER)
    cv.hline(0, W - 1, 5, SM_TIMBER_LIGHT)
    for x in range(62, 258):
        stripe = ((x - 62) // 8) % 2
        c = SM_TEAL if stripe == 0 else SM_GOLD
        c_d = SM_TEAL_DARK if stripe == 0 else SM_GOLD_DARK
        cv.vline(x, 6, 17, c)
        cv.vline(x, 18, 20, c_d)
        if (x - 62) % 4 < 2:
            cv.put(x, 21, c_d)
    # Timber signboard centred over the awning.
    cv.rect(120, 24, 80, 13, SM_TIMBER)
    cv.hline(120, 199, 24, SM_GOLD)
    cv.hline(120, 199, 36, SM_GOLD)
    text(cv, 131, 27, "SALTMARKET", SM_GOLD, SM_DARK)
    # Cobblestone market floor (y=60..125).
    for y in range(60, 126):
        for x in range(W):
            row = (y - 60) // 5
            joint = (y - 60) % 5 == 4 or (x + (row % 2) * 5) % 10 == 0
            c = SM_JOINT if joint else (SM_COBBLE if (x // 10 + row) % 2 == 0 else SM_COBBLE_ALT)
            cv.put(x, y, c)
    for _ in range(90):
        x, y = rng.randrange(0, W), rng.randrange(62, 124)
        if cv.get(x, y) != SM_JOINT:
            cv.put(x, y, SM_JOINT)
    # Broker Quince's stall on the near-left (beside StallMark at 69, 118).
    cv.rect(6, 76, 46, 36, SM_TIMBER)
    cv.rect(8, 86, 42, 24, SM_TIMBER_LIGHT)
    for y in range(90, 110, 5):
        cv.hline(8, 49, y, SM_TIMBER)
    for x in range(4, 54):
        stripe = ((x - 4) // 5) % 2
        cv.vline(x, 70, 77, SM_TEAL if stripe == 0 else SM_GOLD)
        cv.put(x, 78, SM_TEAL_DARK if stripe == 0 else SM_GOLD_DARK)
    # Open sacks of pale salt and copper scales on the stall counter.
    for sx in (12, 24):
        cv.rect(sx, 80, 9, 8, SM_SACK)
        cv.hline(sx, sx + 8, 87, SM_SACK_DARK)
        cv.ellipse(sx + 4, 80, 4, 2, SM_SALT)
        cv.hline(sx + 2, sx + 6, 81, SM_SALT_SHADE)
    cv.vline(40, 79, 86, SM_GOLD)
    cv.hline(36, 44, 80, SM_GOLD)
    cv.hline(35, 37, 83, SM_GOLD_DARK)
    cv.hline(43, 45, 83, SM_GOLD_DARK)
    # Central stone arcade dividing the market (x=136..182) with three arched ways:
    # CunningGate (159, 64), MuscleGate (159, 94), CrewGate (159, 118).
    for px in (138, 178):
        cv.rect(px, 40, 5, 84, SM_WALL)
        cv.vline(px, 40, 123, SM_STONE_LIGHT)
        cv.vline(px + 4, 40, 123, SM_MORTAR)
    # Upper Cunning lintel + glowing brass clerk's lantern above (159, 64).
    cv.rect(138, 44, 45, 7, SM_WALL_DARK)
    cv.hline(138, 182, 44, SM_STONE_LIGHT)
    cv.hline(138, 182, 50, SM_MORTAR)
    cv.vline(159, 51, 53, SM_TIMBER)
    cv.rect(157, 53, 5, 5, SM_LANTERN)
    cv.hline(156, 162, 53, SM_TIMBER)
    # Middle Muscle timber crossbeam + banded cargo crates beside (159, 94).
    cv.rect(138, 76, 45, 5, SM_TIMBER)
    cv.hline(138, 182, 76, SM_TIMBER_LIGHT)
    for cx, cy in ((124, 84), (185, 84)):
        cv.rect(cx, cy, 12, 12, SM_SACK)
        cv.rect(cx + 1, cy + 1, 10, 10, SM_TIMBER_LIGHT)
        cv.line(cx + 1, cy + 1, cx + 10, cy + 10, SM_TIMBER)
        cv.hline(cx, cx + 11, cy, SM_TIMBER)
        cv.hline(cx, cx + 11, cy + 11, SM_TIMBER)
    # Lower Crew arch: draped fishing net and cork floats beside (159, 118).
    cv.rect(138, 104, 45, 4, SM_TIMBER)
    for x in range(143, 177, 4):
        cv.vline(x, 108, 112, SM_NET)
    for y in (109, 111):
        cv.hline(143, 176, y, SM_NET)
    for fx in (145, 155, 165, 174):
        cv.rect(fx, 107, 2, 2, SM_CORK)
    # East inner counting alcove behind LogbookMark (249, 94) and Logbook (249, 82).
    cv.rect(206, 22, 110, 44, SM_TIMBER)
    cv.rect(208, 24, 106, 40, SM_WALL_DARK)
    # Tall mullioned counting-house window and ledger shelves.
    cv.rect(274, 28, 30, 26, SM_TIMBER)
    cv.rect(276, 30, 26, 22, SM_SKY)
    cv.vline(289, 30, 51, SM_TIMBER)
    cv.hline(276, 301, 41, SM_TIMBER)
    for sy in (34, 46):
        cv.rect(214, sy, 52, 3, SM_TIMBER)
        for bx in range(216, 262, 6):
            c = SM_BOOK if (bx // 6) % 3 == 0 else (SM_TEAL_DARK if (bx // 6) % 3 == 1 else SM_SACK_DARK)
            cv.rect(bx, sy - 7, 4, 7, c)
    # Heavy oak counting desk at x=224..274, y=72..92 (Logbook sprite sits on top at 238, 72).
    cv.rect(224, 78, 50, 14, SM_TIMBER)
    cv.rect(222, 74, 54, 5, SM_TIMBER_LIGHT)
    cv.hline(222, 275, 74, SM_GOLD_DARK)
    # Inkwell and rolled bills on the corners of the desk.
    cv.rect(228, 71, 4, 3, SM_DARK)
    cv.line(230, 71, 233, 66, SM_PAPER)
    cv.rect(263, 72, 9, 3, SM_PAPER)
    cv.hline(264, 270, 73, SM_PAPER_LINE)
    # Brine barrels in the far-right corner.
    for bx in (284, 301):
        cv.rect(bx, 74, 14, 20, SM_SACK_DARK)
        cv.hline(bx, bx + 13, 78, SM_TIMBER)
        cv.hline(bx, bx + 13, 88, SM_TIMBER)
        cv.vline(bx + 2, 74, 93, SM_SACK)
    cv.rect(0, 124, W, 2, SM_JOINT)
    return cv


def logbook_sheet() -> Canvas:
    """Two 22x14 frames over `area Logbook: 238 72 22 14`: logbook tucked under bills, then gone."""
    cv = Canvas(LOGBOOK_W * 2, LOGBOOK_H, CLEAR)
    for f in range(2):
        ox = f * LOGBOOK_W
        # Scattered bills of lading on the desk surface.
        cv.rect(ox + 2, 6, 18, 6, SM_PAPER)
        cv.hline(ox + 4, ox + 17, 8, SM_PAPER_LINE)
        cv.hline(ox + 4, ox + 15, 10, SM_PAPER_LINE)
        if f == 0:
            # Pilot Ashe's leather logbook protruding with brass clasp and gold spine.
            cv.rect(ox + 5, 2, 13, 9, SM_BOOK)
            cv.vline(ox + 5, 2, 10, SM_BOOK_DARK)
            cv.hline(ox + 6, ox + 17, 2, SM_GOLD)
            cv.hline(ox + 6, ox + 17, 10, SM_BOOK_DARK)
            cv.rect(ox + 16, 5, 2, 3, SM_GOLD)
            cv.vline(ox + 10, 11, 13, SM_GOLD)
    return cv


# =============================================================================
# The Cinder Table (P50-21): a warm stove-lit foundry parlour where three seats play four
# rounds of cards. The tally board on the left wall is a sprite that marks Ossic's cinder void
# in ember-chalk when he discards; the hand-token rack sits on the right wall by the stove.
# =============================================================================

CT_DARK = (24, 18, 16)
CT_WALL, CT_WALL_DARK, CT_WAINSCOT = (84, 60, 46), (64, 46, 36), (54, 36, 26)
CT_WOOD, CT_WOOD_LIGHT = (98, 66, 40), (132, 92, 54)
CT_FLOOR, CT_FLOOR_DARK, CT_JOINT = (72, 52, 38), (58, 42, 30), (40, 28, 22)
CT_FELT, CT_FELT_EDGE = (118, 42, 34), (168, 128, 60)
CT_STOVE, CT_STOVE_LIGHT = (46, 48, 52), (82, 86, 92)
CT_FIRE, CT_FIRE_HOT = (218, 86, 28), (252, 206, 94)
CT_SLATE, CT_SLATE_DUST = (40, 48, 48), (62, 74, 72)
CT_CHALK, CT_EMBER_CHALK = (232, 228, 214), (242, 134, 74)
CT_CARD, CT_CARD_EDGE = (232, 222, 198), (164, 146, 118)
CT_LAMP_GLOW = (244, 214, 128)
CT_BRICK, CT_BRICK_DARK = (112, 62, 46), (86, 48, 36)
TALLY_W, TALLY_H = 54, 34


def cinder_table_backdrop() -> Canvas:
    rng = random.Random(2121)
    cv = Canvas(W, H, CT_DARK)
    # Plaster upper wall (y=0..56) and dark timber wainscot (y=56..86).
    for y in range(0, 56):
        c = CT_WALL if y < 44 else CT_WALL_DARK
        cv.hline(0, W - 1, y, c)
    for _ in range(90):
        cv.put(rng.randrange(0, W), rng.randrange(6, 54), CT_WALL_DARK)
    cv.rect(0, 56, W, 30, CT_WAINSCOT)
    cv.hline(0, W - 1, 56, CT_WOOD_LIGHT)
    for x in range(8, W, 16):
        cv.vline(x, 58, 85, CT_WOOD)
    # Ceiling beam and hanging brass parlour lamp over TableSeat (159, 94).
    cv.rect(0, 0, W, 6, CT_WAINSCOT)
    cv.hline(0, W - 1, 5, CT_WOOD)
    cv.vline(159, 6, 20, CT_STOVE_LIGHT)
    cv.rect(152, 20, 15, 4, CT_FELT_EDGE)
    cv.rect(155, 24, 9, 5, CT_LAMP_GLOW)
    cv.hline(154, 164, 29, CT_STOVE)
    # Warm glow pool on the wall behind the lamp.
    for dy in range(-12, 16):
        for dx in range(-22, 23):
            if dx * dx * 2 + dy * dy * 5 < 950 and (dx + dy) % 2 == 0:
                px, py = 159 + dx, 28 + dy
                if 6 <= py < 56 and cv.get(px, py) == CT_WALL:
                    cv.put(px, py, CT_WOOD_LIGHT)
    # Brick chimney breast and glowing cast-iron stove on the right (behind Stove 204, 94).
    cv.rect(256, 6, 48, 80, CT_BRICK)
    for y in range(6, 86):
        course = y // 4
        if y % 4 == 3:
            cv.hline(256, 303, y, CT_WAINSCOT)
        else:
            for x in range(256 + (course % 2) * 5, 304, 10):
                cv.put(x, y, CT_WAINSCOT)
            if course % 3 == 0:
                cv.hline(257, 302, y, CT_BRICK_DARK)
    # Cast-iron stove pipe and body.
    cv.rect(274, 12, 10, 38, CT_STOVE)
    cv.vline(276, 12, 49, CT_STOVE_LIGHT)
    cv.rect(264, 50, 30, 36, CT_STOVE)
    cv.hline(262, 295, 50, CT_STOVE_LIGHT)
    cv.hline(262, 295, 85, CT_STOVE_LIGHT)
    cv.rect(270, 60, 18, 12, CT_DARK)
    for x in range(272, 286, 3):
        cv.vline(x, 61, 70, CT_STOVE)
    for fx, fy in ((273, 68), (276, 66), (279, 67), (282, 68), (278, 69)):
        cv.rect(fx, fy, 2, 3, CT_FIRE)
    for fx, fy in ((275, 68), (279, 68), (281, 69)):
        cv.put(fx, fy, CT_FIRE_HOT)
    # Hand-token rack on the right wall (area Tokens: 214 54 34 26).
    cv.rect(214, 54, 34, 26, CT_WOOD)
    cv.rect(216, 56, 30, 22, CT_WAINSCOT)
    for row_y in (61, 68, 75):
        cv.hline(217, 244, row_y, CT_WOOD_LIGHT)
        for tx in range(219, 242, 6):
            cv.rect(tx, row_y - 4, 4, 4, CT_CARD)
            cv.hline(tx, tx + 3, row_y - 4, CT_CARD_EDGE)
    # Tall shuttered foundry window on the far left (x=10..42, y=14..52).
    cv.rect(10, 14, 32, 38, CT_WOOD)
    cv.rect(12, 16, 28, 34, CT_SLATE)
    cv.vline(25, 16, 49, CT_WOOD)
    cv.hline(12, 39, 32, CT_WOOD)
    # Planked wooden parlour floor (y=86..125).
    for y in range(86, 126):
        row = (y - 86) // 5
        for x in range(W):
            joint = (y - 86) % 5 == 4 or (x + row * 19) % 44 == 0
            c = CT_JOINT if joint else (CT_FLOOR if (x // 44 + row) % 2 == 0 else CT_FLOOR_DARK)
            cv.put(x, y, c)
    # The Cinder Table itself (centred around 159, 86..110) with rust felt runner and dealt cards.
    cv.rect(114, 80, 90, 22, CT_WOOD)
    cv.rect(118, 83, 82, 16, CT_FELT)
    cv.hline(118, 199, 83, CT_FELT_EDGE)
    cv.hline(118, 199, 98, CT_FELT_EDGE)
    cv.rect(116, 102, 5, 12, CT_WAINSCOT)
    cv.rect(197, 102, 5, 12, CT_WAINSCOT)
    # Three small card stacks on the table felt.
    for cx, cy in ((132, 88), (156, 86), (178, 88)):
        cv.rect(cx, cy, 8, 6, CT_CARD)
        cv.hline(cx, cx + 7, cy + 5, CT_CARD_EDGE)
    # Bench on the left side (near Bench 114, 94) and wooden stools.
    cv.rect(94, 96, 14, 14, CT_WOOD_LIGHT)
    cv.rect(96, 110, 3, 6, CT_WAINSCOT)
    cv.rect(103, 110, 3, 6, CT_WAINSCOT)
    cv.rect(208, 96, 12, 10, CT_WOOD_LIGHT)
    cv.rect(210, 106, 3, 6, CT_WAINSCOT)
    cv.rect(216, 106, 3, 6, CT_WAINSCOT)
    cv.rect(0, 124, W, 2, CT_JOINT)
    return cv


def tally_board_sheet() -> Canvas:
    """Two 54x34 frames over `area TallyBoard: 60 36 54 34`: plain tally, then VOID marked."""
    cv = Canvas(TALLY_W * 2, TALLY_H, CLEAR)
    for f in range(2):
        ox = f * TALLY_W
        cv.rect(ox, 0, TALLY_W, TALLY_H, CT_WOOD)
        cv.rect(ox + 2, 2, TALLY_W - 4, TALLY_H - 4, CT_SLATE)
        cv.hline(ox + 2, ox + TALLY_W - 3, 2, CT_WOOD_LIGHT)
        text(cv, ox + 5, 5, "TALLY", CT_CHALK)
        cv.hline(ox + 4, ox + TALLY_W - 5, 14, CT_SLATE_DUST)
        text(cv, ox + 5, 17, "S R C", CT_CHALK)
        if f == 1:
            text(cv, ox + 5, 25, "VOID C", CT_EMBER_CHALK)
    return cv


# =============================================================================
# The Tavern Heist (P50-28): a candle-lit common room. Fieldstone fireplace on the left behind
# Hearth (69, 94), oak bar counter and shelves in the middle behind Bar (159, 94), and a
# stone cellar arch with an iron-banded wine cask on the right behind Cellar (249, 94).
# =============================================================================

TV_DARK = (24, 18, 14)
TV_PLASTER, TV_PLASTER_SHADE = (116, 86, 58), (94, 68, 46)
TV_BEAM, TV_BEAM_LIGHT = (64, 40, 24), (92, 58, 34)
TV_WOOD, TV_WOOD_LIGHT = (106, 68, 38), (138, 94, 54)
TV_FLOOR, TV_FLOOR_DARK, TV_JOINT = (86, 56, 36), (70, 44, 28), (46, 30, 20)
TV_STONE, TV_STONE_DARK, TV_STONE_LIGHT = (108, 102, 96), (78, 74, 70), (136, 130, 122)
TV_FIRE, TV_FIRE_MID, TV_FIRE_HOT = (198, 62, 24), (236, 126, 36), (252, 212, 96)
TV_IRON, TV_BRASS = (54, 56, 62), (218, 174, 72)
TV_BOTTLE_G, TV_BOTTLE_R = (54, 114, 70), (146, 48, 42)
TV_NIGHT, TV_MOON = (26, 34, 58), (236, 232, 204)
TV_CASK, TV_CASK_DARK = (118, 74, 38), (84, 50, 26)


def tavern_backdrop() -> Canvas:
    rng = random.Random(1001)
    cv = Canvas(W, H, TV_DARK)
    # Warm candle-lit plaster wall (y=0..62) and timber wainscot (y=62..88).
    for y in range(0, 62):
        c = TV_PLASTER if y < 48 else TV_PLASTER_SHADE
        cv.hline(0, W - 1, y, c)
    for _ in range(110):
        cv.put(rng.randrange(0, W), rng.randrange(8, 60), TV_PLASTER_SHADE)
    cv.rect(0, 62, W, 26, TV_BEAM)
    cv.hline(0, W - 1, 62, TV_WOOD_LIGHT)
    for x in range(6, W, 14):
        cv.vline(x, 64, 87, TV_WOOD)
    # Heavy ceiling beams and upright timber posts.
    cv.rect(0, 0, W, 7, TV_BEAM)
    cv.hline(0, W - 1, 6, TV_BEAM_LIGHT)
    for x in (14, 112, 206, 304):
        cv.rect(x, 7, 6, 81, TV_BEAM)
        cv.vline(x + 1, 7, 87, TV_BEAM_LIGHT)
    # Hanging brass lantern over the bar.
    cv.vline(159, 7, 17, TV_IRON)
    cv.rect(154, 17, 11, 3, TV_BRASS)
    cv.rect(156, 20, 7, 6, TV_FIRE_HOT)
    cv.hline(155, 163, 26, TV_IRON)
    # Mullioned night window between fireplace and bar (x=96..110, y=18..48) and far right.
    for wx in (278,):
        cv.rect(wx, 18, 22, 28, TV_BEAM)
        cv.rect(wx + 2, 20, 18, 24, TV_NIGHT)
        cv.ellipse(wx + 14, 26, 3, 3, TV_MOON)
        for sx, sy in ((wx + 5, 24), (wx + 8, 32), (wx + 16, 38)):
            cv.put(sx, sy, TV_MOON)
        cv.vline(wx + 11, 20, 43, TV_BEAM)
        cv.hline(wx + 2, wx + 19, 32, TV_BEAM)
    # Stone fireplace on the left (area Fireplace: 42 40 52 48, behind Hearth 69, 94).
    cv.rect(44, 10, 48, 78, TV_STONE)
    for y in range(10, 88, 6):
        cv.hline(44, 91, y, TV_STONE_DARK)
        off = 0 if ((y - 10) // 6) % 2 == 0 else 6
        for x in range(44 + off, 92, 12):
            cv.vline(x, y, min(y + 5, 87), TV_STONE_DARK)
    cv.rect(40, 48, 56, 5, TV_BEAM)
    cv.hline(40, 95, 48, TV_WOOD_LIGHT)
    # Tankards and candle on mantelpiece.
    cv.rect(48, 43, 4, 5, TV_BRASS)
    cv.rect(82, 42, 3, 6, TV_MOON)
    cv.put(83, 40, TV_FIRE_HOT)
    cv.put(83, 41, TV_FIRE_MID)
    # Firebox opening with glowing logs and leaping flames.
    cv.rect(52, 58, 32, 30, TV_DARK)
    cv.hline(52, 83, 57, TV_STONE_LIGHT)
    cv.rect(56, 80, 24, 5, TV_BEAM)
    cv.hline(58, 78, 82, TV_FIRE)
    for fx, fy, fh in ((58, 70, 11), (63, 66, 15), (68, 64, 17), (73, 68, 13), (77, 72, 9)):
        cv.rect(fx, fy, 4, fh, TV_FIRE)
        cv.rect(fx + 1, fy + 2, 2, max(fh - 3, 2), TV_FIRE_MID)
    for fx, fy in ((64, 74), (69, 71), (70, 75), (74, 76)):
        cv.rect(fx, fy, 2, 4, TV_FIRE_HOT)
    # Oak bar counter and bottle shelves in the centre (area BarCounter: 122 56 76 32).
    for sy in (34, 48):
        cv.rect(124, sy, 72, 3, TV_WOOD)
        for bx in range(127, 192, 8):
            c = TV_BOTTLE_G if (bx // 8) % 3 == 0 else (TV_BOTTLE_R if (bx // 8) % 3 == 1 else TV_BRASS)
            cv.rect(bx, sy - 7, 4, 7, c)
            cv.rect(bx + 1, sy - 9, 2, 2, c)
    cv.rect(122, 62, 76, 26, TV_WOOD)
    cv.rect(120, 58, 80, 5, TV_WOOD_LIGHT)
    cv.hline(120, 199, 58, TV_BRASS)
    for px in range(128, 196, 14):
        cv.rect(px, 66, 10, 18, TV_BEAM_LIGHT)
        cv.rect(px + 1, 67, 8, 16, TV_BEAM)
    # Pewter tankards on the bar top.
    for tx in (134, 152, 176):
        cv.rect(tx, 53, 5, 5, TV_BRASS)
        cv.vline(tx + 5, 54, 56, TV_BRASS)
    # Stone cellar arch and vintage oak wine cask on the right (area WineCask: 228 54 44 34).
    cv.rect(222, 24, 54, 64, TV_STONE_DARK)
    cv.rect(226, 28, 46, 60, TV_DARK)
    cv.hline(222, 275, 24, TV_STONE_LIGHT)
    cv.rect(232, 58, 34, 24, TV_CASK)
    for y in range(60, 82, 4):
        cv.hline(232, 265, y, TV_CASK_DARK)
    for hx in (237, 259):
        cv.rect(hx, 58, 3, 24, TV_IRON)
    cv.rect(246, 70, 6, 3, TV_BRASS)
    cv.rect(234, 82, 6, 6, TV_BEAM)
    cv.rect(258, 82, 6, 6, TV_BEAM)
    # Warm timber planked tavern floor (y=88..125).
    for y in range(88, 126):
        row = (y - 88) // 5
        for x in range(W):
            joint = (y - 88) % 5 == 4 or (x + row * 17) % 42 == 0
            c = TV_JOINT if joint else (TV_FLOOR if (x // 42 + row) % 2 == 0 else TV_FLOOR_DARK)
            cv.put(x, y, c)
    # Warm hearth glow cast onto the floorboards in front of the fire.
    for y in range(90, 114):
        for x in range(44, 96):
            if (x + y) % 2 == 0 and cv.get(x, y) != TV_JOINT:
                cv.put(x, y, TV_WOOD_LIGHT if y < 100 else TV_WOOD)
    cv.rect(0, 124, W, 2, TV_JOINT)
    return cv


# =============================================================================
# The Living Village (P50-08): a sunlit hilltop settlement with six landmarks joined by cobble
# lanes: Bakery (78, 64), Farm (78, 112), TownSquare (137, 88), Cottages (137, 118), Tavern
# (195, 64), and SheriffsPost (195, 112), with dark pines on the right for the HUD.
# =============================================================================

VL_SKY_TOP, VL_SKY_LOW = (104, 158, 212), (166, 206, 232)
VL_HILL_FAR, VL_HILL_NEAR = (94, 134, 108), (68, 114, 72)
VL_GRASS, VL_GRASS_ALT, VL_GRASS_DARK = (92, 148, 66), (82, 138, 60), (54, 96, 44)
VL_ROAD, VL_ROAD_EDGE = (166, 146, 110), (128, 110, 82)
VL_PLASTER, VL_PLASTER_SHADE = (224, 210, 182), (186, 170, 144)
VL_TIMBER, VL_TIMBER_LIGHT = (92, 58, 34), (130, 88, 50)
VL_ROOF_RED, VL_ROOF_RED_DARK = (176, 72, 54), (132, 48, 36)
VL_ROOF_BLUE, VL_ROOF_BLUE_DARK = (68, 92, 128), (48, 66, 96)
VL_THATCH, VL_THATCH_DARK = (204, 174, 94), (158, 128, 60)
VL_STONE, VL_STONE_DARK, VL_STONE_LIGHT = (138, 136, 130), (96, 94, 90), (176, 174, 166)
VL_WATER, VL_WATER_LIGHT = (68, 142, 198), (164, 218, 244)
VL_WHEAT, VL_WHEAT_DARK = (224, 188, 86), (176, 138, 54)
VL_GLOW, VL_FIRE = (248, 206, 102), (226, 98, 36)
VL_IRON = (44, 48, 54)
VL_PINE, VL_PINE_DARK = (44, 84, 52), (30, 58, 38)
VL_SOIL = (24, 38, 26)


def village_backdrop() -> Canvas:
    rng = random.Random(1808)
    cv = Canvas(W, H, VL_SOIL)
    # Morning sky and distant rolling hills.
    cv.dither_band(0, 34, VL_SKY_TOP, VL_SKY_LOW)
    for cx, cy, r in ((46, 10, 8), (146, 8, 7), (254, 13, 9)):
        cv.ellipse(cx, cy, r, 3, VL_PLASTER)
        cv.ellipse(cx + r // 2, cy + 1, r - 2, 2, VL_PLASTER)
    for x in range(W):
        h1 = 26 + int(4 * abs(((x / 40.0) % 2) - 1))
        h2 = 34 + int(3 * abs(((x / 27.0) % 2) - 1))
        for y in range(h1, 42):
            cv.put(x, y, VL_HILL_FAR)
        for y in range(h2, 42):
            cv.put(x, y, VL_HILL_NEAR)
    # Sunlit village green (y=42..125).
    for y in range(42, 126):
        c = VL_GRASS if ((y - 42) // 8) % 2 == 0 else VL_GRASS_ALT
        if y >= 114:
            c = VL_GRASS_DARK
        cv.hline(0, W - 1, y, c)
    for _ in range(280):
        x, y = rng.randrange(0, W), rng.randrange(44, 124)
        cv.put(x, y, VL_GRASS_DARK if rng.random() < 0.7 else VL_WHEAT_DARK)
    # Cobblestone lanes linking the six settlement marks.
    def road(x0: int, y0: int, x1: int, y1: int) -> None:
        steps = max(abs(x1 - x0), abs(y1 - y0), 1)
        for i in range(steps + 1):
            rx = x0 + (x1 - x0) * i // steps
            ry = y0 + (y1 - y0) * i // steps
            cv.ellipse(rx, ry, 5, 3, VL_ROAD_EDGE)
        for i in range(steps + 1):
            rx = x0 + (x1 - x0) * i // steps
            ry = y0 + (y1 - y0) * i // steps
            cv.ellipse(rx, ry, 4, 2, VL_ROAD)

    road(78, 64, 137, 88)
    road(78, 112, 137, 88)
    road(78, 64, 78, 112)
    road(137, 88, 137, 118)
    road(137, 88, 195, 64)
    road(137, 88, 195, 112)
    road(195, 64, 195, 112)
    road(78, 112, 137, 118)
    road(137, 118, 195, 112)
    cv.ellipse(137, 84, 24, 12, VL_ROAD_EDGE)
    cv.ellipse(137, 84, 22, 10, VL_ROAD)
    # Golden wheat field on the far west behind Farm (78, 112).
    cv.rect(4, 76, 42, 24, VL_WHEAT)
    for y in range(77, 100, 3):
        for x in range(5, 45, 4):
            cv.put(x + (y % 2), y, VL_WHEAT_DARK)
    cv.hline(4, 46, 100, VL_TIMBER_LIGHT)
    for fx in range(6, 46, 8):
        cv.vline(fx, 98, 102, VL_TIMBER)
    # Bakery (upper-left, area BakeryOven: 62 34 32 28).
    cv.rect(62, 42, 32, 18, VL_PLASTER)
    cv.hline(62, 93, 59, VL_STONE_DARK)
    for i in range(10):
        cv.hline(59 + i, 96 - i, 42 - i, VL_ROOF_RED if i % 2 == 0 else VL_ROOF_RED_DARK)
    cv.rect(84, 30, 5, 12, VL_STONE_DARK)
    for sy, sx in ((27, 86), (24, 88), (22, 90)):
        cv.ellipse(sx, sy, 2, 1, VL_PLASTER_SHADE)
    # Warm arched bread oven mouth.
    cv.rect(72, 49, 12, 11, VL_STONE_DARK)
    cv.rect(74, 51, 8, 9, VL_FIRE)
    cv.rect(76, 54, 4, 5, VL_GLOW)
    # Farm Granary (lower-left, area FarmGranary: 26 92 36 26).
    cv.rect(28, 100, 32, 18, VL_TIMBER_LIGHT)
    for x in range(30, 60, 4):
        cv.vline(x, 100, 117, VL_TIMBER)
    for i in range(9):
        cv.hline(25 + i, 62 - i, 100 - i, VL_THATCH if i % 2 == 0 else VL_THATCH_DARK)
    cv.rect(39, 106, 10, 12, VL_TIMBER)
    cv.rect(41, 108, 6, 10, VL_WHEAT)
    # Town Fountain (centre plaza, area TownFountain: 124 64 26 20).
    cv.ellipse(137, 79, 12, 5, VL_STONE_DARK)
    cv.ellipse(137, 78, 11, 4, VL_STONE)
    cv.ellipse(137, 78, 9, 3, VL_WATER)
    cv.rect(135, 69, 4, 9, VL_STONE_LIGHT)
    cv.hline(133, 140, 72, VL_STONE)
    for px, py in ((137, 67), (135, 68), (139, 68), (134, 71), (140, 71), (133, 75), (141, 75)):
        cv.put(px, py, VL_WATER_LIGHT)
    # Village Cottages (lower-centre, area VillageCottages: 116 96 42 22).
    for cx in (118, 138):
        cv.rect(cx, 104, 18, 14, VL_PLASTER)
        cv.hline(cx, cx + 17, 117, VL_PLASTER_SHADE)
        for i in range(7):
            cv.hline(cx - 2 + i, cx + 19 - i, 104 - i, VL_THATCH if i % 2 == 0 else VL_THATCH_DARK)
        cv.rect(cx + 3, 108, 4, 4, VL_GLOW)
        cv.rect(cx + 10, 109, 5, 9, VL_TIMBER)
    # Village Tavern (upper-right, area TavernHearth: 178 34 34 28).
    cv.rect(180, 42, 30, 18, VL_PLASTER)
    cv.vline(188, 42, 59, VL_TIMBER)
    cv.vline(202, 42, 59, VL_TIMBER)
    cv.hline(180, 209, 50, VL_TIMBER)
    for i in range(10):
        cv.hline(177 + i, 212 - i, 42 - i, VL_ROOF_BLUE if i % 2 == 0 else VL_ROOF_BLUE_DARK)
    cv.rect(191, 51, 8, 9, VL_TIMBER)
    cv.rect(182, 44, 5, 5, VL_GLOW)
    cv.rect(204, 44, 5, 5, VL_GLOW)
    # Sheriff's Post & Jail (lower-right, area SheriffJail: 192 92 34 24).
    cv.rect(194, 98, 30, 18, VL_STONE)
    cv.hline(194, 223, 115, VL_STONE_DARK)
    cv.rect(192, 94, 34, 4, VL_STONE_LIGHT)
    for bx in range(194, 224, 6):
        cv.rect(bx, 91, 4, 3, VL_STONE_LIGHT)
    cv.rect(198, 104, 7, 12, VL_TIMBER)
    cv.rect(209, 103, 11, 8, VL_IRON)
    for bar_x in (211, 214, 217):
        cv.vline(bar_x, 103, 110, VL_STONE_LIGHT)
    # Pine grove along the east edge (quiet dark backdrop behind the Village HUD panel).
    for tx, ty, h in ((244, 52, 22), (260, 46, 26), (278, 54, 24), (296, 48, 28), (310, 58, 22),
                      (250, 86, 26), (270, 82, 28), (290, 90, 24), (308, 84, 28)):
        cv.rect(tx - 1, ty + h - 4, 3, 5, VL_TIMBER)
        for row in range(h):
            half = 1 + (row * 7) // h
            c = VL_PINE if row % 3 != 0 else VL_PINE_DARK
            cv.hline(tx - half, tx + half, ty + row, c)
    cv.rect(0, 124, W, 2, VL_GRASS_DARK)
    return cv


# =============================================================================
# Caustic Grog (P50-28): Saltglass Stockade, a damp seaside stone prison gallery. The tarred
# grog barrel steams green fumes on the left; arched barred sea-windows span the gallery; on
# the right, Ivo's iron cell door holds a heavy lock sprite that dissolves under the grog.
# =============================================================================

CG_DARK = (16, 24, 24)
CG_STONE, CG_STONE_DARK, CG_STONE_LIGHT = (76, 90, 88), (52, 64, 64), (108, 122, 118)
CG_MOSS = (58, 92, 66)
CG_FLOOR, CG_FLOOR_DARK, CG_JOINT = (64, 74, 74), (48, 56, 58), (32, 40, 42)
CG_SEA, CG_SEA_NIGHT = (28, 56, 68), (18, 34, 46)
CG_BARREL, CG_BARREL_DARK = (74, 54, 40), (48, 34, 26)
CG_IRON, CG_IRON_LIGHT = (40, 46, 50), (96, 108, 114)
CG_ACID, CG_ACID_BRIGHT = (86, 206, 82), (168, 244, 124)
CG_LAMP, CG_LAMP_HOT = (218, 152, 54), (252, 224, 128)
LOCK_W, LOCK_H = 20, 22


def grog_backdrop() -> Canvas:
    rng = random.Random(2303)
    cv = Canvas(W, H, CG_DARK)
    # Damp salt-crusted limestone wall (y=0..88).
    for y in range(0, 88):
        course = y // 7
        for x in range(W):
            joint = y % 7 == 6 or (x + (course % 2) * 9) % 18 == 0
            c = CG_JOINT if joint else (CG_STONE_DARK if (x // 18 + course) % 3 == 0 else CG_STONE)
            cv.put(x, y, c)
    # Salt crust and moss streaks near damp seams.
    for _ in range(130):
        x, y = rng.randrange(0, W), rng.randrange(6, 86)
        cv.put(x, y, CG_MOSS if rng.random() < 0.55 else CG_STONE_LIGHT)
    # Vaulted ceiling arch ribs.
    cv.rect(0, 0, W, 6, CG_STONE_DARK)
    cv.hline(0, W - 1, 6, CG_STONE_LIGHT)
    for rx in (16, 94, 174, 236):
        cv.rect(rx, 6, 6, 82, CG_STONE_DARK)
        cv.vline(rx, 6, 87, CG_STONE_LIGHT)
    # Two barred sea-windows looking over dark harbour waters.
    for wx in (112, 188):
        cv.rect(wx, 18, 36, 30, CG_STONE_DARK)
        cv.rect(wx + 2, 20, 32, 26, CG_SEA_NIGHT)
        cv.rect(wx + 2, 36, 32, 10, CG_SEA)
        cv.hline(wx + 2, wx + 33, 36, CG_STONE_LIGHT)
        for bx in range(wx + 8, wx + 32, 7):
            cv.vline(bx, 20, 45, CG_IRON)
        cv.hline(wx + 2, wx + 33, 32, CG_IRON)
    # Flickering oil wall sconces.
    for lx in (88, 168, 228):
        cv.rect(lx, 34, 4, 8, CG_IRON)
        cv.rect(lx, 29, 4, 5, CG_LAMP)
        cv.rect(lx + 1, 27, 2, 4, CG_LAMP_HOT)
    # Tarred dockmaster's grog barrel on the left (area GrogBarrel: 44 58 34 32).
    cv.rect(48, 64, 26, 24, CG_BARREL)
    for x in range(52, 74, 5):
        cv.vline(x, 64, 87, CG_BARREL_DARK)
    for hy in (68, 82):
        cv.rect(47, hy, 28, 3, CG_IRON)
        cv.hline(47, 74, hy, CG_IRON_LIGHT)
    # Acid green grog froth and rising fumes from the bung.
    cv.ellipse(61, 63, 10, 2, CG_ACID)
    for fx, fy in ((56, 59), (60, 56), (64, 58), (61, 52), (58, 54), (66, 55)):
        cv.rect(fx, fy, 2, 2, CG_ACID_BRIGHT if (fx + fy) % 2 else CG_ACID)
    cv.rect(50, 88, 5, 3, CG_BARREL_DARK)
    cv.rect(67, 88, 5, 3, CG_BARREL_DARK)
    # Ivo's iron-barred cell on the right (x=244..312, y=18..88).
    cv.rect(244, 18, 68, 70, CG_DARK)
    cv.rect(242, 16, 72, 4, CG_STONE_LIGHT)
    for bx in range(250, 310, 8):
        cv.rect(bx, 20, 3, 68, CG_IRON)
        cv.vline(bx, 20, 87, CG_IRON_LIGHT)
    for hy in (36, 62):
        cv.rect(244, hy, 68, 3, CG_IRON)
        cv.hline(244, 311, hy, CG_IRON_LIGHT)
    # Flagstone gallery floor (y=88..125) with acid-pitted puddles near the barrel.
    for y in range(88, 126):
        row = (y - 88) // 6
        for x in range(W):
            joint = (y - 88) % 6 == 5 or (x + (row % 2) * 8) % 16 == 0
            c = CG_JOINT if joint else (CG_FLOOR if (x // 16 + row) % 2 == 0 else CG_FLOOR_DARK)
            cv.put(x, y, c)
    cv.ellipse(62, 92, 12, 3, CG_ACID)
    cv.ellipse(60, 92, 6, 1, CG_ACID_BRIGHT)
    cv.rect(0, 124, W, 2, CG_JOINT)
    return cv


def cell_lock_sheet() -> Canvas:
    """Two 20x22 frames over `area CellLock: 248 62 20 22`: intact iron lock, then dissolved."""
    cv = Canvas(LOCK_W * 2, LOCK_H, CLEAR)
    # Frame 0: heavy iron shackle and padlock plate with keyhole.
    cv.rect(4, 2, 12, 7, CG_IRON_LIGHT)
    cv.rect(7, 4, 6, 5, CLEAR)
    cv.rect(2, 9, 16, 12, CG_IRON)
    cv.hline(2, 17, 9, CG_IRON_LIGHT)
    cv.vline(2, 9, 20, CG_IRON_LIGHT)
    cv.rect(9, 13, 2, 4, CG_DARK)
    cv.put(9, 12, CG_DARK)
    # Frame 1: corroded broken hasp and sizzling green grog fumes.
    ox = LOCK_W
    cv.rect(ox + 4, 3, 4, 6, CG_IRON_LIGHT)
    cv.rect(ox + 12, 3, 4, 5, CG_IRON)
    for x, y in ((ox + 6, 11), (ox + 10, 13), (ox + 13, 10), (ox + 8, 16), (ox + 12, 18)):
        cv.rect(x, y, 2, 2, CG_ACID)
    for x, y in ((ox + 8, 9), (ox + 11, 14), (ox + 9, 19)):
        cv.put(x, y, CG_ACID_BRIGHT)
    return cv


# =============================================================================
# The Castle Fire Escape (P50-15): Hollin Keep Gallery, a torch-lit stone castle corridor.
# Rainwater trough on the left (87, 82), pitch torch in an iron bracket (123, 76), a long
# moth-eaten crimson hunting tapestry (144..248) over dry rushes, and masonry hiding the east
# escape door behind DoorMark (268, 107).
# =============================================================================

FE_DARK = (18, 14, 14)
FE_STONE, FE_STONE_DARK, FE_STONE_LIGHT = (82, 76, 74), (56, 52, 52), (112, 106, 102)
FE_FLOOR, FE_FLOOR_DARK, FE_JOINT = (68, 62, 58), (52, 48, 46), (34, 30, 30)
FE_RUSH, FE_RUSH_DARK = (168, 138, 72), (122, 96, 46)
FE_WATER, FE_WATER_LIGHT = (56, 118, 166), (138, 194, 224)
FE_IRON, FE_IRON_LIGHT = (40, 42, 46), (92, 96, 102)
FE_FLAME, FE_FLAME_MID, FE_FLAME_HOT = (206, 62, 24), (242, 136, 38), (254, 220, 108)
FE_TAP_RED, FE_TAP_DARK = (144, 42, 42), (98, 26, 28)
FE_TAP_GOLD, FE_TAP_GREEN = (208, 168, 70), (62, 98, 58)
FE_ARCH_SHADOW = (38, 34, 36)
FE_DOOR, FE_DOOR_DARK, FE_DOOR_RIM = (98, 66, 38), (64, 42, 24), (126, 86, 50)
FE_ASH, FE_CHAR = (76, 70, 68), (28, 24, 24)
FE_PANEL_W, FE_PANEL_H = 36, 68


def _paint_fire_escape_cloth_strip() -> Canvas:
    """Continuous 4-cell crimson hunting tapestry and dry rushes spanning x=142..286, y=32..100."""
    rng = random.Random(2503)
    strip = Canvas(FE_PANEL_W * 4, FE_PANEL_H, CLEAR)
    # Wall hanging (y_local=3..53 corresponds to y=35..85 art; width 140 from x_local=2..141).
    strip.rect(2, 3, 140, 50, FE_TAP_RED)
    strip.rect(4, 5, 136, 2, FE_TAP_GOLD)
    strip.rect(4, 49, 136, 2, FE_TAP_GOLD)
    strip.rect(4, 5, 2, 46, FE_TAP_GOLD)
    strip.rect(138, 5, 2, 46, FE_TAP_GOLD)
    for x in range(10, 134, 12):
        strip.rect(x + 2, 32, 3, 14, FE_TAP_DARK)
        strip.ellipse(x + 3, 24, 5, 8, FE_TAP_GREEN)
        strip.put(x + 3, 20, FE_TAP_GOLD)
    # Stylized woven stag silhouette in TapestryMid (x_local=46..64).
    strip.rect(46, 28, 14, 7, FE_TAP_GOLD)
    strip.rect(47, 35, 2, 8, FE_TAP_GOLD)
    strip.rect(57, 35, 2, 8, FE_TAP_GOLD)
    strip.rect(58, 22, 4, 7, FE_TAP_GOLD)
    strip.line(60, 22, 64, 16, FE_TAP_GOLD)
    strip.line(59, 22, 56, 17, FE_TAP_GOLD)
    for x in range(6, 138, 8):
        strip.vline(x, 7, 48, FE_TAP_DARK)
    for x in range(2, 142, 3):
        if rng.random() < 0.45:
            strip.vline(x, 52, 54, FE_TAP_DARK)
    # Dry straw rushes along the upper floor edge (y_local=56..66 -> y=88..98 art).
    for _ in range(140):
        rx = rng.randrange(1, FE_PANEL_W * 4 - 6)
        ry = rng.randrange(56, 66)
        c = FE_RUSH if rng.random() < 0.6 else FE_RUSH_DARK
        strip.hline(rx, rx + rng.randrange(2, 6), ry, c)
    return strip


def _draw_fe_flames(cv: Canvas, ox: int, seed: int) -> None:
    rng = random.Random(seed)
    for cx in (ox + 6, ox + 14, ox + 22, ox + 30):
        h = rng.randrange(22, 38)
        top = 58 - h
        for y in range(top, 64):
            w = max(2, 5 - (56 - y) // 7)
            c = FE_FLAME_HOT if y > 52 else (FE_FLAME_MID if y > top + 8 else FE_FLAME)
            cv.rect(cx - w // 2, y, w, 1, c)
    for _ in range(18):
        cv.put(ox + rng.randrange(3, FE_PANEL_W - 3), rng.randrange(12, 64), FE_FLAME_HOT)


def _draw_fe_wet(cv: Canvas, ox: int, seed: int) -> None:
    rng = random.Random(seed)
    cv.rect(ox, 56, FE_PANEL_W, 11, FE_WATER)
    for _ in range(12):
        wx = ox + rng.randrange(2, FE_PANEL_W - 6)
        wy = rng.randrange(57, 65)
        cv.hline(wx, wx + rng.randrange(3, 7), wy, FE_WATER_LIGHT)


def fire_escape_panel_sheet(cell_col: int) -> Canvas:
    """4 frames (36x68) for tapestry cell 2/3/4: cloth+rushes, burning, spent char, wet floor."""
    strip = _paint_fire_escape_cloth_strip()
    cv = Canvas(FE_PANEL_W * 4, FE_PANEL_H, CLEAR)
    src_x0 = cell_col * FE_PANEL_W
    # Frame 0: intact cloth + dry rushes.
    for y in range(FE_PANEL_H):
        for x in range(FE_PANEL_W):
            px = strip.get(src_x0 + x, y)
            if px is not None:
                cv.put(x, y, px)
    # Frame 1: burning shreds + rising flames.
    ox = FE_PANEL_W
    for y in range(4, 24):
        for x in range(2, FE_PANEL_W - 2):
            if (x + y * 3 + cell_col) % 5 == 0:
                cv.put(ox + x, y, FE_TAP_DARK)
    _draw_fe_flames(cv, ox, 2510 + cell_col)
    # Frame 2: charred soot streaks + blackened rushes on stone floor.
    ox = FE_PANEL_W * 2
    for x in (ox + 6, ox + 16, ox + 26):
        cv.rect(x, 4, 2, 10, FE_CHAR)
    for x in range(ox + 3, ox + FE_PANEL_W - 3, 5):
        cv.hline(x, x + 3, 58 + (x % 3) * 2, FE_CHAR)
        cv.hline(x + 1, x + 4, 61 + (x % 2) * 2, FE_ASH)
    # Frame 3: doused cerulean water pool on floor.
    _draw_fe_wet(cv, FE_PANEL_W * 3, 2520 + cell_col)
    return cv


def fire_escape_door_sheet() -> Canvas:
    """4 frames (36x68) for DoorPanel (cell 5): cloth curtain, open door rushes, wet, rubble."""
    strip = _paint_fire_escape_cloth_strip()
    cv = Canvas(FE_PANEL_W * 4, FE_PANEL_H, CLEAR)
    # Frame 0: tapestry tail concealing the doorway + dry rushes.
    for y in range(FE_PANEL_H):
        for x in range(FE_PANEL_W):
            px = strip.get(3 * FE_PANEL_W + x, y)
            if px is not None:
                cv.put(x, y, px)
    # Frame 1: revealed open doorway (backdrop oak door shows through wall; rushes below).
    ox = FE_PANEL_W
    rng = random.Random(2530)
    for _ in range(22):
        rx = ox + rng.randrange(2, FE_PANEL_W - 6)
        ry = rng.randrange(56, 66)
        cv.hline(rx, rx + rng.randrange(2, 5), ry, FE_RUSH_DARK)
    # Frame 2: water pooled across the escape threshold.
    _draw_fe_wet(cv, FE_PANEL_W * 2, 2531)
    # Frame 3: collapsed stone lintel rubble + charred beam X blocking DoorMark.
    ox = FE_PANEL_W * 3
    cv.rect(ox + 4, 14, 28, 42, FE_CHAR)
    for bx, by, bw, bh in ((ox + 6, 38, 12, 8), (ox + 18, 42, 12, 8), (ox + 8, 46, 20, 10), (ox + 4, 54, 28, 10)):
        cv.rect(bx, by, bw, bh, FE_STONE_DARK)
        cv.hline(bx, bx + bw - 1, by, FE_STONE_LIGHT)
    cv.line(ox + 6, 22, ox + 29, 58, FE_DOOR)
    cv.line(ox + 29, 22, ox + 6, 58, FE_DOOR)
    return cv


def fire_escape_backdrop() -> Canvas:
    rng = random.Random(2502)
    cv = Canvas(W, H, FE_DARK)
    # Castle stone gallery wall (y=0..88) with dressed limestone blocks.
    for y in range(0, 88):
        course = y // 8
        for x in range(W):
            joint = y % 8 == 7 or (x + (course % 2) * 10) % 20 == 0
            c = FE_JOINT if joint else (FE_STONE_DARK if (x // 20 + course) % 3 == 0 else FE_STONE)
            cv.put(x, y, c)
    # Gothic pointed vault ceiling and stone pilasters.
    cv.rect(0, 0, W, 10, FE_STONE_DARK)
    cv.hline(0, W - 1, 10, FE_STONE_LIGHT)
    for px in (18, 104, 290):
        cv.rect(px, 10, 8, 78, FE_STONE_DARK)
        cv.vline(px, 10, 87, FE_STONE_LIGHT)
        cv.vline(px + 7, 10, 87, FE_JOINT)
    # Narrow gothic arrow-slit windows high on the left and far right.
    for wx in (44, 306):
        cv.rect(wx, 18, 8, 26, FE_DARK)
        cv.hline(wx - 1, wx + 8, 17, FE_STONE_LIGHT)
        cv.vline(wx - 1, 18, 43, FE_STONE_LIGHT)
        cv.vline(wx + 8, 18, 43, FE_STONE_DARK)
    # Stone rainwater trough on the left (area Trough: 70 68 34 22, above TroughMark).
    cv.rect(72, 72, 30, 16, FE_STONE_LIGHT)
    cv.rect(74, 74, 26, 12, FE_STONE_DARK)
    cv.rect(75, 75, 24, 5, FE_WATER)
    cv.hline(77, 94, 76, FE_WATER_LIGHT)
    cv.hline(72, 101, 87, FE_JOINT)
    # Pitch torch in an iron bracket (area WallTorch: 116 46 16 34, above TorchMark).
    # Warm glow halo on the masonry behind the flame.
    for dy in range(-14, 15):
        for dx in range(-16, 17):
            if dx * dx + dy * dy < 210 and (dx + dy) % 2 == 0:
                px, py = 124 + dx, 54 + dy
                if 11 <= py < 86 and cv.get(px, py) in (FE_STONE, FE_STONE_DARK):
                    cv.put(px, py, FE_STONE_LIGHT)
    cv.rect(121, 62, 6, 4, FE_IRON)
    cv.rect(123, 56, 3, 18, FE_IRON_LIGHT)
    cv.rect(121, 51, 7, 6, FE_FLAME)
    cv.rect(122, 48, 5, 6, FE_FLAME_MID)
    cv.rect(123, 47, 3, 4, FE_FLAME_HOT)
    # Iron tapestry rod spanning cells 2..5 (bare scorched masonry underneath when tapestry burns).
    cv.rect(142, 32, 144, 3, FE_IRON_LIGHT)
    for hx in (152, 176, 200, 224, 248, 272):
        cv.rect(hx, 35, 2, 3, FE_IRON)
    # Concealed oak-and-iron escape doorway in cell 5 (x=254..282, revealed once cell 4 burns).
    cv.rect(254, 42, 28, 44, FE_ARCH_SHADOW)
    cv.rect(256, 44, 24, 42, FE_DOOR)
    for dx in range(260, 280, 5):
        cv.vline(dx, 44, 85, FE_DOOR_DARK)
    cv.hline(256, 279, 44, FE_DOOR_RIM)
    cv.rect(256, 54, 16, 3, FE_IRON)
    cv.rect(256, 70, 16, 3, FE_IRON)
    cv.rect(274, 62, 3, 4, FE_TAP_GOLD)
    cv.rect(254, 86, 28, 2, FE_STONE_DARK)
    # Flagstone gallery floor (y=88..125); panel parts draw rushes/fire/ash/water per cell.
    for y in range(88, 126):
        row = (y - 88) // 6
        for x in range(W):
            joint = (y - 88) % 6 == 5 or (x + (row % 2) * 9) % 18 == 0
            c = FE_JOINT if joint else (FE_FLOOR if (x // 18 + row) % 2 == 0 else FE_FLOOR_DARK)
            cv.put(x, y, c)
    cv.rect(0, 124, W, 2, FE_JOINT)
    return cv


# =============================================================================
# The Larkspur Observatory (P50-16): a nocturnal alpine observatory cutaway under a starry
# indigo sky. Upper level: CablePlatform (84, 104) through GeneratorShed (219, 104); lower
# working floor: Library (84, 119) through Archive, TelescopeFloor, Dome, and ruby-lit Darkroom.
# =============================================================================

OB_NIGHT_TOP, OB_NIGHT_LOW = (14, 18, 40), (28, 38, 72)
OB_STAR, OB_MOON = (232, 236, 248), (242, 236, 200)
OB_PEAK_FAR, OB_PEAK_NEAR, OB_SNOW = (34, 46, 74), (24, 32, 54), (186, 198, 218)
OB_STONE, OB_STONE_DARK, OB_STONE_LIGHT = (90, 96, 108), (62, 68, 78), (132, 138, 150)
OB_DOME, OB_DOME_SHADE, OB_DOME_SLIT = (204, 210, 218), (144, 152, 166), (22, 28, 48)
OB_BRASS, OB_BRASS_DARK = (212, 174, 78), (148, 114, 46)
OB_WARM, OB_WARM_DIM = (232, 196, 118), (138, 104, 62)
OB_RUBY, OB_RUBY_DARK = (176, 36, 44), (92, 20, 28)
OB_TIMBER, OB_FLOOR, OB_FLOOR_DARK = (74, 52, 38), (58, 56, 62), (42, 42, 48)
OB_PAPER, OB_BLUEPRINT = (234, 228, 212), (82, 132, 178)
OB_DARK = (16, 18, 24)


def observatory_backdrop() -> Canvas:
    rng = random.Random(3303)
    cv = Canvas(W, H, OB_DARK)
    # Starry alpine night sky (y=0..64).
    cv.dither_band(0, 64, OB_NIGHT_TOP, OB_NIGHT_LOW)
    for _ in range(85):
        sx, sy = rng.randrange(0, W), rng.randrange(2, 56)
        cv.put(sx, sy, OB_STAR if rng.random() < 0.7 else OB_MOON)
    # Crescent moon in upper left.
    cv.ellipse(38, 18, 7, 7, OB_MOON)
    cv.ellipse(41, 16, 6, 6, OB_NIGHT_TOP)
    # Jagged alpine ridge silhouette with snow caps.
    for x in range(W):
        far = 36 + int(14 * abs(((x / 46.0) % 2) - 1))
        near = 48 + int(10 * abs(((x / 31.0) % 2) - 1))
        for y in range(far, 68):
            cv.put(x, y, OB_SNOW if y < far + 3 and far < 42 else OB_PEAK_FAR)
        for y in range(near, 68):
            cv.put(x, y, OB_PEAK_NEAR)
    # Cable-car pylon and diagonal cables leading to CablePlatform on the far left.
    cv.vline(24, 42, 92, OB_STONE_LIGHT)
    cv.vline(30, 42, 92, OB_STONE_DARK)
    cv.hline(20, 34, 44, OB_STONE_LIGHT)
    cv.line(0, 56, 72, 74, OB_STONE_LIGHT)
    cv.line(0, 62, 72, 80, OB_STONE_DARK)
    # Hanging cable car cabin.
    cv.rect(42, 66, 16, 11, OB_STONE_LIGHT)
    cv.rect(44, 68, 12, 5, OB_WARM)
    cv.vline(50, 60, 66, OB_STONE_LIGHT)
    # Iconic white-and-brass Observatory Dome rising over TelescopeFloor/Dome (x=152..214).
    for dy in range(-28, 1):
        half = int((28 * 28 - dy * dy) ** 0.5 * 1.05)
        y = 58 + dy
        cv.hline(182 - half, 182 + half, y, OB_DOME)
        cv.hline(182 + half - max(half // 3, 2), 182 + half, y, OB_DOME_SHADE)
    # Open dome slit and brass refractor telescope tube pointing into the stars.
    cv.rect(176, 31, 10, 27, OB_DOME_SLIT)
    for i in range(18):
        cv.rect(180 + i // 2, 48 - i, 4, 2, OB_BRASS if i % 3 else OB_BRASS_DARK)
    cv.rect(152, 56, 62, 4, OB_BRASS_DARK)
    cv.hline(152, 213, 56, OB_BRASS)
    # Main alpine station cutaway: 6 bays wide (x=66..238), upper floor (y=60..92) and working floor (y=92..124).
    cv.rect(64, 60, 178, 66, OB_STONE_DARK)
    cv.hline(64, 241, 60, OB_STONE_LIGHT)
    cv.hline(64, 241, 91, OB_STONE_LIGHT)
    cv.hline(64, 241, 92, OB_STONE)
    # Six room bays along the upper walkway (CablePlatform, Stair, Terrace, MessHall, Dormitory, GeneratorShed).
    bays = [70, 97, 124, 151, 178, 205]
    for idx, bx in enumerate(bays):
        bw = 25
        # Upper room backdrop (y=62..90).
        if idx == 2:
            # Open stargazing Terrace with iron rail.
            cv.rect(bx, 62, bw, 28, OB_NIGHT_LOW)
            cv.hline(bx, bx + bw - 1, 82, OB_STONE_LIGHT)
            for rx in range(bx + 2, bx + bw, 4):
                cv.vline(rx, 82, 89, OB_STONE_LIGHT)
        elif idx == 3:
            # Warm-lit Mess Hall with table and hanging lamp.
            cv.rect(bx, 62, bw, 28, OB_WARM_DIM)
            cv.rect(bx + 8, 64, 9, 4, OB_WARM)
            cv.rect(bx + 4, 82, 17, 4, OB_TIMBER)
        elif idx == 4:
            # Dormitory bunk beds.
            cv.rect(bx, 62, bw, 28, OB_STONE)
            cv.rect(bx + 4, 72, 16, 4, OB_TIMBER)
            cv.rect(bx + 4, 82, 16, 4, OB_TIMBER)
            cv.rect(bx + 5, 70, 5, 2, OB_PAPER)
            cv.rect(bx + 5, 80, 5, 2, OB_PAPER)
        elif idx == 5:
            # Generator Shed with humming brass dynamo coils.
            cv.rect(bx, 62, bw, 28, OB_STONE_DARK)
            cv.rect(bx + 4, 72, 16, 14, OB_BRASS_DARK)
            for gx in range(bx + 6, bx + 19, 3):
                cv.vline(gx, 74, 84, OB_BRASS)
        elif idx == 1:
            # Stone Staircase.
            cv.rect(bx, 62, bw, 28, OB_STONE)
            for s in range(5):
                cv.rect(bx + 3 + s * 4, 86 - s * 4, 6, 4, OB_STONE_LIGHT)
        else:
            # Cable Platform landing.
            cv.rect(bx, 62, bw, 28, OB_STONE)
            cv.rect(bx + 4, 68, 16, 14, OB_NIGHT_LOW)
        # Lower working floor bay (y=94..123): Library, Office, Archive, TelescopeFloor, Dome, Darkroom.
        if idx == 0:
            # Library bookshelves.
            cv.rect(bx, 94, bw, 29, OB_TIMBER)
            for sy in (98, 106, 114):
                cv.hline(bx + 2, bx + bw - 3, sy, OB_BRASS_DARK)
                for kx in range(bx + 3, bx + bw - 4, 3):
                    cv.rect(kx, sy - 4, 2, 4, OB_BLUEPRINT if kx % 2 else OB_WARM)
        elif idx == 1:
            # Director Halloran's Office.
            cv.rect(bx, 94, bw, 29, OB_STONE)
            cv.rect(bx + 4, 108, 16, 6, OB_TIMBER)
            cv.rect(bx + 8, 97, 8, 7, OB_WARM)
        elif idx == 2:
            # Plate Archive cabinets (ExposureSlip sits at 137, 118).
            cv.rect(bx, 94, bw, 29, OB_STONE)
            for sy in (98, 104):
                cv.rect(bx + 3, sy, 18, 4, OB_BLUEPRINT)
            cv.rect(bx + 7, 112, 10, 6, OB_PAPER)
            cv.hline(bx + 9, bx + 15, 115, OB_STONE_DARK)
        elif idx == 3:
            # Telescope Floor & observing logbook desk (TelescopeLog sits at 164, 118).
            cv.rect(bx, 94, bw, 29, OB_STONE_DARK)
            cv.rect(bx + 9, 94, 7, 16, OB_BRASS_DARK)
            cv.rect(bx + 6, 112, 12, 6, OB_PAPER)
            cv.vline(bx + 12, 112, 117, OB_BRASS_DARK)
        elif idx == 4:
            # Dome base pier.
            cv.rect(bx, 94, bw, 29, OB_STONE_DARK)
            cv.rect(bx + 6, 94, 13, 18, OB_STONE_LIGHT)
            cv.hline(bx + 4, bx + 20, 104, OB_BRASS)
        else:
            # Ruby-lit Photographic Darkroom (StainedGlove sits at 218, 118).
            cv.rect(bx, 94, bw, 29, OB_RUBY_DARK)
            cv.rect(bx + 9, 96, 6, 4, OB_RUBY)
            cv.rect(bx + 3, 106, 18, 4, OB_STONE_LIGHT)
            cv.rect(bx + 7, 112, 10, 6, OB_PAPER)
            cv.rect(bx + 10, 114, 4, 3, OB_TIMBER)
    # Exterior snow slopes flanking the station (x=0..63 and x=242..319).
    for y in range(68, 126):
        c = OB_FLOOR if y < 104 else OB_FLOOR_DARK
        cv.hline(0, 63, y, c)
        cv.hline(242, W - 1, y, c)
    for y in range(68, 86):
        span = (86 - y) * 3
        cv.hline(0, min(63, span), y, OB_SNOW)
        cv.hline(max(242, W - 1 - span), W - 1, y, OB_SNOW)
    cv.rect(0, 124, W, 2, OB_DARK)
    return cv


# =============================================================================
# The Donkey of Lamp Point (P50-09): two scenes.
# 1) Lamp Point: windswept headland with lighthouse, sea cliffs, mooring post (141, 82),
#    propped cellar hatch (195, 82), and a rusted anchor sprite (102..126, 106..122).
# 2) Wreckers Cellar: vaulted smugglers' stone cellar lit from the steps, with a rotted sea
#    chest (159, 82) and the wreckers' reef chart scratched into the stone wall (204, 76).
# =============================================================================

LP_SKY_TOP, LP_SKY_LOW = (78, 126, 178), (158, 194, 218)
LP_CLOUD, LP_SEA, LP_SEA_LIGHT = (234, 238, 242), (44, 96, 144), (118, 176, 208)
LP_CLIFF, LP_CLIFF_DARK = (114, 106, 98), (78, 72, 68)
LP_TURF, LP_TURF_ALT, LP_TURF_DARK = (86, 138, 64), (74, 124, 56), (48, 86, 40)
LP_THRIFT = (218, 124, 152)
LP_PATH, LP_PATH_DARK = (156, 132, 92), (116, 96, 66)
LP_LIGHTHOUSE, LP_LH_SHADE, LP_LH_RED = (232, 228, 216), (186, 182, 170), (188, 52, 44)
LP_WOOD, LP_WOOD_DARK, LP_WOOD_LIGHT = (118, 82, 48), (76, 50, 30), (156, 114, 72)
LP_RUST, LP_RUST_LIGHT, LP_ROPE = (118, 64, 42), (162, 92, 58), (206, 180, 124)
LP_STONE, LP_STONE_DARK, LP_STONE_LIGHT = (82, 80, 78), (54, 54, 56), (118, 116, 112)
LP_SAND, LP_CHALK, LP_DARK = (210, 186, 130), (222, 224, 216), (20, 22, 24)
ANCHOR_W, ANCHOR_H = 24, 16


def lamp_point_backdrop() -> Canvas:
    rng = random.Random(2909)
    cv = Canvas(W, H, LP_TURF_DARK)
    # Windswept coastal sky and gulls.
    cv.dither_band(0, 54, LP_SKY_TOP, LP_SKY_LOW)
    for cx, cy, r in ((110, 14, 12), (220, 10, 10), (288, 18, 8)):
        cv.ellipse(cx, cy, r, 3, LP_CLOUD)
        cv.ellipse(cx + r // 2, cy + 1, r - 3, 2, LP_CLOUD)
    for gx, gy in ((152, 24), (168, 19), (242, 28)):
        cv.put(gx - 2, gy, LP_CLIFF_DARK)
        cv.put(gx - 1, gy - 1, LP_CLIFF_DARK)
        cv.put(gx, gy, LP_CLIFF_DARK)
        cv.put(gx + 1, gy - 1, LP_CLIFF_DARK)
        cv.put(gx + 2, gy, LP_CLIFF_DARK)
    # Open sea horizon on the right and east headland cliffs.
    cv.rect(0, 50, W, 24, LP_SEA)
    cv.hline(0, W - 1, 50, LP_SEA_LIGHT)
    for _ in range(36):
        x, y = rng.randrange(160, W - 4), rng.randrange(52, 72)
        cv.hline(x, x + rng.randrange(2, 5), y, LP_SEA_LIGHT)
    # Cliff face falling east into the sea.
    for y in range(62, 92):
        edge = 244 + (y - 62) // 2
        cv.hline(edge, W - 1, y, LP_CLIFF if y % 4 else LP_CLIFF_DARK)
    # Coastal turf across the headland (y=66..125).
    for y in range(66, 126):
        right = 244 + max(0, (y - 66) // 2) if y < 92 else W
        c = LP_TURF if ((y - 66) // 8) % 2 == 0 else LP_TURF_ALT
        if y >= 114:
            c = LP_TURF_DARK
        cv.hline(0, min(right, W - 1), y, c)
    # Pink sea-thrift blossoms and dark grass tufts.
    for _ in range(200):
        x, y = rng.randrange(0, 260), rng.randrange(68, 123)
        if cv.get(x, y) in (LP_TURF, LP_TURF_ALT, LP_TURF_DARK):
            cv.put(x, y, LP_THRIFT if rng.random() < 0.25 else LP_TURF_DARK)
    # Lighthouse tower on the west ridge (x=18..48, y=10..74).
    for y in range(28, 74):
        half = 6 + (y - 28) // 8
        cv.hline(32 - half, 32 + half, y, LP_LIGHTHOUSE)
        cv.hline(32 + half - 3, 32 + half, y, LP_LH_SHADE)
        if y in (40, 56):
            cv.hline(32 - half, 32 + half, y, LP_LH_RED)
            cv.hline(32 - half, 32 + half, y + 1, LP_LH_RED)
    cv.rect(25, 22, 15, 6, LP_LH_RED)
    cv.rect(27, 23, 11, 4, LP_CLOUD)
    for i in range(6):
        cv.hline(26 + i, 38 - i, 21 - i, LP_LH_RED)
    # Dirt footpath along PointPath -> FallMark -> TetherCenter -> HatchMark.
    for y in range(88, 100):
        cv.hline(52, 212, y, LP_PATH if (y % 3) else LP_PATH_DARK)
    # Mooring post at (141, 82) (area MooringPost: 135 66 12 24).
    cv.rect(138, 69, 6, 18, LP_WOOD)
    cv.vline(138, 69, 86, LP_WOOD_LIGHT)
    cv.vline(143, 69, 86, LP_WOOD_DARK)
    cv.hline(137, 144, 68, LP_WOOD_LIGHT)
    for ry in (74, 76, 78):
        cv.hline(137, 144, ry, LP_ROPE)
    # Propped wooden cellar hatch at (195, 82) (area CellarHatch: 180 70 30 20).
    cv.rect(182, 78, 26, 10, LP_DARK)
    cv.rect(180, 77, 30, 2, LP_WOOD_DARK)
    cv.rect(180, 87, 30, 2, LP_WOOD_DARK)
    # Propped-open hatch lid angled up behind the dark opening.
    for i in range(8):
        cv.hline(182 + i // 2, 207 - i // 2, 77 - i, LP_WOOD if i % 2 == 0 else LP_WOOD_LIGHT)
    cv.vline(205, 71, 80, LP_WOOD_LIGHT)
    cv.rect(0, 124, W, 2, LP_TURF_DARK)
    return cv


def old_anchor_sheet() -> Canvas:
    """Two 24x16 frames over `area OldAnchor: 102 106 24 16`: sunk in thrift, then heaved with rope."""
    cv = Canvas(ANCHOR_W * 2, ANCHOR_H, CLEAR)
    for f in range(2):
        ox = f * ANCHOR_W
        dy = 0 if f == 0 else -2
        # Anchor shank, stock bar, and curved flukes.
        cv.rect(ox + 11, 3 + dy, 2, 10, LP_RUST)
        cv.vline(ox + 11, 3 + dy, 12 + dy, LP_RUST_LIGHT)
        cv.hline(ox + 7, ox + 16, 5 + dy, LP_RUST_LIGHT)
        cv.hline(ox + 6, ox + 17, 12 + dy, LP_RUST)
        cv.line(ox + 6, 12 + dy, ox + 3, 9 + dy, LP_RUST_LIGHT)
        cv.line(ox + 17, 12 + dy, ox + 20, 9 + dy, LP_RUST_LIGHT)
        cv.rect(ox + 10, 1 + dy, 4, 2, LP_RUST_LIGHT)
        if f == 1:
            # Rope tangled around the heaved anchor.
            cv.hline(ox + 6, ox + 19, 8 + dy, LP_ROPE)
            cv.hline(ox + 8, ox + 22, 6 + dy, LP_ROPE)
            cv.line(ox + 14, 7 + dy, ox + 23, 2, LP_ROPE)
    return cv


def wreckers_cellar_backdrop() -> Canvas:
    rng = random.Random(2910)
    cv = Canvas(W, H, LP_DARK)
    # Vaulted subterranean smugglers' stone wall (y=0..88).
    for y in range(0, 88):
        course = y // 7
        for x in range(W):
            joint = y % 7 == 6 or (x + (course % 2) * 8) % 16 == 0
            c = LP_DARK if joint else (LP_STONE_DARK if (x // 16 + course) % 3 == 0 else LP_STONE)
            cv.put(x, y, c)
    # Heavy shoring timber beams overhead and upright posts.
    cv.rect(0, 0, W, 7, LP_WOOD_DARK)
    cv.hline(0, W - 1, 6, LP_WOOD)
    for px in (20, 118, 258):
        cv.rect(px, 7, 7, 81, LP_WOOD_DARK)
        cv.vline(px + 1, 7, 87, LP_WOOD)
    # Daylight shaft pouring down stone cellar steps on the left (behind CellarSteps 87, 94).
    cv.rect(42, 0, 44, 14, LP_SKY_LOW)
    for y in range(14, 88):
        left = max(36, 42 - (y - 14) // 4)
        right = min(104, 86 + (y - 14) // 4)
        for x in range(left, right):
            if (x + y) % 2 == 0 and cv.get(x, y) in (LP_STONE, LP_STONE_DARK):
                cv.put(x, y, LP_STONE_LIGHT)
    for step in range(6):
        sy = 26 + step * 10
        sx = 44 + step * 6
        cv.rect(sx, sy, 36 - step * 3, 6, LP_STONE_LIGHT)
        cv.rect(sx, sy + 6, 36 - step * 3, 4, LP_STONE_DARK)
    # Rotted oak sea chest in the centre (area SeaChest: 144 68 30 22, behind ChestMark 159, 94).
    cv.rect(146, 74, 26, 14, LP_WOOD)
    cv.rect(144, 70, 30, 5, LP_WOOD_LIGHT)
    cv.rect(152, 70, 10, 4, LP_DARK)  # rotted hole in lid
    for hx in (149, 167):
        cv.vline(hx, 70, 87, LP_RUST)
    cv.ellipse(159, 89, 14, 3, LP_SAND)
    # Wreckers' reef chart scratched in chalk on the east cellar wall (area WreckersChart: 186 40 44 36).
    cv.rect(186, 40, 44, 36, LP_STONE_DARK)
    cv.rect(188, 42, 40, 32, LP_DARK)
    # Scratched headland coastline, reef dots, compass cross, and wreck X marks.
    cv.line(192, 66, 204, 54, LP_CHALK)
    cv.line(204, 54, 218, 52, LP_CHALK)
    cv.line(218, 52, 224, 64, LP_CHALK)
    for rx, ry in ((198, 48), (206, 46), (214, 48), (221, 56), (195, 58)):
        cv.put(rx, ry, LP_CHALK)
    # Two X wreck markers and compass rose.
    for wx, wy in ((204, 58), (216, 62)):
        cv.line(wx - 2, wy - 2, wx + 2, wy + 2, LP_RUST_LIGHT)
        cv.line(wx - 2, wy + 2, wx + 2, wy - 2, LP_RUST_LIGHT)
    cv.vline(221, 45, 51, LP_CHALK)
    cv.hline(218, 224, 48, LP_CHALK)
    # Sandy stone cellar floor (y=88..125).
    for y in range(88, 126):
        row = (y - 88) // 6
        for x in range(W):
            joint = (y - 88) % 6 == 5 or (x + (row % 2) * 8) % 16 == 0
            c = LP_DARK if joint else (LP_STONE if (x // 16 + row) % 2 == 0 else LP_STONE_DARK)
            cv.put(x, y, c)
    for _ in range(90):
        cv.put(rng.randrange(40, 260), rng.randrange(89, 122), LP_SAND)
    cv.rect(0, 124, W, 2, LP_DARK)
    return cv


# =============================================================================
# The Bell Tower (P22-03, P50-28): gothic nocturnal bell-tower base & open belfry gallery.
# =============================================================================

BT_SKY_TOP, BT_SKY_LOW = (10, 14, 34), (20, 30, 62)
BT_HILL, BT_ROOF, BT_STAR = (16, 22, 44), (10, 12, 22), (226, 232, 248)
BT_STONE, BT_STONE_DARK, BT_STONE_LIGHT = (68, 66, 76), (48, 46, 56), (96, 94, 108)
BT_JOINT, BT_DARK = (32, 30, 38), (12, 12, 18)
BT_FLOOR, BT_FLOOR_DARK = (58, 52, 56), (42, 38, 42)
BT_WOOD, BT_WOOD_DARK, BT_WOOD_LIGHT = (82, 56, 36), (54, 36, 22), (114, 78, 50)
BT_IRON, BT_IRON_LIGHT = (38, 42, 48), (88, 94, 106)
BT_BRONZE, BT_BRONZE_LIGHT, BT_BRONZE_DARK = (182, 134, 48), (222, 174, 74), (124, 86, 26)
BT_LEAF, BT_LEAF_DARK = (52, 126, 58), (34, 84, 38)
BT_COAL, BT_EMBER, BT_FLAME, BT_FLAME_HOT = (54, 50, 54), (212, 72, 24), (242, 148, 36), (254, 226, 118)
BT_VERDIGRIS = (88, 166, 138)


def _bt_stone_wall(cv: Canvas, y0: int, y1: int) -> None:
    for y in range(y0, y1):
        course = y // 8
        for x in range(W):
            joint = y % 8 == 7 or (x + (course % 2) * 10) % 20 == 0
            c = BT_JOINT if joint else (BT_STONE_DARK if (x // 20 + course) % 3 == 0 else BT_STONE)
            cv.put(x, y, c)


def bell_tower_base_backdrop() -> Canvas:
    cv = Canvas(W, H, BT_DARK)
    # Stone tower interior (y=10..98) under timber ceiling beams, flagstone floor (98..126).
    _bt_stone_wall(cv, 10, 98)
    cv.rect(0, 0, W, 10, BT_WOOD_DARK)
    cv.hline(0, W - 1, 10, BT_WOOD_LIGHT)
    for bx in range(20, W - 16, 48):
        cv.rect(bx, 2, 10, 10, BT_WOOD)
        cv.vline(bx, 2, 11, BT_WOOD_LIGHT)
    for px in (14, 104, 152, 202, 294):
        cv.rect(px, 10, 8, 88, BT_STONE_DARK)
        cv.vline(px, 10, 97, BT_STONE_LIGHT)
        cv.vline(px + 7, 10, 97, BT_JOINT)
    # Heavy arched tower door on the left (at Doorway x=78), studded oak planks.
    cv.rect(64, 48, 28, 50, BT_DARK)
    cv.ellipse(78, 48, 14, 8, BT_DARK)
    cv.rect(66, 50, 24, 48, BT_WOOD_DARK)
    cv.ellipse(78, 50, 12, 6, BT_WOOD_DARK)
    for dx in range(70, 90, 5):
        cv.vline(dx, 46, 97, BT_WOOD)
    cv.rect(66, 62, 14, 2, BT_IRON)
    cv.rect(66, 82, 14, 2, BT_IRON)
    # Hanging iron lantern beside the doorway (area Lantern: 80 64 14 22 at 87, 76).
    for dy in range(-12, 13):
        for dx in range(-12, 13):
            if dx * dx + dy * dy < 150 and (dx + dy) % 2 == 0:
                px, py = 87 + dx, 75 + dy
                if 12 <= py < 96 and cv.get(px, py) in (BT_STONE, BT_STONE_DARK):
                    cv.put(px, py, BT_STONE_LIGHT)
    cv.rect(86, 64, 2, 5, BT_IRON_LIGHT)
    cv.rect(83, 69, 8, 13, BT_IRON)
    cv.rect(84, 71, 6, 9, BT_EMBER)
    cv.rect(85, 73, 4, 6, BT_FLAME)
    cv.rect(86, 74, 2, 3, BT_FLAME_HOT)
    # Iron-barred archway wound with creeping ivy (area Ivy: 164 42 26 54 at 177, 70).
    cv.rect(164, 44, 26, 54, BT_DARK)
    cv.ellipse(177, 44, 13, 6, BT_STONE_DARK)
    cv.rect(166, 46, 22, 52, BT_SKY_TOP)
    for bx in range(167, 189, 5):
        cv.vline(bx, 46, 97, BT_IRON_LIGHT)
    cv.hline(165, 188, 56, BT_IRON_LIGHT)
    cv.hline(165, 188, 76, BT_IRON_LIGHT)
    rng = random.Random(2203)
    for i in range(14):
        vy = 47 + i * 3
        vx = 177 + (-5 + (i % 3) * 4 if i % 2 == 0 else -3 + (i % 4) * 3)
        cv.line(177, vy, vx, vy + 3, BT_LEAF_DARK)
        cv.ellipse(vx, vy + 2, 3, 2, BT_LEAF if rng.random() < 0.7 else BT_LEAF_DARK)
    # Vaulted stairwell masonry frame on the right (Stairwell sprite fills opening).
    cv.rect(214, 50, 34, 48, BT_STONE_DARK)
    cv.hline(214, 247, 50, BT_STONE_LIGHT)
    # Flagstone chamber floor (y=98..125).
    for y in range(98, 126):
        row = (y - 98) // 7
        for x in range(W):
            joint = (y - 98) % 7 == 6 or (x + (row % 2) * 11) % 22 == 0
            c = BT_JOINT if joint else (BT_FLOOR if (x // 22 + row) % 2 == 0 else BT_FLOOR_DARK)
            cv.put(x, y, c)
    cv.rect(0, 124, W, 2, BT_JOINT)
    return cv


def bell_tower_belfry_backdrop() -> Canvas:
    rng = random.Random(2204)
    cv = Canvas(W, H, BT_DARK)
    # Starry nocturnal valley sky visible through the three belfry arches.
    for y in range(14, 96):
        c = BT_SKY_TOP if y < 48 else (BT_SKY_LOW if (y % 2) else BT_SKY_TOP)
        cv.hline(0, W - 1, y, c)
    for _ in range(55):
        cv.put(rng.randrange(12, W - 12), rng.randrange(16, 68), BT_STAR)
    for x in range(W):
        hy = 76 + int(4 * ((x % 37) / 37.0 - 0.5))
        cv.vline(x, hy, 95, BT_HILL)
        if x % 24 in (8, 9) and 58 < x < 260:
            cv.rect(x, hy - 3, 5, 4, BT_ROOF)
    # Belfry masonry piers framing the three lancet openings (64..92, 138..190, 216..246).
    for y in range(10, 96):
        course = y // 8
        for x in range(W):
            open_l = 64 <= x < 92 and (y >= 34 or (x - 78) ** 2 + (y - 34) ** 2 * 2 < 200)
            open_m = 138 <= x < 190 and (y >= 32 or (x - 164) ** 2 + (y - 32) ** 2 * 3 < 700)
            open_r = 216 <= x < 246 and (y >= 34 or (x - 231) ** 2 + (y - 34) ** 2 * 2 < 220)
            if open_l or open_m or open_r:
                continue
            joint = y % 8 == 7 or (x + (course % 2) * 10) % 20 == 0
            c = BT_JOINT if joint else (BT_STONE_DARK if (x // 20 + course) % 3 == 0 else BT_STONE)
            cv.put(x, y, c)
    # Belfry roof eaves & heavy oak bell-frame crossbeam spanning the center arch.
    cv.rect(0, 0, W, 10, BT_STONE_DARK)
    cv.hline(0, W - 1, 10, BT_STONE_LIGHT)
    cv.rect(134, 30, 60, 6, BT_WOOD)
    cv.hline(134, 193, 30, BT_WOOD_LIGHT)
    cv.rect(142, 36, 4, 60, BT_WOOD_DARK)
    cv.rect(182, 36, 4, 60, BT_WOOD_DARK)
    # Low parapet sills across the belfry arches & stairhead steps on left (at StairTop 78, 112).
    for sx, sw in ((64, 28), (138, 52), (216, 30)):
        cv.rect(sx, 86, sw, 10, BT_STONE_DARK)
        cv.hline(sx, sx + sw - 1, 86, BT_STONE_LIGHT)
    for i in range(4):
        cv.rect(68 + i * 3, 94 - i * 4, 20 - i * 3, 3, BT_STONE_LIGHT)
    # Boarded belfry timber deck (y=96..125).
    for y in range(96, 126):
        c = BT_WOOD_DARK if (y % 6 == 0) else (BT_FLOOR if (y // 6) % 2 == 0 else BT_FLOOR_DARK)
        cv.hline(0, W - 1, y, c)
    for px in range(18, W - 12, 34):
        cv.vline(px, 96, 124, BT_JOINT)
    cv.rect(0, 124, W, 2, BT_JOINT)
    return cv


def bell_brazier_sheet() -> Canvas:
    """Two 24x28 frames over `area Brazier: 116 74 24 28`: cold coal basket, then roaring coals."""
    bw, bh = 24, 28
    cv = Canvas(bw * 2, bh, CLEAR)
    for f in range(2):
        ox = f * bw
        cv.line(ox + 7, 18, ox + 5, 26, BT_IRON)
        cv.line(ox + 16, 18, ox + 18, 26, BT_IRON)
        cv.rect(ox + 4, 14, 16, 5, BT_IRON)
        cv.hline(ox + 4, ox + 19, 14, BT_IRON_LIGHT)
        if f == 0:
            cv.ellipse(ox + 9, 12, 4, 2, BT_COAL)
            cv.ellipse(ox + 14, 12, 4, 2, BT_COAL)
        else:
            cv.rect(ox + 6, 10, 12, 4, BT_EMBER)
            for cx, top in ((ox + 8, 5), (ox + 11, 2), (ox + 15, 6)):
                cv.vline(cx, top, 12, BT_FLAME)
                cv.vline(cx + 1, top + 2, 12, BT_FLAME_HOT)
    return cv


def bell_stairwell_sheet() -> Canvas:
    """Two 30x46 frames over `area Stairwell: 216 52 30 46`: pitch black, then firelit steps."""
    sw, sh = 30, 46
    cv = Canvas(sw * 2, sh, CLEAR)
    for f in range(2):
        ox = f * sw
        cv.rect(ox, 0, sw, sh, BT_DARK)
        if f == 1:
            for step in range(6):
                sy = 39 - step * 6
                cv.rect(ox + 2 + step * 2, sy, 24 - step * 2, 4, BT_WOOD)
                cv.hline(ox + 2 + step * 2, ox + 25, sy, BT_FLAME)
            cv.rect(ox + 2, 4, 6, 6, BT_FLAME_HOT)
    return cv


def bell_great_sheet() -> Canvas:
    """Two 36x34 frames over `area GreatBell: 146 36 36 34`: silent bell, then swinging & tolling."""
    gw, gh = 36, 34
    cv = Canvas(gw * 2, gh, CLEAR)
    for f in range(2):
        ox = f * gw
        tilt = 0 if f == 0 else 4
        cv.rect(ox + 17, 0, 2, 6, BT_IRON_LIGHT)
        for row in range(20):
            half = 6 + row * 7 // 20
            cx = ox + 18 + (tilt * row) // 20
            cv.hline(cx - half, cx + half, 6 + row, BT_BRONZE)
            cv.put(cx - half + 1, 6 + row, BT_BRONZE_LIGHT)
            cv.put(cx + half - 1, 6 + row, BT_BRONZE_DARK)
        cv.rect(ox + 18 + tilt - 13, 25, 26, 3, BT_BRONZE_LIGHT)
        cv.rect(ox + 17 + tilt, 28, 3, 4, BT_IRON_LIGHT)
        if f == 1:
            for arc_x in (ox + 3, ox + 32):
                cv.vline(arc_x, 10, 24, BT_FLAME_HOT)
                cv.vline(arc_x + (-2 if arc_x < ox + 18 else 2), 14, 20, BT_BRONZE_LIGHT)
    return cv


def bell_chain_sheet() -> Canvas:
    """Two 42x28 frames over `area IronChain: 122 72 42 28`: bound taut up to clapper, then slack."""
    cw, ch = 42, 28
    cv = Canvas(cw * 2, ch, CLEAR)
    # Frame 0: heavy iron links drawn tight diagonally to clapper at top-right.
    for i in range(9):
        lx = 4 + i * 4
        ly = 23 - i * 2
        cv.rect(lx, ly, 4, 3, BT_IRON_LIGHT if i % 2 == 0 else BT_IRON)
        cv.put(lx + 1, ly + 1, CLEAR)
    # Frame 1: loose coiled iron links resting near the floorboards.
    ox = cw
    for i in range(8):
        lx = ox + 5 + i * 4
        ly = 21 + (i % 2) * 2
        cv.rect(lx, ly, 4, 3, BT_IRON_LIGHT if i % 2 == 0 else BT_IRON)
        cv.put(lx + 1, ly + 1, CLEAR)
    return cv


def bell_fork_sheet() -> Canvas:
    """Three 16x18 frames over `area TuningFork: 106 88 16 18`: hidden glint, free & gleaming, taken."""
    fw, fh = 16, 18
    cv = Canvas(fw * 3, fh, CLEAR)
    # Frame 0: faint tarnished bronze gleam half-hidden in shadow.
    cv.rect(7, 10, 2, 6, BT_BRONZE_DARK)
    cv.rect(5, 7, 6, 3, BT_BRONZE_DARK)
    # Frame 1: verdigris-patinated bronze tuning fork gleaming with crisp white sparkle.
    ox = fw
    cv.rect(ox + 7, 10, 2, 6, BT_VERDIGRIS)
    cv.hline(ox + 4, ox + 11, 10, BT_BRONZE_LIGHT)
    cv.vline(ox + 4, 4, 10, BT_VERDIGRIS)
    cv.vline(ox + 11, 4, 10, BT_BRONZE_LIGHT)
    cv.put(ox + 13, 3, BT_STAR)
    cv.put(ox + 12, 4, BT_FLAME_HOT)
    # Frame 2: empty after Maren picks it up.
    return cv


def bell_beacon_sheet() -> Canvas:
    """Two 28x38 frames over `area Beacon: 217 50 28 38`: cold iron basket, then blazing signal."""
    bw, bh = 28, 38
    cv = Canvas(bw * 2, bh, CLEAR)
    for f in range(2):
        ox = f * bw
        cv.rect(ox + 13, 24, 2, 13, BT_IRON)
        cv.line(ox + 13, 30, ox + 8, 37, BT_IRON_LIGHT)
        cv.line(ox + 14, 30, ox + 19, 37, BT_IRON_LIGHT)
        cv.rect(ox + 6, 18, 16, 6, BT_IRON_LIGHT)
        cv.rect(ox + 8, 20, 12, 4, BT_IRON)
        if f == 1:
            cv.rect(ox + 7, 14, 14, 5, BT_EMBER)
            for cx, top in ((ox + 9, 6), (ox + 13, 2), (ox + 17, 7)):
                cv.rect(cx, top, 3, 16 - top, BT_FLAME)
                cv.vline(cx + 1, top + 2, 15, BT_FLAME_HOT)
            for sx, sy in ((ox + 10, 4), (ox + 18, 3), (ox + 14, 0)):
                cv.put(sx, sy, BT_FLAME_HOT)
    return cv


GH_VOID = (18, 16, 20)
GH_TIMBER_DARK = (42, 28, 18)
GH_TIMBER = (68, 46, 28)
GH_TIMBER_LIGHT = (96, 68, 42)
GH_MORTAR = (34, 32, 34)
GH_WALL_DARK = (48, 46, 48)
GH_WALL = (60, 58, 60)
GH_WALL_LIGHT = (76, 74, 78)
GH_WARM_STONE = (88, 70, 56)
GH_FLOOR_DARK = (56, 38, 24)
GH_FLOOR = (76, 52, 32)
GH_FLOOR_LIGHT = (98, 70, 44)
GH_SNOW_SKY = (158, 180, 204)
GH_SNOW_DRIFT = (224, 236, 246)
GH_PINE_SNOW = (72, 92, 104)
GH_BREAD_CRUST = (146, 128, 96)
GH_BREAD_CRUMB = (204, 194, 168)
GH_FIRE_DARK = (210, 82, 28)
GH_FIRE = (242, 136, 36)
GH_FIRE_HOT = (252, 208, 64)
GH_SKY_TOP = (124, 176, 218)
GH_SKY_LOW = (172, 214, 238)
GH_CLOUD = (240, 246, 252)
GH_SUN_HALO = (246, 232, 176)
GH_SUN = (252, 236, 132)
GH_HILL_FAR = (114, 154, 102)
GH_HILL = (86, 140, 68)
GH_MEADOW = (96, 152, 74)
GH_MEADOW_DARK = (64, 110, 48)
GH_FORT_DARK = (92, 88, 82)
GH_FORT = (122, 118, 110)
GH_FORT_LIGHT = (148, 144, 134)
GH_MOSS = (72, 112, 54)
GH_ROAD = (174, 150, 112)
GH_ROAD_SHADE = (146, 122, 88)


def _gh_stone_wall(cv: Canvas, y0: int, y1: int) -> None:
    for y in range(y0, y1):
        course = y // 8
        for x in range(W):
            joint = y % 8 == 7 or (x + (course % 2) * 10) % 20 == 0
            c = GH_MORTAR if joint else (GH_WALL_DARK if (x // 20 + course) % 3 == 0 else GH_WALL)
            cv.put(x, y, c)


def valerius_store_backdrop() -> Canvas:
    rng = random.Random(4506)
    cv = Canvas(W, H, GH_VOID)
    # Cold stone walls inside Greyhold storehouse under dark timber ceiling rafters.
    _gh_stone_wall(cv, 16, 111)
    cv.rect(0, 0, W, 16, GH_TIMBER_DARK)
    cv.hline(0, W - 1, 15, GH_TIMBER)
    for bx in (18, 106, 200, 292):
        cv.rect(bx, 2, 10, 14, GH_TIMBER)
        cv.vline(bx, 2, 15, GH_TIMBER_LIGHT)
        cv.rect(bx + 2, 16, 6, 95, GH_WALL_DARK)
        cv.vline(bx + 2, 16, 110, GH_WALL_LIGHT)
    # Winter doorway on left (StoreDoor at 87, 106): snowy dusk and heavy oak frame.
    cv.rect(73, 46, 28, 65, GH_TIMBER_DARK)
    cv.ellipse(87, 46, 14, 7, GH_TIMBER_DARK)
    cv.rect(79, 49, 17, 61, GH_SNOW_SKY)
    cv.ellipse(87, 49, 8, 4, GH_SNOW_SKY)
    for x in range(79, 96):
        cv.vline(x, 86 + (x % 3), 104, GH_PINE_SNOW)
    cv.rect(79, 102, 17, 8, GH_SNOW_DRIFT)
    cv.rect(75, 49, 5, 61, GH_TIMBER)
    cv.rect(75, 62, 6, 2, (48, 48, 54))
    cv.rect(75, 90, 6, 2, (48, 48, 54))
    for _ in range(14):
        cv.put(rng.randrange(80, 95), rng.randrange(51, 101), (248, 252, 255))
    # Wall iron lantern sconce beside the aisle (x=118, y=56..66).
    cv.rect(116, 56, 4, 8, (50, 50, 56))
    cv.rect(117, 58, 2, 4, GH_FIRE)
    cv.put(118, 59, GH_FIRE_HOT)
    # Mostly bare store shelves (x=134..200, y=40 and y=56) with three spare loaves.
    for sy in (40, 56):
        cv.rect(134, sy, 64, 4, GH_TIMBER)
        cv.hline(134, 197, sy, GH_TIMBER_LIGHT)
        cv.rect(140, sy + 4, 3, 5, GH_TIMBER_DARK)
        cv.rect(190, sy + 4, 3, 5, GH_TIMBER_DARK)
    for lx in (146, 166, 184):
        cv.ellipse(lx, 38, 4, 2, GH_BREAD_CRUST)
    cv.rect(144, 51, 6, 5, (124, 118, 108))
    # Garrison weighing ledge & torn Loaf (`prop Loaf at 168 88`, `area Loaf: 158 76 20 14`).
    cv.rect(152, 87, 32, 3, GH_TIMBER)
    cv.hline(152, 183, 87, GH_TIMBER_LIGHT)
    cv.rect(155, 90, 3, 4, GH_TIMBER_DARK)
    cv.rect(178, 90, 3, 4, GH_TIMBER_DARK)
    cv.ellipse(168, 84, 6, 3, GH_BREAD_CRUST)
    cv.hline(164, 170, 81, (112, 92, 64))
    cv.rect(170, 82, 4, 4, GH_BREAD_CRUMB)
    # Grain chest tucked to the right of the shelves.
    cv.rect(188, 96, 18, 15, GH_TIMBER)
    cv.hline(188, 205, 96, GH_TIMBER_LIGHT)
    cv.rect(194, 98, 6, 2, (92, 92, 98))
    # Stone chimney & roaring winter hearth on the right (Chimney at 231, 106).
    cv.rect(214, 16, 34, 95, GH_WALL_DARK)
    for y in range(16, 111, 8):
        cv.hline(214, 247, y, GH_MORTAR)
    cv.rect(211, 64, 40, 5, GH_WALL_LIGHT)
    cv.rect(220, 72, 22, 39, (22, 16, 14))
    cv.rect(222, 105, 18, 6, (120, 44, 20))
    cv.rect(225, 98, 12, 8, GH_FIRE_DARK)
    cv.rect(227, 92, 8, 12, GH_FIRE)
    cv.rect(229, 95, 4, 7, GH_FIRE_HOT)
    for dy in range(-22, 20):
        for dx in range(-20, 21):
            if dx * dx + dy * dy < 380 and (dx + dy) % 3 == 0:
                px, py = 231 + dx, 94 + dy
                if cv.get(px, py) in (GH_WALL_DARK, GH_WALL):
                    cv.put(px, py, GH_WARM_STONE)
    # Wide timber plank floor above message band (`y=111..125`).
    for y in range(111, 126):
        c = GH_FLOOR_LIGHT if y in (111, 112) else (GH_MORTAR if (y - 111) % 5 == 4 else GH_FLOOR)
        for x in range(W):
            seam = (x + ((y - 111) // 5) * 28) % 56 == 0
            warm = 212 <= x <= 250 and (x + y) % 2 == 0 and y < 120
            cv.put(x, y, GH_FLOOR_DARK if seam else (GH_WARM_STONE if warm else c))
    cv.hline(0, W - 1, 125, GH_MORTAR)
    return cv


def valerius_gate_backdrop() -> Canvas:
    import math
    rng = random.Random(4507)
    cv = Canvas(W, H, GH_MEADOW_DARK)
    # Spring sky, warm sun, and soft horizon clouds.
    cv.dither_band(0, 78, GH_SKY_TOP, GH_SKY_LOW)
    cv.ellipse(270, 32, 13, 13, GH_SUN_HALO)
    cv.ellipse(270, 32, 9, 9, GH_SUN)
    for cx, cy, r in ((128, 28, 14), (212, 22, 12), (56, 36, 10)):
        cv.ellipse(cx, cy, r, 4, GH_CLOUD)
        cv.ellipse(cx + 6, cy + 1, r - 3, 3, GH_CLOUD)
    # Rolling spring borderland hills (y=72..106) and foreground meadow (y=102..125).
    for x in range(W):
        far_y = 75 + int(4 * math.sin(x * 0.045))
        near_y = 85 + int(3 * math.sin(x * 0.035 + 1.8))
        cv.vline(x, far_y, near_y, GH_HILL_FAR)
        cv.vline(x, near_y + 1, 104, GH_HILL)
    for y in range(98, 126):
        c = GH_MEADOW if y < 116 else GH_MEADOW_DARK
        cv.hline(0, W - 1, y, c)
    for _ in range(90):
        fx, fy = rng.randrange(0, W), rng.randrange(102, 125)
        cv.put(fx, fy, (248, 226, 98) if rng.random() < 0.25 else GH_MEADOW_DARK)
    # Staggered ashlar curtain wall (Wall at 159, 106) and gatehouse tower (Gatehouse at 87, 106).
    for y in range(54, 112):
        course = (y - 54) // 8
        for x in range(102, 204):
            joint = (y - 54) % 8 == 7 or (x + (course % 2) * 8) % 16 == 0
            cv.put(x, y, GH_FORT_DARK if joint else GH_FORT)
    for mx in range(104, 200, 14):
        cv.rect(mx, 46, 8, 8, GH_FORT)
        cv.hline(mx, mx + 7, 46, GH_FORT_LIGHT)
    cv.rect(72, 36, 30, 76, GH_FORT_DARK)
    cv.rect(74, 38, 26, 74, GH_FORT)
    for mx in (72, 83, 94):
        cv.rect(mx, 30, 8, 6, GH_FORT_LIGHT)
    cv.rect(86, 48, 2, 10, (36, 32, 30))
    # Pennant atop the gatehouse.
    cv.vline(75, 16, 30, GH_TIMBER_LIGHT)
    cv.rect(76, 17, 12, 5, (48, 92, 168))
    cv.hline(76, 87, 19, (236, 196, 72))
    # Oak fortress gate doors and mossy plinth.
    cv.rect(79, 74, 16, 38, GH_TIMBER_DARK)
    cv.ellipse(87, 74, 8, 4, GH_TIMBER_DARK)
    cv.rect(81, 76, 12, 36, GH_TIMBER)
    cv.vline(87, 76, 111, GH_TIMBER_DARK)
    for x in range(72, 204):
        if (x * 7) % 5 < 2:
            cv.put(x, 110, GH_MOSS)
            cv.put(x, 111, GH_MOSS)
    # Sunny earthen road curving from the gate (x=82) eastward past `Road` (231, 106).
    for y in range(107, 121):
        start_x = 80 if y >= 112 else 204
        c = GH_ROAD_SHADE if y in (107, 120) else GH_ROAD
        cv.hline(start_x, W - 1, y, c)
    # Stone milestone on the road verge (`x=264, y=94..107`).
    cv.rect(264, 94, 5, 13, GH_FORT_LIGHT)
    cv.hline(264, 268, 94, GH_CLOUD)
    cv.hline(0, W - 1, 125, GH_MEADOW_DARK)
    return cv


LG_BG = (16, 18, 26)
LG_CEIL = (24, 26, 36)
LG_WALL_DARK = (40, 44, 56)
LG_WALL = (52, 56, 70)
LG_WALL_LIGHT = (66, 72, 90)
LG_WAINSCOT = (56, 42, 30)
LG_WAINSCOT_DARK = (40, 30, 22)
LG_FLOOR = (84, 62, 40)
LG_FLOOR_DARK = (62, 46, 30)
LG_GILT = (176, 138, 62)
LG_GILT_LIGHT = (218, 178, 86)
LG_CRIMSON = (158, 32, 42)
LG_CRIMSON_LIGHT = (204, 58, 68)
LG_TRANSOM = (72, 132, 182)
LG_TRANSOM_LIGHT = (144, 198, 232)
LG_STUDIO_WALL = (34, 44, 62)
LG_STUDIO_LIGHT = (48, 64, 88)
LG_STUDIO_FLOOR = (56, 60, 72)
LG_STUDIO_SEAM = (38, 42, 52)
LG_PINE = (138, 102, 66)
LG_PINE_DARK = (96, 68, 42)
LG_CANVAS = (208, 200, 182)


def long_gallery_backdrop() -> Canvas:
    cv = Canvas(W, H, LG_BG)
    # Vaulted cornice ceiling (y=0..15) and slate plaster upper gallery wall (y=15..78).
    cv.rect(0, 0, W, 15, LG_CEIL)
    cv.hline(0, W - 1, 15, LG_GILT)
    for y in range(16, 78):
        cv.hline(0, W - 1, y, LG_WALL if y % 4 else LG_WALL_DARK)
    # Oak wainscoting (y=78..102) and parquet gallery floor (y=102..125).
    cv.rect(0, 78, W, 3, LG_WAINSCOT_DARK)
    cv.rect(0, 81, W, 21, LG_WAINSCOT)
    for px in range(12, W, 24):
        cv.rect(px, 84, 16, 14, LG_WAINSCOT_DARK)
    for y in range(102, 126):
        c = LG_FLOOR_DARK if (y - 102) % 4 == 3 else LG_FLOOR
        for x in range(W):
            seam = (x + ((y - 102) // 4) * 18) % 36 == 0
            cv.put(x, y, LG_FLOOR_DARK if seam else c)
    # Gilt-framed nocturnal paintings flanking the arched gallery window.
    for gx, lamp_x in ((32, 50), (144, 162)):
        cv.rect(lamp_x - 5, 25, 10, 3, LG_GILT_LIGHT)
        cv.rect(gx, 30, 36, 26, LG_GILT)
        cv.rect(gx + 1, 31, 34, 24, LG_GILT_LIGHT)
        cv.rect(gx + 3, 33, 30, 20, (24, 38, 56))
        cv.ellipse(gx + 18, 43, 6, 6, (216, 152, 74))
        cv.rect(gx + 3, 47, 30, 6, (16, 26, 38))
    # Tall moonlit gallery window (`Window at 105 94`).
    cv.rect(87, 24, 36, 64, LG_WAINSCOT_DARK)
    cv.ellipse(105, 24, 18, 8, LG_WAINSCOT_DARK)
    cv.rect(90, 26, 30, 58, (18, 28, 48))
    cv.ellipse(105, 26, 15, 7, (18, 28, 48))
    cv.ellipse(112, 34, 4, 4, LG_TRANSOM_LIGHT)
    cv.vline(105, 22, 84, LG_WAINSCOT)
    cv.hline(90, 119, 44, LG_WAINSCOT)
    cv.hline(90, 119, 64, LG_WAINSCOT)
    cv.rect(86, 84, 38, 3, LG_WAINSCOT_DARK)
    # Velvet gallery bench (`Bench at 168 94`).
    cv.rect(152, 86, 32, 6, LG_CRIMSON)
    cv.hline(152, 183, 86, LG_CRIMSON_LIGHT)
    cv.rect(155, 92, 3, 8, LG_WAINSCOT_DARK)
    cv.rect(178, 92, 3, 8, LG_WAINSCOT_DARK)
    # Locked Studio arched doorway + glowing transom + velvet rope (`VelvetRope at 213 79`).
    cv.rect(197, 25, 32, 77, LG_WAINSCOT_DARK)
    cv.rect(200, 27, 26, 11, LG_TRANSOM)
    cv.rect(204, 29, 18, 6, LG_TRANSOM_LIGHT)
    cv.rect(201, 44, 24, 58, (24, 28, 38))
    cv.vline(213, 44, 101, LG_WAINSCOT_DARK)
    cv.rect(209, 68, 3, 4, LG_GILT_LIGHT)
    # Brass stanchions & draped crimson velvet rope (`area VelvetRope: 196 68 34 26`).
    for sx in (198, 226):
        cv.rect(sx, 73, 3, 21, LG_GILT)
        cv.rect(sx - 1, 71, 5, 3, LG_GILT_LIGHT)
        cv.rect(sx - 2, 92, 7, 3, LG_GILT)
    for rx in range(200, 227):
        dip = int(5 * (1.0 - ((rx - 213) / 13.0) ** 2))
        cv.vline(rx, 76 + dip, 78 + dip, LG_CRIMSON)
        cv.put(rx, 76 + dip, LG_CRIMSON_LIGHT)
    cv.hline(0, W - 1, 125, LG_WAINSCOT_DARK)
    return cv


def locked_studio_backdrop() -> Canvas:
    cv = Canvas(W, H, (12, 16, 26))
    # Dark roof beam strip (y=0..15) and cold moonlight-washed studio walls (y=15..102).
    cv.rect(0, 0, W, 15, LG_CEIL)
    cv.hline(0, W - 1, 15, (64, 76, 98))
    cv.rect(0, 16, W, 86, LG_STUDIO_WALL)
    # North skylight (x=114..216, y=18..42) casting diagonal moonlight shafts onto the floor.
    cv.rect(112, 18, 106, 26, (72, 86, 108))
    for rx in range(116, 216, 25):
        cv.rect(rx, 20, 21, 22, LG_TRANSOM)
        cv.rect(rx + 2, 22, 17, 16, (98, 152, 198))
    for y in range(44, 102):
        x0 = 114 + (y - 44) // 2
        x1 = 216 + (y - 44) // 2
        for x in range(x0, min(x1, W)):
            if (x + y) % 2 == 0:
                cv.put(x, y, LG_STUDIO_LIGHT)
    # Locked door back to Long Gallery on far left (x=28..54, y=42..102).
    cv.rect(28, 42, 26, 60, LG_WAINSCOT_DARK)
    cv.rect(31, 45, 20, 57, (22, 26, 36))
    cv.rect(31, 31, 20, 9, LG_TRANSOM)
    # Artist's turned EaselBoard (`prop EaselBoard at 105 79`, `area EaselBoard: 95 64 22 36`).
    cv.line(105, 65, 96, 101, LG_PINE)
    cv.line(105, 65, 114, 101, LG_PINE)
    cv.vline(105, 66, 98, LG_PINE_DARK)
    cv.rect(99, 68, 12, 14, LG_CANVAS)
    cv.rect(100, 69, 10, 12, (186, 176, 156))
    cv.line(100, 69, 109, 80, LG_PINE_DARK)
    cv.line(109, 69, 100, 80, LG_PINE_DARK)
    cv.hline(98, 112, 82, LG_PINE)
    # Stacked canvases leaning against rear center wall (`x=140..176`).
    for cx, ch, col in ((142, 28, LG_CANVAS), (150, 24, (184, 178, 164)), (158, 30, (162, 156, 148))):
        cv.rect(cx, 102 - ch, 6, ch, LG_PINE_DARK)
        cv.rect(cx + 1, 103 - ch, 4, ch - 2, col)
    # Taboret paint table on far right (clear of `Corner at 231 94`).
    cv.rect(252, 80, 26, 4, LG_PINE)
    cv.rect(255, 84, 3, 18, LG_PINE_DARK)
    cv.rect(272, 84, 3, 18, LG_PINE_DARK)
    cv.rect(258, 74, 5, 6, (176, 98, 62))
    cv.rect(267, 76, 4, 4, (196, 188, 166))
    # Cold stone-slate floorboards (`y=102..125`).
    for y in range(102, 126):
        c = LG_STUDIO_SEAM if (y - 102) % 6 == 5 else LG_STUDIO_FLOOR
        for x in range(W):
            seam = (x + ((y - 102) // 6) * 20) % 40 == 0
            cv.put(x, y, LG_STUDIO_SEAM if seam else c)
    cv.hline(0, W - 1, 125, (28, 32, 42))
    return cv


BB_CEIL = (24, 14, 18)
BB_DAMASK = (90, 24, 32)
BB_DAMASK_DARK = (72, 18, 25)
BB_MAHOG = (52, 26, 16)
BB_MAHOG_LIGHT = (82, 44, 26)
BB_BRASS = (196, 152, 58)
BB_BRASS_LIGHT = (238, 198, 92)
BB_OAK = (118, 78, 42)
BB_OAK_DARK = (78, 50, 28)
BB_CARPET = (122, 34, 42)
BB_SKY_TOP = (116, 178, 228)
BB_SKY_LOW = (168, 212, 242)
BB_LAWN = (58, 118, 52)
BB_LAWN_DARK = (42, 92, 38)
BB_HEDGE = (36, 88, 38)
BB_WALL_CREAM = (212, 194, 160)
BB_WALL_SEAM = (176, 158, 126)
BB_TERRA = (176, 88, 60)
BB_TERRA_GROUT = (134, 64, 42)
BB_FENCE = (146, 94, 48)
BB_FENCE_DARK = (96, 58, 28)
BB_TAPE = (248, 236, 192)
BB_TAPE_EDGE = (206, 140, 48)
BB_FUR = (168, 170, 178)
BB_FUR_DARK = (118, 120, 128)
BB_OFFICE_WALL = (78, 68, 58)
BB_OFFICE_TRIM = (108, 94, 78)
BB_QUAY_SEA = (42, 128, 182)
BB_BOAT_RED = (204, 42, 42)
BB_BOAT_SHADE = (132, 28, 28)


def beard_gap_sheet() -> Canvas:
    """Three 32x34 frames for `area GateGap: 98 58 32 34`: open, taped, and grey fur on tape."""
    gw, gh = 32, 34
    cv = Canvas(gw * 3, gh, CLEAR)
    for f in range(3):
        ox = f * gw
        # Short broken fence pickets above the crawlspace gap (`y=2..16`).
        for px in (ox + 3, ox + 11, ox + 19, ox + 26):
            cv.rect(px, 4, 4, 12, BB_FENCE)
            cv.hline(px, px + 3, 4, BB_FENCE_DARK)
        cv.rect(ox + 1, 9, gw - 2, 3, BB_FENCE_DARK)
        # Dark crawlspace opening (`y=16..31`).
        cv.rect(ox + 3, 16, gw - 6, 15, (20, 26, 18))
        cv.hline(ox + 2, ox + gw - 3, 16, BB_FENCE_DARK)
        if f >= 1:
            # Cream sail tape stretched taut across the lower gap (`y=20..25`).
            cv.rect(ox + 1, 20, gw - 2, 5, BB_TAPE)
            cv.hline(ox + 1, ox + gw - 2, 20, BB_TAPE_EDGE)
            cv.hline(ox + 1, ox + gw - 2, 24, BB_TAPE_EDGE)
        if f == 2:
            # Thick tuft of Bramble's grey fur stuck fast to the tape.
            cv.ellipse(ox + 16, 22, 6, 4, BB_FUR)
            cv.ellipse(ox + 14, 21, 3, 2, BB_FUR_DARK)
            cv.ellipse(ox + 19, 23, 3, 2, (206, 208, 216))
    return cv


def beard_counter_sheet() -> Canvas:
    """Two 36x28 frames over `area BerthCounter: 96 56 36 28`: Rook seal, then Tamsin green stamp."""
    bw, bh = 36, 28
    cv = Canvas(bw * 2, bh, CLEAR)
    for f in range(2):
        ox = f * bw
        # Ledger book and berth pass perched on the counter (`y=4..12`), plus ticket banner (`y=15..25`).
        cv.rect(ox + 3, 6, 12, 6, (72, 56, 42))
        cv.rect(ox + 4, 7, 10, 4, (238, 228, 198))
        cv.rect(ox + 19, 3, 13, 9, (244, 236, 212))
        cv.rect(ox + 6, 16, 24, 9, (92, 54, 24))
        if f == 0:
            cv.ellipse(ox + 25, 7, 3, 3, BB_BOAT_RED)
            cv.hline(ox + 20, ox + 30, 4, (132, 54, 42))
            cv.rect(ox + 10, 18, 16, 5, BB_BOAT_RED)
            cv.hline(ox + 12, ox + 23, 20, (244, 236, 212))
        else:
            cv.ellipse(ox + 25, 7, 3, 3, (34, 164, 92))
            cv.hline(ox + 20, ox + 30, 4, (34, 164, 92))
            cv.rect(ox + 10, 18, 16, 5, (34, 164, 92))
            cv.hline(ox + 12, ox + 23, 20, (236, 250, 240))
    return cv


# The Borrowed Beard in depth (P61-02, D-293). Each room has its back wall's foot on
# BB_WALL_FOOT, and its floor comes forward from there to the front edge in courses that grow
# toward the viewer, as on Tallow Lane. One painted thing in each room stands out on the floor
# and is tall enough to hide someone behind it: the settle on the landing, the net rack and the
# rain barrel in the yard, and Purser Wick's counter in the office. The layer images paint the
# same shapes in one colour each, so the cover is exactly the thing (D-279).
BB_WALL_FOOT = 82
BB_SETTLE_X0, BB_SETTLE_X1 = 156, 196
BB_SETTLE_BACK, BB_SETTLE_FOOT = 94, 100
BB_SETTLE_HEIGHT = 18
BB_RACK_X0, BB_RACK_X1 = 186, 226
BB_RACK_BACK, BB_RACK_FOOT = 95, 99
BB_RACK_TOP = 64
BB_BARREL_X0, BB_BARREL_X1 = 31, 47
BB_BARREL_BACK, BB_BARREL_FOOT = 104, 110
BB_BARREL_TOP = 86
BB_COUNTER_X0, BB_COUNTER_X1 = 96, 152
BB_COUNTER_BACK, BB_COUNTER_FOOT = 92, 100
BB_COUNTER_HEIGHT = 11
# The layer colours, named again by each room's lines in the script.
BB_BEHIND = (0, 0, 255)
BB_BEHIND_2 = (0, 255, 0)
BB_NO_GO = (255, 0, 0)


def beard_courses(cv: Canvas, rng: random.Random, mortar: RGB, stones: tuple[RGB, ...], lit: RGB,
                  long: int, x0: int = 0, x1: int = W - 1) -> None:
    """A floor of courses from the wall's foot to the front edge: each course is taller than the
    one behind it and its pieces `long` times as wide as they are tall, so the floor recedes."""
    foot = BB_WALL_FOOT
    y, course = foot + 1, 0
    while y < H:
        h = 2 + (y - foot) * 6 // (H - foot)
        w = long * h + 2
        cv.hline(x0, x1, y, mortar)
        x = x0 - ((course % 2) * (w // 2))
        while x <= x1:
            left = max(x + 1, x0)
            right = min(x + w - 1, x1)
            if right >= left:
                cv.rect(left, y + 1, right - left + 1, h - 1, stones[rng.randrange(len(stones))])
                cv.put(left, y + 1, lit)
            x += w
        y += h
        course += 1


def beard_block(cv: Canvas, x0: int, x1: int, back: int, foot: int, height: int,
                top: RGB, face: RGB, edge: RGB, shade: RGB) -> None:
    """A block standing on the floor, seen from the front and a little above: its top runs back
    from the front edge to the back edge, its front face goes down to the floor."""
    back_top, front_top = back - height, foot - height
    cv.rect(x0, back_top, x1 - x0 + 1, front_top - back_top, top)
    cv.rect(x0, front_top, x1 - x0 + 1, height + 1, face)
    cv.hline(x0, x1, front_top, edge)
    cv.hline(x0, x1, back_top, shade)
    cv.vline(x1, back_top, foot, shade)


def beard_settle(cv: Canvas, wood: RGB, dark: RGB, light: RGB, seat: RGB) -> None:
    """The high-backed oak settle out on the landing: a back panel standing on the settle's back
    edge, a seat in front of it, arms at each end, and the seat's front down to the boards."""
    x0, x1, back, foot = BB_SETTLE_X0, BB_SETTLE_X1, BB_SETTLE_BACK, BB_SETTLE_FOOT
    panel_top = back - BB_SETTLE_HEIGHT
    seat_top = foot - 7
    cv.rect(x0, panel_top, x1 - x0 + 1, back - panel_top, wood)
    cv.hline(x0, x1, panel_top, light)
    for px in range(x0 + 4, x1 - 2, 9):
        cv.rect(px, panel_top + 3, 6, back - panel_top - 6, dark)
    cv.rect(x0, back - 1, x1 - x0 + 1, seat_top - back + 1, seat)
    cv.rect(x0, seat_top, x1 - x0 + 1, foot - seat_top + 1, wood)
    cv.hline(x0, x1, seat_top, light)
    cv.rect(x0 + 2, seat_top + 2, x1 - x0 - 3, foot - seat_top - 3, dark)
    for ax in (x0, x1 - 3):
        cv.rect(ax, panel_top + 6, 4, foot - panel_top - 5, wood)
        cv.hline(ax, ax + 3, panel_top + 6, light)
    cv.vline(x1, panel_top, foot, dark)


def beard_inn_backdrop() -> Canvas:
    """The Borrowed Beard, the inn landing in depth (P61-02): Room 4, Room 7 with Rook's coat on
    its peg, the washstand, and the stair arch along the back wall; oak boards that grow toward
    the front edge; and a high-backed settle out on the landing, which Rook passes behind as he
    paces."""
    rng = random.Random(6102)
    foot = BB_WALL_FOOT
    cv = Canvas(W, H, BB_CEIL)
    cv.hline(0, W - 1, 15, BB_BRASS)
    # Crimson damask above a brass rail, mahogany wainscot below it down to the boards.
    for y in range(16, 64):
        for x in range(W):
            cv.put(x, y, BB_DAMASK_DARK if x % 8 < 2 else BB_DAMASK)
    cv.rect(0, 64, W, 2, BB_BRASS)
    cv.rect(0, 66, W, foot - 66 + 1, BB_MAHOG)
    for px in range(6, W, 22):
        cv.rect(px, 69, 14, 9, (40, 20, 12))
    cv.rect(0, foot - 1, W, 2, (40, 20, 12))
    # The boards, and a runner across the landing in front of the doors.
    beard_courses(cv, rng, BB_OAK_DARK, (BB_OAK, (128, 86, 46), (108, 72, 40)), (148, 104, 58), 9)
    for y in range(98, 113):
        edge = y in (98, 112)
        x_left = 22 - (y - 98) // 2
        x_right = 298 + (y - 98) // 2
        cv.hline(x_left, x_right, y, (152, 118, 54) if edge else BB_CARPET)
        if not edge and y % 4 == 1:
            for x in range(x_left + 3, x_right - 2, 6):
                cv.put(x, y, (150, 50, 56))
    # Sconces between the doors.
    for sx in (30, 104, 176, 292):
        cv.rect(sx, 38, 3, 7, BB_BRASS)
        cv.rect(sx, 34, 3, 4, (248, 212, 86))
    # Room 4 and Room 7 (`Room4` and `Room7` at their feet).
    for dx in (59, 131):
        cv.rect(dx - 2, 50, 24, foot - 50 + 1, BB_MAHOG_LIGHT)
        cv.rect(dx, 52, 20, foot - 52 + 1, (66, 36, 22))
        cv.rect(dx + 3, 55, 14, 10, BB_MAHOG)
        cv.rect(dx + 3, 68, 14, 12, BB_MAHOG)
        cv.rect(dx + 16, 66, 2, 2, BB_BRASS_LIGHT)
        cv.rect(dx + 8, 47, 4, 3, BB_BRASS_LIGHT)
    # Rook's navy coat and his white sailing papers on the peg beside Room 7.
    cv.rect(108, 54, 12, 2, BB_BRASS)
    cv.rect(109, 56, 10, 18, (36, 48, 84))
    cv.rect(112, 59, 4, 8, (24, 34, 62))
    cv.rect(115, 57, 4, 5, (240, 234, 212))
    # Tamsin's walnut washstand against the wall, a jug, a basin, and a honey pot.
    cv.rect(190, 66, 24, 3, BB_MAHOG_LIGHT)
    cv.rect(191, 69, 22, foot - 69 + 1, (58, 30, 18))
    cv.rect(192, 69, 2, foot - 69 + 1, BB_OAK_DARK)
    cv.rect(210, 69, 2, foot - 69 + 1, BB_OAK_DARK)
    cv.rect(194, 61, 8, 5, (226, 232, 240))
    cv.rect(203, 62, 3, 4, (32, 32, 38))
    cv.rect(207, 62, 4, 4, (236, 178, 52))
    # The stair arch down to the yard, its steps going down out of sight.
    cv.rect(226, 42, 30, foot - 42 + 1, (32, 20, 14))
    cv.ellipse(241, 42, 15, 7, (32, 20, 14))
    cv.rect(229, 45, 24, foot - 45 + 1, (70, 50, 36))
    cv.ellipse(241, 45, 12, 5, (70, 50, 36))
    for step in range(5):
        y = 58 + step * 5
        cv.rect(229, y, 24, 4, (110 - step * 12, 74 - step * 8, 42 - step * 4))
        cv.hline(229, 252, y, (140 - step * 14, 98 - step * 10, 56 - step * 6))
    cv.rect(229, foot - 3, 24, 4, (36, 24, 16))
    # The settle, and its shadow on the boards.
    for xx in range(BB_SETTLE_X0 + 2, BB_SETTLE_X1 + 5):
        cv.put(xx, BB_SETTLE_FOOT + 1, (60, 38, 22))
    beard_settle(cv, BB_OAK, BB_OAK_DARK, (156, 110, 62), (98, 64, 34))
    return cv


def beard_inn_layers() -> Canvas:
    """The inn landing's layers (P61-02, D-279): the settle covers anyone whose feet stand behind
    it, and its footprint on the boards is no-go."""
    cv = Canvas(W, H, None)
    c = BB_BEHIND
    beard_settle(cv, c, c, c, c)
    cv.rect(BB_SETTLE_X0 + 1, BB_SETTLE_BACK + 1, BB_SETTLE_X1 - BB_SETTLE_X0 - 1, BB_SETTLE_FOOT - BB_SETTLE_BACK - 1, BB_NO_GO)
    return cv


def beard_rack(cv: Canvas, post: RGB, net: RGB, cork: RGB | None) -> None:
    """The net rack in the yard: two posts and a crossbar with a net hung over it, open mesh, so
    the yard shows through it; the layer paints only the posts and the strands."""
    x0, x1, foot = BB_RACK_X0, BB_RACK_X1, BB_RACK_FOOT
    top = BB_RACK_TOP
    for px in (x0, x1 - 2):
        cv.rect(px, top, 3, foot - top + 1, post)
    cv.rect(x0 - 2, top, x1 - x0 + 5, 3, post)
    for y in range(top + 3, foot - 6):
        sag = (y - top) // 8
        for x in range(x0 + 3, x1 - 2):
            if (x + y) % 4 == 0 or (x - y) % 4 == 0:
                if y < foot - 8 + sag % 2:
                    cv.put(x, y, net)
    if cork is not None:
        for fx in range(x0 + 6, x1 - 4, 7):
            cv.ellipse(fx, top + 4, 1, 1, cork)


def beard_barrel(cv: Canvas, wood: RGB, hoop: RGB, water: RGB | None, shade: RGB) -> None:
    """The rain barrel out in the yard under the inn's downpipe: staves, two hoops, and the water
    in its open top."""
    x0, x1, foot, top = BB_BARREL_X0, BB_BARREL_X1, BB_BARREL_FOOT, BB_BARREL_TOP
    cx, rx = (x0 + x1) // 2, (x1 - x0) // 2
    cv.rect(x0, top, x1 - x0 + 1, foot - top - 1, wood)
    cv.ellipse(cx, foot - 2, rx, 2, wood)
    cv.ellipse(cx, top, rx, 2, wood)
    for y in (top + 5, foot - 7):
        cv.hline(x0, x1, y, hoop)
    for x in range(x0 + 3, x1, 4):
        cv.vline(x, top + 2, foot - 3, shade)
    if water is not None:
        cv.ellipse(cx, top, rx - 2, 1, water)


def beard_yard_backdrop() -> Canvas:
    """The Borrowed Beard, the net loft yard in depth (P61-02): the inn's side wing and its door
    at the back left, the picket fence along the back with the gap under it, the iron gate to
    the harbour office at the back right, and grass that grows toward the front. The net rack and
    the rain barrel stand out in the yard; Bramble's basket lies on the grass in front."""
    rng = random.Random(6103)
    foot = BB_WALL_FOOT
    cv = Canvas(W, H, BB_LAWN_DARK)
    cv.dither_band(0, 44, BB_SKY_TOP, BB_SKY_LOW)
    cv.ellipse(276, 18, 8, 8, (254, 238, 128))
    for cx, cy, r in ((150, 16, 12), (214, 22, 10)):
        cv.ellipse(cx, cy, r, 4, (242, 248, 252))
        cv.ellipse(cx + 6, cy + 1, r - 3, 3, (242, 248, 252))
    for x in range(92, W):
        hy = 40 + int(4 * (1.0 - abs((x % 60) - 30) / 30.0))
        cv.vline(x, hy, 56, (104, 142, 118))
    cv.rect(92, 52, W - 92, 8, BB_HEDGE)
    for hx in range(96, W, 10):
        cv.ellipse(hx, 52, 5, 3, (44, 104, 46))
    cv.rect(92, 60, W - 92, foot - 60 + 1, BB_LAWN)
    # The grass, lighter at the back, with tufts that grow toward the front.
    for y in range(foot + 1, H):
        cv.hline(0, W - 1, y, BB_LAWN if y < 104 else (50, 106, 46) if y < 116 else BB_LAWN_DARK)
    for _ in range(140):
        y = rng.randrange(foot + 2, 124)
        x = rng.randrange(0, W)
        size = 1 + (y - foot) // 14
        cv.vline(x, y - size, y, BB_LAWN_DARK)
        if size > 1:
            cv.put(x + 1, y - size + 1, (78, 140, 66))
    # The inn's limestone side wing and its arched door (`YardPath` at its foot).
    for y in range(12, foot + 1):
        course = y // 8
        for x in range(92):
            joint = y % 8 == 7 or (x + (course % 2) * 10) % 20 == 0
            cv.put(x, y, BB_WALL_SEAM if joint else BB_WALL_CREAM)
    cv.rect(20, 22, 26, 18, (24, 34, 48))
    cv.rect(14, 22, 6, 18, (42, 78, 52))
    cv.rect(46, 22, 6, 18, (42, 78, 52))
    cv.rect(18, 40, 30, 3, (152, 72, 44))
    for fx in (23, 33, 43):
        cv.ellipse(fx, 38, 2, 2, (232, 66, 66))
    for ix, iy in ((8, 30), (12, 50), (6, 66), (84, 30), (86, 48)):
        cv.ellipse(ix, iy, 5, 4, BB_HEDGE)
    cv.rect(59, 58, 20, foot - 58 + 1, BB_MAHOG)
    cv.ellipse(69, 58, 10, 5, BB_MAHOG)
    cv.rect(62, 60, 6, 10, (248, 224, 124))
    cv.rect(70, 60, 6, 10, (248, 224, 124))
    # The downpipe that fills the barrel, down the wing's corner.
    cv.rect(86, 12, 3, 66, (92, 96, 104))
    # Terracotta flags in front of the wing, receding like the grass.
    sub = Canvas(W, H, None)
    beard_courses(sub, rng, BB_TERRA_GROUT, (BB_TERRA, (186, 98, 66), (166, 82, 56)), (204, 120, 84), 4, 0, 95)
    for y in range(foot + 1, H):
        reach = 95 - (y - foot) // 3
        for x in range(0, reach + 1):
            c = sub.get(x, y)
            if c is not None:
                cv.put(x, y, c)
    # The picket fence along the back, from the wing to the gate, its foot on the wall line.
    for rail in (62, 74):
        cv.rect(92, rail, 170, 3, BB_FENCE_DARK)
    for px in range(94, 260, 7):
        if 118 <= px <= 152:
            continue
        cv.rect(px, 56, 4, foot - 56 + 1, BB_FENCE)
        cv.put(px + 1, 55, BB_FENCE)
        cv.put(px + 2, 55, BB_FENCE)
    # Behind the gap's own sprite: the fence's dark shadow along the ground.
    cv.hline(92, 261, foot, BB_FENCE_DARK)
    # The arched iron gate to the harbour office (`ToHarbourOffice` at its foot).
    cv.rect(262, 44, 28, foot - 44 + 1, (132, 124, 112))
    cv.ellipse(276, 44, 14, 7, (132, 124, 112))
    cv.rect(266, 46, 20, foot - 46 + 1, (20, 24, 32))
    for bx in (270, 276, 282):
        cv.vline(bx, 46, foot, (92, 102, 114))
    cv.rect(290, 56, 30, foot - 56 + 1, BB_HEDGE)
    # Bramble's wicker basket on the grass (`DogBed`), and coiled nets beside the rack.
    cv.ellipse(220, 113, 14, 4, (150, 108, 56))
    cv.ellipse(220, 112, 11, 2, (96, 66, 34))
    cv.hline(208, 232, 115, (118, 84, 42))
    cv.ellipse(250, 93, 10, 4, (112, 106, 94))
    cv.ellipse(254, 95, 7, 3, (94, 88, 78))
    for fx, fy in ((244, 92), (252, 90), (258, 94)):
        cv.ellipse(fx, fy, 1, 1, (232, 136, 48))
    # The net rack and the barrel, with their shadows.
    for xx in range(BB_RACK_X0, BB_RACK_X1 + 4):
        cv.put(xx, BB_RACK_FOOT + 1, BB_LAWN_DARK)
    beard_rack(cv, BB_FENCE_DARK, (196, 188, 160), (232, 136, 48))
    cv.ellipse((BB_BARREL_X0 + BB_BARREL_X1) // 2 + 3, BB_BARREL_FOOT, 10, 2, (130, 64, 42))
    beard_barrel(cv, BB_OAK, (70, 72, 78), BB_QUAY_SEA, BB_OAK_DARK)
    return cv


def beard_yard_layers() -> Canvas:
    """The net loft yard's layers (P61-02, D-279): the net rack's posts and strands cover anyone
    behind them and the barrel covers anyone behind it, each with its own baseline; their feet
    on the grass are no-go."""
    cv = Canvas(W, H, None)
    beard_rack(cv, BB_BEHIND, BB_BEHIND, None)
    beard_barrel(cv, BB_BEHIND_2, BB_BEHIND_2, None, BB_BEHIND_2)
    cv.rect(BB_RACK_X0, BB_RACK_BACK + 1, BB_RACK_X1 - BB_RACK_X0 + 1, BB_RACK_FOOT - BB_RACK_BACK - 1, BB_NO_GO)
    cv.rect(BB_BARREL_X0 + 1, BB_BARREL_BACK + 1, BB_BARREL_X1 - BB_BARREL_X0 - 1, BB_BARREL_FOOT - BB_BARREL_BACK - 2, BB_NO_GO)
    return cv


def beard_counter(cv: Canvas, top: RGB, face: RGB, edge: RGB, shade: RGB) -> None:
    """Purser Wick's pine counter, out on the office floor with Wick behind it."""
    beard_block(cv, BB_COUNTER_X0, BB_COUNTER_X1, BB_COUNTER_BACK, BB_COUNTER_FOOT, BB_COUNTER_HEIGHT, top, face, edge, shade)
    front_top = BB_COUNTER_FOOT - BB_COUNTER_HEIGHT
    for px in range(BB_COUNTER_X0 + 4, BB_COUNTER_X1 - 4, 14):
        cv.rect(px, front_top + 3, 10, BB_COUNTER_HEIGHT - 6, shade)
    cv.hline(BB_COUNTER_X0, BB_COUNTER_X1, BB_COUNTER_FOOT, shade)


def beard_office_backdrop() -> Canvas:
    """The Borrowed Beard, the harbour office in depth (P61-02): the door and the tide table on
    the back wall, the window on the quay with the packet boat, the quay door, slate flags that
    grow toward the front, and Purser Wick's counter standing out on the floor."""
    rng = random.Random(6104)
    foot = BB_WALL_FOOT
    cv = Canvas(W, H, (30, 24, 22))
    cv.hline(0, W - 1, 15, BB_OFFICE_TRIM)
    for bx in range(10, W, 40):
        cv.rect(bx, 0, 6, 15, (46, 36, 30))
    cv.rect(0, 16, W, foot - 16 + 1, BB_OFFICE_WALL)
    cv.rect(0, 64, W, 2, BB_OFFICE_TRIM)
    for x in range(0, W, 8):
        cv.vline(x, 66, foot, (66, 58, 50))
    cv.rect(0, foot - 1, W, 2, (40, 34, 30))
    beard_courses(cv, rng, (34, 30, 30), ((48, 44, 42), (56, 52, 50), (44, 40, 40)), (70, 66, 62), 5)
    # The tide table on the back wall.
    cv.rect(18, 28, 26, 22, (248, 236, 198))
    cv.hline(18, 43, 28, BB_FENCE_DARK)
    cv.hline(18, 43, 49, BB_FENCE_DARK)
    cv.rect(21, 32, 16, 2, (148, 72, 24))
    cv.rect(21, 37, 20, 2, (124, 62, 24))
    cv.rect(21, 42, 14, 2, (124, 62, 24))
    # The door back to the yard (`OfficeDoor` at its foot).
    cv.rect(57, 50, 24, foot - 50 + 1, BB_OAK_DARK)
    cv.rect(59, 52, 20, foot - 52 + 1, BB_OAK)
    cv.rect(62, 55, 14, 12, BB_OAK_DARK)
    cv.rect(75, 68, 2, 2, BB_BRASS_LIGHT)
    # The window on the quay and the red-hulled packet boat (`PacketBoat`).
    cv.rect(186, 28, 76, 42, (108, 78, 48))
    cv.rect(189, 31, 70, 24, BB_SKY_LOW)
    cv.rect(189, 55, 70, 12, BB_QUAY_SEA)
    cv.hline(189, 258, 55, (168, 220, 246))
    cv.rect(198, 50, 34, 7, BB_BOAT_RED)
    cv.rect(202, 57, 26, 2, BB_BOAT_SHADE)
    cv.vline(215, 34, 50, BB_OAK_DARK)
    cv.rect(217, 36, 12, 13, (240, 234, 218))
    cv.vline(223, 31, 66, (108, 78, 48))
    cv.hline(189, 258, 43, (108, 78, 48))
    cv.rect(184, 70, 80, 3, BB_OFFICE_TRIM)
    # The quay door at the right (`Quay` at its foot), standing open on the bright quay.
    cv.rect(280, 50, 24, foot - 50 + 1, BB_OAK_DARK)
    cv.rect(282, 52, 20, foot - 52 + 1, (168, 212, 242))
    cv.rect(282, 70, 20, foot - 70 + 1, (150, 140, 120))
    cv.rect(282, 52, 6, foot - 52 + 1, BB_OAK)
    # The counter, and its shadow on the flags.
    for xx in range(BB_COUNTER_X0 + 2, BB_COUNTER_X1 + 5):
        cv.put(xx, BB_COUNTER_FOOT + 1, (28, 24, 24))
    beard_counter(cv, (194, 124, 58), (152, 94, 44), (214, 148, 78), (118, 70, 32))
    return cv


def beard_office_layers() -> Canvas:
    """The harbour office's layers (P61-02, D-279): the counter covers Purser Wick, and anyone
    else, behind it, and its footprint on the flags is no-go."""
    cv = Canvas(W, H, None)
    c = BB_BEHIND
    beard_counter(cv, c, c, c, c)
    cv.rect(BB_COUNTER_X0 + 1, BB_COUNTER_BACK + 1, BB_COUNTER_X1 - BB_COUNTER_X0 - 1, BB_COUNTER_FOOT - BB_COUNTER_BACK - 1, BB_NO_GO)
    return cv


# The Borrowed Beard's people (P61-02, D-293), drawn on the Lamplighter's frames: Tamsin on
# Nell's, Rook and Wick on Pike's. Rook keeps a grey beard on every frame that shows his face,
# and so does Tamsin once she wears the borrowed one; Wick has no hat.
TAMSIN_COLOURS = {
    "a": (138, 58, 30), "b": (40, 112, 118), "c": (232, 188, 148), "d": (42, 30, 22),
    "e": (54, 92, 70), "f": (176, 132, 72), "g": (64, 48, 36), "h": (34, 26, 22),
}
ROOK_COLOURS = {
    "a": (26, 30, 50), "b": (218, 170, 134), "c": (36, 28, 22), "d": (34, 48, 84),
    "e": (210, 176, 84), "f": (28, 32, 52), "g": (22, 20, 24), "h": (176, 176, 184),
}
WICK_COLOURS = {
    "a": (112, 96, 80), "b": (226, 186, 150), "c": (40, 30, 24), "d": (52, 80, 60),
    "e": (232, 228, 214), "f": (54, 50, 46), "g": (30, 26, 24),
}


def _beard(frames: list[list[str]], skin: str, beard: str) -> list[list[str]]:
    """Rook's beard: the face's lower two rows turn grey on every frame that shows his face (the
    bob's head is a row lower), and the back views keep his grey hair."""
    shows_face = {0: (5, 6), 1: (6,), 2: (5, 6), 3: (5, 6), 4: (5, 6), 5: (5, 6), 6: (5, 6), 7: (5, 6),
                  11: (5, 6), 12: (5, 6), 13: (5, 6)}
    out = []
    for k, rows in enumerate(frames):
        if k in shows_face:
            rows = [r[:3] + r[3:10].replace(skin, beard) + r[10:] if y in shows_face[k] else r for y, r in enumerate(rows)]
        out.append(rows)
    return out


def _no_hat(rows: list[str]) -> list[str]:
    """Pike's frames without his hat: the crown goes, and two rows of hair stay."""
    return ["............", "....aaaaa...", "....aaaaa..."] + rows[3:]


def tamsin_sheet() -> Canvas:
    return lamplighter_sheet(TAMSIN_COLOURS, lamplighter_frames(
        NELL_FRONT, NELL_BOB, NELL_SIDE_STRIDE, NELL_SIDE_TOGETHER,
        face="c", hair="a", three_quarter="ccdcd", cheek="c", detail="f", body="e"))


def tamsin_beard_sheet() -> Canvas:
    """Tamsin disguised (P61-02): the same frames with the borrowed grey beard on her chin, the
    look the script picks once she wears it."""
    frames = lamplighter_frames(
        NELL_FRONT, NELL_BOB, NELL_SIDE_STRIDE, NELL_SIDE_TOGETHER,
        face="c", hair="a", three_quarter="ccdcd", cheek="c", detail="f", body="e")
    return lamplighter_sheet({**TAMSIN_COLOURS, "i": BB_FUR}, _beard(frames, "c", "i"))


def rook_sheet() -> Canvas:
    frames = lamplighter_frames(
        PIKE_FRONT, PIKE_BOB, PIKE_SIDE_STRIDE, PIKE_SIDE_TOGETHER,
        face="b", hair="h", three_quarter="bbcbc", cheek="b", detail="e", body="d")
    return lamplighter_sheet(ROOK_COLOURS, _beard(frames, "b", "h"))


def wick_sheet() -> Canvas:
    bob = ["............", "............", "....aaaaa...", "....aaaaa..."] + PIKE_BOB[4:]
    return lamplighter_sheet(WICK_COLOURS, lamplighter_frames(
        _no_hat(PIKE_FRONT), bob, _no_hat(PIKE_SIDE_STRIDE), _no_hat(PIKE_SIDE_TOGETHER),
        face="b", hair="a", three_quarter="bbcbc", cheek="b", detail="e", body="d"))


# Bramble, the net-mender's grey dog (P61-02, D-293): 16x12 frames in a 4x2 grid. Row one is
# sitting facing the viewer, the same with his tongue out, and two steps facing right; row two
# is two steps toward the viewer, two steps away, and standing with his back turned. The script
# mirrors the right steps for the left.
BRAMBLE_FRAME = (16, 12)
BRAMBLE_COLOURS = {
    "a": (168, 170, 178), "b": (118, 120, 128), "c": (30, 28, 32), "d": (196, 52, 48),
    "e": (210, 212, 220),
}
BRAMBLE_SIT = [
    "................", "....bb....bb....", ".....baaaab.....", ".....acaaca.....", ".....aaccaa.....",
    "......adda......", ".....aaaaaa.....", "....aaeeeeaa....", "....aaeeeeaa....", "....aaaaaaaa....",
    "....bbaaaabb....", "................",
]
BRAMBLE_PANT = BRAMBLE_SIT[:5] + ["......addd......", ".....aaada......"] + BRAMBLE_SIT[7:]
BRAMBLE_SIDE_STRIDE = [
    "................", "...........bb...", "..........aaab..", "b.........aacaa.", ".b........aaaaac",
    "..aaaaaaaaada...", "..aaaaaaaaaa....", "..aeeeeeeeaa....", "..a.a....a.a....", ".a...a..a...a...",
    ".b...b..b...b...", "................",
]
BRAMBLE_SIDE_TOGETHER = BRAMBLE_SIDE_STRIDE[:8] + [
    "...aa.....aa....", "...aa.....aa....", "...bb.....bb....", "................",
]
BRAMBLE_FRONT_STEP = [
    "................", "....bb....bb....", ".....baaaab.....", ".....acaaca.....", ".....aaccaa.....",
    "......adda......", ".....aaaaaa.....", ".....aeeeea.....", ".....aeeeea.....", ".....a.aa.a.....",
    ".....a.aa.b.....", ".....b.bb.......",
]
BRAMBLE_BACK_STEP = [
    "................", "....bb....bb....", ".....baaaab.....", ".....aaaaaa.....", ".....aaaaaa.....",
    "......adda......", ".......bb.......", ".....aabbaa.....", ".....aaaaaa.....", ".....a.aa.a.....",
    ".....a.aa.b.....", ".....b.bb.......",
]


def bramble_sheet() -> Canvas:
    fw, fh = BRAMBLE_FRAME
    frames = [
        BRAMBLE_SIT, BRAMBLE_PANT, BRAMBLE_SIDE_STRIDE, BRAMBLE_SIDE_TOGETHER,
        BRAMBLE_FRONT_STEP, _mirror_rows(BRAMBLE_FRONT_STEP), BRAMBLE_BACK_STEP, _mirror_rows(BRAMBLE_BACK_STEP),
    ]
    cv = Canvas(fw * 4, fh * 2, None)
    for k, rows in enumerate(frames):
        ox, oy = (k % 4) * fw, (k // 4) * fh
        assert len(rows) == fh, (k, len(rows))
        for y, row in enumerate(rows):
            assert len(row) == fw, (k, y, row)
            for x, ch in enumerate(row):
                if ch != ".":
                    cv.put(ox + x, oy + y, BRAMBLE_COLOURS[ch])
    return cv


TT_SKY_1712_TOP = (118, 164, 206)
TT_SKY_1712_LOW = (164, 204, 236)
TT_TURF_1712 = (104, 128, 72)
TT_YARD_DIRT = (128, 102, 68)
TT_YARD_DARK = (96, 76, 48)
TT_TIMBER = (92, 64, 50)
TT_TIMBER_DARK = (60, 40, 28)
TT_BRICK = (164, 82, 46)
TT_WELL_STONE = (142, 134, 118)
TT_WELL_DARK = (84, 78, 68)
TT_BRASS = (212, 168, 62)
TT_BRASS_LIGHT = (250, 212, 82)
TT_LEAF = (28, 108, 56)
TT_LEAF_LIGHT = (46, 138, 72)
TT_ORANGE = (244, 122, 28)
TT_WOOD_TRUNK = (114, 72, 36)
TT_WALL_1912 = (22, 78, 62)
TT_WALL_STRIPE = (34, 98, 80)
TT_WAINSCOT_1912 = (88, 54, 34)
TT_FLOOR_1912 = (108, 74, 44)
TT_FLOOR_SEAM = (76, 50, 28)
TT_PORT_WINE = (108, 22, 44)
TT_FLOCK_BLUE = (38, 98, 232)
TT_GULL_WHITE = (242, 246, 252)
TT_SKY_2112 = (94, 106, 120)
TT_SKY_2112_FOG = (130, 142, 154)
TT_FLOOD = (46, 86, 114)
TT_ROOF_SLATE = (52, 66, 86)
TT_ROOF_SEAM = (36, 46, 62)


def _tt_gull_silhouette(cv: Canvas, cx: int, cy: int) -> None:
    cv.line(cx - 5, cy - 2, cx, cy + 1, TT_GULL_WHITE)
    cv.line(cx, cy + 1, cx + 5, cy - 2, TT_GULL_WHITE)
    cv.line(cx - 5, cy - 1, cx, cy + 2, TT_GULL_WHITE)
    cv.line(cx, cy + 2, cx + 5, cy - 1, TT_GULL_WHITE)


def _tt_cornerstone(cv: Canvas, x: int, y: int) -> None:
    cv.rect(x, y, 22, 20, TT_WELL_STONE)
    cv.hline(x, x + 21, y, (182, 174, 156))
    cv.hline(x, x + 21, y + 19, TT_WELL_DARK)
    cv.rect(x + 7, y + 7, 8, 6, TT_BRASS)
    cv.rect(x + 9, y + 9, 4, 2, TT_WELL_DARK)


def tides_past_backdrop() -> Canvas:
    cv = Canvas(W, H, TT_YARD_DARK)
    # Coastal 1712 harbor sky (`y=0..68`), colonial orchard lawn (`68..94`), trodden dirt (`94..125`).
    cv.dither_band(0, 68, TT_SKY_1712_TOP, TT_SKY_1712_LOW)
    for cx, cy, r in ((144, 24, 14), (242, 18, 12)):
        cv.ellipse(cx, cy, r, 4, (236, 244, 252))
    cv.rect(0, 68, W, 26, TT_TURF_1712)
    for y in range(94, 126):
        cv.hline(0, W - 1, y, TT_YARD_DIRT if y < 114 else TT_YARD_DARK)
    # Half-framed colonial Charter House on the left (`x=14..84, y=22..96`) with warm hearth & gate.
    cv.rect(16, 40, 62, 54, TT_TIMBER)
    cv.rect(20, 44, 54, 50, (74, 52, 38))
    cv.line(14, 40, 47, 18, TT_TIMBER_DARK)
    cv.line(80, 40, 47, 18, TT_TIMBER_DARK)
    cv.line(16, 41, 47, 20, TT_TIMBER)
    cv.line(78, 41, 47, 20, TT_TIMBER)
    cv.rect(22, 60, 24, 34, TT_BRICK)
    cv.rect(28, 72, 12, 22, (22, 16, 14))
    cv.ellipse(34, 86, 4, 4, TT_ORANGE)
    cv.rect(62, 68, 12, 26, TT_TIMBER_DARK)
    # CornerstoneBox1712 (`area CornerstoneBox1712: 162 66 22 20`).
    _tt_cornerstone(cv, 162, 66)
    # Orchard mulch ring under OrangeTree (`area OrangeTree: 215 48 32 42`) and RedLeadPaint tin (`284 66 18 20`).
    cv.ellipse(231, 88, 14, 4, TT_YARD_DARK)
    cv.rect(283, 74, 20, 12, TT_TIMBER)
    cv.rect(287, 67, 12, 9, (124, 126, 132))
    cv.rect(287, 67, 12, 3, (196, 48, 32))
    # Widow Fenn's oak sewing bench (`SewingBench1712 at 267 112`).
    cv.rect(254, 108, 26, 4, TT_TIMBER)
    cv.rect(256, 112, 3, 7, TT_TIMBER_DARK)
    cv.rect(274, 112, 3, 7, TT_TIMBER_DARK)
    cv.ellipse(260, 106, 3, 2, TT_GULL_WHITE)
    cv.hline(0, W - 1, 125, TT_YARD_DARK)
    return cv


def tides_present_backdrop() -> Canvas:
    cv = Canvas(W, H, (20, 28, 36))
    # Striped 1912 boarding house parlour wallpaper (`y=15..76`), mahogany wainscot (`76..98`), floor (`98..125`).
    cv.rect(0, 0, W, 15, (28, 22, 20))
    cv.hline(0, W - 1, 15, TT_WAINSCOT_1912)
    for y in range(16, 76):
        for x in range(W):
            cv.put(x, y, TT_WALL_STRIPE if x % 10 < 2 else TT_WALL_1912)
    cv.rect(0, 76, W, 22, TT_WAINSCOT_1912)
    cv.hline(0, W - 1, 76, (124, 78, 48))
    for y in range(98, 126):
        c = TT_FLOOR_SEAM if (y - 98) % 7 == 6 else TT_FLOOR_1912
        for x in range(W):
            cv.put(x, y, TT_FLOOR_SEAM if (x + ((y - 98) // 7) * 18) % 36 == 0 else c)
    # Boarding house register & framed harbour photo on left wall (`x=28..72`).
    cv.rect(28, 28, 28, 22, (112, 74, 42))
    cv.rect(31, 31, 22, 16, TT_SKY_1712_TOP)
    # CornerstoneBox1912 (`area CornerstoneBox1912: 162 66 22 20`).
    _tt_cornerstone(cv, 162, 66)
    # Reception desk & PortBottle (`area PortBottle: 221 62 20 26` around `231 76`).
    cv.rect(214, 75, 34, 19, TT_TIMBER)
    cv.hline(214, 247, 75, (148, 96, 54))
    cv.ellipse(222, 73, 2, 2, TT_BRASS_LIGHT)
    cv.rect(229, 66, 5, 9, TT_PORT_WINE)
    cv.rect(230, 62, 3, 4, TT_PORT_WINE)
    cv.rect(236, 72, 9, 3, (230, 220, 196))
    # Front door & Cobalt GullHandbillProp (`area GullHandbillProp: 282 58 24 30` at `294 76`).
    cv.rect(276, 36, 36, 62, TT_TIMBER_DARK)
    cv.rect(279, 39, 30, 59, TT_TIMBER)
    cv.rect(284, 60, 20, 26, TT_FLOCK_BLUE)
    cv.rect(285, 61, 18, 24, TT_GULL_WHITE)
    cv.rect(286, 62, 16, 22, TT_FLOCK_BLUE)
    _tt_gull_silhouette(cv, 294, 71)
    cv.hline(287, 300, 80, TT_GULL_WHITE)
    cv.hline(0, W - 1, 125, TT_FLOOR_SEAM)
    return cv


def tides_future_backdrop() -> Canvas:
    rng = random.Random(2112)
    cv = Canvas(W, H, (24, 30, 40))
    # Flooded 2112 sky (`y=0..64`), circling distant gulls, inundated gable-tops (`64..82`), slate roof (`82..125`).
    cv.dither_band(0, 64, TT_SKY_2112, TT_SKY_2112_FOG)
    for gx, gy in ((132, 30), (194, 24), (244, 34)):
        _tt_gull_silhouette(cv, gx, gy)
    cv.rect(0, 64, W, 18, TT_FLOOD)
    for rx in (18, 84, 152, 212):
        cv.rect(rx, 66, 22, 14, TT_ROOF_SLATE)
        cv.put(rx + 10, 72, TT_BRASS_LIGHT)
    for _ in range(28):
        wx, wy = rng.randrange(0, W - 6), rng.randrange(65, 81)
        cv.hline(wx, wx + 4, wy, (92, 142, 174))
    for y in range(82, 126):
        c = TT_ROOF_SEAM if (y - 82) % 6 == 5 else TT_ROOF_SLATE
        for x in range(W):
            cv.put(x, y, TT_ROOF_SEAM if (x + ((y - 82) // 6) * 14) % 28 == 0 else c)
    # Flock checkpoint barrier behind `Checkpoint at 69 94`.
    for sx in range(44, 92, 8):
        col = (232, 62, 86) if (sx // 8) % 2 == 0 else TT_GULL_WHITE
        cv.rect(sx, 77, 8, 5, col)
    cv.rect(46, 82, 3, 12, TT_WELL_DARK)
    cv.rect(86, 82, 3, 12, TT_WELL_DARK)
    # Copper gutter along roof edge behind `RoofGutter at 128 94`.
    cv.rect(120, 78, 22, 5, (186, 114, 62))
    # StormTerminal capacitor & roof conduit (`area StormTerminal: 222 54 18 32` at `231 76`).
    cv.hline(128, 231, 80, TT_BRASS)
    cv.rect(228, 62, 6, 24, TT_BRASS)
    cv.ellipse(231, 60, 5, 5, TT_BRASS_LIGHT)
    cv.rect(225, 82, 12, 4, TT_WELL_DARK)
    # Rooftop planter curbing for GiantOrangeTree (`294 76`).
    cv.rect(278, 82, 32, 7, TT_WELL_DARK)
    cv.hline(0, W - 1, 125, TT_ROOF_SEAM)
    return cv


def tides_well_sheet() -> Canvas:
    """Two 28x32 frames over `area TideWell1712/1912/2112: 100 54 28 32`: idle well, then charged glow."""
    ww, wh = 28, 32
    cv = Canvas(ww * 2, wh, CLEAR)
    for f in range(2):
        ox = f * ww
        # Stone well ring and dark shaft interior.
        cv.rect(ox + 2, 16, 18, 14, TT_WELL_STONE)
        cv.hline(ox + 2, ox + 19, 16, (182, 174, 156))
        cv.hline(ox + 2, ox + 19, 29, TT_WELL_DARK)
        cv.rect(ox + 4, 17, 14, 3, (22, 26, 34))
        # Oak windlass frame and rope.
        cv.rect(ox + 3, 3, 2, 14, TT_WOOD_TRUNK)
        cv.rect(ox + 17, 3, 2, 14, TT_WOOD_TRUNK)
        cv.rect(ox + 2, 3, 18, 3, TT_WOOD_TRUNK)
        cv.vline(ox + 11, 6, 17, (206, 176, 126))
        # Doctor Brine's brass pump on the right rim.
        cv.rect(ox + 20, 14, 6, 14, TT_BRASS)
        cv.ellipse(ox + 23, 13, 3, 3, TT_BRASS_LIGHT if f == 0 else (64, 244, 154))
        if f == 1:
            cv.ellipse(ox + 23, 13, 5, 5, (34, 197, 94))
            cv.ellipse(ox + 23, 13, 2, 2, (232, 255, 238))
    return cv


def tides_orange_tree_sheet() -> Canvas:
    """Two 32x42 frames over `area OrangeTree: 215 48 32 42`: young tree, then felled stump."""
    tw, th = 32, 42
    cv = Canvas(tw * 2, th, CLEAR)
    # Frame 0: stunted 1712 orchard orange tree with golden fruit.
    cv.rect(13, 22, 6, 19, TT_WOOD_TRUNK)
    cv.ellipse(16, 17, 12, 12, TT_LEAF)
    cv.ellipse(14, 13, 8, 7, TT_LEAF_LIGHT)
    for fx, fy in ((10, 14), (20, 12), (17, 21), (11, 20), (22, 19)):
        cv.ellipse(fx, fy, 2, 2, TT_ORANGE)
    # Frame 1: felled trunk stump with pale rings.
    ox = tw
    cv.rect(ox + 10, 31, 12, 10, TT_WOOD_TRUNK)
    cv.ellipse(ox + 16, 31, 6, 3, (172, 120, 72))
    cv.ellipse(ox + 16, 31, 3, 1, (206, 160, 108))
    return cv


def tides_giant_tree_sheet() -> Canvas:
    """Two 40x54 frames over `area GiantOrangeTree: 274 36 40 54`: towering canopy, then gone."""
    gw, gh = 40, 54
    cv = Canvas(gw * 2, gh, CLEAR)
    # Frame 0: huge 200-year orange tree towering over the roost; Frame 1 remains CLEAR (gone in 2112!).
    cv.rect(16, 26, 8, 27, TT_WOOD_TRUNK)
    cv.rect(12, 46, 16, 7, TT_TIMBER_DARK)
    cv.ellipse(20, 19, 17, 16, TT_LEAF)
    cv.ellipse(16, 14, 11, 10, TT_LEAF_LIGHT)
    for fx, fy in ((10, 16), (26, 12), (22, 24), (14, 24), (29, 21), (19, 9)):
        cv.ellipse(fx, fy, 2, 2, TT_ORANGE)
    return cv


def tides_banner_sheet() -> Canvas:
    """Two 26x32 frames over `area GullBannerProp: 160 56 26 32`: bare mast, then flying gull banner."""
    bw, bh = 26, 32
    cv = Canvas(bw * 2, bh, CLEAR)
    for f in range(2):
        ox = f * bw
        cv.rect(ox + 12, 2, 2, 29, TT_TIMBER)
        cv.hline(ox + 4, ox + 21, 5, TT_TIMBER)
        if f == 0:
            cv.rect(ox + 5, 7, 16, 20, TT_ROOF_SEAM)
            cv.hline(ox + 6, ox + 20, 16, TT_SKY_2112)
            _tt_gull_silhouette(cv, ox + 13, 14)
        else:
            cv.rect(ox + 4, 6, 18, 23, TT_FLOCK_BLUE)
            cv.rect(ox + 5, 7, 16, 21, TT_GULL_WHITE)
            cv.rect(ox + 6, 8, 14, 19, TT_FLOCK_BLUE)
            _tt_gull_silhouette(cv, ox + 13, 16)
    return cv


SW_SKY_TOP = (10, 15, 32)
SW_SKY_LOW = (20, 32, 58)
SW_HEADLAND = (14, 24, 38)
SW_PINE = (18, 34, 42)
SW_SEA = (18, 38, 66)
SW_SEA_GLINT = (82, 118, 154)
SW_COBBLE = (44, 52, 64)
SW_COBBLE_DARK = (32, 38, 48)
SW_COBBLE_LITE = (64, 74, 90)
SW_QUAY_STONE = (76, 84, 98)
SW_STONE_EDGE = (106, 116, 132)
SW_MOON = (252, 238, 148)
SW_AMBER = (245, 166, 36)
SW_AMBER_HOT = (254, 226, 132)
SW_OAK = (98, 60, 32)
SW_OAK_DARK = (58, 34, 18)
SW_OAK_LIGHT = (138, 88, 48)
SW_IRON = (26, 30, 38)
SW_RUBY = (218, 56, 48)
SW_RUBY_LIGHT = (250, 138, 96)
SW_YARD_SKY_TOP = (10, 22, 18)
SW_YARD_SKY_LOW = (18, 38, 30)
SW_CYPRESS = (18, 48, 32)
SW_YARD_WALL = (42, 54, 46)
SW_YARD_MORTAR = (28, 38, 32)
SW_YARD_TURF = (24, 50, 34)
SW_YARD_TURF_DARK = (18, 38, 26)
SW_SAND = (168, 144, 98)
SW_SAND_DARK = (136, 114, 74)
SW_CHALK = (224, 214, 184)
SW_STRAW = (214, 162, 52)
SW_STRAW_DARK = (162, 112, 32)
SW_TAV_CEIL = (30, 18, 12)
SW_TAV_WALL = (76, 48, 32)
SW_TAV_WALL_LIT = (96, 60, 38)
SW_TAV_WAINSCOT = (52, 30, 18)
SW_TAV_FLOOR = (68, 42, 26)
SW_TAV_SEAM = (44, 26, 16)
SW_HEARTH_STONE = (72, 68, 64)
SW_HEARTH_DARK = (46, 42, 40)


def sword_tidewalk_backdrop() -> Canvas:
    cv = Canvas(W, H, SW_COBBLE_DARK)
    # Midnight coastal sky (`y=0..48`) with scattered stars and upper-right crescent moon.
    cv.dither_band(0, 48, SW_SKY_TOP, SW_SKY_LOW)
    for sx, sy in ((82, 8), (118, 16), (154, 7), (192, 19), (218, 10), (284, 14), (304, 24), (138, 26)):
        cv.put(sx, sy, (214, 224, 244))
    cv.ellipse(250, 19, 8, 8, SW_MOON)
    cv.ellipse(253, 17, 7, 7, SW_SKY_TOP)
    # Distant bay ridges and pine silhouettes (`y=34..54`).
    for x in range(44, 286):
        ridge = 40 + int(5 * ((x % 37) < 18)) + ((x * 7) % 5) - (8 if 92 <= x <= 146 or 204 <= x <= 252 else 0)
        cv.vline(x, ridge, 54, SW_HEADLAND if x % 5 != 0 else SW_PINE)
    cv.rect(112, 39, 2, 2, SW_AMBER_HOT)
    # Night harbour channel (`y=54..80`) with moonlit ripples and a moored brigantine.
    for y in range(54, 80):
        cv.hline(0, W - 1, y, SW_SEA if y < 68 else (14, 30, 52))
    for rx, ry, rw in ((78, 59, 10), (124, 65, 14), (242, 58, 16), (244, 63, 12), (246, 68, 10), (248, 73, 8)):
        cv.hline(rx, rx + rw, ry, SW_MOON if rx >= 240 else SW_SEA_GLINT)
    # Moored ship hull & rigged masts at `x=172..224`.
    cv.rect(176, 60, 40, 7, (24, 28, 38))
    cv.rect(180, 67, 32, 3, (16, 20, 28))
    cv.vline(190, 38, 60, (32, 38, 50))
    cv.vline(205, 42, 60, (32, 38, 50))
    cv.hline(182, 198, 45, (38, 44, 58))
    cv.hline(198, 212, 48, (38, 44, 58))
    cv.put(190, 52, SW_AMBER_HOT)
    # Granite quay seawall (`y=78..88`) and rope bollards placed between walking marks.
    cv.rect(0, 79, W, 9, SW_QUAY_STONE)
    cv.hline(0, W - 1, 79, SW_STONE_EDGE)
    cv.hline(0, W - 1, 87, SW_COBBLE_DARK)
    for bx in (92, 136, 184, 228):
        cv.rect(bx - 2, 71, 5, 10, SW_IRON)
        cv.rect(bx - 3, 70, 7, 2, SW_QUAY_STONE)
    for x0 in (92, 136, 184):
        for dx in range(45):
            dip = int(4 * (1.0 - ((dx - 22) / 22.0) ** 2))
            cv.put(x0 + dx, 73 + dip, (86, 68, 44))
    # Far-left Drowned Lantern facade behind `ToDrownedLantern at 24 94`.
    cv.rect(4, 38, 48, 49, SW_OAK_DARK)
    for i in range(18):
        cv.hline(2 + i, 53 - i, 38 - i // 2, (34, 40, 52))
    cv.rect(16, 56, 16, 31, SW_OAK)
    cv.rect(18, 58, 12, 29, (46, 26, 16))
    cv.hline(18, 29, 64, SW_IRON)
    cv.hline(18, 29, 78, SW_IRON)
    cv.put(27, 72, SW_AMBER)
    cv.rect(36, 52, 12, 12, SW_OAK_DARK)
    cv.rect(38, 54, 8, 8, SW_AMBER)
    cv.vline(42, 54, 61, SW_OAK_DARK)
    cv.hline(38, 45, 58, SW_OAK_DARK)
    # Wrought-iron lantern beside the inn (`x=54..60`, clear of `TidewalkWest at 69 94`).
    cv.vline(54, 46, 82, SW_IRON)
    cv.hline(54, 59, 46, SW_IRON)
    cv.rect(57, 48, 5, 6, SW_AMBER)
    cv.rect(58, 49, 3, 4, SW_AMBER_HOT)
    # Far-right cypress gate behind `ToFencingYard at 294 94`.
    for cx, ch in ((282, 22), (296, 26), (310, 20)):
        cv.ellipse(cx, 48 - ch // 2, 7, ch // 2, SW_PINE)
    cv.rect(274, 46, 42, 41, (48, 56, 66))
    cv.hline(274, 315, 46, SW_STONE_EDGE)
    cv.rect(286, 56, 17, 31, (24, 34, 28))
    for rx in range(288, 302, 3):
        cv.vline(rx, 57, 86, SW_IRON)
    cv.line(290, 48, 299, 53, SW_STONE_EDGE)
    cv.line(299, 48, 290, 53, SW_STONE_EDGE)
    # Nocturnal cobblestone waterfront (`y=88..125`).
    for y in range(88, 126):
        row_dark = (y - 88) % 5 == 0
        for x in range(W):
            mortar = row_dark or (x + ((y - 88) // 5) * 7) % 14 == 0
            if mortar:
                c = SW_COBBLE_DARK
            elif 46 <= x <= 62 and y < 104 and (x + y) % 2 == 0:
                c = (94, 72, 40)
            elif ((x // 14 + y // 5) % 3) == 0:
                c = SW_COBBLE_LITE
            else:
                c = SW_COBBLE
            cv.put(x, y, c)
    cv.hline(0, W - 1, 125, SW_COBBLE_DARK)
    return cv


def sword_yard_backdrop() -> Canvas:
    cv = Canvas(W, H, SW_YARD_TURF_DARK)
    # Deep emerald night sky (`y=0..42`) and clipped cypress hedge beyond the courtyard wall.
    cv.dither_band(0, 42, SW_YARD_SKY_TOP, SW_YARD_SKY_LOW)
    for sx, sy in ((54, 10), (112, 8), (186, 12), (242, 7), (294, 14)):
        cv.put(sx, sy, (210, 224, 214))
    for cx in range(14, W, 22):
        cv.ellipse(cx, 38, 13, 18, SW_CYPRESS)
        cv.ellipse(cx + 8, 41, 11, 13, (14, 38, 24))
    # Ashlar stone garden wall (`y=42..86`) with ivy vines.
    for y in range(42, 86):
        seam_y = (y - 42) % 7 == 0
        for x in range(W):
            seam_x = (x + ((y - 42) // 7) * 9) % 18 == 0
            cv.put(x, y, SW_YARD_MORTAR if (seam_y or seam_x) else SW_YARD_WALL)
    cv.rect(0, 41, W, 3, (64, 78, 68))
    for vx, vy, vw in ((36, 44, 20), (138, 44, 28), (192, 44, 24), (272, 44, 32)):
        cv.rect(vx, vy, vw, 4, (32, 82, 44))
        cv.rect(vx + 4, vy + 4, vw // 2, 5, (44, 104, 56))
    # Courtyard sconce brazier on far left (`x=28`).
    cv.rect(25, 58, 6, 6, SW_IRON)
    cv.rect(26, 54, 4, 4, SW_AMBER)
    cv.rect(27, 53, 2, 2, SW_AMBER_HOT)
    # West iron gate back to Tidewalk behind `YardGate at 69 94`.
    cv.rect(56, 48, 26, 38, SW_YARD_MORTAR)
    cv.rect(59, 51, 20, 35, SW_SKY_TOP)
    for rx in range(62, 78, 4):
        cv.vline(rx, 51, 85, SW_IRON)
    cv.hline(59, 78, 62, SW_IRON)
    cv.hline(59, 78, 76, SW_IRON)
    # Weapons rack holding practice foils (`x=104..134, y=54..85`).
    cv.rect(104, 56, 30, 30, SW_OAK_DARK)
    cv.hline(105, 132, 62, SW_OAK_LIGHT)
    cv.hline(105, 132, 76, SW_OAK_LIGHT)
    for fx in (110, 118, 126):
        cv.vline(fx, 52, 83, (186, 194, 206))
        cv.hline(fx - 2, fx + 2, 78, SW_AMBER)
    # Keystone crossed-foils plaque centered over Vell's circle (`x=148..170, y=50..66`).
    cv.rect(147, 50, 24, 16, (58, 72, 62))
    cv.hline(147, 170, 50, SW_STONE_EDGE)
    cv.line(152, 53, 166, 63, SW_CHALK)
    cv.line(166, 53, 152, 63, SW_CHALK)
    # Straw fencing pell / practice dummy (`x=206..226, y=52..86`) beside the right door.
    cv.rect(213, 66, 6, 20, SW_OAK_DARK)
    cv.rect(209, 52, 14, 16, SW_STRAW)
    cv.rect(211, 54, 10, 12, SW_STRAW_DARK)
    cv.rect(213, 56, 6, 6, SW_RUBY)
    cv.rect(215, 58, 2, 2, SW_CHALK)
    cv.hline(204, 227, 57, SW_OAK)
    # Braced timber shed door behind `YardDoor at 249 94`.
    cv.rect(236, 48, 26, 38, SW_OAK_DARK)
    cv.rect(239, 51, 20, 35, SW_OAK)
    for dx in (244, 249, 254):
        cv.vline(dx, 51, 85, SW_OAK_DARK)
    cv.hline(239, 258, 59, SW_IRON)
    cv.hline(239, 258, 77, SW_IRON)
    cv.rect(266, 54, 4, 6, SW_AMBER)
    # Courtyard turf & flagstone paving (`y=86..125`) framing the sandy `YardCircle at 159 94`.
    for y in range(86, 126):
        for x in range(W):
            border = (y == 86) or (x % 24 == 0 and y % 12 < 2)
            cv.put(x, y, SW_YARD_TURF_DARK if border else SW_YARD_TURF)
    cv.ellipse(159, 98, 46, 14, SW_CHALK)
    cv.ellipse(159, 98, 44, 12, SW_SAND)
    cv.ellipse(159, 98, 36, 8, SW_SAND_DARK)
    cv.hline(0, W - 1, 125, SW_YARD_MORTAR)
    return cv


def sword_lantern_backdrop() -> Canvas:
    cv = Canvas(W, H, SW_TAV_FLOOR)
    # Dark beamed tavern ceiling (`y=0..16`).
    cv.rect(0, 0, W, 16, SW_TAV_CEIL)
    for bx in range(18, W, 44):
        cv.rect(bx, 0, 8, 16, SW_OAK_DARK)
    cv.hline(0, W - 1, 16, SW_OAK_DARK)
    # Warm fire-lit timber walls & vertical wainscot (`y=17..88`).
    cv.rect(0, 17, W, 45, SW_TAV_WALL)
    cv.rect(112, 22, 96, 40, SW_TAV_WALL_LIT)
    cv.rect(218, 22, 62, 40, SW_TAV_WALL_LIT)
    cv.rect(0, 62, W, 26, SW_TAV_WAINSCOT)
    cv.hline(0, W - 1, 62, SW_OAK_LIGHT)
    for x in range(4, W, 8):
        cv.vline(x, 63, 87, (38, 22, 14))
    # Ship's keg corner on far left (`x=14..42, y=64..88`).
    for kx, ky in ((14, 68), (28, 68), (21, 56)):
        cv.rect(kx, ky, 12, 14, SW_OAK)
        cv.rect(kx + 1, ky + 3, 10, 2, SW_IRON)
        cv.rect(kx + 1, ky + 10, 10, 2, SW_IRON)
    # Studded tavern entrance door behind `LanternDoor at 69 94`.
    cv.rect(54, 40, 30, 48, SW_OAK_DARK)
    cv.rect(57, 43, 24, 45, SW_OAK)
    cv.rect(65, 50, 8, 8, SW_SKY_TOP)
    cv.vline(69, 50, 57, SW_IRON)
    cv.hline(57, 80, 61, SW_IRON)
    cv.hline(57, 80, 79, SW_IRON)
    cv.rect(75, 67, 3, 3, SW_AMBER)
    # Hanging ruby glass ship's lantern above the center bar (`x=159`).
    cv.vline(159, 16, 22, SW_IRON)
    cv.rect(155, 22, 9, 11, SW_IRON)
    cv.rect(156, 24, 7, 7, SW_RUBY)
    cv.rect(158, 25, 3, 4, SW_RUBY_LIGHT)
    # Carved CIDER BAR signboard & shelf alcove (`x=118..200, y=38..68`).
    cv.rect(126, 36, 66, 11, SW_OAK_DARK)
    cv.rect(128, 37, 62, 9, (46, 28, 16))
    text(cv, 133, 38, "CIDER BAR", SW_AMBER_HOT, SW_OAK_DARK)
    cv.rect(120, 49, 78, 19, (42, 24, 16))
    cv.hline(120, 197, 58, SW_OAK_LIGHT)
    for bx, col in ((125, (64, 128, 72)), (133, (176, 82, 46)), (141, (206, 162, 68)), (153, (78, 140, 86)),
                    (165, (186, 146, 62)), (175, (148, 62, 48)), (185, (216, 178, 84))):
        cv.rect(bx, 51, 5, 7, col)
        cv.rect(bx + 1, 60, 5, 6, (178, 176, 168))
    # Heavy oak bar counter & brass taps behind `CounterMark at 159 94`.
    cv.rect(114, 67, 90, 21, SW_OAK_DARK)
    cv.rect(112, 65, 94, 4, SW_OAK_LIGHT)
    for px in (122, 146, 170):
        cv.rect(px, 72, 18, 12, SW_OAK)
    cv.rect(156, 59, 6, 6, SW_AMBER)
    cv.rect(162, 61, 4, 2, SW_AMBER_HOT)
    # Cobble tavern fireplace behind `FireplaceMark at 249 94`.
    cv.rect(222, 34, 54, 54, SW_HEARTH_STONE)
    cv.rect(226, 38, 46, 22, SW_HEARTH_DARK)
    cv.rect(220, 58, 58, 4, SW_OAK_DARK)
    cv.rect(230, 49, 4, 9, SW_AMBER)
    cv.rect(264, 49, 4, 9, SW_AMBER)
    cv.rect(232, 64, 34, 24, (24, 16, 12))
    cv.rect(236, 78, 26, 6, SW_OAK_DARK)
    for fx, fh in ((238, 10), (244, 14), (250, 12), (256, 8)):
        cv.rect(fx, 80 - fh, 5, fh, SW_AMBER)
        cv.rect(fx + 1, 82 - fh, 3, max(2, fh - 4), SW_AMBER_HOT)
    # Upright oak cider cask on far right (`x=284..306`).
    cv.rect(284, 58, 22, 30, SW_OAK)
    cv.rect(283, 62, 24, 3, SW_IRON)
    cv.rect(283, 79, 24, 3, SW_IRON)
    cv.rect(291, 69, 8, 6, SW_RUBY)
    cv.put(295, 76, SW_AMBER)
    # Hardwood plank floorboards (`y=88..125`).
    for y in range(88, 126):
        seam_y = (y - 88) % 6 == 0
        for x in range(W):
            seam_x = (x + ((y - 88) // 6) * 19) % 38 == 0
            warm = 224 <= x <= 274 and y < 110 and (x + y) % 3 == 0
            cv.put(x, y, SW_TAV_SEAM if (seam_y or seam_x) else ((104, 62, 32) if warm else SW_TAV_FLOOR))
    cv.hline(0, W - 1, 125, SW_TAV_SEAM)
    return cv


WC_NIGHT_TOP = (12, 16, 28)
WC_NIGHT_LOW = (22, 30, 48)
WC_PLASTER = (62, 58, 54)
WC_PLASTER_DARK = (46, 42, 40)
WC_TIMBER = (84, 58, 38)
WC_TIMBER_DARK = (50, 34, 22)
WC_TIMBER_LIGHT = (118, 84, 54)
WC_FLOOR = (58, 42, 28)
WC_FLOOR_SEAM = (36, 26, 18)
WC_COT_WOOL = (128, 120, 108)
WC_COPPER = (188, 114, 52)
WC_COPPER_LIGHT = (232, 166, 94)
WC_VERDIGRIS = (72, 166, 134)
WC_CYAN = (72, 206, 246)
WC_CYAN_CORE = (226, 244, 254)
WC_CH_WALL = (64, 52, 40)
WC_CH_TRIM = (108, 86, 60)
WC_STONE = (74, 78, 86)
WC_STONE_LIGHT = (106, 112, 122)
WC_STONE_DARK = (48, 52, 58)
WC_BRASS = (206, 162, 68)
WC_BRASS_DARK = (142, 104, 42)
WC_HILL_TURF = (34, 52, 38)
WC_HILL_DARK = (24, 38, 28)
WC_TIDE = (54, 152, 178)
WC_FOAM = (212, 242, 248)
WC_PARCHMENT = (238, 228, 206)


def wc_attic_backdrop() -> Canvas:
    cv = Canvas(W, H, WC_FLOOR_SEAM)
    # Dark starry eaves exterior & pitched oak roof framing (`y=0..88`).
    cv.dither_band(0, 44, WC_NIGHT_TOP, WC_NIGHT_LOW)
    cv.rect(0, 20, W, 68, WC_PLASTER)
    # Sloped triangular attic gable & rafters meeting the center ridge `(159, 4)`.
    for y in range(44):
        inset = max(0, (44 - y) * 3)
        cv.hline(0, inset, y, WC_NIGHT_TOP if y < 22 else WC_NIGHT_LOW)
        cv.hline(W - 1 - inset, W - 1, y, WC_NIGHT_TOP if y < 22 else WC_NIGHT_LOW)
    cv.line(0, 44, 159, 4, WC_TIMBER_DARK)
    cv.line(159, 4, W - 1, 44, WC_TIMBER_DARK)
    cv.line(0, 45, 159, 5, WC_TIMBER_LIGHT)
    cv.line(159, 5, W - 1, 45, WC_TIMBER_LIGHT)
    for rx in (52, 106, 212, 266):
        cv.vline(rx, max(6, abs(159 - rx) // 4 + 6), 88, WC_PLASTER_DARK)
    cv.rect(96, 19, 128, 3, WC_TIMBER_DARK)
    # Splintered storm breach in the left roof where the weathercock fell (`x=52..88, y=14..38`).
    cv.ellipse(69, 25, 18, 11, WC_NIGHT_TOP)
    cv.ellipse(69, 25, 15, 9, (18, 28, 48))
    for sx, sy in ((61, 21), (75, 19), (66, 29)):
        cv.put(sx, sy, WC_CYAN_CORE)
    for bx0, by0, bx1, by1 in ((53, 21, 61, 26), (78, 18, 86, 25), (60, 32, 72, 36)):
        cv.line(bx0, by0, bx1, by1, WC_TIMBER_LIGHT)
    # Mullioned dormer window right (`x=194..228, y=38..68`) looking out to harbour lanterns.
    cv.rect(194, 38, 34, 30, WC_TIMBER_DARK)
    cv.rect(197, 41, 28, 24, WC_NIGHT_LOW)
    cv.vline(211, 41, 64, WC_TIMBER_LIGHT)
    cv.hline(197, 224, 53, WC_TIMBER_LIGHT)
    for lx, ly in ((203, 57), (218, 59), (207, 47)):
        cv.put(lx, ly, SW_AMBER_HOT)
    # Wren's wooden cot under the left eaves (`CotMark at 69 94`, behind `WeathercockProp`).
    cv.rect(46, 72, 46, 16, WC_TIMBER_DARK)
    cv.rect(48, 70, 42, 10, WC_COT_WOOL)
    cv.rect(49, 67, 13, 6, WC_PARCHMENT)
    cv.hline(48, 89, 75, (94, 88, 80))
    # Wren's WritingDesk at center (`DeskMark at 159 94`, `prop WritingDesk at 159 76`).
    cv.rect(140, 66, 38, 4, WC_TIMBER_LIGHT)
    cv.rect(142, 70, 34, 18, WC_TIMBER)
    cv.rect(144, 72, 13, 7, WC_TIMBER_DARK)
    cv.rect(161, 72, 13, 7, WC_TIMBER_DARK)
    # Open storm almanac, brass candle, and quill pot on desktop (`y=58..66`).
    cv.rect(149, 62, 16, 4, WC_PARCHMENT)
    cv.hline(150, 163, 65, (148, 42, 36))
    cv.rect(170, 61, 3, 5, WC_BRASS)
    cv.put(171, 59, SW_AMBER_HOT)
    cv.rect(142, 62, 4, 4, WC_STONE_DARK)
    cv.line(144, 62, 146, 56, WC_PARCHMENT)
    # Attic stairwell down to The Customs House behind `AtticStairs at 249 94`.
    cv.rect(236, 52, 28, 36, WC_TIMBER_DARK)
    cv.rect(239, 55, 22, 33, (28, 22, 18))
    for sy in range(58, 86, 6):
        cv.hline(240, 259, sy, WC_TIMBER)
    cv.rect(234, 68, 4, 20, WC_TIMBER_LIGHT)
    cv.rect(262, 68, 4, 20, WC_TIMBER_LIGHT)
    cv.hline(234, 265, 68, WC_TIMBER_LIGHT)
    # Warm timber attic floorboards (`y=88..125`).
    for y in range(88, 126):
        seam_y = (y - 88) % 6 == 0
        for x in range(W):
            seam_x = (x + ((y - 88) // 6) * 21) % 42 == 0
            cv.put(x, y, WC_FLOOR_SEAM if (seam_y or seam_x) else WC_FLOOR)
    cv.hline(0, W - 1, 125, WC_FLOOR_SEAM)
    return cv


def wc_customs_backdrop() -> Canvas:
    cv = Canvas(W, H, WC_STONE_DARK)
    # Coffered mahogany Customs ceiling (`y=0..16`) and panelled oak counting hall (`16..88`).
    cv.rect(0, 0, W, 16, WC_TIMBER_DARK)
    cv.rect(0, 16, W, 72, WC_CH_WALL)
    cv.rect(0, 62, W, 26, (50, 38, 28))
    cv.hline(0, W - 1, 62, WC_CH_TRIM)
    # Heavy street door from Wren's Attic on the far left behind `StreetDoor` (`x=34`).
    cv.rect(22, 42, 24, 46, WC_TIMBER_DARK)
    cv.rect(24, 45, 20, 43, WC_TIMBER)
    cv.rect(28, 49, 12, 8, WC_NIGHT_LOW)
    cv.hline(24, 43, 66, SW_IRON)
    cv.put(40, 69, WC_BRASS)
    # Bound cargo ledger shelving behind `LedgerMark at 69 94`.
    for sx in (54, 72):
        cv.rect(sx, 26, 16, 62, WC_TIMBER_DARK)
        for ry in range(30, 58, 9):
            cv.hline(sx + 1, sx + 14, ry + 7, WC_CH_TRIM)
            for bi in range(4):
                col = ((148, 46, 38), (52, 108, 66), (174, 126, 56), (92, 54, 46))[(bi + ry) % 4]
                cv.rect(sx + 2 + bi * 3, ry, 2, 7, col)
    # Brass CUSTOMS HOUSE signboard & wet night window centered over `CountingFloor at 159 94`.
    cv.rect(122, 20, 74, 12, WC_TIMBER_DARK)
    cv.hline(122, 195, 20, WC_BRASS)
    cv.hline(122, 195, 31, WC_BRASS)
    text(cv, 138, 22, "CUSTOMS", WC_BRASS, WC_TIMBER_DARK)
    cv.rect(140, 36, 38, 26, WC_TIMBER_DARK)
    cv.rect(142, 38, 34, 22, WC_NIGHT_LOW)
    cv.vline(159, 38, 59, WC_CH_TRIM)
    cv.hline(142, 175, 49, WC_CH_TRIM)
    cv.line(146, 42, 152, 54, (74, 104, 138))
    cv.line(164, 40, 171, 56, (74, 104, 138))
    # Recessed granite sluice bay right (`x=223..275, y=46..88`) framing `SluiceProp`.
    cv.rect(222, 46, 54, 42, WC_STONE_DARK)
    cv.rect(225, 49, 48, 39, WC_STONE)
    # Wet archway out to Beacon Hill road behind `HillRoad` (`x=286`).
    cv.rect(280, 42, 24, 46, WC_STONE_DARK)
    cv.rect(283, 45, 18, 43, WC_NIGHT_TOP)
    # Cold flagstone counting floor (`y=88..125`).
    for y in range(88, 126):
        seam_y = (y - 88) % 8 == 0
        for x in range(W):
            seam_x = (x + ((y - 88) // 8) * 14) % 28 == 0
            cv.put(x, y, WC_STONE_DARK if (seam_y or seam_x) else WC_STONE)
    cv.hline(0, W - 1, 125, WC_STONE_DARK)
    return cv


def wc_hill_backdrop() -> Canvas:
    cv = Canvas(W, H, WC_HILL_DARK)
    # Storm-cloud night sky above Brackwater (`y=0..64`).
    cv.dither_band(0, 56, WC_NIGHT_TOP, (24, 34, 54))
    for sx, sy in ((28, 10), (76, 8), (104, 16), (222, 9), (268, 14), (298, 22)):
        cv.put(sx, sy, (206, 218, 238))
    for cx, cy, rx in ((48, 26, 22), (242, 32, 26), (92, 38, 18)):
        cv.ellipse(cx, cy, rx, 5, (32, 44, 68))
    # Distant Brackwater roofs and warm window lights deep below the crest (`y=56..82`).
    cv.rect(0, 56, W, 26, (20, 30, 44))
    for bx in range(12, W - 16, 26):
        bh = 10 + (bx * 7) % 10
        cv.rect(bx, 82 - bh, 18, bh, (34, 42, 56))
        cv.hline(bx - 1, bx + 18, 82 - bh, (56, 66, 84))
        cv.put(bx + 6, 84 - bh + 2, SW_AMBER_HOT)
        if bx % 52 == 12:
            cv.put(bx + 12, 84 - bh + 4, SW_AMBER)
    # Wind anemometer weather mast near `HillCrest at 69 94` (`x=42, y=38..84`).
    cv.vline(42, 40, 84, WC_STONE_LIGHT)
    cv.hline(32, 52, 44, WC_STONE_LIGHT)
    cv.rect(30, 42, 4, 4, WC_COPPER)
    cv.rect(50, 42, 4, 4, WC_COPPER)
    # Low stone cliff parapet (`y=78..84`) and windswept ridge turf (`y=82..125`).
    for px in range(0, W, 16):
        cv.rect(px + 2, 78, 12, 5, WC_STONE)
        cv.hline(px + 2, px + 13, 78, WC_STONE_LIGHT)
    for y in range(82, 126):
        for x in range(W):
            path = 89 <= y <= 102 and 54 <= x <= 264 and (x + y * 3) % 7 != 0
            if path:
                c = (52, 62, 54)
            elif (x * 5 + y * 3) % 11 == 0:
                c = WC_HILL_DARK
            else:
                c = WC_HILL_TURF
            cv.put(x, y, c)
    cv.hline(0, W - 1, 125, WC_HILL_DARK)
    return cv


def wc_weathercock_sheet() -> Canvas:
    """Three 28x32 frames over `area WeathercockProp: 55 60 28 32`: fallen, active branch aura, and taken."""
    bw, bh = 28, 32
    cv = Canvas(bw * 3, bh, CLEAR)
    for f in range(3):
        ox = f * bw
        if f == 2:
            # Faint scuff ring where the fallen weathercock rested before pickup.
            cv.ellipse(ox + 14, 27, 8, 2, (42, 30, 20))
            continue
        if f == 1:
            cv.ellipse(ox + 14, 16, 12, 13, (28, 86, 114))
            for sx, sy in ((ox + 4, 8), (ox + 23, 9), (ox + 5, 23), (ox + 22, 22)):
                cv.put(sx, sy, WC_CYAN_CORE)
        # Bent iron cardinal cross & copper rooster.
        cv.line(ox + 9, 28, ox + 17, 10, WC_STONE_LIGHT if f == 0 else WC_CYAN)
        cv.line(ox + 7, 22, ox + 21, 18, WC_STONE_LIGHT if f == 0 else WC_CYAN)
        cv.ellipse(ox + 15, 13, 6, 4, WC_COPPER)
        cv.ellipse(ox + 16, 12, 4, 2, WC_COPPER_LIGHT)
        cv.rect(ox + 6, 10, 6, 6, WC_VERDIGRIS)
        cv.ellipse(ox + 20, 8, 3, 3, WC_COPPER)
        cv.rect(ox + 19, 4, 3, 2, WC_VERDIGRIS)
        cv.hline(ox + 23, ox + 25, 8, WC_BRASS)
    return cv


def wc_crank_sheet() -> Canvas:
    """Two 22x26 frames over `area CrankProp: 103 63 22 26`: hung on peg, and empty peg."""
    bw, bh = 22, 26
    cv = Canvas(bw * 2, bh, CLEAR)
    for f in range(2):
        ox = f * bw
        cv.rect(ox + 9, 3, 4, 4, WC_BRASS_DARK)
        cv.rect(ox + 10, 4, 2, 2, WC_BRASS)
        if f == 0:
            cv.vline(ox + 11, 7, 15, WC_STONE_LIGHT)
            cv.hline(ox + 11, ox + 16, 15, WC_STONE_LIGHT)
            cv.vline(ox + 16, 15, 23, WC_TIMBER_LIGHT)
            cv.rect(ox + 15, 18, 3, 5, WC_TIMBER)
        else:
            cv.hline(ox + 9, ox + 13, 8, WC_TIMBER_DARK)
    return cv


def wc_sluice_sheet() -> Canvas:
    """Two 48x38 frames over `area SluiceProp: 225 54 48 38`: shut gate, then open flooding tide."""
    bw, bh = 48, 38
    cv = Canvas(bw * 2, bh, CLEAR)
    for f in range(2):
        ox = f * bw
        cv.rect(ox + 4, 3, 40, 32, WC_STONE_DARK)
        if f == 0:
            cv.rect(ox + 8, 7, 32, 26, (44, 50, 58))
            cv.ellipse(ox + 24, 19, 10, 10, WC_BRASS)
            cv.ellipse(ox + 24, 19, 7, 7, (44, 50, 58))
            cv.hline(ox + 14, ox + 34, 19, WC_BRASS)
            cv.vline(ox + 24, 9, 29, WC_BRASS)
        else:
            cv.rect(ox + 8, 7, 32, 10, (44, 50, 58))
            cv.ellipse(ox + 24, 12, 8, 6, WC_BRASS)
            cv.ellipse(ox + 24, 12, 5, 3, (44, 50, 58))
            cv.rect(ox + 6, 17, 36, 18, WC_TIDE)
            cv.rect(ox + 2, 29, 44, 8, WC_TIDE)
            for fx in range(ox + 6, ox + 42, 6):
                cv.hline(fx, fx + 3, 19 + (fx % 3), WC_FOAM)
                cv.hline(fx - 2, fx + 2, 31, WC_FOAM)
    return cv


def wc_whirl_sheet() -> Canvas:
    """Three 56x48 frames over `area FogWhirlProp: 131 22 56 48`: spinning fog frames 0..1, then converged keystone."""
    bw, bh = 56, 48
    cv = Canvas(bw * 3, bh, CLEAR)
    for f in range(3):
        ox = f * bw
        cx, cy = ox + 28, 24
        if f < 2:
            cv.ellipse(cx, cy, 24, 19, (70, 78, 92))
            cv.ellipse(cx, cy, 17, 13, (106, 114, 128))
            cv.ellipse(cx, cy, 10, 8, (158, 166, 178))
            cv.ellipse(cx, cy, 4, 3, WC_CYAN_CORE)
            ang_pairs = ((-16, -10, 16, -10), (-18, 10, 18, 10)) if f == 0 else ((-20, 0, 20, 0), (0, -16, 0, 16))
            for dx0, dy0, dx1, dy1 in ang_pairs:
                cv.hline(cx + dx0 - 2, cx + dx0 + 2, cy + dy0, WC_CYAN)
                cv.hline(cx + dx1 - 2, cx + dx1 + 2, cy + dy1, WC_CYAN_CORE)
        else:
            cv.ellipse(cx, cy, 24, 19, (48, 86, 104))
            cv.ellipse(cx, cy, 18, 14, (68, 124, 146))
            cv.ellipse(cx, cy, 12, 9, WC_NIGHT_LOW)
            # Restored copper weathercock perched cleanly inside the calmed ring.
            cv.vline(cx, cy - 11, cy + 12, WC_BRASS)
            cv.hline(cx - 10, cx + 10, cy + 7, WC_BRASS)
            cv.ellipse(cx, cy - 3, 6, 4, WC_COPPER)
            cv.ellipse(cx + 1, cy - 4, 4, 2, WC_COPPER_LIGHT)
            cv.rect(cx - 8, cy - 6, 5, 5, WC_VERDIGRIS)
            cv.ellipse(cx + 5, cy - 7, 3, 3, WC_COPPER)
            cv.hline(cx + 8, cx + 10, cy - 7, WC_BRASS)
    return cv


def wc_note_sheet() -> Canvas:
    """Two 24x30 frames over `area NoteProp: 237 61 24 30`: letter with wax seal, then empty box."""
    bw, bh = 24, 30
    cv = Canvas(bw * 2, bh, CLEAR)
    for f in range(2):
        ox = f * bw
        cv.rect(ox + 10, 16, 4, 13, WC_TIMBER_DARK)
        cv.rect(ox + 3, 5, 18, 12, (132, 52, 36))
        cv.hline(ox + 3, ox + 20, 5, (176, 86, 62))
        cv.hline(ox + 3, ox + 20, 16, WC_TIMBER_DARK)
        if f == 0:
            cv.rect(ox + 6, 8, 12, 6, WC_PARCHMENT)
            cv.rect(ox + 11, 10, 2, 2, (186, 34, 34))
        else:
            cv.rect(ox + 7, 10, 10, 3, (78, 30, 22))
    return cv


NW_STONE = (68, 72, 82)
NW_STONE_DARK = (42, 46, 54)
NW_STONE_LIGHT = (98, 104, 118)
NW_SKY_TOP = (10, 14, 28)
NW_SKY_LOW = (22, 32, 56)
NW_SEA = (18, 36, 62)
NW_IRON = (28, 32, 40)
NW_OAK = (96, 60, 34)
NW_OAK_DARK = (56, 34, 18)
NW_BRASS = (214, 168, 58)
NW_BRASS_LIGHT = (248, 214, 110)
NW_FIRE = (244, 142, 28)
NW_FIRE_HOT = (254, 224, 118)
GP_SKY = (118, 174, 226)
GP_WALL = (156, 148, 134)
GP_WALL_DARK = (114, 106, 94)
GP_COBBLE = (138, 130, 116)
GP_COBBLE_DARK = (108, 100, 88)
GP_COBBLE_LITE = (164, 156, 142)
GP_WATER = (66, 158, 206)
GP_WATER_LITE = (164, 226, 246)
GP_RED = (188, 48, 44)
GP_CREAM = (240, 232, 208)


def nw_gatehouse_backdrop() -> Canvas:
    cv = Canvas(W, H, NW_STONE_DARK)
    # Vaulted medieval stone gatehouse hall (`y=0..88`) and flagstone floor (`88..125`).
    cv.rect(0, 0, W, 16, (30, 34, 42))
    for y in range(16, 88):
        seam_y = (y - 16) % 9 == 0
        for x in range(W):
            seam_x = (x + ((y - 16) // 9) * 11) % 22 == 0
            cv.put(x, y, NW_STONE_DARK if (seam_y or seam_x) else NW_STONE)
    # Stone vault arch ribs.
    for ax in (36, 164, 284):
        cv.rect(ax, 12, 8, 76, NW_STONE_DARK)
        cv.vline(ax + 1, 12, 87, NW_STONE_LIGHT)
    # Iron portcullis archway behind `Gate at 90 94` (`x=62..100, y=38..88`).
    cv.rect(60, 36, 42, 52, NW_STONE_DARK)
    cv.rect(64, 40, 34, 48, NW_SKY_TOP)
    for px in range(68, 96, 6):
        cv.vline(px, 40, 87, NW_IRON)
    for py in (48, 60, 72, 82):
        cv.hline(64, 97, py, NW_IRON)
    for sx, sy in ((72, 44), (86, 46), (78, 54)):
        cv.put(sx, sy, (206, 218, 238))
    # Wall torch bracket (`x=148, y=46..64`) casting warm light on the masonry.
    cv.rect(147, 52, 4, 14, NW_IRON)
    cv.rect(146, 46, 6, 6, NW_FIRE)
    cv.rect(148, 45, 2, 4, NW_FIRE_HOT)
    # Oak belfry beam above `WatchBell at 116 62`.
    cv.rect(104, 42, 26, 6, NW_OAK_DARK)
    cv.hline(104, 129, 42, NW_OAK)
    # Arched studded oak StairDoor behind `Stair at 230 94` (`area StairDoor: 214 44 32 44`).
    cv.rect(214, 42, 32, 46, NW_STONE_DARK)
    cv.rect(217, 45, 26, 43, NW_OAK)
    for dx in (223, 230, 237):
        cv.vline(dx, 45, 87, NW_OAK_DARK)
    cv.hline(217, 242, 56, NW_IRON)
    cv.hline(217, 242, 76, NW_IRON)
    cv.rect(236, 65, 3, 4, NW_BRASS)
    # Flagstone floor (`y=88..125`).
    for y in range(88, 126):
        seam_y = (y - 88) % 7 == 0
        for x in range(W):
            seam_x = (x + ((y - 88) // 7) * 14) % 28 == 0
            warm = 132 <= x <= 164 and y < 108 and (x + y) % 3 == 0
            cv.put(x, y, NW_STONE_DARK if (seam_y or seam_x) else ((96, 72, 50) if warm else (54, 58, 68)))
    cv.hline(0, W - 1, 125, NW_STONE_DARK)
    return cv


def nw_rampart_backdrop() -> Canvas:
    cv = Canvas(W, H, NW_STONE_DARK)
    # Starry night sky above the castle battlements (`y=0..56`).
    cv.dither_band(0, 56, NW_SKY_TOP, NW_SKY_LOW)
    for sx, sy in ((28, 10), (74, 18), (118, 9), (188, 15), (218, 8), (290, 14)):
        cv.put(sx, sy, (216, 226, 244))
    cv.ellipse(256, 18, 7, 7, NW_BRASS_LIGHT)
    cv.ellipse(259, 16, 6, 6, NW_SKY_TOP)
    # Dark harbour water beyond the cliff (`y=56..72`) with moon glints.
    cv.rect(0, 56, W, 16, NW_SEA)
    for rx, ry, rw in ((248, 59, 14), (250, 63, 10), (252, 67, 8), (82, 62, 12)):
        cv.hline(rx, rx + rw, ry, NW_BRASS_LIGHT if rx > 200 else (76, 110, 146))
    # Stone castle merlons & crenellated parapet (`y=58..88`).
    cv.rect(0, 72, W, 16, NW_STONE)
    for mx in range(0, W, 28):
        cv.rect(mx, 58, 18, 16, NW_STONE)
        cv.hline(mx, mx + 17, 58, NW_STONE_LIGHT)
        cv.vline(mx + 17, 58, 73, NW_STONE_DARK)
    cv.hline(0, W - 1, 87, NW_STONE_DARK)
    # Stone stair turret hood on left (`x=34..68, y=54..88`).
    cv.rect(34, 54, 34, 34, NW_STONE_DARK)
    cv.rect(37, 57, 28, 31, (54, 58, 68))
    cv.rect(44, 65, 14, 23, NW_OAK_DARK)
    # Central stone plinth beneath `Beacon at 159 62`.
    cv.rect(144, 78, 30, 10, NW_STONE_LIGHT)
    cv.rect(146, 80, 26, 8, NW_STONE_DARK)
    # Rampart walkway flagstones (`y=88..125`).
    for y in range(88, 126):
        seam_y = (y - 88) % 7 == 0
        for x in range(W):
            seam_x = (x + ((y - 88) // 7) * 15) % 30 == 0
            cv.put(x, y, NW_STONE_DARK if (seam_y or seam_x) else (58, 62, 72))
    cv.hline(0, W - 1, 125, NW_STONE_DARK)
    return cv


def nw_bell_sheet() -> Canvas:
    """Two 24x28 frames over `area WatchBell: 104 48 24 28`: still brass bell, then ringing alarm."""
    bw, bh = 24, 28
    cv = Canvas(bw * 2, bh, CLEAR)
    for f in range(2):
        ox = f * bw
        cv.rect(ox + 6, 1, 12, 3, NW_OAK_DARK)
        if f == 0:
            cv.rect(ox + 9, 4, 6, 4, NW_BRASS)
            cv.rect(ox + 7, 8, 10, 8, NW_BRASS)
            cv.rect(ox + 5, 16, 14, 4, NW_BRASS_LIGHT)
            cv.rect(ox + 11, 20, 2, 3, NW_IRON)
            cv.vline(ox + 12, 23, 27, (176, 146, 98))
        else:
            cv.rect(ox + 10, 4, 6, 4, NW_BRASS)
            cv.rect(ox + 9, 8, 10, 7, NW_BRASS_LIGHT)
            cv.rect(ox + 7, 15, 14, 4, NW_BRASS_LIGHT)
            cv.rect(ox + 15, 19, 2, 3, NW_FIRE_HOT)
            cv.line(ox + 15, 22, ox + 19, 27, (176, 146, 98))
            cv.vline(ox + 3, 9, 15, NW_FIRE_HOT)
            cv.vline(ox + 21, 7, 13, NW_FIRE_HOT)
    return cv


def nw_beacon_sheet() -> Canvas:
    """Two 36x44 frames over `area Beacon: 141 40 36 44`: flickering harbour cresset brazier."""
    bw, bh = 36, 44
    cv = Canvas(bw * 2, bh, CLEAR)
    for f in range(2):
        ox = f * bw
        # Iron tripod & basket.
        cv.line(ox + 10, 42, ox + 16, 26, NW_IRON)
        cv.line(ox + 26, 42, ox + 20, 26, NW_IRON)
        cv.vline(ox + 18, 26, 42, NW_IRON)
        cv.rect(ox + 9, 18, 18, 10, NW_IRON)
        for bx in (12, 16, 20, 24):
            cv.vline(ox + bx, 19, 26, NW_FIRE)
        # Animated roaring flames.
        heights = (12, 16, 14, 10) if f == 0 else (10, 14, 16, 12)
        for i, fh in enumerate(heights):
            fx = ox + 10 + i * 4
            cv.rect(fx, 18 - fh, 4, fh, NW_FIRE)
            cv.rect(fx + 1, 20 - fh, 2, max(2, fh - 4), NW_FIRE_HOT)
    return cv


def gp_courtyard_backdrop() -> Canvas:
    cv = Canvas(W, H, GP_COBBLE_DARK)
    # Bright midday sky (`y=0..18`) above the crenellated castle courtyard wall (`18..36`).
    cv.rect(0, 0, W, 18, GP_SKY)
    for cx, cy in ((72, 7), (192, 9), (274, 6)):
        cv.ellipse(cx, cy, 16, 4, GP_CREAM)
    cv.rect(0, 18, W, 18, GP_WALL)
    for mx in range(0, W, 24):
        cv.rect(mx, 12, 14, 8, GP_WALL)
        cv.hline(mx, mx + 13, 12, GP_COBBLE_LITE)
    cv.hline(0, W - 1, 35, GP_WALL_DARK)
    # Sunlit cobblestone courtyard (`y=36..125`).
    for y in range(36, 126):
        seam_y = (y - 36) % 6 == 0
        for x in range(W):
            seam_x = (x + ((y - 36) // 6) * 8) % 16 == 0
            if seam_y or seam_x:
                c = GP_COBBLE_DARK
            elif ((x // 16 + y // 6) % 4) == 0:
                c = GP_COBBLE_LITE
            else:
                c = GP_COBBLE
            cv.put(x, y, c)
    # Stone castle gatehouse arch on the left (`Gate at 43 72`).
    cv.rect(14, 22, 56, 44, GP_WALL_DARK)
    cv.rect(18, 26, 48, 40, GP_WALL)
    cv.rect(28, 38, 28, 28, (36, 38, 44))
    for px in range(32, 54, 5):
        cv.vline(px, 38, 52, NW_IRON)
    cv.hline(28, 55, 45, NW_IRON)
    # Carved stone courtyard fountain (`prop Fountain at 105 40`, `area Fountain: 87 24 36 30`).
    cv.ellipse(105, 42, 18, 9, GP_WALL_DARK)
    cv.ellipse(105, 40, 16, 7, GP_WALL)
    cv.ellipse(105, 40, 13, 5, GP_WATER)
    cv.rect(103, 29, 4, 11, GP_WALL_DARK)
    cv.ellipse(105, 29, 5, 2, GP_WATER_LITE)
    cv.put(101, 34, GP_WATER_LITE)
    cv.put(109, 35, GP_WATER_LITE)
    # Striped market FruitStall on the right (`prop FruitStall at 250 83`, `area FruitStall: 224 62 52 36`).
    cv.rect(226, 78, 48, 16, NW_OAK)
    cv.rect(228, 80, 44, 12, NW_OAK_DARK)
    cv.vline(227, 64, 94, NW_OAK_DARK)
    cv.vline(272, 64, 94, NW_OAK_DARK)
    for si in range(6):
        cv.rect(224 + si * 9, 62, 9, 10, GP_RED if si % 2 == 0 else GP_CREAM)
    # Fruit crates piled on the counter (`y=72..78`).
    for fx, col in ((231, GP_RED), (239, GP_RED), (247, NW_BRASS), (255, NW_BRASS), (263, (56, 146, 64))):
        cv.rect(fx, 73, 6, 5, col)
    cv.hline(0, W - 1, 125, GP_WALL_DARK)
    return cv


# The row where the fountain's basin meets the cobbles. People stand only above the message
# band (art row 126 and below is the log's, D-124), so the fountain stands far enough back to
# leave a row in front of it as well as one behind (P60-06c).
MARKET_FOUNTAIN_FOOT = 113


def market_fountain(cv: Canvas, cx: int, stone: RGB, stone_lit: RGB, stone_dark: RGB, water: RGB, spray: RGB) -> None:
    """Market Steps' fountain, centred on column `cx`: a pillar and spout over a round basin whose
    front wall meets the cobbles on row MARKET_FOUNTAIN_FOOT. The backdrop paints it in stone and
    water; the layer image paints the same shape in one colour, so the walk-behind cover is
    exactly the fountain."""
    o = MARKET_FOUNTAIN_FOOT - 141
    cv.ellipse(cx, 134 + o, 31, 7, stone_dark)
    cv.rect(cx - 31, 134 + o, 63, 7, stone_dark)
    cv.ellipse(cx, 141 + o, 31, 2, stone_dark)
    for x in range(cx - 30, cx + 31, 6):
        cv.vline(x, 135 + o, 141 + o, stone)
    cv.ellipse(cx, 132 + o, 30, 6, stone_lit)
    cv.ellipse(cx, 132 + o, 26, 4, water)
    for x in range(cx - 20, cx + 21, 5):
        cv.put(x, 132 + o + (x % 3) - 1, spray)
    cv.rect(cx - 3, 102 + o, 6, 29, stone)
    cv.vline(cx - 3, 102 + o, 130 + o, stone_lit)
    cv.vline(cx + 2, 102 + o, 130 + o, stone_dark)
    cv.rect(cx - 7, 98 + o, 14, 4, stone_lit)
    cv.rect(cx - 6, 101 + o, 12, 1, stone_dark)
    for dy in range(4, 24, 3):
        cv.put(cx - 5 - dy // 6, 102 + o + dy, spray)
        cv.put(cx + 4 + dy // 6, 102 + o + dy, spray)


def market_steps_backdrop() -> Canvas:
    """The Lamplighter's Round, Market Steps (P60-06a): a cobbled square that recedes from the
    front edge to the market wall, the fountain standing out in it so people can pass behind it
    and in front of it, and the hall's steps coming forward on the right. The hall door, the
    steps, and the lamp's place are where the flat version had them, so their areas still fit."""
    rng = random.Random(6006)
    cv = Canvas(W, H, (24, 26, 52))
    # Dusk sky in four bands, with a few stars.
    for y0, c in ((0, (24, 26, 52)), (10, (34, 32, 66)), (20, (52, 40, 80)), (30, (78, 50, 88))):
        cv.rect(0, y0, W, 10, c)
    for _ in range(9):
        cv.put(rng.randrange(4, 236), rng.randrange(2, 24), (210, 210, 228))
    # Rooftops beyond the wall.
    roof = (20, 20, 34)
    for x in range(W):
        peak = 34 + abs((x % 80) - 40) // 3
        cv.vline(x, peak, 51, roof)
    # The market wall, bricks 8x4 in offset courses, its foot on row 83.
    wall_top, wall_foot = 52, 83
    for y in range(wall_top, wall_foot + 1):
        course = (y - wall_top) // 4
        for x in range(W):
            if (y - wall_top) % 4 == 3:
                c = (62, 38, 34)
            elif (x + (course % 2) * 4) % 8 == 7:
                c = (84, 46, 40)
            else:
                c = (98, 54, 44)
            cv.put(x, y, c)
    # The square: cobble courses that grow taller and wider toward the front edge, so the floor
    # reads as depth from the wall foot to the bottom of the picture.
    mortar, stones = (50, 48, 56), ((66, 64, 72), (82, 80, 88), (66, 64, 72))
    y = wall_foot + 1
    course = 0
    while y < H:
        h = 2 + (y - wall_foot) * 6 // (H - wall_foot)
        w = 3 * h + 2
        cv.hline(0, W - 1, y, mortar)
        x = -((course % 2) * (w // 2))
        while x < W:
            c = stones[rng.randrange(len(stones))]
            cv.rect(x + 1, y + 1, w - 1, h - 1, c)
            cv.put(x + 1, y + 1, (92, 86, 84))
            x += w
        y += h
        course += 1
    # The wall casts a line of shadow along its foot.
    cv.hline(0, W - 1, wall_foot + 1, (40, 38, 46))
    # The market hall and its steps, as before: a lit door at the top, five steps down to row 104.
    cv.rect(240, 30, 80, 26, (92, 86, 84))
    cv.rect(252, 36, 48, 20, (42, 30, 22))
    cv.rect(256, 40, 40, 16, (232, 172, 82))
    for k in range(6):
        top = 56 + k * 8
        x0 = 230 - k * 10
        cv.rect(x0, top, W - x0, 8, (112, 106, 102) if k % 2 == 0 else (92, 86, 84))
        cv.hline(x0, W - 1, top, (134, 128, 122))
    # The fountain, standing in the square: a pillar and spout over a round stone basin.
    stone, stone_lit, stone_dark = (112, 106, 102), (134, 128, 122), (92, 86, 84)
    cx = 140
    # The basin's shadow on the cobbles, under and to the right of it.
    foot = MARKET_FOUNTAIN_FOOT
    for yy in range(foot - 2, foot + 4):
        for xx in range(cx - 30, cx + 36):
            if ((xx - cx - 3) / 33) ** 2 + ((yy - foot) / 3.5) ** 2 <= 1.0 and cv.get(xx, yy) != (50, 48, 56):
                cv.put(xx, yy, (50, 48, 56))
    market_fountain(cv, cx, stone, stone_lit, stone_dark, (60, 90, 132), (96, 134, 172))
    return cv


# The colours of the Market Steps layer image, named again by the room's lines in
# proofs/scripts/lamplighter/lamplighter.bespoke (D-279).
MARKET_FOUNTAIN_BEHIND = (0, 0, 255)
MARKET_STEPS_NO_GO = (255, 0, 0)


def market_steps_layers() -> Canvas:
    """The Lamplighter's Round, Market Steps layers (P60-06b, D-279). Transparent except for two
    colours: the fountain's shape, which hides anyone whose feet stand above the basin's foot
    (MARKET_FOUNTAIN_FOOT), and, as no-go, the basin's footprint and a 2-pixel line along the steps' stepped left end, where each step's riser and
    tread meet the square. A walkway that crosses that line would climb a step from its side, so
    the compiler drops it; the steps are climbed from their front, inside the line. The line is
    4-connected (risers and treads only), so a stepped walkway line cannot slip through a corner."""
    cv = Canvas(W, H, None)
    c = MARKET_FOUNTAIN_BEHIND
    market_fountain(cv, 140, c, c, c, c, c)
    # The basin's footprint on the cobbles is no-go, so walks go round the fountain rather than
    # through it. It takes the lower basin's pixels from the cover, which only matter to someone
    # whose feet stand inside the footprint, and nobody can.
    cv.ellipse(140, MARKET_FOUNTAIN_FOOT - 5, 30, 4, MARKET_STEPS_NO_GO)
    n = MARKET_STEPS_NO_GO
    cv.rect(240, 30, 2, 26, n)  # the hall's left wall, closing the line above the top step
    for k in range(6):
        top = 56 + k * 8
        x0 = 230 - k * 10
        cv.rect(x0, top, 2, 8, n)
        cv.rect(x0, top, 11, 2, n)
    return cv


# Tallow Lane in depth (P61-01): the shop front and the lane wall stand along the back, their
# foot on TALLOW_WALL_FOOT, and the cobbles come forward from there to the front edge. Hobb's
# stoop is a waist-high stone block standing out in the lane under his window; he stands behind
# it, so it hides his legs, and so it hides anyone who walks behind it to talk to him. Its front
# meets the cobbles on TALLOW_STOOP_FOOT and its back on TALLOW_STOOP_BACK.
TALLOW_WALL_FOOT = 82
TALLOW_STOOP_X0, TALLOW_STOOP_X1 = 34, 80
TALLOW_STOOP_BACK, TALLOW_STOOP_FOOT = 94, 100
TALLOW_STOOP_HEIGHT = 10


def tallow_stoop(cv: Canvas, top: RGB, face: RGB, edge: RGB, shade: RGB) -> None:
    """Hobb's stoop: a stone block seen from the front and a little above, its top running back
    from the front edge to the back edge, its front face down to the cobbles. The backdrop paints
    it in stone; the layer image paints the same shape in one colour, so the cover is exactly the
    stoop."""
    x0, x1 = TALLOW_STOOP_X0, TALLOW_STOOP_X1
    h = TALLOW_STOOP_HEIGHT
    back_top = TALLOW_STOOP_BACK - h
    front_top = TALLOW_STOOP_FOOT - h
    cv.rect(x0, back_top, x1 - x0 + 1, front_top - back_top, top)
    cv.rect(x0, front_top, x1 - x0 + 1, h + 1, face)
    cv.hline(x0, x1, front_top, edge)
    cv.hline(x0, x1, back_top, shade)
    # Two courses of dressed stone on the face, and the block's right end in shadow.
    cv.hline(x0, x1, front_top + h // 2, shade)
    for x in range(x0 + 8, x1, 12):
        cv.vline(x, front_top + 1, front_top + h // 2 - 1, shade)
    for x in range(x0 + 2, x1, 12):
        cv.vline(x, front_top + h // 2 + 1, TALLOW_STOOP_FOOT, shade)
    cv.vline(x1, back_top, TALLOW_STOOP_FOOT, shade)


def tallow_lane_backdrop() -> Canvas:
    """The Lamplighter's Round, Tallow Lane in depth (P61-01): Hobb's chandlery and the lane
    wall along the back, the archway through to Market Steps on the right, and cobbles that grow
    toward the front edge, as on Market Steps. The lamp and the oil cask are sprites, so the
    renderer draws them in depth by their feet (D-279); the stoop is painted, and the layer image
    covers it."""
    rng = random.Random(6101)
    cv = Canvas(W, H, (24, 26, 52))
    for y0, c in ((0, (24, 26, 52)), (10, (34, 32, 66)), (20, (52, 40, 80)), (30, (78, 50, 88))):
        cv.rect(0, y0, W, 10, c)
    for _ in range(8):
        cv.put(rng.randrange(4, 316), rng.randrange(2, 24), (210, 210, 228))
    # Rooftops over the lane, gabled.
    roof = (20, 20, 34)
    for x in range(W):
        peak = 32 + abs((x % 64) - 32) // 3
        cv.vline(x, peak, 45, roof)
    # The lane wall, bricks 8x4 in offset courses, its foot on TALLOW_WALL_FOOT.
    wall_top, foot = 44, TALLOW_WALL_FOOT
    for y in range(wall_top, foot + 1):
        course = (y - wall_top) // 4
        for x in range(W):
            if (y - wall_top) % 4 == 3:
                c = (62, 38, 34)
            elif (x + (course % 2) * 4) % 8 == 7:
                c = (84, 46, 40)
            else:
                c = (98, 54, 44)
            cv.put(x, y, c)
    # The cobbles, in courses that grow taller and wider toward the front edge.
    mortar, stones = (50, 48, 56), ((66, 64, 72), (82, 80, 88), (66, 64, 72))
    y, course = foot + 1, 0
    while y < H:
        h = 2 + (y - foot) * 6 // (H - foot)
        w = 3 * h + 2
        cv.hline(0, W - 1, y, mortar)
        x = -((course % 2) * (w // 2))
        while x < W:
            cv.rect(x + 1, y + 1, w - 1, h - 1, stones[rng.randrange(len(stones))])
            cv.put(x + 1, y + 1, (92, 86, 84))
            x += w
        y += h
        course += 1
    cv.hline(0, W - 1, foot + 1, (40, 38, 46))
    # Hobb's chandlery: a timber front with a candle sign, a lit window, and the door.
    shop, shop_top, dark = (72, 48, 32), (100, 68, 42), (42, 30, 22)
    cv.rect(18, 38, 132, foot - 38 + 1, shop)
    cv.rect(18, 38, 132, 3, shop_top)
    cv.rect(30, 43, 92, 9, (156, 116, 64))
    for x in range(36, 118, 7):
        cv.rect(x, 45, 2, 5, dark)
        cv.put(x, 44, (252, 214, 126))
    cv.rect(28, 56, 56, 26, dark)
    cv.rect(30, 58, 25, 10, (232, 172, 82))
    cv.rect(57, 58, 25, 10, (232, 172, 82))
    cv.rect(30, 70, 25, 10, (232, 172, 82))
    cv.rect(57, 70, 25, 10, (232, 172, 82))
    cv.rect(36, 72, 6, 8, (252, 214, 126))
    cv.rect(96, 54, 24, foot - 54 + 1, (66, 46, 30))
    cv.rect(98, 56, 20, foot - 56 + 1, (52, 34, 26))
    cv.put(115, 70, (252, 214, 126))
    # The window's glow on the cobbles in front of the shop.
    for yy in range(foot + 2, foot + 9):
        for xx in range(28 - (yy - foot), 84 + (yy - foot)):
            if (xx + yy) % 3 == 0 and cv.get(xx, yy) != mortar:
                cv.put(xx, yy, (104, 92, 80))
    # The archway through to Market Steps: a brick arch with the dusk and the square beyond.
    cv.rect(262, 34, 54, foot - 34 + 1, (20, 20, 34))
    cv.rect(272, 52, 34, foot - 52 + 1, (52, 40, 80))
    cv.ellipse(289, 52, 17, 8, (52, 40, 80))
    cv.rect(272, 70, 34, foot - 70 + 1, (40, 34, 58))
    cv.rect(296, 62, 10, 8, (70, 60, 72))
    cv.hline(272, 305, 70, (66, 56, 84))
    # Hobb's stoop, out in the lane under the window, and its shadow on the cobbles.
    for xx in range(TALLOW_STOOP_X0 + 2, TALLOW_STOOP_X1 + 5):
        cv.put(xx, TALLOW_STOOP_FOOT + 1, (40, 38, 46))
    tallow_stoop(cv, (134, 128, 122), (112, 106, 102), (150, 144, 138), (92, 86, 84))
    return cv


# The colours of the Tallow Lane layer image, named again by the room's lines (D-279).
TALLOW_STOOP_BEHIND = (0, 0, 255)
TALLOW_NO_GO = (255, 0, 0)


def tallow_lane_layers() -> Canvas:
    """The Lamplighter's Round, Tallow Lane layers (P61-01, D-279): the stoop's shape, which
    covers anyone whose feet stand behind it, and its footprint on the cobbles as no-go, so no
    walkway crosses it. The footprint takes the stoop's lowest rows from the cover, which only
    matter to someone standing inside it, and nobody can."""
    cv = Canvas(W, H, None)
    c = TALLOW_STOOP_BEHIND
    tallow_stoop(cv, c, c, c, c)
    cv.rect(TALLOW_STOOP_X0 + 1, TALLOW_STOOP_BACK + 1, TALLOW_STOOP_X1 - TALLOW_STOOP_X0 - 1, TALLOW_STOOP_FOOT - TALLOW_STOOP_BACK - 1, TALLOW_NO_GO)
    return cv


# The Lamplighter's Round people (P60-04, D-281). Each sheet is 12x24 frames in a 6x3 grid. Row
# one is the original hand-drawn sheet, kept pixel for pixel: front idle, a bob, and two steps
# each way. Rows two and three add the direction loops: walking toward and away from the viewer,
# standing with the back turned, and three-quarter walks and stands toward the right, which the
# script mirrors for the left. Frames are character grids; '.' is transparent.
LAMPLIGHTER_FRAME = (12, 24)

NELL_COLOURS = {
    "a": (60, 44, 30), "b": (170, 70, 40), "c": (226, 180, 140), "d": (42, 30, 22),
    "e": (92, 66, 42), "f": (150, 150, 160), "g": (70, 52, 40), "h": (30, 26, 30),
}
NELL_FRONT = [
    "............", "...aaaaaaa..", "....bbbbb...", "....ccccc...", "....cdcdc...", "....ccccc...",
    "....ccccc...", "...eeeeeee..", "...eeeeeee..", "..eeeeeeee..", "..eeeeeeee..", "..eeeeeeee..",
    "..eeeeeeee..", "..eeeeeeee..", "..feeeeeee..", "..feeeeeee..", "...eeeeeee..", "....gg.gg...",
    "....gg.gg...", "....gg.gg...", "....gg.gg...", "....gg.gg...", "....hh.hh...", "....hh.hh...",
]
NELL_BOB = ["............", "............", "...aaaaaaa..", "....bbbbb...", "....ccccc...", "....cdcdc...",
            "....ccccc..."] + NELL_FRONT[7:]
NELL_SIDE_STRIDE = [
    "............", "...aaaaaaa..", "....bbbbb...", "....ccccc...", "....ccccd...", "....ccccc...",
    "....ccccc...", "...eeeeeee..", "...eeeeeee..", "...eeeeeeee.", "...eeeeeeee.", "...eeeeeeee.",
    "...eeeeeeee.", "...eeeeeeee.", "...eeeeeeef.", "...eeeeeeef.", "...eeeeeee..", "..ggg...ggg.",
    "..ggg...ggg.", "..ggg...ggg.", "..ggg...ggg.", "..ggg...ggg.", "..hhh...hhh.", "..hhh...hhh.",
]
NELL_SIDE_TOGETHER = NELL_FRONT[:4] + ["....ccccd..."] + NELL_FRONT[5:]

PIKE_COLOURS = {
    "a": (30, 30, 40), "b": (220, 172, 136), "c": (42, 30, 22), "d": (40, 56, 100),
    "e": (200, 170, 80), "f": (36, 44, 74), "g": (26, 24, 30),
}
PIKE_FRONT = [
    "...aaaaaaa..", "....aaaaa...", "....aaaaa...", "....bbbbb...", "....bcbcb...", "....bbbbb...",
    "....bbbbb...", "...ddddddd..", "...ddddddd..", "..ddddeddd..", "..dddddddd..", "..dddddddd..",
    "..ddddeddd..", "..dddddddd..", "...ddddddd..", "...dddeddd..", "...ddddddd..", "....ff.ff...",
    "....ff.ff...", "....ff.ff...", "....ff.ff...", "....ff.ff...", "....gg.gg...", "....gg.gg...",
]
PIKE_BOB = ["...aaaaaaa..", "....aaaaa...", "....aaaaa...", "....aaaaa...", "....bbbbb...", "....bcbcb...",
            "....bbbbb..."] + PIKE_FRONT[7:]
PIKE_SIDE_STRIDE = [
    "...aaaaaaa..", "....aaaaa...", "....aaaaa...", "....bbbbb...", "....bbbbc...", "....bbbbb...",
    "....bbbbb...", "...ddddddd..", "...ddddddd..", "...dddedddd.", "...dddddddd.", "...dddddddd.",
    "...dddedddd.", "...dddddddd.", "...ddddddd..", "...dddeddd..", "...ddddddd..", "..fff...fff.",
    "..fff...fff.", "..fff...fff.", "..fff...fff.", "..fff...fff.", "..ggg...ggg.", "..ggg...ggg.",
]
PIKE_SIDE_TOGETHER = PIKE_FRONT[:4] + ["....bbbbc..."] + PIKE_FRONT[5:]


def _mirror_rows(rows: list[str]) -> list[str]:
    """A frame flipped left to right, as the hand-drawn left steps are."""
    return [r[::-1] for r in rows]


def _step(rows: list[str], lifted: str) -> list[str]:
    """A front or back walking step: the `lifted` leg ('left' or 'right' as drawn, columns 4-5 or
    7-8) rises one row, its foot drawn a row higher with nothing under it."""
    out = [list(r) for r in rows]
    cols = (4, 5) if lifted == "left" else (7, 8)
    leg, foot = rows[17][cols[0]], rows[22][cols[0]]
    for y in range(17, 24):
        for x in cols:
            out[y][x] = leg if y < 21 else foot if y < 23 else "."
    return ["".join(r) for r in out]


def _head(rows: list[str], head: list[str]) -> list[str]:
    """`rows` with rows 3 to 6 of the head replaced by `head` (columns 4 to 8)."""
    out = list(rows)
    for k, part in enumerate(head):
        y = 3 + k
        out[y] = out[y][:4] + part + out[y][9:]
    return out


def _recolour(rows: list[str], frm: str, to: str, ys: range) -> list[str]:
    return [r.replace(frm, to) if y in ys else r for y, r in enumerate(rows)]


def lamplighter_frames(front: list[str], bob: list[str], stride: list[str], together: list[str],
                       face: str, hair: str, three_quarter: str, cheek: str, detail: str, body: str) -> list[list[str]]:
    """The eighteen frames of one person. `face` and `hair` are the skin and hair codes; the
    three-quarter face shows both eyes moved toward the right (`three_quarter`, a row of five);
    the back views turn the face to hair with a `cheek` sliver for the three-quarter back, and
    paint the front-only `detail` code (Nell's can, Pike's buttons) as `body` where it would be
    hidden."""
    def back(rows: list[str], turn: str) -> list[str]:
        head = [hair * 5, hair * 5, hair * 5, face * 5] if turn == "full" else [hair * 4 + cheek, hair * 4 + cheek, hair * 4 + cheek, hair * 3 + face * 2]
        out = _head(rows, head)
        return _recolour(out, detail, body, range(7, 17)) if detail != body else out

    side_stride = _head(stride, [face * 5, three_quarter, face * 5, face * 5])
    side_together = _head(together, [face * 5, three_quarter, face * 5, face * 5])
    left_stride = _mirror_rows(stride)
    left_together = _mirror_rows(together)
    return [
        # Row one: the original sheet.
        front, bob, stride, together, left_stride, left_together,
        # Row two: toward the viewer (6, 7), away (8, 9), standing away (10), three-quarter
        # toward the viewer and right, stepping (11).
        _step(front, "left"), _step(front, "right"), back(_step(front, "right"), "full"), back(_step(front, "left"), "full"),
        back(front, "full"), side_stride,
        # Row three: three-quarter toward the viewer, legs together (12) and standing (13);
        # three-quarter away and right, stepping (14, 15) and standing (16); frame 17 is spare.
        side_together, side_together, back(stride, "three"), back(together, "three"), back(together, "three"), ["." * 12] * 24,
    ]


def lamplighter_sheet(colours: dict[str, RGB], frames: list[list[str]]) -> Canvas:
    fw, fh = LAMPLIGHTER_FRAME
    cv = Canvas(fw * 6, fh * 3, None)
    for k, rows in enumerate(frames):
        ox, oy = (k % 6) * fw, (k // 6) * fh
        for y, row in enumerate(rows):
            assert len(row) == fw, (k, y, row)
            for x, ch in enumerate(row):
                if ch != ".":
                    cv.put(ox + x, oy + y, colours[ch])
    return cv


def nell_sheet() -> Canvas:
    return lamplighter_sheet(NELL_COLOURS, lamplighter_frames(
        NELL_FRONT, NELL_BOB, NELL_SIDE_STRIDE, NELL_SIDE_TOGETHER,
        face="c", hair="a", three_quarter="ccdcd", cheek="c", detail="f", body="e"))


def pike_sheet() -> Canvas:
    return lamplighter_sheet(PIKE_COLOURS, lamplighter_frames(
        PIKE_FRONT, PIKE_BOB, PIKE_SIDE_STRIDE, PIKE_SIDE_TOGETHER,
        face="b", hair="a", three_quarter="bbcbc", cheek="b", detail="e", body="d"))


# Lantern Watch: The Harbour in depth (P61-03, D-294): the quay and the watch office, painted
# like The Borrowed Beard's rooms (D-293). Each back edge's foot is on row 82 and the floor comes
# forward to row 118, above the message band; floor courses come from `beard_courses`.
HB_WALL_FOOT = 82
# The dispatcher's tall tide desk out on the quay: Dispatcher works behind it at `QuayDesk`, and
# it hides him to the chest. It stands well forward of the harbour wall so the society's crowd
# behind it never closes the way round, and its footprint spans whole world rows (D-199).
HB_DESK_X0, HB_DESK_X1, HB_DESK_BACK, HB_DESK_FOOT, HB_DESK_HEIGHT = 50, 88, 100, 108, 16
# The packet's cargo, crates waiting at the front of the quay; walkers pass behind them.
HB_CARGO_X0, HB_CARGO_X1, HB_CARGO_BACK, HB_CARGO_FOOT, HB_CARGO_HEIGHT = 140, 186, 104, 112, 16
HB_CARGO_TOP_X0, HB_CARGO_TOP_X1, HB_CARGO_TOP_HEIGHT = 146, 170, 10
# The watch office's chart table, with the duty book open on it.
HB_TABLE_X0, HB_TABLE_X1, HB_TABLE_BACK, HB_TABLE_FOOT, HB_TABLE_HEIGHT = 150, 230, 96, 104, 16
# The quay is two screens wide (P64-02, D-308): the first holds the desk, the tide board, and the
# cargo; the second the crane, the rest bench, and the watch office's front at the far right.
HB_QUAY_W = 640
HB_OFFICE_X = 546
HB_BENCH_X = 470
HB_CRANE_X = 352
HB_BEHIND = (0, 0, 255)
HB_BEHIND_2 = (0, 255, 0)
HB_NO_GO = (255, 0, 0)
HB_STONE = (112, 108, 100)
HB_STONE_LIT = (150, 144, 132)
HB_STONE_DARK = (70, 66, 62)
HB_PINE = (176, 128, 70)
HB_PINE_FACE = (138, 96, 50)
HB_PINE_EDGE = (204, 156, 96)
HB_PINE_SHADE = (100, 68, 34)
HB_SEA = (48, 92, 124)
HB_SEA_LIT = (98, 146, 170)


def harbour_desk(cv: Canvas, top: RGB, face: RGB, edge: RGB, shade: RGB) -> None:
    """The dispatcher's tide desk: a pine block with a panelled front."""
    beard_block(cv, HB_DESK_X0, HB_DESK_X1, HB_DESK_BACK, HB_DESK_FOOT, HB_DESK_HEIGHT, top, face, edge, shade)
    front_top = HB_DESK_FOOT - HB_DESK_HEIGHT
    for px in range(HB_DESK_X0 + 3, HB_DESK_X1 - 3, 12):
        cv.rect(px, front_top + 2, 9, HB_DESK_HEIGHT - 4, shade)


def harbour_cargo(cv: Canvas, top: RGB, face: RGB, edge: RGB, shade: RGB, rope: RGB | None) -> None:
    """Two crates side by side with a third on top, roped for the packet's hold."""
    beard_block(cv, HB_CARGO_X0, HB_CARGO_X1, HB_CARGO_BACK, HB_CARGO_FOOT, HB_CARGO_HEIGHT, top, face, edge, shade)
    upper_foot = HB_CARGO_FOOT - HB_CARGO_HEIGHT
    beard_block(cv, HB_CARGO_TOP_X0, HB_CARGO_TOP_X1, HB_CARGO_BACK - 2, upper_foot, HB_CARGO_TOP_HEIGHT, top, face, edge, shade)
    if rope is None:
        return
    mid = (HB_CARGO_X0 + HB_CARGO_X1) // 2
    cv.vline(mid, upper_foot, HB_CARGO_FOOT, shade)
    cv.hline(HB_CARGO_X0, HB_CARGO_X1, upper_foot + HB_CARGO_HEIGHT // 2, rope)
    cv.vline((HB_CARGO_TOP_X0 + HB_CARGO_TOP_X1) // 2, upper_foot - HB_CARGO_TOP_HEIGHT, upper_foot, rope)


def harbour_quay_backdrop() -> Canvas:
    """The quay at dawn in depth (P61-03), two screens wide (P64-02): the packet waiting beyond
    the harbour wall, the tide board on its posts, the dispatcher's desk and the cargo out on the
    quay; then the harbour crane, the rest bench against the coping, and the watch office's door
    at the far right. Flagstones grow toward the front across both."""
    rng = random.Random(6103)
    foot = HB_WALL_FOOT
    qw = HB_QUAY_W
    cv = Canvas(qw, H, (60, 70, 110))
    # A dawn sky, deep blue above to gold at the horizon.
    for y in range(0, 44):
        t = y / 43
        cv.hline(0, qw - 1, y, (int(60 + t * 180), int(70 + t * 112), int(110 + t * 30)))
    # The sea out to the shoals, and the packet waiting outside them.
    cv.rect(0, 44, qw, 30, HB_SEA)
    for y in range(46, 74, 4):
        for x in range((y * 7) % 13, qw, 23):
            cv.hline(x, x + 6, y, HB_SEA_LIT)
    cv.hline(0, qw - 1, 44, (236, 196, 150))
    cv.hline(224, 300, 50, (214, 196, 150))
    cv.hline(232, 290, 51, (190, 176, 140))
    cv.hline(400, 452, 49, (214, 196, 150))
    cv.rect(146, 40, 30, 5, BB_BOAT_RED)
    cv.hline(148, 173, 45, BB_BOAT_SHADE)
    cv.vline(156, 26, 40, (52, 40, 30))
    cv.vline(166, 29, 40, (52, 40, 30))
    cv.rect(151, 28, 10, 9, (238, 230, 214))
    cv.rect(162, 31, 9, 7, (238, 230, 214))
    # The harbour wall's coping along the back of the quay, with three bollards.
    cv.rect(0, 74, qw, foot - 74 + 1, HB_STONE)
    cv.hline(0, qw - 1, 74, HB_STONE_LIT)
    for x in range(0, qw, 18):
        cv.vline(x, 75, foot, HB_STONE_DARK)
    for bx in (46, 206, 300):
        cv.rect(bx, 66, 8, 12, (40, 38, 40))
        cv.rect(bx - 1, 65, 10, 3, (60, 58, 60))
    # Lobster pots stacked at the back left.
    for i, (px, py) in enumerate(((4, 66), (16, 66), (10, 58))):
        cv.rect(px, py, 11, 9, (120, 86, 52))
        for k in range(px + 1, px + 11, 3):
            cv.vline(k, py, py + 8, (84, 58, 34))
    # The tide board on its two posts (`TideBoard`).
    cv.vline(102, 60, foot, (78, 54, 32))
    cv.vline(126, 60, foot, (78, 54, 32))
    cv.rect(100, 44, 28, 20, (232, 224, 196))
    cv.hline(100, 127, 44, (78, 54, 32))
    cv.hline(100, 127, 63, (78, 54, 32))
    for k, w in enumerate((18, 12, 20, 9)):
        cv.rect(103, 47 + k * 4, w, 2, (40, 72, 112) if k % 2 == 0 else (150, 52, 36))
    # The harbour crane on the coping: a timber post, its jib out over the water, a hook on its
    # rope, and a net of barrels hanging from it.
    cx = HB_CRANE_X
    cv.rect(cx, 22, 6, foot - 22 + 1, (78, 54, 32))
    cv.rect(cx - 4, foot - 6, 14, 7, (60, 42, 26))
    cv.line(cx + 5, 24, cx + 58, 30, (78, 54, 32))
    cv.line(cx + 5, 25, cx + 58, 31, (78, 54, 32))
    cv.line(cx + 5, 40, cx + 30, 27, (96, 68, 40))
    cv.vline(cx + 56, 31, 54, (52, 40, 30))
    cv.rect(cx + 50, 54, 13, 10, (120, 86, 52))
    for k in range(cx + 51, cx + 63, 3):
        cv.vline(k, 54, 63, (84, 58, 34))
    # The rest bench against the coping (`RestBench` in front of it).
    bx0 = HB_BENCH_X
    cv.rect(bx0, 74, 46, 3, HB_PINE)
    cv.rect(bx0, 77, 46, 2, HB_PINE_SHADE)
    for lx in (bx0 + 2, bx0 + 42):
        cv.vline(lx, 79, foot, HB_PINE_SHADE)
    # The watch office's front at the far right, its door open (`QuayForward` at the foot).
    ox = HB_OFFICE_X
    cv.rect(ox, 14, qw - ox, foot - 14 + 1, (88, 80, 76))
    for y in range(18, foot, 7):
        cv.hline(ox, qw - 1, y, (70, 64, 62))
    cv.rect(ox - 4, 10, qw - ox + 4, 5, (54, 46, 44))
    cv.rect(ox + 10, 48, 26, foot - 48 + 1, BB_OAK_DARK)
    cv.rect(ox + 12, 50, 22, foot - 50 + 1, (34, 30, 30))
    cv.rect(ox + 12, 50, 6, foot - 50 + 1, BB_OAK)
    cv.rect(ox + 14, 36, 18, 8, (232, 224, 196))
    cv.hline(ox + 16, ox + 29, 39, (40, 40, 48))
    cv.rect(ox + 50, 34, 30, 26, (64, 48, 34))
    cv.rect(ox + 52, 36, 26, 22, (232, 196, 110))
    cv.vline(ox + 64, 36, 57, (64, 48, 34))
    cv.hline(ox + 52, ox + 77, 46, (64, 48, 34))
    cv.rect(ox + 42, 26, 4, 8, (40, 40, 44))
    cv.rect(ox + 40, 33, 8, 6, (250, 214, 120))
    # The quay's flagstones, growing toward the front.
    beard_courses(cv, rng, (58, 56, 54), ((104, 100, 94), (116, 112, 104), (96, 92, 88)), (140, 136, 126), 4, 0, qw - 1)
    # The desk and the cargo, with their shadows on the flags.
    for xx in range(HB_DESK_X0 + 2, HB_DESK_X1 + 5):
        cv.put(xx, HB_DESK_FOOT + 1, (44, 42, 42))
    harbour_desk(cv, HB_PINE, HB_PINE_FACE, HB_PINE_EDGE, HB_PINE_SHADE)
    cv.rect(58, HB_DESK_BACK - HB_DESK_HEIGHT + 1, 14, 5, (236, 228, 204))
    for xx in range(HB_CARGO_X0 + 2, HB_CARGO_X1 + 5):
        cv.put(xx, HB_CARGO_FOOT + 1, (44, 42, 42))
    harbour_cargo(cv, (168, 132, 84), (136, 102, 60), (192, 156, 104), (96, 70, 40), (210, 190, 140))
    return cv


def harbour_quay_layers() -> Canvas:
    """The quay's layers (P61-03, D-279): the desk covers whoever works behind it, the cargo
    whoever walks behind it, each from its own baseline, and both footprints are no-go. It is
    as wide as the quay (D-308)."""
    cv = Canvas(HB_QUAY_W, H, None)
    c = HB_BEHIND
    harbour_desk(cv, c, c, c, c)
    c = HB_BEHIND_2
    harbour_cargo(cv, c, c, c, c, None)
    cv.rect(HB_DESK_X0 + 1, HB_DESK_BACK + 1, HB_DESK_X1 - HB_DESK_X0 - 1, HB_DESK_FOOT - HB_DESK_BACK - 1, HB_NO_GO)
    cv.rect(HB_CARGO_X0 + 1, HB_CARGO_BACK + 1, HB_CARGO_X1 - HB_CARGO_X0 - 1, HB_CARGO_FOOT - HB_CARGO_BACK - 1, HB_NO_GO)
    return cv


def harbour_table(cv: Canvas, top: RGB, face: RGB, edge: RGB, shade: RGB) -> None:
    """The watch office's chart table, standing out on the boards."""
    beard_block(cv, HB_TABLE_X0, HB_TABLE_X1, HB_TABLE_BACK, HB_TABLE_FOOT, HB_TABLE_HEIGHT, top, face, edge, shade)
    front_top = HB_TABLE_FOOT - HB_TABLE_HEIGHT
    cv.rect(HB_TABLE_X0 + 3, front_top + 3, HB_TABLE_X1 - HB_TABLE_X0 - 5, 3, shade)


def harbour_office_backdrop() -> Canvas:
    """The watch office in depth (P61-03): the door back to the quay, the writing desk under the
    ship's clock, the window on the harbour, the flag rack, and the door on to the market along
    the back wall; boards that grow toward the front; and the chart table out on the floor with
    the duty book open on it."""
    rng = random.Random(6105)
    foot = HB_WALL_FOOT
    cv = Canvas(W, H, (28, 24, 24))
    cv.hline(0, W - 1, 14, (96, 76, 52))
    for bx in range(14, W, 44):
        cv.rect(bx, 0, 6, 14, (52, 40, 30))
    cv.rect(0, 15, W, foot - 15 + 1, (96, 112, 112))
    for x in range(0, W, 10):
        cv.vline(x, 15, 62, (84, 100, 100))
    cv.rect(0, 62, W, 2, (64, 52, 40))
    cv.rect(0, 64, W, foot - 64 + 1, (74, 58, 42))
    for x in range(0, W, 7):
        cv.vline(x, 64, foot, (60, 46, 34))
    cv.rect(0, foot - 1, W, 2, (40, 32, 26))
    beard_courses(cv, rng, (40, 30, 22), ((116, 82, 50), (126, 90, 56), (106, 76, 46)), (150, 112, 72), 6)
    # The door back to the quay (`WatchOfficeBack` at its foot), open on the morning.
    cv.rect(28, 46, 26, foot - 46 + 1, BB_OAK_DARK)
    cv.rect(30, 48, 22, foot - 48 + 1, (236, 196, 150))
    cv.rect(30, 66, 22, foot - 66 + 1, (112, 108, 100))
    cv.rect(30, 48, 6, foot - 48 + 1, BB_OAK)
    # The writing desk under the ship's clock (`OfficeDesk` in front of it).
    cv.rect(100, 66, 42, 4, HB_PINE)
    cv.rect(100, 70, 42, foot - 70 + 1, HB_PINE_FACE)
    cv.rect(104, 73, 15, 7, HB_PINE_SHADE)
    cv.rect(123, 73, 15, 7, HB_PINE_SHADE)
    cv.rect(106, 62, 10, 4, (236, 228, 204))
    cv.rect(130, 58, 4, 8, (60, 60, 70))
    cv.rect(112, 22, 18, 18, BB_BRASS)
    cv.rect(114, 24, 14, 14, (240, 234, 214))
    cv.vline(121, 26, 31, (30, 30, 34))
    cv.hline(121, 125, 31, (30, 30, 34))
    # The window on the harbour, with the packet beyond the wall.
    cv.rect(158, 24, 74, 38, (82, 60, 40))
    cv.rect(161, 27, 68, 18, (232, 186, 142))
    cv.rect(161, 45, 68, 14, HB_SEA)
    cv.hline(161, 228, 45, (236, 196, 150))
    cv.rect(186, 41, 20, 4, BB_BOAT_RED)
    cv.vline(194, 31, 41, (52, 40, 30))
    cv.rect(189, 33, 8, 6, (238, 230, 214))
    cv.vline(195, 27, 58, (82, 60, 40))
    cv.hline(161, 228, 43, (82, 60, 40))
    cv.rect(156, 62, 78, 3, (64, 52, 40))
    # The signal flag rack.
    cv.rect(240, 34, 22, 3, BB_OAK_DARK)
    for k, col in enumerate(((204, 42, 42), (232, 200, 64), (40, 92, 168), (240, 236, 224))):
        cv.vline(242 + k * 5, 37, 76, BB_OAK)
        cv.rect(243 + k * 5, 38, 4, 6, col)
    # The door on to the market (`WatchOfficeForward` at its foot).
    cv.rect(268, 46, 26, foot - 46 + 1, BB_OAK_DARK)
    cv.rect(270, 48, 22, foot - 48 + 1, BB_OAK)
    cv.rect(273, 51, 16, 12, BB_OAK_DARK)
    cv.rect(288, 64, 2, 2, BB_BRASS_LIGHT)
    # The hanging lantern.
    cv.vline(86, 15, 26, (40, 36, 34))
    cv.rect(82, 26, 9, 10, (40, 36, 34))
    cv.rect(84, 28, 5, 6, (250, 214, 120))
    # The chart table and its shadow, the chart and the duty book on it (`DutyBook`).
    for xx in range(HB_TABLE_X0 + 2, HB_TABLE_X1 + 5):
        cv.put(xx, HB_TABLE_FOOT + 1, (28, 22, 18))
    harbour_table(cv, (150, 104, 58), (118, 80, 44), (180, 132, 80), (86, 58, 30))
    top_back, top_front = HB_TABLE_BACK - HB_TABLE_HEIGHT, HB_TABLE_FOOT - HB_TABLE_HEIGHT
    cv.rect(158, top_back + 1, 30, top_front - top_back - 1, (226, 214, 176))
    cv.line(162, top_back + 2, 184, top_front - 2, (60, 96, 140))
    cv.rect(196, top_back + 1, 18, top_front - top_back - 1, (120, 36, 30))
    cv.rect(198, top_back + 2, 6, top_front - top_back - 3, (240, 232, 210))
    cv.rect(206, top_back + 2, 6, top_front - top_back - 3, (240, 232, 210))
    return cv


def harbour_office_layers() -> Canvas:
    """The watch office's layers (P61-03, D-279): the chart table covers whoever passes behind
    it, and its footprint on the boards is no-go."""
    cv = Canvas(W, H, None)
    c = HB_BEHIND
    harbour_table(cv, c, c, c, c)
    cv.rect(HB_TABLE_X0 + 1, HB_TABLE_BACK + 1, HB_TABLE_X1 - HB_TABLE_X0 - 1, HB_TABLE_FOOT - HB_TABLE_BACK - 1, HB_NO_GO)
    return cv


# The harbour's people (P61-03, D-294), on the Lamplighter's frames like The Borrowed Beard's
# (D-293): the women on Nell's, the men on Pike's. The harbour master keeps a grey beard, and the
# porter and the clerk go bareheaded.
def _pike_people(colours: dict[str, RGB], hat: bool = True, beard: bool = False) -> Canvas:
    if hat:
        front, bob, stride, together = PIKE_FRONT, PIKE_BOB, PIKE_SIDE_STRIDE, PIKE_SIDE_TOGETHER
    else:
        front, stride, together = _no_hat(PIKE_FRONT), _no_hat(PIKE_SIDE_STRIDE), _no_hat(PIKE_SIDE_TOGETHER)
        bob = ["............", "............", "....aaaaa...", "....aaaaa..."] + PIKE_BOB[4:]
    hair = "h" if beard else "a"
    frames = lamplighter_frames(front, bob, stride, together,
                                face="b", hair=hair, three_quarter="bbcbc", cheek="b", detail="e", body="d")
    return lamplighter_sheet(colours, _beard(frames, "b", "h") if beard else frames)


def _nell_people(colours: dict[str, RGB]) -> Canvas:
    return lamplighter_sheet(colours, lamplighter_frames(
        NELL_FRONT, NELL_BOB, NELL_SIDE_STRIDE, NELL_SIDE_TOGETHER,
        face="c", hair="a", three_quarter="ccdcd", cheek="c", detail="f", body="e"))


def harbour_watcher_sheet() -> Canvas:
    """The watcher, the player, in a yellow oilskin and sou'wester."""
    return _pike_people({"a": (176, 140, 40), "b": (214, 168, 130), "c": (40, 30, 24), "d": (216, 178, 52),
                         "e": (120, 92, 30), "f": (52, 56, 70), "g": (30, 28, 30)})


def harbour_master_sheet() -> Canvas:
    return _pike_people({"a": (24, 28, 44), "b": (220, 174, 140), "c": (36, 28, 22), "d": (30, 40, 72),
                         "e": (220, 190, 90), "f": (24, 28, 40), "g": (22, 20, 24), "h": (190, 190, 196)}, beard=True)


def harbour_dispatcher_sheet() -> Canvas:
    """The dispatcher in a red headscarf, her ledger under her arm."""
    return _nell_people({"a": (70, 48, 30), "b": (180, 40, 40), "c": (230, 186, 150), "d": (42, 30, 22),
                         "e": (60, 70, 96), "f": (236, 226, 196), "g": (64, 52, 44), "h": (30, 26, 30)})


def harbour_porter_sheet() -> Canvas:
    return _pike_people({"a": (60, 40, 26), "b": (198, 150, 112), "c": (36, 26, 20), "d": (126, 92, 58),
                         "e": (90, 64, 40), "f": (60, 54, 48), "g": (32, 26, 22)}, hat=False)


def harbour_runner_sheet() -> Canvas:
    """The runner in a green cap, a parcel in her hands."""
    return _nell_people({"a": (120, 70, 30), "b": (60, 110, 70), "c": (226, 182, 146), "d": (42, 30, 22),
                         "e": (80, 130, 90), "f": (170, 130, 80), "g": (64, 52, 40), "h": (30, 26, 30)})


def harbour_lamplighter_sheet() -> Canvas:
    return _pike_people({"a": (30, 34, 30), "b": (216, 170, 136), "c": (40, 30, 24), "d": (40, 70, 50),
                         "e": (210, 170, 70), "f": (36, 40, 36), "g": (24, 22, 22)})


def harbour_clerk_sheet() -> Canvas:
    return _pike_people({"a": (40, 36, 34), "b": (224, 184, 152), "c": (36, 28, 22), "d": (110, 110, 118),
                         "e": (230, 230, 220), "f": (60, 60, 66), "g": (28, 26, 26)}, hat=False)


def harbour_deckhand_sheet() -> Canvas:
    """The packet's deckhand, ashore in a red knitted cap and a blue jersey."""
    return _pike_people({"a": (170, 50, 40), "b": (206, 158, 120), "c": (36, 26, 20), "d": (40, 60, 110),
                         "e": (230, 230, 230), "f": (90, 80, 60), "g": (30, 26, 24)})


ART = {
    "proofs/scripts/lamplighter/market_steps.png": market_steps_backdrop,
    "proofs/scripts/lamplighter/nell.png": nell_sheet,
    "proofs/scripts/lamplighter/pike.png": pike_sheet,
    "proofs/scripts/lamplighter/market_steps_layers.png": market_steps_layers,
    "proofs/scripts/lamplighter/tallow_lane.png": tallow_lane_backdrop,
    "proofs/scripts/lamplighter/tallow_lane_layers.png": tallow_lane_layers,
    "proofs/scripts/art/spitting_contest/pip-spitting-green.png": green_backdrop,
    "proofs/scripts/art/spitting_contest/windsock.png": windsock_sheet,
    "proofs/scripts/art/spitting_contest/pegs.png": pegs_sheet,
    "proofs/scripts/art/word_foundry/word-foundry.png": foundry_backdrop,
    "proofs/scripts/art/word_foundry/chalk-power.png": lambda: chalk_words("SPARK FORGE"),
    "proofs/scripts/art/word_foundry/chalk-element.png": lambda: chalk_words("EMBER WATER"),
    "proofs/scripts/art/word_foundry/chalk-form.png": lambda: chalk_words("BOLT WARD"),
    "proofs/scripts/art/word_foundry/crucible.png": crucible_sheet,
    "proofs/scripts/art/saltmarket/saltmarket.png": saltmarket_backdrop,
    "proofs/scripts/art/saltmarket/logbook.png": logbook_sheet,
    "proofs/scripts/art/cinder_table/the-cinder-table.png": cinder_table_backdrop,
    "proofs/scripts/art/cinder_table/tally-board.png": tally_board_sheet,
    "scenarios/scripts/art/tavern_heist/tavern.png": tavern_backdrop,
    "proofs/scripts/art/village/living-village.png": village_backdrop,
    "proofs/scripts/art/grog_puzzle/saltglass-stockade.png": grog_backdrop,
    "proofs/scripts/art/grog_puzzle/cell-lock.png": cell_lock_sheet,
    "proofs/scripts/art/grid_puzzle/hollin-keep-gallery.png": fire_escape_backdrop,
    "proofs/scripts/art/grid_puzzle/panel-west.png": lambda: fire_escape_panel_sheet(0),
    "proofs/scripts/art/grid_puzzle/panel-mid.png": lambda: fire_escape_panel_sheet(1),
    "proofs/scripts/art/grid_puzzle/panel-east.png": lambda: fire_escape_panel_sheet(2),
    "proofs/scripts/art/grid_puzzle/door-panel.png": fire_escape_door_sheet,
    "proofs/scripts/art/observatory_puzzle/larkspur-observatory.png": observatory_backdrop,
    "proofs/scripts/art/lamp_point/lamp-point.png": lamp_point_backdrop,
    "proofs/scripts/art/lamp_point/wreckers-cellar.png": wreckers_cellar_backdrop,
    "proofs/scripts/art/lamp_point/old-anchor.png": old_anchor_sheet,
    "proofs/scripts/art/bell_tower/bell-tower-base.png": bell_tower_base_backdrop,
    "proofs/scripts/art/bell_tower/bell-tower-belfry.png": bell_tower_belfry_backdrop,
    "proofs/scripts/art/bell_tower/brazier.png": bell_brazier_sheet,
    "proofs/scripts/art/bell_tower/stairwell.png": bell_stairwell_sheet,
    "proofs/scripts/art/bell_tower/great-bell.png": bell_great_sheet,
    "proofs/scripts/art/bell_tower/iron-chain.png": bell_chain_sheet,
    "proofs/scripts/art/bell_tower/tuning-fork.png": bell_fork_sheet,
    "proofs/scripts/art/bell_tower/beacon.png": bell_beacon_sheet,
    "proofs/scripts/art/valerius/greyhold-store.png": valerius_store_backdrop,
    "proofs/scripts/art/valerius/greyhold-gate.png": valerius_gate_backdrop,
    "proofs/scripts/art/long_gallery/long-gallery.png": long_gallery_backdrop,
    "proofs/scripts/art/long_gallery/locked-studio.png": locked_studio_backdrop,
    "proofs/scripts/art/borrowed_beard/inn-landing.png": beard_inn_backdrop,
    "proofs/scripts/art/borrowed_beard/net-loft-yard.png": beard_yard_backdrop,
    "proofs/scripts/art/borrowed_beard/gate-gap.png": beard_gap_sheet,
    "proofs/scripts/art/borrowed_beard/harbour-office.png": beard_office_backdrop,
    "proofs/scripts/art/borrowed_beard/berth-counter.png": beard_counter_sheet,
    "proofs/scripts/art/borrowed_beard/inn-landing-layers.png": beard_inn_layers,
    "proofs/scripts/art/borrowed_beard/net-loft-yard-layers.png": beard_yard_layers,
    "proofs/scripts/art/borrowed_beard/harbour-office-layers.png": beard_office_layers,
    "proofs/scripts/art/borrowed_beard/tamsin.png": tamsin_sheet,
    "proofs/scripts/art/borrowed_beard/tamsin-beard.png": tamsin_beard_sheet,
    "proofs/scripts/art/borrowed_beard/rook.png": rook_sheet,
    "proofs/scripts/art/borrowed_beard/wick.png": wick_sheet,
    "proofs/scripts/art/borrowed_beard/bramble.png": bramble_sheet,
    "proofs/scripts/art/three_tides/charter-yard.png": tides_past_backdrop,
    "proofs/scripts/art/three_tides/brine-s-boarding-house.png": tides_present_backdrop,
    "proofs/scripts/art/three_tides/gull-roost.png": tides_future_backdrop,
    "proofs/scripts/art/three_tides/tide-well.png": tides_well_sheet,
    "proofs/scripts/art/three_tides/orange-tree.png": tides_orange_tree_sheet,
    "proofs/scripts/art/three_tides/giant-orange-tree.png": tides_giant_tree_sheet,
    "proofs/scripts/art/three_tides/gull-banner.png": tides_banner_sheet,
    "proofs/scripts/art/sword_fighting/tidewalk.png": sword_tidewalk_backdrop,
    "proofs/scripts/art/sword_fighting/fencing-yard.png": sword_yard_backdrop,
    "proofs/scripts/art/sword_fighting/drowned-lantern.png": sword_lantern_backdrop,
    "proofs/scripts/art/weathercock/wren-s-attic.png": wc_attic_backdrop,
    "proofs/scripts/art/weathercock/the-customs-house.png": wc_customs_backdrop,
    "proofs/scripts/art/weathercock/beacon-hill.png": wc_hill_backdrop,
    "proofs/scripts/art/weathercock/weathercock.png": wc_weathercock_sheet,
    "proofs/scripts/art/weathercock/crank.png": wc_crank_sheet,
    "proofs/scripts/art/weathercock/sluice.png": wc_sluice_sheet,
    "proofs/scripts/art/weathercock/fog-whirl.png": wc_whirl_sheet,
    "proofs/scripts/art/weathercock/note.png": wc_note_sheet,
    "scenarios/harbour/art/quay.png": harbour_quay_backdrop,
    "scenarios/harbour/art/quay-layers.png": harbour_quay_layers,
    "scenarios/harbour/art/watch-office.png": harbour_office_backdrop,
    "scenarios/harbour/art/watch-office-layers.png": harbour_office_layers,
    "scenarios/harbour/art/watcher.png": harbour_watcher_sheet,
    "scenarios/harbour/art/harbour-master.png": harbour_master_sheet,
    "scenarios/harbour/art/dispatcher.png": harbour_dispatcher_sheet,
    "scenarios/harbour/art/porter.png": harbour_porter_sheet,
    "scenarios/harbour/art/runner.png": harbour_runner_sheet,
    "scenarios/harbour/art/lamplighter.png": harbour_lamplighter_sheet,
    "scenarios/harbour/art/clerk.png": harbour_clerk_sheet,
    "scenarios/harbour/art/deckhand.png": harbour_deckhand_sheet,
    "scenarios/scripts/art/night_watch/gatehouse.png": nw_gatehouse_backdrop,
    "scenarios/scripts/art/night_watch/rampart.png": nw_rampart_backdrop,
    "scenarios/scripts/art/night_watch/watch-bell.png": nw_bell_sheet,
    "scenarios/scripts/art/night_watch/beacon.png": nw_beacon_sheet,
    "scenarios/scripts/art/guard_patrol/courtyard.png": gp_courtyard_backdrop,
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


def _png_chunks(data: bytes) -> tuple[list[tuple[bytes, bytes]], bytes]:
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError("not a PNG")
    pos = 8
    meta: list[tuple[bytes, bytes]] = []
    idat = bytearray()
    while pos < len(data):
        if pos + 12 > len(data):
            raise ValueError("truncated PNG chunk")
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        tag = data[pos + 4:pos + 8]
        body_end = pos + 8 + length
        if body_end + 4 > len(data):
            raise ValueError("truncated PNG body")
        body = data[pos + 8:body_end]
        crc = struct.unpack(">I", data[body_end:body_end + 4])[0]
        if (zlib.crc32(tag + body) & 0xFFFFFFFF) != crc:
            raise ValueError("bad PNG chunk CRC")
        if tag == b"IDAT":
            idat += body
        else:
            meta.append((tag, body))
        pos = body_end + 4
        if tag == b"IEND":
            break
    if pos != len(data) or not meta or meta[-1][0] != b"IEND":
        raise ValueError("incomplete PNG")
    return meta, zlib.decompress(bytes(idat))


def pngs_match(current: bytes, expected: bytes) -> bool:
    """True when `current` matches `expected` modulo zlib deflate differences in IDAT."""
    if current == expected:
        return True
    try:
        return _png_chunks(current) == _png_chunks(expected)
    except (ValueError, zlib.error):
        return False


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="fail when a committed PNG differs from its painter")
    args = parser.parse_args()
    stale = []
    for rel, painter in ART.items():
        data = encode(painter())
        path = ROOT / rel
        if args.check:
            if not path.exists() or not pngs_match(path.read_bytes(), data):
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
