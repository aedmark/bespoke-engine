#!/usr/bin/env python3
"""Generate PNG backdrops, layer masks, and multi-frame sprite sheets for Signal 47."""

from pathlib import Path
import struct
import zlib

WIDTH = 320
WIDE_WIDTH = 640
HEIGHT = 180

PALETTE = {
    "..": (0, 0, 0, 0),
    "bg": (10, 14, 22, 255),
    "w0": (22, 28, 40, 255),
    "w1": (36, 46, 64, 255),
    "w2": (56, 70, 92, 255),
    "w3": (86, 102, 128, 255),
    "fl": (26, 30, 38, 255),
    "f2": (40, 46, 56, 255),
    "mt": (64, 72, 84, 255),
    "mh": (118, 128, 144, 255),
    "wd": (66, 42, 28, 255),
    "wl": (104, 68, 44, 255),
    "sn": (182, 206, 232, 255),
    "wh": (236, 244, 252, 255),
    "ct": (14, 26, 20, 255),
    # Cycle 1: phosphor-green CRT oscilloscope & telemetry trace (every 5)
    "g1": (16, 74, 42, 255),
    "g2": (32, 134, 68, 255),
    "g3": (68, 206, 108, 255),
    "g4": (144, 244, 172, 255),
    "g5": (44, 168, 86, 255),
    # Cycle 2: amber warning beacons & generator filaments (every 4)
    "a1": (124, 44, 14, 255),
    "a2": (188, 84, 20, 255),
    "a3": (236, 142, 34, 255),
    "a4": (254, 208, 88, 255),
    "a5": (212, 112, 26, 255),
    # Cycle 3: geomagnetic aurora & blowing snow streaks (every 7)
    "s1": (20, 44, 82, 255),
    "s2": (36, 86, 138, 255),
    "s3": (72, 148, 198, 255),
    "s4": (146, 214, 242, 255),
    "s5": (48, 114, 166, 255),
    # Cycle 4: SPINE-47 tape reel & relay rack LEDs (every 9)
    "r1": (92, 24, 34, 255),
    "r2": (162, 42, 52, 255),
    "r3": (228, 78, 74, 255),
    "r4": (252, 152, 132, 255),
    # Layer mask colours (declared so D-166 palette check accepts *_layers.png)
    "lb": (0, 0, 255, 255),
    "lr": (255, 0, 0, 255),
    "lg": (0, 255, 0, 255),
}

LAYER_BEHIND = (0, 0, 255, 255)
LAYER_NOGO = (255, 0, 0, 255)
LAYER_TRIGGER = (0, 255, 0, 255)
CLEAR = (0, 0, 0, 0)


def validate_palette() -> None:
    opaque = [rgba[:3] for code, rgba in PALETTE.items() if code != ".."]
    if len(opaque) != len(set(opaque)):
        raise ValueError("Duplicate RGB colour in palette")


def new_canvas(fill: str = "bg", width: int = WIDTH, height: int = HEIGHT) -> list[list[str]]:
    return [[fill] * width for _ in range(height)]


def new_layer(width: int = WIDTH, height: int = HEIGHT) -> list[list[tuple[int, int, int, int]]]:
    return [[CLEAR] * width for _ in range(height)]


def rect(img: list[list[str]], x: int, y: int, w: int, h: int, code: str) -> None:
    height = len(img)
    width = len(img[0])
    x0 = max(0, x)
    y0 = max(0, y)
    x1 = min(width, x + w)
    y1 = min(height, y + h)
    for py in range(y0, y1):
        row = img[py]
        for px in range(x0, x1):
            row[px] = code


def layer_rect(
    img: list[list[tuple[int, int, int, int]]],
    x: int,
    y: int,
    w: int,
    h: int,
    rgba: tuple[int, int, int, int],
) -> None:
    height = len(img)
    width = len(img[0])
    x0 = max(0, x)
    y0 = max(0, y)
    x1 = min(width, x + w)
    y1 = min(height, y + h)
    for py in range(y0, y1):
        row = img[py]
        for px in range(x0, x1):
            row[px] = rgba


