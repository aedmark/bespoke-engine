#!/usr/bin/env python3
"""Generate the four 320x180 RGBA PNG room backdrops for Signal 47."""

from pathlib import Path
import struct
import zlib

WIDTH = 320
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
}


def validate_palette() -> None:
    opaque = [rgba[:3] for code, rgba in PALETTE.items() if code != ".."]
    if len(opaque) != len(set(opaque)):
        raise ValueError("Duplicate RGB colour in palette")


def new_canvas(fill: str = "bg") -> list[list[str]]:
    return [[fill] * WIDTH for _ in range(HEIGHT)]


def rect(img: list[list[str]], x: int, y: int, w: int, h: int, code: str) -> None:
    x0 = max(0, x)
    y0 = max(0, y)
    x1 = min(WIDTH, x + w)
    y1 = min(HEIGHT, y + h)
    for py in range(y0, y1):
        row = img[py]
        for px in range(x0, x1):
            row[px] = code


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
    r2 = r * r
    for py in range(max(0, cy - r), min(HEIGHT, cy + r + 1)):
        dy = py - cy
        row = img[py]
        for px in range(max(0, cx - r), min(WIDTH, cx + r + 1)):
            dx = px - cx
            if dx * dx + dy * dy <= r2:
                row[px] = code


def write_png(path: Path, img: list[list[str]]) -> None:
    raw = bytearray()
    for row in img:
        raw.append(0)
        for code in row:
            raw.extend(PALETTE[code])

    def chunk(tag: bytes, payload: bytes) -> bytes:
        crc = zlib.crc32(tag + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", WIDTH, HEIGHT, 8, 6, 0, 0, 0)
    data = zlib.compress(bytes(raw), 9)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", data) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def draw_floor_and_trim(img: list[list[str]]) -> None:
    rect(img, 0, 0, WIDTH, 114, "w0")
    # Corrugated steel wall ribs
    for x in range(8, WIDTH, 16):
        vline(img, x, 10, 102, "w1")
    hline(img, 0, 10, WIDTH, "w2")
    hline(img, 0, 113, WIDTH, "w3")
    # Raised rubber station deck floor (walkable strip around y=116..156)
    rect(img, 0, 114, WIDTH, 66, "fl")
    for y in range(118, 178, 8):
        hline(img, 0, y, WIDTH, "f2")
    for x in range(0, WIDTH, 32):
        vline(img, x, 114, 66, "f2")


def draw_obs_deck() -> list[list[str]]:
    img = new_canvas("bg")
    draw_floor_and_trim(img)
    # Panoramic alpine glass window with aurora & drifting snow
    rect(img, 24, 18, 196, 72, "bg")
    border(img, 23, 17, 198, 74, "w3")
    # Alpine ridge silhouettes
    for x in range(24, 220):
        ridge_h = 18 + ((x * 7) % 13) + (12 if 65 < x < 145 else 0)
        rect(img, x, 90 - ridge_h, 1, ridge_h, "w1")
        if ridge_h > 22:
            hline(img, x, 90 - ridge_h, 1, "sn")
    # Geomagnetic aurora ribbon (cycle s1..s5)
    for i, x in enumerate(range(28, 212, 4)):
        band = ["s1", "s2", "s3", "s4", "s5"][(i) % 5]
        y0 = 24 + ((i * 3) % 10)
        rect(img, x, y0, 3, 10, band)
    # Blowing snow streaks across panes
    for i in range(12):
        sx = 30 + (i * 15) % 176
        sy = 38 + (i * 11) % 36
        rect(img, sx, sy, 6, 1, f"s{(i % 4) + 2}")
    for div_x in (88, 154):
        rect(img, div_x, 18, 3, 72, "w2")
    # Weather console with phosphor-green barometer scope under window
    rect(img, 38, 92, 56, 22, "w1")
    border(img, 38, 92, 56, 22, "mh")
    rect(img, 44, 96, 22, 12, "ct")
    border(img, 43, 95, 24, 14, "mt")
    for i in range(18):
        code = f"g{(i % 4) + 2}"
        py = 102 + (-2 if (i // 3) % 2 == 0 else 2)
        rect(img, 46 + i, py, 1, 2, code)
    # Metal fuse locker & SpareFuse highlight (right of window)
    rect(img, 148, 88, 30, 26, "mt")
    border(img, 148, 88, 30, 26, "mh")
    rect(img, 155, 96, 12, 6, "a3")
    rect(img, 157, 98, 8, 2, "a4")
    # Heavy steel East bulkhead door -> Relay Hall
    rect(img, 246, 28, 48, 86, "w2")
    border(img, 246, 28, 48, 86, "mh")
    rect(img, 256, 40, 28, 22, "bg")
    border(img, 256, 40, 28, 22, "w3")
    rect(img, 284, 72, 6, 6, "a4")
    # Outside frost vent
    rect(img, 254, 92, 32, 16, "w1")
    return img


def draw_relay_hall() -> list[list[str]]:
    img = new_canvas("bg")
    draw_floor_and_trim(img)
    # West door <- ObsDeck
    rect(img, 10, 32, 30, 82, "w2")
    border(img, 10, 32, 30, 82, "mh")
    rect(img, 16, 42, 18, 18, "s2")
    # North door -> RadioBooth (centre-left)
    rect(img, 62, 26, 38, 88, "w2")
    border(img, 62, 26, 38, 88, "mh")
    rect(img, 70, 38, 22, 18, "ct")
    rect(img, 74, 45, 14, 3, "g3")
    # Twin SPINE-47 tape drive & relay racks
    for idx, rx in enumerate((118, 174)):
        rect(img, rx, 20, 44, 94, "w1")
        border(img, rx, 20, 44, 94, "mh")
        # Dual spinning magnetic tape reels
        for rcx in (rx + 12, rx + 31):
            circle(img, rcx, 38, 8, "bg")
            circle(img, rcx, 38, 6, "mt")
            circle(img, rcx, 38, 2, "mh")
            rect(img, rcx + (2 if idx == 0 else -3), 34, 2, 2, f"r{((idx + 1) % 4) + 1}")
        # Terminal CRT window
        rect(img, rx + 7, 56, 30, 18, "ct")
        border(img, rx + 6, 55, 32, 20, "w3")
        for line in range(3):
            code = f"g{((line + idx) % 4) + 2}"
            hline(img, rx + 9, 60 + line * 4, 22 - line * 4, code)
        # Blinking rack LED strip (cycles r1..r4 and a1..a4)
        for led in range(5):
            lcode = f"r{(led % 4) + 1}" if led % 2 == 0 else f"a{(led % 4) + 1}"
            rect(img, rx + 8 + led * 6, 82, 3, 3, lcode)
        rect(img, rx + 6, 92, 32, 14, "w2")
    # Operator desk & Logbook (right-centre)
    rect(img, 228, 76, 48, 38, "wd")
    border(img, 228, 76, 48, 38, "wl")
    rect(img, 236, 72, 18, 5, "wh")
    hline(img, 238, 74, 12, "r2")
    # South stairwell -> Generator Room
    rect(img, 282, 34, 30, 80, "w1")
    border(img, 282, 34, 30, 80, "mh")
    for s in range(5):
        rect(img, 285, 86 + s * 5, 24, 3, "a2")
    return img


def draw_radio_booth() -> list[list[str]]:
    img = new_canvas("bg")
    draw_floor_and_trim(img)
    # Acoustic foam panels along back wall
    for ax in range(20, 290, 26):
        rect(img, ax, 20, 22, 54, "w1")
        border(img, ax, 20, 22, 54, "w2")
    # Main shortwave transceiver desk & glowing dial array
    rect(img, 62, 66, 186, 48, "w1")
    border(img, 62, 66, 186, 48, "mh")
    # Oscilloscope screen (cycle g1..g5)
    rect(img, 74, 74, 52, 28, "ct")
    border(img, 73, 73, 54, 30, "w3")
    for x in range(44):
        wave = (x // 4) % 4
        dy = [-4, -1, 4, 1][wave]
        rect(img, 78 + x, 87 + dy, 1, 2, f"g{(x % 5) + 1}")
    # Analogue frequency dial & S-meter (cycle a1..a5)
    rect(img, 138, 74, 62, 18, "bg")
    border(img, 138, 74, 62, 18, "mh")
    for t in range(139, 198, 4):
        vline(img, t, 85, 4, "w3")
    rect(img, 166, 76, 3, 14, "r3")
    for b in range(5):
        rect(img, 142 + b * 10, 96, 7, 6, f"a{(b % 4) + 2}")
    # Signal 47 status stack & headphones
    rect(img, 210, 72, 28, 36, "mt")
    rect(img, 215, 78, 18, 8, "g3")
    rect(img, 215, 91, 18, 6, "r2")
    # Mast cable conduit rising to ceiling
    rect(img, 152, 10, 8, 56, "mh")
    # South door <- Relay Hall
    rect(img, 16, 32, 34, 82, "w2")
    border(img, 16, 32, 34, 82, "mh")
    rect(img, 22, 42, 22, 14, "a3")
    return img


def draw_gen_room() -> list[list[str]]:
    img = new_canvas("bg")
    draw_floor_and_trim(img)
    # Exposed copper conduit pipes along ceiling
    for py in (14, 22):
        hline(img, 0, py, WIDTH, "wl")
        hline(img, 0, py + 1, WIDTH, "a2")
    # North stairwell <- Relay Hall
    rect(img, 16, 28, 34, 86, "w2")
    border(img, 16, 28, 34, 86, "mh")
    rect(img, 22, 38, 22, 14, "g2")
    # Diesel Generator block (centre) with amber furnace slits
    rect(img, 84, 52, 114, 62, "mt")
    border(img, 84, 52, 114, 62, "mh")
    for vent in range(96, 178, 12):
        rect(img, vent, 64, 6, 22, "a1")
        rect(img, vent + 1, 66, 4, 18, f"a{((vent // 12) % 4) + 2}")
    # Flywheel housing
    circle(img, 186, 86, 16, "w2")
    circle(img, 186, 86, 10, "w3")
    # Main Breaker Panel on east wall (amber/red cycling status)
    rect(img, 228, 42, 56, 62, "w1")
    border(img, 228, 42, 56, 62, "mh")
    for row_i in range(3):
        rect(img, 238, 52 + row_i * 14, 34, 8, "bg")
        rect(img, 240, 54 + row_i * 14, 8, 4, f"a{(row_i % 4) + 2}")
        rect(img, 260, 54 + row_i * 14, 8, 4, "r3" if row_i == 1 else "g3")
    # Heavy bulkhead door east -> Battery Bay
    rect(img, 288, 32, 26, 82, "w2")
    border(img, 288, 32, 26, 82, "mh")
    rect(img, 293, 42, 16, 12, "r3")
    return img


def draw_battery_bay() -> list[list[str]]:
    img = new_canvas("bg")
    draw_floor_and_trim(img)
    # Insulated bus conduit overhead
    for py in (14, 22):
        hline(img, 0, py, WIDTH, "mt")
        hline(img, 0, py + 1, WIDTH, "s3")
    # West bulkhead door <- Generator Room
    rect(img, 16, 30, 32, 84, "w2")
    border(img, 16, 30, 32, 84, "mh")
    rect(img, 22, 42, 20, 14, "a3")
    # Cryogenic Coolant Valve & frost pipework (64,58,28,54)
    rect(img, 74, 24, 8, 90, "s2")
    rect(img, 64, 58, 28, 54, "w1")
    border(img, 64, 58, 28, 54, "s4")
    circle(img, 78, 76, 8, "s3")
    rect(img, 72, 92, 12, 8, "g3")
    # Three Battery Cell Racks A, B, C (ThermalBus at 106,46,120,66)
    for idx, rx in enumerate((106, 148, 190)):
        rect(img, rx, 46, 36, 66, "w1")
        border(img, rx, 46, 36, 66, "mh")
        # Cycling thermal bar & hazard LEDs
        rect(img, rx + 6, 54, 24, 14, "bg")
        for cell_i in range(4):
            rect(img, rx + 8 + cell_i * 5, 57, 3, 8, f"r{((cell_i + idx) % 4) + 1}")
        for vent_y in (74, 84, 94):
            hline(img, rx + 6, vent_y, 24, f"a{((idx + vent_y) % 4) + 1}")
            hline(img, rx + 6, vent_y + 2, 24, "mt")
    # Relay Reset Switch box (236,56,24,36)
    rect(img, 236, 56, 24, 36, "w2")
    border(img, 236, 56, 24, 36, "mh")
    rect(img, 243, 64, 10, 10, "s3")
    rect(img, 243, 78, 10, 6, "r3")
    # Main Shunt Lever console on east wall (272,44,32,68)
    rect(img, 272, 44, 32, 68, "mt")
    border(img, 272, 44, 32, 68, "mh")
    rect(img, 278, 52, 20, 12, "ct")
    hline(img, 280, 58, 16, "g3")
    rect(img, 285, 70, 6, 26, "a4")
    return img


def main() -> None:
    validate_palette()
    art_dir = Path(__file__).resolve().parent / "art"
    scenes = {
        "obs_deck.png": draw_obs_deck(),
        "relay_hall.png": draw_relay_hall(),
        "radio_booth.png": draw_radio_booth(),
        "gen_room.png": draw_gen_room(),
        "battery_bay.png": draw_battery_bay(),
    }
    for name, pixels in scenes.items():
        out = art_dir / name
        write_png(out, pixels)
        print(f"wrote {out.relative_to(Path(__file__).resolve().parent)} ({WIDTH}x{HEIGHT})")


if __name__ == "__main__":
    main()
