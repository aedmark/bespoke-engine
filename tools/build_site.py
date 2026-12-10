#!/usr/bin/env python3
"""Generate the showcase gallery and the standalone proof pages.

    zig build wasm-proofs studio harbour
    python3 tools/build_site.py
    python3 tools/build_site.py --check

The homepage links to standalone games, proofs, and the Music Showcase. Proof pages carry
bespoke-proofs.wasm. Concert pages pair bespoke-play.wasm with packages compiled from the
Studio example scripts.
"""
from __future__ import annotations

import argparse
import base64
import gzip
import html as html_lib
import json
import re
import subprocess
import sys
import tempfile
import textwrap
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HTML_PATH = ROOT / "site" / "index.html"
HARBOUR_PATH = ROOT / "site" / "harbour.html"
HARBOUR_ARTIFACT = ROOT / "zig-out" / "harbour" / "index.html"
LANTERN_WATCH_PATH = ROOT / "site" / "lantern-watch.html"
LANTERN_WATCH_ARTIFACT = ROOT / "zig-out" / "lantern-watch" / "index.html"
SUNKEN_VAULT_PATH = ROOT / "site" / "sunken-vault.html"
SUNKEN_VAULT_ARTIFACT = ROOT / "zig-out" / "sunken-vault" / "index.html"
SIGNAL_47_PATH = ROOT / "site" / "signal-47.html"
SIGNAL_47_ARTIFACT = ROOT / "zig-out" / "signal-47" / "index.html"
PAPER_KINGDOM_PATH = ROOT / "site" / "paper-kingdom.html"
PAPER_KINGDOM_ARTIFACT = ROOT / "zig-out" / "paper-kingdom" / "index.html"
MUSIC_HUB_PATH = ROOT / "site" / "music.html"
MUSIC_ROUTES = {
    "fm_concert": "fm-concert.html",
    "sid_concert": "sid-concert.html",
    "custom_synth": "custom-synth.html",
}
# What each built game page is made from. A build older than any of these is stale: the check
# would otherwise compare the committed page with an old build and pass, as it did for the
# 1.2.0 release commit, which CI (building fresh) then failed.
ENGINE_INPUTS = (ROOT / "src", ROOT / "build.zig", ROOT / "build.zig.zon", ROOT / "LICENSE")
HARBOUR_INPUTS = ENGINE_INPUTS + (ROOT / "scenarios" / "harbour",)
LANTERN_WATCH_SOURCE = ROOT / "scenarios" / "lantern_watch"
LANTERN_WATCH_INPUTS = ENGINE_INPUTS + tuple(
    LANTERN_WATCH_SOURCE / name for name in ("main.bespoke", "web.zig", "intro.html", "text_ui.html", "text_ui.js")
) + (
    ROOT / "tools" / "build_lantern_watch.py",
    ROOT / "tools" / "pack_game_page.py",
)
LANTERN_WATCH_BUILD = "python3 tools/build_lantern_watch.py --force zig-out/lantern-watch/index.html"
SUNKEN_VAULT_INPUTS = ENGINE_INPUTS + (
    ROOT / "scenarios" / "sunken_vault",
    ROOT / "tools" / "build_sunken_vault.py",
    ROOT / "tools" / "pack_game_page.py",
)
SIGNAL_47_INPUTS = ENGINE_INPUTS + (
    ROOT / "scenarios" / "signal_47",
    ROOT / "tools" / "build_signal_47.py",
    ROOT / "tools" / "pack_game_page.py",
)
PAPER_KINGDOM_INPUTS = ENGINE_INPUTS + (
    ROOT / "scenarios" / "paper_kingdom",
    ROOT / "tools" / "build_paper_kingdom.py",
    ROOT / "tools" / "pack_game_page.py",
)
# The standalone proof pages (D-086, D-094, D-122): one deck each, a shared wrapper, the same module.
PROOF_PAGE_NAMES = (
    "tavern.html",
    "pips.html",
    "beard.html",
    "village.html",
    "donkey.html",
    "tides.html",
    "grog.html",
    "barbs.html",
    "saltmarket.html",
    "weathercock.html",
    "bell-tower.html",
    "fire-escape.html",
    "observatory.html",
    "valerius.html",
    "lamplighter.html",
    "long-gallery.html",
    "word-foundry.html",
    "cinder-table.html",
    "tide-beacon.html",
)
PROOF_PAGE_PATHS = tuple(ROOT / "site" / name for name in PROOF_PAGE_NAMES)
PROOF_PAGE_JS_PATH = Path(__file__).with_name("proof_page.js")
ENGINE_AUDIO_JS_PATH = Path(__file__).with_name("engine_audio.js")
WASM_ARTIFACT = ROOT / "zig-out" / "bin" / "bespoke-proofs.wasm"
START_MARKER = "<!-- SITE_SIMULATOR_START -->"
END_MARKER = "<!-- SITE_SIMULATOR_END -->"
PLACEHOLDER = "__BESPOKE_PROOFS_WASM_BASE64__"
GALLERY_PATH = Path(__file__).with_name("site_gallery.json")
GALLERY_START = "<!-- SITE_GALLERY_START -->"
GALLERY_END = "<!-- SITE_GALLERY_END -->"
MUSIC_SHELL_LOADER = "WebAssembly.instantiateStreaming(fetch('{{name}}.wasm'), {})"


