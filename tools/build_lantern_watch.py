#!/usr/bin/env python3
"""Build and test Lantern Watch on the BeSpoke host API."""

import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

if __package__:
    from .pack_game_page import pack
else:
    from pack_game_page import pack

ROOT = Path(__file__).resolve().parents[1]
GAME = ROOT / "scenarios" / "lantern_watch"
# Kept between runs, so an unchanged engine is not compiled again; Zig keys it on content.
PAGE_CACHE = ROOT / ".zig-cache" / "pages" / "lantern_watch"


def run(*command: str | Path, cwd: Path) -> None:
    subprocess.run(command, cwd=cwd, check=True)


def build(output: Path, browser_check: bool, force: bool = False) -> None:
    if output.suffix != ".html" or (output.exists() and not force):
        raise ValueError("choose a new .html output path")
    run("zig", "build", "-j2", cwd=ROOT)
    cli = ROOT / "zig-out" / "bin" / "bespoke"
    with tempfile.TemporaryDirectory(prefix="bespoke-lantern-") as tmp:
        work = Path(tmp)
        run(cli, "init", "lantern_watch", "--engine", ROOT, cwd=work)
        project = work / "lantern_watch"
        shutil.copyfile(GAME / "main.bespoke", project / "scripts" / "main.bespoke")
        shutil.copyfile(GAME / "game_test.zig", project / "src" / "game_test.zig")
        shutil.copyfile(GAME / "web.zig", project / "src" / "web.zig")
        shutil.copyfile(GAME / "page.html", project / "web" / "index.html")

        run(cli, "check", "scripts/main.bespoke", cwd=project)
        run("zig", "build", "test", "web", "-j2", "--summary", "all", "--cache-dir", PAGE_CACHE, cwd=project)
        run("node", GAME / "check_keyboard.js", project / "zig-out" / "web" / "lantern_watch.wasm", cwd=project)
        packed = pack(project / "zig-out" / "web")
        output.parent.mkdir(parents=True, exist_ok=True)
        with output.open("w" if force else "x", encoding="utf-8") as page:
            page.write(packed)
        print(f"Packed {output}", flush=True)
        if browser_check:
            run("node", ROOT / "tools" / "browser_smoke.js", "--starter", output, cwd=project)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new HTML file for manual upload")
    parser.add_argument("--chrome", action="store_true", help="also render the exact upload file in Chrome")
    parser.add_argument("--force", action="store_true", help="replace an existing HTML output")
    args = parser.parse_args()
    try:
        build(args.output.resolve(), args.chrome, args.force)
    except (OSError, ValueError, subprocess.CalledProcessError) as err:
        parser.exit(1, f"Lantern Watch build failed: {err}\n")


if __name__ == "__main__":
    main()
