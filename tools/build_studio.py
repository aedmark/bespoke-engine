#!/usr/bin/env python3
"""Build site/studio.html, BeSpoke Studio (P47-01, D-192), from studio/.

    zig build studio && python3 tools/build_studio.py           # write the page
    python3 tools/build_studio.py --check                       # fail if the page is stale

The page is one file: studio/page.html with the engine's 5x7 font table (read out of the
Studio's wasm module by studio/font_table.js, so src/display/font.zig stays its one source),
the version from build.zig.zon, the Studio and play wasm modules as base64 (D-195), `bespoke init`'s two page shells and the
license for page export (D-207), and the eight scripts, inlined at their markers. Nothing else in the repository is read or changed.
"""

import argparse
import base64
import gzip
import json
import re
import subprocess
import sys
from pathlib import Path

# Beside this file, whether it runs as a script, a package module, or a test's import.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import page_script  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
STUDIO = ROOT / "studio"
STUDIO_PATH = ROOT / "site" / "studio.html"
WASM_ARTIFACT = ROOT / "zig-out" / "bin" / "bespoke-studio.wasm"
PLAY_ARTIFACT = ROOT / "zig-out" / "bin" / "bespoke-play.wasm"
# The page shells `bespoke init` writes, and the license the packer adds (P47-07, D-207): one
# source each, so a Studio export matches a page built from a project.
SHELLS = {"stage": ROOT / "src" / "scaffold" / "index.html.tmpl", "text": ROOT / "src" / "scaffold" / "text_index.html.tmpl"}
LICENSE = ROOT / "LICENSE"
# The starter scripts `bespoke init` writes, for New project (P47-16, D-211): one source each.
STARTERS = {"stage": ROOT / "src" / "scaffold" / "main.bespoke.tmpl", "text": ROOT / "src" / "scaffold" / "text_main.bespoke.tmpl"}
# The built page's loader, which the packer replaces (tools/pack_game_page.py), before
# `{{name}}` is filled.
SHELL_LOADER = page_script.loader("{{name}}.wasm")
MARKERS = ("<!--@FONT-->", "<!--@BUILD-->", "<!--@WINDOWS-->", "<!--@PLAY-->", "<!--@PAINT-->", "<!--@ROOM-->", "<!--@CAST-->", "<!--@DILEMMA-->", "<!--@TALK-->", "<!--@TRACKER-->", "<!--@APP-->")
BUILD_PREFIX = "<script>\nconst STUDIO_BUILD = "
BUILD_SUFFIX = ";\n</script>"
COMPRESSED_BUILD_FIELDS = ("wasm", "play", "examples")


def load_build_examples():
    import importlib.util
    spec = importlib.util.spec_from_file_location("build_examples", ROOT / "tools" / "build_examples.py")
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


def version() -> str:
    text = (ROOT / "build.zig.zon").read_text(encoding="utf-8")
    match = re.search(r'\.version\s*=\s*"([^"]+)"', text)
    if not match:
        raise SystemExit("build.zig.zon has no .version")
    return match.group(1)


def script(body: str) -> str:
    # An inlined script ends at the first "</script"; the sources never need one, so refuse
    # rather than escape, which would change what the browser runs.
    if "</script" in body.lower():
        raise SystemExit("an inlined Studio script contains </script")
    return f"<script>\n{body.rstrip()}\n</script>"


def render(wasm: bytes, play: bytes, font: dict) -> str:
    page = (STUDIO / "page.html").read_text(encoding="utf-8")
    for marker in MARKERS:
        if page.count(marker) != 1:
            raise SystemExit(f"studio/page.html must contain {marker} exactly once")
    shells = {}
    for kind, path in SHELLS.items():
        text = page_script.build(path.read_text(encoding="utf-8"))
        if text.count(SHELL_LOADER) != 1:
            raise SystemExit(f"{path.relative_to(ROOT)} must hold the generated loader exactly once: {SHELL_LOADER}")
        if text.count("</body>") != 1:
            raise SystemExit(f"{path.relative_to(ROOT)} must hold one closing body tag")
        shells[kind] = text
    starters = {}
    for kind, path in STARTERS.items():
        text = path.read_text(encoding="utf-8")
        # The Studio fills `{{name}}` and `{{title}}` only; any other would reach the author as text.
        if re.sub(r"\{\{(name|title)\}\}", "", text).count("{{"):
            raise SystemExit(f"{path.relative_to(ROOT)} holds a placeholder other than {{{{name}}}} and {{{{title}}}}")
        starters[kind] = text
    build = {
        "version": version(),
        # Both modules gzip-compressed in base64 (D-224); the page inflates them on first use.
        "wasm": base64.b64encode(gzip.compress(wasm, compresslevel=9, mtime=0)).decode("ascii"),
        "play": base64.b64encode(gzip.compress(play, compresslevel=9, mtime=0)).decode("ascii"),
        "shells": shells,
        "shellLoader": SHELL_LOADER,
        "license": LICENSE.read_text(encoding="utf-8"),
        "starters": starters,
        # The demo games for Open example (P50-03, D-213), gzip-compressed JSON in base64.
        "examples": load_build_examples().bundle(),
    }
    parts = {
        "<!--@FONT-->": script("const STUDIO_FONT = " + json.dumps(font, separators=(",", ":"), sort_keys=True) + ";"),
        # The shells hold their own scripts; "<\\/" keeps their closing tags out of this one.
        "<!--@BUILD-->": script("const STUDIO_BUILD = " + json.dumps(build, separators=(",", ":")).replace("</", "<\\/") + ";"),
        "<!--@WINDOWS-->": script((STUDIO / "windows.js").read_text(encoding="utf-8")),
        "<!--@PLAY-->": script((STUDIO / "play.js").read_text(encoding="utf-8")),
        "<!--@PAINT-->": script((STUDIO / "paint.js").read_text(encoding="utf-8")),
        "<!--@ROOM-->": script((STUDIO / "room.js").read_text(encoding="utf-8")),
        "<!--@CAST-->": script((STUDIO / "cast.js").read_text(encoding="utf-8")),
        "<!--@DILEMMA-->": script((STUDIO / "dilemma.js").read_text(encoding="utf-8")),
        "<!--@TALK-->": script((STUDIO / "talk.js").read_text(encoding="utf-8")),
        "<!--@TRACKER-->": script((STUDIO / "tracker.js").read_text(encoding="utf-8")),
        "<!--@APP-->": script((STUDIO / "studio.js").read_text(encoding="utf-8")),
    }
    for marker, body in parts.items():
        page = page.replace(marker, body)
    return page