def load_wasm(path: Path = WASM_ARTIFACT) -> bytes:
    try:
        payload = path.read_bytes()
    except FileNotFoundError as exc:
        raise SystemExit(
            f"proof WebAssembly module not found at {path}; run `zig build wasm-proofs` first"
        ) from exc
    if not payload.startswith(b"\0asm"):
        raise SystemExit(f"{path} is not a WebAssembly module")
    return payload


def render_page(html: str, wrapper: str, payload: bytes, wrapper_path: Path = PROOF_PAGE_JS_PATH) -> str:
    if html.count(START_MARKER) != 1 or html.count(END_MARKER) != 1:
        raise SystemExit("the page needs exactly one simulator start and end marker")
    start = html.index(START_MARKER)
    start = html.rfind("\n", 0, start) + 1
    end = html.index(END_MARKER, start) + len(END_MARKER)
    if PLACEHOLDER not in wrapper:
        raise SystemExit(f"{wrapper_path} is missing {PLACEHOLDER}")
    # D-233 (following D-224): gzip-compress the shared proof Wasm module (level 9, mtime=0 for
    # byte-stable builds) so every standalone proof page stays well under its 2 MiB budget as
    # demos embed their own pixel art (P50-28).
    encoded = base64.b64encode(gzip.compress(payload, compresslevel=9, mtime=0)).decode("ascii")
    script = textwrap.indent(wrapper.replace(PLACEHOLDER, encoded, 1), "    ")
    # The shared AudioWorklet player (P34-05) goes first; the page script uses it.
    audio = textwrap.indent(ENGINE_AUDIO_JS_PATH.read_text(encoding="utf-8"), "    ")
    block = (
        f"  {START_MARKER}\n"
        f"  <!-- Generated by tools/build_site.py from tools/{ENGINE_AUDIO_JS_PATH.name}, tools/{wrapper_path.name}, and "
        "zig-out/bin/bespoke-proofs.wasm. -->\n"
        "  <script>\n"
        f"{audio}"
        "  </script>\n"
        "  <script>\n"
        f"{script}"
        "  </script>\n"
        f"  {END_MARKER}"
    )
    return html[:start] + block + html[end:]


def replace_region(html: str, start_marker: str, end_marker: str, block: str, what: str) -> str:
    if html.count(start_marker) != 1 or html.count(end_marker) != 1:
        raise SystemExit(f"site/index.html needs exactly one {what} start and end marker")
    start = html.rfind("\n", 0, html.index(start_marker)) + 1
    end = html.index(end_marker, start) + len(end_marker)
    return html[:start] + block + html[end:]