def hline(img: list[list[str]], x: int, y: int, w: int, code: str) -> None:
    rect(img, x, y, w, 1, code)


def vline(img: list[list[str]], x: int, y: int, h: int, code: str) -> None:
    rect(img, x, y, 1, h, code)


def border(img: list[list[str]], x: int, y: int, w: int, h: int, code: str) -> None:
    hline(img, x, y, w, code)
    hline(img, x, y + h - 1, w, code)
    vline(img, x, y, h, code)
    vline(img, x + w - 1, y, h, code)


def circle(img: list[list[str]], cx: int, cy: int, r: int, code: str) -> None:
    height = len(img)
    width = len(img[0])
    r2 = r * r
    for py in range(max(0, cy - r), min(height, cy + r + 1)):
        dy = py - cy
        row = img[py]
        for px in range(max(0, cx - r), min(width, cx + r + 1)):
            dx = px - cx
            if dx * dx + dy * dy <= r2:
                row[px] = code


def write_rgba_png(path: Path, rgba_rows: list[list[tuple[int, int, int, int]]]) -> None:
    height = len(rgba_rows)
    width = len(rgba_rows[0])
    raw = bytearray()
    for row in rgba_rows:
        raw.append(0)
        for rgba in row:
            raw.extend(rgba)

    def chunk(tag: bytes, payload: bytes) -> bytes:
        crc = zlib.crc32(tag + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    data = zlib.compress(bytes(raw), 9)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", data) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def write_png(path: Path, img: list[list[str]]) -> None:
    rgba_rows = [[PALETTE[code] for code in row] for row in img]
    write_rgba_png(path, rgba_rows)


def draw_floor_and_trim(img: list[list[str]], width: int = WIDTH) -> None:
    # Back bulkhead wall meets floor deck at row 105 (floor spans y=106..124, above HUD).
    rect(img, 0, 0, width, 106, "w0")
    for x in range(8, width, 16):
        vline(img, x, 10, 94, "w1")
    hline(img, 0, 10, width, "w2")
    hline(img, 0, 105, width, "w3")
    # Walkable rubber station deck (y=106..125) and lower structural apron (y=126..179).
    rect(img, 0, 106, width, 20, "fl")
    for y in (112, 118, 124):
        hline(img, 0, y, width, "f2")
    for x in range(0, width, 32):
        vline(img, x, 106, 20, "f2")
    hline(img, 0, 126, width, "w3")
    hline(img, 0, 127, width, "w2")
    rect(img, 0, 128, width, 52, "bg")
    for x in range(16, width, 48):
        rect(img, x, 134, 24, 34, "w0")
        hline(img, x + 4, 140, 16, "w1")


def draw_obs_deck() -> tuple[list[list[str]], list[list[tuple[int, int, int, int]]]]:
    img = new_canvas("bg")
    layers = new_layer()
    draw_floor_and_trim(img)
    # Panoramic alpine glass window with aurora & drifting snow (24,14,196,68)
    rect(img, 24, 14, 196, 68, "bg")
    border(img, 23, 13, 198, 70, "w3")
    for x in range(24, 220):
        ridge_h = 16 + ((x * 7) % 13) + (11 if 65 < x < 145 else 0)
        rect(img, x, 82 - ridge_h, 1, ridge_h, "w1")
        if ridge_h > 20:
            hline(img, x, 82 - ridge_h, 1, "sn")
    for i, x in enumerate(range(28, 212, 4)):
        band = ["s1", "s2", "s3", "s4", "s5"][i % 5]
        y0 = 20 + ((i * 3) % 10)
        rect(img, x, y0, 3, 10, band)
    for i in range(12):
        sx = 30 + (i * 15) % 176
        sy = 34 + (i * 11) % 34
        rect(img, sx, sy, 6, 1, f"s{(i % 4) + 2}")
    for div_x in (88, 154):
        rect(img, div_x, 14, 3, 68, "w2")
    # FrostVent floor grate & trigger under the observation glass (110..146, y=118..124)
    rect(img, 110, 118, 36, 6, "s1")
    border(img, 110, 118, 36, 6, "s3")
    for gx in range(114, 144, 6):
        vline(img, gx, 119, 4, "sn")
    layer_rect(layers, 110, 118, 36, 6, LAYER_TRIGGER)
    # Metal fuse locker & SpareFuse highlight (152,74,30,30)
    rect(img, 152, 74, 30, 30, "mt")
    border(img, 152, 74, 30, 30, "mh")
    rect(img, 159, 82, 12, 6, "a3")
    rect(img, 161, 84, 8, 2, "a4")
    # Heavy steel East bulkhead door -> Relay Hall (256,20,44,86)
    rect(img, 256, 20, 44, 86, "w2")
    border(img, 256, 20, 44, 86, "mh")
    rect(img, 265, 32, 26, 22, "bg")
    border(img, 265, 32, 26, 22, "w3")
    rect(img, 291, 64, 5, 6, "a4")
    rect(img, 262, 86, 32, 16, "w1")
    # Free-standing Barometer / WeatherScope stand in room (40,94,44,24), baseline 118
    rect(img, 40, 94, 44, 24, "w1")
    border(img, 40, 94, 44, 24, "mh")
    rect(img, 46, 98, 22, 12, "ct")
    border(img, 45, 97, 24, 14, "mt")
    for i in range(18):
        code = f"g{(i % 4) + 2}"
        py = 104 + (-2 if (i // 3) % 2 == 0 else 2)
        rect(img, 48 + i, py, 1, 2, code)
    layer_rect(layers, 40, 94, 44, 18, LAYER_BEHIND)
    layer_rect(layers, 40, 112, 44, 6, LAYER_NOGO)
    return img, layers


def draw_relay_hall() -> tuple[list[list[str]], list[list[tuple[int, int, int, int]]]]:
    img = new_canvas("bg", width=WIDE_WIDTH)
    layers = new_layer(width=WIDE_WIDTH)
    draw_floor_and_trim(img, width=WIDE_WIDTH)
    # West door <- ObsDeck (16,24,30,82)
    rect(img, 16, 24, 30, 82, "w2")
    border(img, 16, 24, 30, 82, "mh")
    rect(img, 22, 34, 18, 18, "s2")
    # North door -> RadioBooth (84,18,38,88)
    rect(img, 84, 18, 38, 88, "w2")
    border(img, 84, 18, 38, 88, "mh")
    rect(img, 92, 30, 22, 18, "ct")
    rect(img, 96, 37, 14, 3, "g3")
    # Twin SPINE-47 tape drive & relay racks (184,14,100,91)
    for idx, rx in enumerate((184, 240)):
        rect(img, rx, 14, 44, 91, "w1")
        border(img, rx, 14, 44, 91, "mh")
        for rcx in (rx + 12, rx + 31):
            circle(img, rcx, 32, 8, "bg")
            circle(img, rcx, 32, 6, "mt")
            circle(img, rcx, 32, 2, "mh")
            rect(img, rcx + (2 if idx == 0 else -3), 28, 2, 2, f"r{((idx + 1) % 4) + 1}")
        rect(img, rx + 7, 50, 30, 18, "ct")
        border(img, rx + 6, 49, 32, 20, "w3")
        for line in range(3):
            code = f"g{((line + idx) % 4) + 2}"
            hline(img, rx + 9, 54 + line * 4, 22 - line * 4, code)
        for led in range(5):
            lcode = f"r{(led % 4) + 1}" if led % 2 == 0 else f"a{(led % 4) + 1}"
            rect(img, rx + 8 + led * 6, 76, 3, 3, lcode)
        rect(img, rx + 6, 86, 32, 14, "w2")
    # Overhead conduit bridge linking West Spine to East Archive
    hline(img, 284, 18, 280, "mt")
    hline(img, 284, 19, 280, "g2")
    # Screen 2 wall bays & frosted clerestory slit
    rect(img, 344, 24, 108, 32, "bg")
    border(img, 343, 23, 110, 34, "w3")
    for bx in range(350, 448, 8):
        rect(img, bx, 32, 4, 14, f"s{((bx // 8) % 5) + 1}")
    # Free-standing foreground Telemetry Repeater Island (372,84,52,34), baseline 118
    rect(img, 372, 84, 52, 34, "w1")
    border(img, 372, 84, 52, 34, "mh")
    rect(img, 378, 90, 40, 12, "ct")
    for rx in range(382, 414, 6):
        rect(img, rx, 94, 3, 4, "a3" if (rx // 6) % 2 else "g3")
    layer_rect(layers, 372, 84, 52, 28, LAYER_BEHIND)
    layer_rect(layers, 372, 112, 52, 6, LAYER_NOGO)
    # Archivist desk & Logbook on Screen 2 (472,66,52,39)
    rect(img, 472, 66, 52, 39, "wd")
    border(img, 472, 66, 52, 39, "wl")
    rect(img, 480, 62, 18, 5, "wh")
    hline(img, 482, 64, 12, "r2")
    # South stairwell -> Generator Room (580,26,32,80)
    rect(img, 580, 26, 32, 80, "w1")
    border(img, 580, 26, 32, 80, "mh")
    for s in range(5):
        rect(img, 584, 78 + s * 5, 24, 3, "a2")
    return img, layers


def draw_radio_booth() -> tuple[list[list[str]], list[list[tuple[int, int, int, int]]]]:
    img = new_canvas("bg")
    layers = new_layer()
    draw_floor_and_trim(img)
    for ax in range(56, 294, 26):
        rect(img, ax, 16, 22, 40, "w1")
        border(img, ax, 16, 22, 40, "w2")
    # Main shortwave transceiver desk & glowing dial array
    rect(img, 62, 58, 186, 48, "w1")
    border(img, 62, 58, 186, 48, "mh")
    rect(img, 74, 66, 52, 28, "ct")
    border(img, 73, 65, 54, 30, "w3")
    for x in range(44):
        wave = (x // 4) % 4
        dy = [-4, -1, 4, 1][wave]
        rect(img, 78 + x, 79 + dy, 1, 2, f"g{(x % 5) + 1}")
    rect(img, 138, 66, 62, 18, "bg")
    border(img, 138, 66, 62, 18, "mh")
    for t in range(139, 198, 4):
        vline(img, t, 77, 4, "w3")
    rect(img, 166, 68, 3, 14, "r3")
    for b in range(5):
        rect(img, 142 + b * 10, 88, 7, 6, f"a{(b % 4) + 2}")
    rect(img, 210, 64, 28, 36, "mt")
    rect(img, 215, 70, 18, 8, "g3")
    rect(img, 215, 83, 18, 6, "r2")
    rect(img, 152, 10, 8, 48, "mh")
    # South door <- Relay Hall (16,24,34,82)
    rect(img, 16, 24, 34, 82, "w2")
    border(img, 16, 24, 34, 82, "mh")
    rect(img, 22, 34, 22, 14, "a3")
    # Free-standing foreground Studio Boom Rack (250,88,38,30), baseline 118
    rect(img, 250, 88, 38, 30, "mt")
    border(img, 250, 88, 38, 30, "mh")
    rect(img, 256, 94, 26, 8, "bg")
    rect(img, 260, 96, 8, 4, "g3")
    layer_rect(layers, 250, 88, 38, 24, LAYER_BEHIND)
    layer_rect(layers, 250, 112, 38, 6, LAYER_NOGO)
    return img, layers


def draw_gen_room() -> tuple[list[list[str]], list[list[tuple[int, int, int, int]]]]:
    img = new_canvas("bg")
    layers = new_layer()
    draw_floor_and_trim(img)
    for py in (14, 22):
        hline(img, 0, py, WIDTH, "wl")
        hline(img, 0, py + 1, WIDTH, "a2")
    # North stairwell <- Relay Hall (14,20,34,86)
    rect(img, 14, 20, 34, 86, "w2")
    border(img, 14, 20, 34, 86, "mh")
    rect(img, 20, 30, 22, 14, "g2")
    # Raised Steel Grate Catwalk at x=204..282 (height 8 in room floor)
    rect(img, 204, 100, 78, 24, "w2")
    border(img, 204, 100, 78, 24, "mh")
    for cx in range(210, 280, 8):
        vline(img, cx, 102, 20, "mt")
    rect(img, 200, 104, 4, 18, "a3")
    # Main Breaker Panel above catwalk (218,30,56,64)
    rect(img, 218, 30, 56, 64, "w1")
    border(img, 218, 30, 56, 64, "mh")
    for row_i in range(3):
        rect(img, 228, 40 + row_i * 14, 34, 8, "bg")
        rect(img, 230, 42 + row_i * 14, 8, 4, f"a{(row_i % 4) + 2}")
        rect(img, 250, 42 + row_i * 14, 8, 4, "r3" if row_i == 1 else "g3")
    # Heavy bulkhead door east -> Battery Bay (286,24,26,82)
    rect(img, 286, 24, 26, 82, "w2")
    border(img, 286, 24, 26, 82, "mh")
    rect(img, 291, 34, 16, 12, "r3")
    # Free-standing Diesel Generator block (84,52,102,66), baseline 118
    rect(img, 84, 52, 102, 66, "mt")
    border(img, 84, 52, 102, 66, "mh")
    for vent in range(96, 166, 12):
        rect(img, vent, 64, 6, 22, "a1")
        rect(img, vent + 1, 66, 4, 18, f"a{((vent // 12) % 4) + 2}")
    circle(img, 174, 86, 14, "w2")
    circle(img, 174, 86, 8, "w3")
    layer_rect(layers, 84, 52, 102, 60, LAYER_BEHIND)
    layer_rect(layers, 84, 112, 102, 6, LAYER_NOGO)
    return img, layers


def draw_battery_bay() -> tuple[list[list[str]], list[list[tuple[int, int, int, int]]]]:
    img = new_canvas("bg")
    layers = new_layer()
    draw_floor_and_trim(img)
    for py in (14, 22):
        hline(img, 0, py, WIDTH, "mt")
        hline(img, 0, py + 1, WIDTH, "s3")
    # Recessed lower cooling trench across floor x=96..230 (height -6)
    rect(img, 96, 106, 134, 19, "bg")
    border(img, 96, 106, 134, 19, "w2")
    for tx in range(104, 228, 12):
        vline(img, tx, 108, 15, "w0")
    # West bulkhead door <- Generator Room (16,24,30,82)
    rect(img, 16, 24, 30, 82, "w2")
    border(img, 16, 24, 30, 82, "mh")
    rect(img, 21, 34, 20, 14, "a3")
    # Cryogenic Coolant Valve & frost pipework (60,48,28,56)
    rect(img, 70, 24, 8, 80, "s2")
    rect(img, 60, 48, 28, 56, "w1")
    border(img, 60, 48, 28, 56, "s4")
    circle(img, 74, 66, 8, "s3")
    rect(img, 68, 82, 12, 8, "g3")
    # Three Battery Cell Racks A, B, C (ThermalBus at 104,40,120,64)
    for idx, rx in enumerate((104, 146, 188)):
        rect(img, rx, 40, 36, 64, "w1")
        border(img, rx, 40, 36, 64, "mh")
        rect(img, rx + 6, 48, 24, 14, "bg")
        for cell_i in range(4):
            rect(img, rx + 8 + cell_i * 5, 51, 3, 8, f"r{((cell_i + idx) % 4) + 1}")
        for vent_y in (68, 78, 88):
            hline(img, rx + 6, vent_y, 24, f"a{((idx + vent_y) % 4) + 1}")
            hline(img, rx + 6, vent_y + 2, 24, "mt")
    # Relay Reset Switch box (234,48,24,38)
    rect(img, 234, 48, 24, 38, "w2")
    border(img, 234, 48, 24, 38, "mh")
    rect(img, 241, 56, 10, 10, "s3")
    rect(img, 241, 70, 10, 6, "r3")
    # Main Shunt Lever console on east wall (272,38,32,68)
    rect(img, 272, 38, 32, 68, "mt")
    border(img, 272, 38, 32, 68, "mh")
    rect(img, 278, 46, 20, 12, "ct")
    hline(img, 280, 52, 16, "g3")
    rect(img, 285, 64, 6, 26, "a4")
    # Free-standing Floor Junction Box (198,100,26,18), baseline 118
    rect(img, 198, 100, 26, 18, "mt")
    border(img, 198, 100, 26, 18, "mh")
    rect(img, 204, 105, 14, 5, "a3")
    layer_rect(layers, 198, 100, 26, 12, LAYER_BEHIND)
    layer_rect(layers, 198, 112, 26, 6, LAYER_NOGO)
    return img, layers


def draw_character_sheet(
    head_c: str,
    hair_c: str,
    jacket_c: str,
    trim_c: str,
    pants_c: str,
    boot_c: str,
) -> list[list[str]]:
    """Builds an 8-frame 24x20 sprite sheet: idle(0,1), walkR(2,3), up(4,5), talk(6), talkR(7)."""
    fw, fh, nframes = 24, 20, 8
    sheet = new_canvas("..", width=fw * nframes, height=fh)

    def draw_front(fi: int, bob: int, mouth_open: bool, gesture: bool) -> None:
        ox = fi * fw
        y = bob
        rect(sheet, ox + 8, 1 + y, 8, 2, hair_c)
        rect(sheet, ox + 7, 2 + y, 10, 4, head_c)
        rect(sheet, ox + 9, 3 + y, 2, 1, "w0")
        rect(sheet, ox + 13, 3 + y, 2, 1, "w0")
        if mouth_open:
            rect(sheet, ox + 11, 5 + y, 2, 1, "bg")
        rect(sheet, ox + 7, 6 + y, 10, 6, jacket_c)
        rect(sheet, ox + 10, 7 + y, 4, 3, trim_c)
        if gesture:
            rect(sheet, ox + 4, 6 + y, 3, 4, jacket_c)
            rect(sheet, ox + 4, 5 + y, 2, 1, head_c)
        else:
            rect(sheet, ox + 5, 7 + y, 2, 4, jacket_c)
        rect(sheet, ox + 17, 7 + y, 2, 4, jacket_c)
        rect(sheet, ox + 8, 12 + y, 3, 5, pants_c)
        rect(sheet, ox + 13, 12 + y, 3, 5, pants_c)
        rect(sheet, ox + 7, 17, 4, 2, boot_c)
        rect(sheet, ox + 13, 17, 4, 2, boot_c)

    def draw_side(fi: int, step: int, mouth_open: bool) -> None:
        ox = fi * fw
        rect(sheet, ox + 8, 1, 7, 2, hair_c)
        rect(sheet, ox + 8, 2, 8, 4, head_c)
        rect(sheet, ox + 13, 3, 2, 1, "w0")
        if mouth_open:
            rect(sheet, ox + 14, 5, 2, 1, "bg")
        rect(sheet, ox + 8, 6, 8, 6, jacket_c)
        rect(sheet, ox + 12, 7, 3, 3, trim_c)
        arm_x = 11 if step == 0 else 9
        rect(sheet, ox + arm_x, 7, 3, 4, jacket_c)
        if step == 0:
            rect(sheet, ox + 8, 12, 3, 5, pants_c)
            rect(sheet, ox + 13, 12, 3, 5, pants_c)
            rect(sheet, ox + 8, 17, 4, 2, boot_c)
            rect(sheet, ox + 13, 17, 4, 2, boot_c)
        else:
            rect(sheet, ox + 10, 12, 4, 5, pants_c)
            rect(sheet, ox + 10, 17, 5, 2, boot_c)

    def draw_back(fi: int, step: int) -> None:
        ox = fi * fw
        rect(sheet, ox + 7, 1, 10, 5, hair_c)
        rect(sheet, ox + 7, 6, 10, 6, jacket_c)
        rect(sheet, ox + 9, 7, 6, 3, "w2")
        rect(sheet, ox + 5, 7, 2, 4, jacket_c)
        rect(sheet, ox + 17, 7, 2, 4, jacket_c)
        rect(sheet, ox + 8, 12 + step, 3, 5 - step, pants_c)
        rect(sheet, ox + 13, 12 + (1 - step), 3, 4 + step, pants_c)
        rect(sheet, ox + 8, 17, 3, 2, boot_c)
        rect(sheet, ox + 13, 17, 3, 2, boot_c)

    draw_front(0, 0, False, False)
    draw_front(1, 1, False, False)
    draw_side(2, 0, False)
    draw_side(3, 1, False)
    draw_back(4, 0)
    draw_back(5, 1)
    draw_front(6, 0, True, True)
    draw_side(7, 1, True)
    return sheet


def draw_spine_screen() -> list[list[str]]:
    """Draw the full-screen phosphor CRT SPINE-47 telemetry terminal."""
    img = new_canvas("w0")
    # Outer bezel & phosphor CRT frame
    border(img, 4, 4, WIDTH - 8, HEIGHT - 8, "mh")
    rect(img, 8, 8, WIDTH - 16, HEIGHT - 16, "ct")
    border(img, 8, 8, WIDTH - 16, HEIGHT - 16, "g2")
    # Subtle CRT scanlines
    for sy in range(12, HEIGHT - 10, 4):
        hline(img, 10, sy, WIDTH - 20, "bg")
    # Top telemetry bar
    rect(img, 12, 12, WIDTH - 24, 14, "g1")
    border(img, 12, 12, WIDTH - 24, 14, "g3")
    rect(img, 18, 16, 6, 6, "g4")
    for idx in range(6):
        rect(img, 240 + idx * 10, 16, 6, 6, "a3" if idx == 4 else "g3")
    # Top-left widget: BusGauge (area 22 36 128 50)
    rect(img, 22, 36, 128, 50, "bg")
    border(img, 22, 36, 128, 50, "g3")
    rect(img, 26, 40, 120, 8, "g1")
    for bx in range(32, 138, 12):
        bar_h = 16 + ((bx * 7) % 14)
        rect(img, bx, 78 - bar_h, 7, bar_h, "g3" if bx < 110 else "a3")
    # Top-right widget: OverrideLatch (area 170 36 128 50)
    rect(img, 170, 36, 128, 50, "bg")
    border(img, 170, 36, 128, 50, "a3")
    rect(img, 174, 40, 120, 8, "a1")
    rect(img, 186, 54, 96, 22, "w1")
    border(img, 186, 54, 96, 22, "a4")
    rect(img, 198, 60, 72, 10, "a3")
    # Bottom-left widget: ArchiveSlot (area 22 96 128 48)
    rect(img, 22, 96, 128, 48, "bg")
    border(img, 22, 96, 128, 48, "s3")
    rect(img, 26, 100, 120, 8, "s1")
    circle(img, 58, 124, 11, "w2")
    circle(img, 58, 124, 5, "s4")
    circle(img, 114, 124, 11, "w2")
    circle(img, 114, 124, 5, "s4")
    hline(img, 58, 114, 56, "r3")
    # Bottom-right widget: ScreenExit (area 170 96 128 48)
    rect(img, 170, 96, 128, 48, "bg")
    border(img, 170, 96, 128, 48, "r3")
    rect(img, 174, 100, 120, 8, "r1")
    rect(img, 194, 114, 80, 20, "r2")
    border(img, 194, 114, 80, 20, "wh")
    hline(img, 206, 124, 56, "wh")
    # Bottom schematic status ribbon (below clickable widgets, inside bezel)
    rect(img, 18, 152, WIDTH - 36, 12, "w1")
    border(img, 18, 152, WIDTH - 36, 12, "g2")
    for px in range(26, 286, 18):
        rect(img, px, 156, 8, 4, "g4" if px % 36 == 26 else "s3")
    return img


def draw_human_portrait(hood: str, trim: str, face: str, glasses: str, lens: str, badge: str) -> list[list[str]]:
    """Draw a 48x24 two-frame (24x24) animated close-up human portrait sheet."""
    sheet = new_canvas("bg", 48, 24)
    for fi in range(2):
        ox = fi * 24
        border(sheet, ox, 0, 24, 24, "w2")
        rect(sheet, ox + 1, 1, 22, 22, "w0")
        rect(sheet, ox + 3, 18, 18, 5, hood)
        hline(sheet, ox + 5, 18, 14, trim)
        rect(sheet, ox + 17, 20, 3, 2, badge)
        rect(sheet, ox + 5, 3, 14, 15, hood)
        rect(sheet, ox + 6, 4, 12, 4, trim)
        rect(sheet, ox + 7, 8, 10, 9, face)
        rect(sheet, ox + 7, 9, 4, 3, glasses)
        rect(sheet, ox + 13, 9, 4, 3, glasses)
        rect(sheet, ox + 8, 10, 2, 1, lens)
        rect(sheet, ox + 14, 10, 2, 1, lens)
        hline(sheet, ox + 11, 10, 2, glasses)
        if fi == 0:
            hline(sheet, ox + 10, 14, 4, "bg")
        else:
            rect(sheet, ox + 10, 14, 4, 2, "bg")
            hline(sheet, ox + 11, 15, 2, badge)
    return sheet


def draw_terminal_portrait(bezel: str, bg_c: str, wave_a: str, wave_b: str, led_c: str) -> list[list[str]]:
    """Draw a 48x24 two-frame (24x24) animated CRT portrait sheet."""
    sheet = new_canvas("bg", 48, 24)
    for fi in range(2):
        ox = fi * 24
        border(sheet, ox, 0, 24, 24, "mh")
        rect(sheet, ox + 2, 2, 20, 20, bezel)
        rect(sheet, ox + 4, 4, 16, 13, bg_c)
        border(sheet, ox + 4, 4, 16, 13, wave_a)
        for wx in range(6, 18, 2):
            phase = ((wx // 2) + fi * 2) % 4
            wy = 8 + (0 if phase in (0, 3) else 3)
            rect(sheet, ox + wx, wy, 2, 2, wave_b if fi else wave_a)
        rect(sheet, ox + 5, 19, 4, 2, led_c if fi else wave_a)
        rect(sheet, ox + 15, 19, 4, 2, wave_b)
    return sheet


def main() -> None:
    validate_palette()
    art_dir = Path(__file__).resolve().parent / "art"
    scenes = {
        ("obs_deck.png", "obs_deck_layers.png"): draw_obs_deck(),
        ("relay_hall.png", "relay_hall_layers.png"): draw_relay_hall(),
        ("radio_booth.png", "radio_booth_layers.png"): draw_radio_booth(),
        ("gen_room.png", "gen_room_layers.png"): draw_gen_room(),
        ("battery_bay.png", "battery_bay_layers.png"): draw_battery_bay(),
    }
    for (name, layer_name), (pixels, layer_rgba) in scenes.items():
        write_png(art_dir / name, pixels)
        write_rgba_png(art_dir / layer_name, layer_rgba)
        w = len(pixels[0])
        print(f"wrote art/{name} and art/{layer_name} ({w}x{HEIGHT})")

    spine_screen = draw_spine_screen()
    write_png(art_dir / "spine_screen.png", spine_screen)
    print(f"wrote art/spine_screen.png ({WIDTH}x{HEIGHT})")

    sheets = {
        "operator_sheet.png": draw_character_sheet("wh", "w1", "s2", "a3", "w0", "mt"),
        "maren_sheet.png": draw_character_sheet("wh", "a3", "wl", "a4", "w0", "a1"),
        "toby_sheet.png": draw_character_sheet("wh", "wd", "w3", "g3", "bg", "mh"),
        "portrait_operator.png": draw_human_portrait("w1", "sn", "wh", "mh", "s4", "g3"),
        "portrait_maren.png": draw_human_portrait("a3", "wl", "wh", "mh", "s3", "a4"),
        "portrait_toby.png": draw_human_portrait("wd", "w3", "wh", "s4", "g4", "g3"),
        "portrait_spine.png": draw_terminal_portrait("w1", "ct", "g3", "g4", "a3"),
        "portrait_dispatch.png": draw_terminal_portrait("w0", "r1", "r3", "a4", "r4"),
    }
    for name, pixels in sheets.items():
        write_png(art_dir / name, pixels)
        print(f"wrote art/{name} ({len(pixels[0])}x{len(pixels)})")


if __name__ == "__main__":
    main()
