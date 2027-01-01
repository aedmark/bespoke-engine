#!/usr/bin/env python3
"""Check that Signal 47 runs from a project of its own (P76-10, D-395).

`zig build test-signal-47` and the showcase page build the game inside this repository. A player's
copy comes from a project made with `bespoke init`, which reaches the engine only as a dependency.
This makes such a project, moves the game in as its author would, and runs the project's tests (the
walkthrough and every ending), its bundled executable, and its browser build.

    zig build && python3 tools/check_signal_47_project.py
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GAME = ROOT / "scenarios" / "signal_47"
TITLE = "Signal 47"


def replace_once(text: str, old: str, new: str, where: str) -> str:
    if text.count(old) != 1:
        raise SystemExit(f"{where}: expected one {old!r}, found {text.count(old)}")
    return text.replace(old, new)


def make_project(bespoke: Path, parent: Path) -> Path:
    parent.mkdir(parents=True, exist_ok=True)
    project = parent / "signal_47"
    if project.exists():
        # Only what this script made goes, and its build cache stays for the next run.
        for entry in project.iterdir():
            if entry.name != ".zig-cache":
                shutil.rmtree(entry) if entry.is_dir() else entry.unlink()
        cache = parent / "signal_47_cache"
        if (project / ".zig-cache").exists():
            (project / ".zig-cache").rename(cache)
        project.rmdir()
    subprocess.run([bespoke, "init", "signal_47", "--engine", ROOT], cwd=parent, check=True, stdout=subprocess.DEVNULL)
    if (parent / "signal_47_cache").exists():
        (parent / "signal_47_cache").rename(project / ".zig-cache")

    # Paths start at the project's folder, so an include names its scripts/ folder; `art/` already fits.
    for script in GAME.glob("*.bespoke"):
        text = re.sub(r'^include "', 'include "scripts/', script.read_text(encoding="utf-8"), flags=re.MULTILINE)
        (project / "scripts" / script.name).write_text(text, encoding="utf-8")
    shutil.copytree(GAME / "art", project / "art", dirs_exist_ok=True)
    for text_file in GAME.glob("*.txt"):
        if not text_file.name.endswith(".actual.txt"):
            shutil.copy(text_file, project)

    test = (GAME / "game_test.zig").read_text(encoding="utf-8")
    test = replace_once(test, 'const ROOT = "scenarios/signal_47";', 'const ROOT = ".";', "game_test.zig")
    test = replace_once(test, 'ROOT ++ "/main.bespoke"', '"scripts/main.bespoke"', "game_test.zig")
    test = replace_once(test, '@import("signal_47_options")', "struct {\n    const update_goldens = false;\n}", "game_test.zig")
    (project / "src" / "game_test.zig").write_text(test, encoding="utf-8")

    page = project / "web" / "index.html"
    page.write_text(replace_once(page.read_text(encoding="utf-8"), "<title>signal_47</title>", f"<title>{TITLE}</title>", "index.html"), encoding="utf-8")
    return project


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--bespoke", type=Path, default=ROOT / "zig-out" / "bin" / "bespoke")
    parser.add_argument("--dir", type=Path, default=ROOT / ".zig-cache" / "tmp" / "signal_47_project", help="where the project is made")
    args = parser.parse_args()
    if not args.bespoke.exists():
        raise SystemExit(f"{args.bespoke} is missing; run `zig build` first")
    project = make_project(args.bespoke.resolve(), args.dir.resolve())

    # The two builds share the engine's tool and one cache, and the slow part of each is its own.
    builds = [["zig", "build", "test", "web"], ["zig", "build", "-Dbundle", "-Doptimize=ReleaseSafe"]]
    running = [subprocess.Popen(build, cwd=project) for build in builds]
    failed = [" ".join(build) for build, process in zip(builds, running) if process.wait() != 0]
    if failed:
        print(f"FAIL in {project}: {', '.join(failed)}", file=sys.stderr)
        return 1
    subprocess.run(["node", "web/smoke.js"], cwd=project, check=True)
    # Run away from scripts/ and art/, so the executable has to carry both.
    run = subprocess.run([project / "zig-out" / "bin" / "signal_47", "--headless", "--ticks", "40"], cwd=args.dir, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if run.returncode != 0 or "Music: StationHum" not in run.stdout:
        print(run.stdout[-2000:], run.stderr[-2000:], sep="\n", file=sys.stderr)
        print("FAIL the bundled game did not open on its first scene's music", file=sys.stderr)
        return 1
    print(f"ok {TITLE} runs from its own project: tests, browser build, and bundled executable")
    return 0


if __name__ == "__main__":
    sys.exit(main())