def render_gallery_block(entries: list[dict]) -> str:
    cards = []
    for number, entry in enumerate(entries, start=1):
        esc = lambda value: html_lib.escape(value, quote=True)  # noqa: E731
        page = entry["page"]
        if page not in PROOF_PAGE_NAMES:
            raise SystemExit(f"unknown standalone proof page: {page}")
        cards.append(
            f'        <div class="scenario-card gallery-card" id="proof-{esc(entry["id"])}">\n'
            '          <div class="scenario-info">\n'
            f'            <span class="scenario-tag">Proof {number:02d} · {esc(entry["tag"])}</span>\n'
            f'            <h3 class="scenario-heading">{esc(entry["title"])}</h3>\n'
            f'            <p class="scenario-text">{esc(entry["blurb"])}</p>\n'
            '          </div>\n'
            '          <div class="gallery-actions">\n'
            f'            <a class="sim-btn" href="{esc(page)}">Play this proof</a>\n'
            '          </div>\n'
            '        </div>\n'
        )
    return (
        f"      {GALLERY_START}\n"
        "      <!-- Generated by tools/build_site.py from tools/site_gallery.json. -->\n"
        '      <div class="scenario-grid">\n'
        + "".join(cards)
        + "      </div>\n"
        f"      {GALLERY_END}"
    )


def gallery_entries() -> list[dict]:
    return json.loads(GALLERY_PATH.read_text(encoding="utf-8"))["proofs"]


def render_site(html: str) -> str:
    return replace_region(html, GALLERY_START, GALLERY_END, render_gallery_block(gallery_entries()), "gallery")


def newest_input(inputs) -> tuple[float, Path] | None:
    """The most recently changed file among `inputs` (files, or folders walked whole)."""
    newest = None
    for root in inputs:
        files = [root] if root.is_file() else [f for f in root.rglob("*") if f.is_file() and "__pycache__" not in f.parts]
        for f in files:
            stamp = (f.stat().st_mtime, f)
            if newest is None or stamp[0] > newest[0]:
                newest = stamp
    return newest


def require_fresh(artifact: Path, inputs, rebuild: str) -> None:
    """Refuses a built page older than anything it is made from."""
    newest = newest_input(inputs)
    if newest is not None and artifact.exists() and artifact.stat().st_mtime < newest[0]:
        raise SystemExit(f"{shown(artifact)} is older than {shown(newest[1])}; rebuild it with `{rebuild}` first")


def shown(path: Path) -> str:
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


def load_harbour(path: Path = HARBOUR_ARTIFACT) -> str:
    if path == HARBOUR_ARTIFACT:
        require_fresh(path, HARBOUR_INPUTS, "zig build harbour")
    try:
        return path.read_text(encoding="utf-8")
    except FileNotFoundError as exc:
        raise SystemExit(f"Harbour page not found at {path}; run `zig build harbour` first") from exc


def load_lantern_watch() -> str:
    require_fresh(LANTERN_WATCH_ARTIFACT, LANTERN_WATCH_INPUTS, LANTERN_WATCH_BUILD)
    try:
        return LANTERN_WATCH_ARTIFACT.read_text(encoding="utf-8")
    except FileNotFoundError as exc:
        raise SystemExit(f"Lantern Watch page not found at {LANTERN_WATCH_ARTIFACT}; run `{LANTERN_WATCH_BUILD}` first") from exc


def load_sunken_vault(path: Path = SUNKEN_VAULT_ARTIFACT) -> str:
    if path == SUNKEN_VAULT_ARTIFACT:
        require_fresh(path, SUNKEN_VAULT_INPUTS, "python3 tools/build_sunken_vault.py --force zig-out/sunken-vault/index.html")
    try:
        return path.read_text(encoding="utf-8")
    except FileNotFoundError as exc:
        raise SystemExit(
            f"Sunken Vault page not found at {path}; run `python3 tools/build_sunken_vault.py --force zig-out/sunken-vault/index.html` first"
        ) from exc


def load_signal_47(path: Path = SIGNAL_47_ARTIFACT) -> str:
    if path == SIGNAL_47_ARTIFACT:
        require_fresh(path, SIGNAL_47_INPUTS, "python3 tools/build_signal_47.py --force zig-out/signal-47/index.html")
    try:
        return path.read_text(encoding="utf-8")
    except FileNotFoundError as exc:
        raise SystemExit(
            f"Signal 47 page not found at {path}; run `python3 tools/build_signal_47.py --force zig-out/signal-47/index.html` first"
        ) from exc


