#!/usr/bin/env python3
"""Build and verify Signal 47 (scenarios/signal_47) using `bespoke init`."""

import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
GAME = ROOT / "scenarios" / "signal_47"
# Kept between runs, so an unchanged engine is not compiled again; Zig keys it on content.
PAGE_CACHE = ROOT / ".zig-cache" / "pages" / "signal_47"
MODULES = ("art.bespoke", "music.bespoke", "dialogue.bespoke", "puzzles.bespoke")


def run(*command: str | Path, cwd: Path) -> None:
    subprocess.run(command, cwd=cwd, check=True)


def replace_once(text: str, old: str, new: str) -> str:
    if text.count(old) != 1:
        raise ValueError(f"generated file must contain {old!r} exactly once")
    return text.replace(old, new, 1)


def build(output: Path, browser_check: bool, force: bool = False) -> None:
    if output.suffix != ".html":
        raise ValueError("choose a new .html output path")
    if output.exists():
        if not force:
            raise ValueError("choose a new .html output path")
        output.unlink()
    run("zig", "build", "-j2", cwd=ROOT)
    cli = ROOT / "zig-out" / "bin" / "bespoke"
    with tempfile.TemporaryDirectory(prefix="bespoke-signal-47-") as tmp:
        work = Path(tmp)
        run(cli, "init", "signal_47", "--engine", ROOT, cwd=work)
        project = work / "signal_47"
        build_zig = project / "build.zig"
        build_zig.write_text(
            replace_once(
                build_zig.read_text(encoding="utf-8"),
                "            .optimize = .ReleaseSmall,\n        }),",
                "            .optimize = .ReleaseSmall,\n            .strip = true,\n        }),",
            ),
            encoding="utf-8",
        )
        shutil.copyfile(GAME / "main.bespoke", project / "scripts" / "main.bespoke")
        # `bespoke init` passes `--root .`, so includes and art/ resolve from the project root (D-256).
        for mod in MODULES:
            shutil.copyfile(GAME / mod, project / mod)
        (project / "art").mkdir()
        for png in sorted((GAME / "art").glob("*.png")):
            shutil.copyfile(png, project / "art" / png.name)

        web = project / "web" / "index.html"
        page = web.read_text(encoding="utf-8")
        page = replace_once(page, "<title>signal_47</title>", "<title>Signal 47 - BeSpoke Engine</title>")
        page = replace_once(
            page,
            "  p { max-width: 640px; text-align: center; }",
            "  p { max-width: 640px; text-align: center; }\n  button { min-height: 44px; padding: 0 12px; }",
        )
        web.write_text(page, encoding="utf-8")

        run(cli, "check", "scripts/main.bespoke", "--root", ".", cwd=project)
        run("zig", "build", "web", "-j2", "--summary", "all", "--cache-dir", PAGE_CACHE, cwd=project)
        output.parent.mkdir(parents=True, exist_ok=True)
        run(sys.executable, ROOT / "tools" / "pack_game_page.py", "zig-out/web", output, cwd=project)
        if browser_check:
            run("node", ROOT / "tools" / "browser_smoke.js", "--starter", output, cwd=ROOT)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new HTML file for the packed standalone build")
    parser.add_argument("--chrome", action="store_true", help="also verify the packed HTML in Chrome")
    parser.add_argument("--force", action="store_true", help="overwrite an existing output file")
    args = parser.parse_args()
    try:
        build(args.output.resolve(), args.chrome, args.force)
    except (OSError, ValueError, subprocess.CalledProcessError) as err:
        parser.exit(1, f"Signal 47 build failed: {err}\n")


if __name__ == "__main__":
    main()