def font_table(wasm_path: Path) -> dict:
    out = subprocess.run(["node", str(STUDIO / "font_table.js"), str(wasm_path)], check=True, capture_output=True, text=True)
    return json.loads(out.stdout)


def build_page(wasm_path: Path = WASM_ARTIFACT, play_path: Path = PLAY_ARTIFACT) -> str:
    """The Studio page a fresh build writes; `tools/deploy_site.py` checks the export against it."""
    try:
        wasm = wasm_path.read_bytes()
    except OSError as exc:
        raise SystemExit(f"Studio module not found at {wasm_path}; run `zig build studio` first") from exc
    try:
        play = play_path.read_bytes()
    except OSError as exc:
        raise SystemExit(f"play module not found at {play_path}; run `zig build studio` first") from exc
    return render(wasm, play, font_table(wasm_path))


def _gunzip_b64(value: object) -> bytes:
    if not isinstance(value, str):
        raise ValueError("compressed field is not a base64 string")
    return gzip.decompress(base64.b64decode(value, validate=True))


def _split_build(page: str) -> tuple[str, str, dict]:
    start = page.find(BUILD_PREFIX)
    if start < 0 or page.count(BUILD_PREFIX) != 1:
        raise ValueError("missing unique STUDIO_BUILD block")
    json_start = start + len(BUILD_PREFIX)
    end = page.find(BUILD_SUFFIX, json_start)
    if end < 0:
        raise ValueError("missing STUDIO_BUILD closing tag")
    return page[:json_start], page[end:], json.loads(page[json_start:end])


def pages_match(current: str, expected: str) -> bool:
    """True when `current` matches `expected` modulo zlib deflate differences in gzipped blobs."""
    if current == expected:
        return True
    try:
        cur_head, cur_tail, cur_build = _split_build(current)
        exp_head, exp_tail, exp_build = _split_build(expected)
    except (ValueError, json.JSONDecodeError):
        return False
    if cur_head != exp_head or cur_tail != exp_tail:
        return False
    if not isinstance(cur_build, dict) or not isinstance(exp_build, dict):
        return False
    if cur_build.keys() != exp_build.keys():
        return False
    for key, exp_val in exp_build.items():
        if key in COMPRESSED_BUILD_FIELDS:
            try:
                if _gunzip_b64(cur_build[key]) != _gunzip_b64(exp_val):
                    return False
            except (ValueError, OSError):
                return False
        elif cur_build[key] != exp_val:
            return False
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="fail when site/studio.html differs from a fresh build")
    parser.add_argument("--wasm", type=Path, default=WASM_ARTIFACT, help="bespoke-studio.wasm to embed")
    parser.add_argument("--play", type=Path, default=PLAY_ARTIFACT, help="bespoke-play.wasm to embed (P47-06, D-195)")
    args = parser.parse_args()
    page = build_page(args.wasm, args.play)
    if args.check:
        current = STUDIO_PATH.read_text(encoding="utf-8") if STUDIO_PATH.exists() else None
        if current is None or not pages_match(current, page):
            print(f"{STUDIO_PATH.relative_to(ROOT)} is stale; run `zig build studio && python3 tools/build_studio.py`", file=sys.stderr)
            return 1
        print(f"{STUDIO_PATH.relative_to(ROOT)} is current ({len(page.encode('utf-8'))} bytes)")
        return 0
    STUDIO_PATH.write_text(page, encoding="utf-8")
    print(f"wrote {STUDIO_PATH.relative_to(ROOT)} ({len(page.encode('utf-8'))} bytes, wasm {args.wasm.stat().st_size} + {args.play.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