def load_paper_kingdom(path: Path = PAPER_KINGDOM_ARTIFACT) -> str:
    if path == PAPER_KINGDOM_ARTIFACT:
        require_fresh(path, PAPER_KINGDOM_INPUTS, "python3 tools/build_paper_kingdom.py --force zig-out/paper-kingdom/index.html")
    try:
        return path.read_text(encoding="utf-8")
    except FileNotFoundError as exc:
        raise SystemExit(
            f"Paper Kingdom page not found at {path}; run `python3 tools/build_paper_kingdom.py --force zig-out/paper-kingdom/index.html` first"
        ) from exc


def render_proof_page(html: str) -> str:
    """A standalone proof page rendered from the current module (D-086, D-094, D-122)."""
    return render_page(html, PROOF_PAGE_JS_PATH.read_text(encoding="utf-8"), load_wasm(), PROOF_PAGE_JS_PATH)


def music_examples() -> list[dict]:
    manifest = json.loads((ROOT / "studio" / "examples.json").read_text(encoding="utf-8"))
    by_id = {example["id"]: example for example in manifest["examples"]}
    return [by_id[example_id] for example_id in MUSIC_ROUTES]


def music_page_path(example: dict) -> Path:
    name = MUSIC_ROUTES[example["id"]]
    if example["showcase"] != name:
        raise SystemExit(f"{example['id']} must retain its standalone showcase route {name}")
    return ROOT / "site" / name


def render_music_page(shell: str, title: str, wasm: str, package: bytes, license_text: str) -> str:
    title = html_lib.escape(title)
    package_b64 = base64.b64encode(package).decode("ascii")
    loader = (
        "new Response(new Blob([fromBase64(WASM_BASE64)]).stream().pipeThrough(new DecompressionStream('gzip')))\n"
        "  .arrayBuffer().then(bytes => WebAssembly.instantiate(bytes, {})).then(({ instance }) => {\n"
        f"    const pkg = fromBase64('{package_b64}');\n"
        "    const e = instance.exports;\n"
        "    const at = e.play_alloc(pkg.length);\n"
        "    if (!at) throw new Error('The music package does not fit in memory.');\n"
        "    new Uint8Array(e.memory.buffer, at, pkg.length).set(pkg);\n"
        "    return { instance };\n"
        "  })"
    )
    if shell.count(MUSIC_SHELL_LOADER) != 1:
        raise SystemExit("the stage shell must contain one generated Wasm loader")
    shell = shell.replace(MUSIC_SHELL_LOADER, loader).replace("{{name}}", title)
    controls = shell.index('<p id="controls">')
    script_start = shell.index("<script>", controls)
    clock = shell.index("const TICK_MS", script_start)
    canvas = shell.index('<canvas id="stage"')
    return (
        shell[:canvas].replace(
            "</style>",
            "  a, button { display: inline-flex; align-items: center; min-height: 44px; padding: 0 12px; }\n"
            "  a { color: #b8e3ff; }\n"
            "  #controls { display: flex; flex-wrap: wrap; justify-content: center; gap: 6px; padding: 0 12px; }\n"
            "</style>",
        )
        + '<nav aria-label="Music Showcase"><a href="music.html">Music Showcase</a></nav>\n'
        + f"<h1>{title}</h1>\n"
        + "<p>Turn sound on and choose Ensemble or an instrument.</p>\n"
        + shell[controls:shell.index("</p>", controls) + 4] + "\n"
        + shell[canvas:controls]
        + f"{START_MARKER}\n<script>\n"
        + f"const WASM_BASE64 = '{wasm}';\n"
        + "const fromBase64 = value => Uint8Array.from(atob(value), c => c.charCodeAt(0));\n"
        + shell[clock:].replace(
            "</script>\n</body>",
            f'</script>\n{END_MARKER}\n<template id="bespoke-license"><pre>{html_lib.escape(license_text)}</pre></template>\n</body>',
        )
    )


