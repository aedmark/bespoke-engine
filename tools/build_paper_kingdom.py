#!/usr/bin/env python3
"""Build and test The Paper Kingdom (P58-02) using `bespoke init --template text`."""

import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
GAME = ROOT / "scenarios" / "paper_kingdom"
# Kept between runs, so an unchanged engine is not compiled again; Zig keys it on content.
PAGE_CACHE = ROOT / ".zig-cache" / "pages" / "paper_kingdom"


def run(*command: str | Path, cwd: Path) -> None:
    subprocess.run(command, cwd=cwd, check=True)


def replace_once(text: str, old: str, new: str) -> str:
    if text.count(old) != 1:
        raise ValueError(f"generated file must contain {old!r} exactly once")
    return text.replace(old, new, 1)


def build(output: Path, browser_check: bool, force: bool = False, update_golden: bool = False) -> None:
    if output.suffix != ".html":
        raise ValueError("choose a new .html output path")
    if output.exists():
        if not force:
            raise ValueError("choose a new .html output path")
        output.unlink()
    run("zig", "build", "-j2", cwd=ROOT)
    cli = ROOT / "zig-out" / "bin" / "bespoke"
    with tempfile.TemporaryDirectory(prefix="bespoke-paper-kingdom-") as tmp:
        work = Path(tmp)
        run(cli, "init", "paper_kingdom", "--template", "text", "--engine", ROOT, cwd=work)
        project = work / "paper_kingdom"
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
        shutil.copyfile(GAME / "walkthrough.txt", project / "walkthrough.txt")
        shutil.copyfile(GAME / "game_test.zig", project / "src" / "game_test.zig")
        shutil.copyfile(GAME / "web.zig", project / "src" / "web.zig")
        shutil.copyfile(GAME / "page.html", project / "web" / "index.html")

        run(cli, "check", "scripts/main.bespoke", cwd=project)
        run("zig", "build", "test", "web", "-j2", "--summary", "all", "--cache-dir", PAGE_CACHE, cwd=project)
        check = ["node", GAME / "check_wasm.js", project / "zig-out" / "web" / "paper_kingdom.wasm", GAME / "walkthrough.txt", GAME / "golden.txt"]
        if update_golden:
            check.append("--update")
        run(*check, cwd=project)
        output.parent.mkdir(parents=True, exist_ok=True)
        run(sys.executable, ROOT / "tools" / "pack_game_page.py", "zig-out/web", output, cwd=project)
        if browser_check:
            run("node", GAME / "check_chrome.js", output, GAME / "walkthrough.txt", cwd=ROOT)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new HTML file for the packed standalone build")
    parser.add_argument("--chrome", action="store_true", help="also verify the packed HTML in Chrome")
    parser.add_argument("--force", action="store_true", help="overwrite an existing output file")
    parser.add_argument("--update-golden", action="store_true", help="rewrite scenarios/paper_kingdom/golden.txt from this build (an intended change only)")
    args = parser.parse_args()
    try:
        build(args.output.resolve(), args.chrome, args.force, args.update_golden)
    except (OSError, ValueError, subprocess.CalledProcessError) as err:
        parser.exit(1, f"Paper Kingdom build failed: {err}\n")


if __name__ == "__main__":
    main()
