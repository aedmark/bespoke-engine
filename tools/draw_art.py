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
    "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    "D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
    "G": ["01111", "10000", "10000", "10011", "10001", "10001", "01111"],
    "K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
    "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
    "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
    "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
    "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
    "W": ["10001", "10001", "10001", "10101", "10101", "11011", "10001"],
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


ART = {
    "proofs/scripts/art/spitting_contest/pip-spitting-green.png": green_backdrop,
    "proofs/scripts/art/spitting_contest/windsock.png": windsock_sheet,
    "proofs/scripts/art/spitting_contest/pegs.png": pegs_sheet,
    "proofs/scripts/art/word_foundry/word-foundry.png": foundry_backdrop,
    "proofs/scripts/art/word_foundry/chalk-power.png": lambda: chalk_words("SPARK FORGE"),
    "proofs/scripts/art/word_foundry/chalk-element.png": lambda: chalk_words("EMBER WATER"),
    "proofs/scripts/art/word_foundry/chalk-form.png": lambda: chalk_words("BOLT WARD"),
    "proofs/scripts/art/word_foundry/crucible.png": crucible_sheet,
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