def render_music_pages() -> dict[Path, str]:
    cli = ROOT / "zig-out" / "bin" / "bespoke"
    play = cli.with_name("bespoke-play.wasm")
    if not cli.is_file() or not play.is_file():
        raise SystemExit("music pages need the CLI and play module; run `zig build` and `zig build studio` first")
    wasm = base64.b64encode(gzip.compress(load_wasm(play), compresslevel=9, mtime=0)).decode("ascii")
    shell = (ROOT / "src" / "scaffold" / "index.html.tmpl").read_text(encoding="utf-8")
    license_text = (ROOT / "LICENSE").read_text(encoding="utf-8")
    pages = {}
    with tempfile.TemporaryDirectory(prefix="bespoke-music-") as tmp:
        package = Path(tmp) / "music.bspk"
        for example in music_examples():
            source_root = ROOT / example["root"]
            source = source_root / example["main"]
            result = subprocess.run(
                [str(cli), "compile", str(source), "--root", str(source_root), "-o", str(package)],
                capture_output=True, text=True,
            )
            if result.returncode:
                raise SystemExit(f"{shown(source)}: {result.stderr.strip() or result.stdout.strip()}")
            pages[music_page_path(example)] = render_music_page(shell, example["title"], wasm, package.read_bytes(), license_text)
    return pages


_WASM_B64_RE = re.compile(r"(const WASM_BASE64 = ')([A-Za-z0-9+/=]+)(')")


def _extract_simulator_payload(page: str) -> tuple[str, bytes] | None:
    if page.count(START_MARKER) != 1 or page.count(END_MARKER) != 1:
        return None
    sim_start = page.index(START_MARKER)
    sim_end = page.index(END_MARKER, sim_start) + len(END_MARKER)
    region = page[sim_start:sim_end]
    matches = list(_WASM_B64_RE.finditer(region))
    if len(matches) != 1:
        return None
    m = matches[0]
    try:
        raw = gzip.decompress(base64.b64decode(m.group(2), validate=True))
    except (ValueError, OSError):
        return None
    normalized_region = region[: m.start(2)] + PLACEHOLDER + region[m.end(2) :]
    return page[:sim_start] + normalized_region + page[sim_end:], raw


def pages_match(current: str, expected: str) -> bool:
    """True when `current` matches `expected` modulo zlib deflate differences in WASM_BASE64."""
    if current == expected:
        return True
    cur_parts = _extract_simulator_payload(current)
    exp_parts = _extract_simulator_payload(expected)
    if cur_parts is None or exp_parts is None:
        return False
    return cur_parts == exp_parts


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify the showcase pages are current")
    args = parser.parse_args(argv)

    payload = load_wasm()
    rendered = []
    for path, render in [(HTML_PATH, render_site)] + [(p, render_proof_page) for p in PROOF_PAGE_PATHS]:
        html = path.read_text(encoding="utf-8")
        rendered.append((path, html, render(html)))
    inside = HARBOUR_PATH.read_text(encoding="utf-8") if HARBOUR_PATH.exists() else None
    rendered.append((HARBOUR_PATH, inside, load_harbour()))
    lantern = LANTERN_WATCH_PATH.read_text(encoding="utf-8") if LANTERN_WATCH_PATH.exists() else None
    rendered.append((LANTERN_WATCH_PATH, lantern, load_lantern_watch()))
    sunken = SUNKEN_VAULT_PATH.read_text(encoding="utf-8") if SUNKEN_VAULT_PATH.exists() else None
    rendered.append((SUNKEN_VAULT_PATH, sunken, load_sunken_vault()))
    signal47 = SIGNAL_47_PATH.read_text(encoding="utf-8") if SIGNAL_47_PATH.exists() else None
    rendered.append((SIGNAL_47_PATH, signal47, load_signal_47()))
    paper = PAPER_KINGDOM_PATH.read_text(encoding="utf-8") if PAPER_KINGDOM_PATH.exists() else None
    rendered.append((PAPER_KINGDOM_PATH, paper, load_paper_kingdom()))
    for path, page in render_music_pages().items():
        rendered.append((path, path.read_text(encoding="utf-8") if path.exists() else None, page))

    if args.check:
        stale = [path for path, html, page in rendered if html is None or not pages_match(html, page)]
        for path in stale:
            print(f"{path.relative_to(ROOT)} is stale; run `python3 tools/build_site.py`", file=sys.stderr)
        if stale:
            return 1
        print(f"{len(rendered)} showcase pages are current (proof Wasm: {len(payload):,} bytes)")
        return 0

    for path, _, page in rendered:
        path.write_text(page, encoding="utf-8")
        print(f"wrote {path.relative_to(ROOT)} ({len(page.encode('utf-8')):,} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
