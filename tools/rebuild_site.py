#!/usr/bin/env python3
"""Rebuild the Wasm modules, packed game pages, showcase pages, and BeSpoke Studio in order.

The four game pages build in parallel (each in its own project, with its own kept Zig cache
under `.zig-cache/pages/`); every other step runs alone, in order.

    python3 tools/rebuild_site.py
    python3 tools/rebuild_site.py --check

Use this after engine, proof, scenario, or Studio changes so browser artifacts and generated
HTML pages stay current before running browser smoke tests or exporting with `deploy_site.py`.
"""
from __future__ import annotations

import argparse
import subprocess
from concurrent.futures import ThreadPoolExecutor
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def build_steps(*, check: bool = False) -> list[list[str]]:
    """Return the ordered showcase and Studio rebuild commands."""
    site_cmd = [sys.executable, "tools/build_site.py"]
    studio_cmd = [sys.executable, "tools/build_studio.py"]
    if check:
        site_cmd.append("--check")
        studio_cmd.append("--check")
    return [
        ["zig", "build", "wasm", "wasm-proofs", "studio", "harbour"],
        [sys.executable, "tools/build_lantern_watch.py", "--force", "zig-out/lantern-watch/index.html"],
        [sys.executable, "tools/build_sunken_vault.py", "--force", "zig-out/sunken-vault/index.html"],
        [sys.executable, "tools/build_signal_47.py", "--force", "zig-out/signal-47/index.html"],
        [sys.executable, "tools/build_paper_kingdom.py", "--force", "zig-out/paper-kingdom/index.html"],
        site_cmd,
        studio_cmd,
    ]


# The game page builders: independent of one another, so they run at once.
PARALLEL = slice(1, 5)


def capture(cmd: list[str], cwd: Path) -> subprocess.CompletedProcess:
    """Runs one command, printing its output whole once it ends, so parallel builds do not interleave."""
    result = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    print(f"+ {' '.join(cmd)} (exit {result.returncode})", flush=True)
    sys.stdout.write(result.stdout)
    sys.stdout.write(result.stderr)
    sys.stdout.flush()
    return result


def run_build(*, check: bool = False, runner=None, cwd: Path = ROOT) -> int:
    """Executes each rebuild step, the game pages together, stopping after the first failure."""
    steps = build_steps(check=check)
    run_one = runner or (lambda cmd, cwd: capture(cmd, cwd))
    groups = [[cmd] for cmd in steps[: PARALLEL.start]] + [steps[PARALLEL]] + [[cmd] for cmd in steps[PARALLEL.stop :]]
    for group in groups:
        if len(group) == 1:
            if runner is None:
                print(f"+ {' '.join(group[0])}", flush=True)
                result = subprocess.run(group[0], cwd=cwd)
            else:
                result = runner(group[0], cwd=cwd)
            codes = [result.returncode]
        else:
            with ThreadPoolExecutor(max_workers=len(group)) as pool:
                codes = [r.returncode for r in pool.map(lambda cmd: run_one(cmd, cwd=cwd), group)]
        failed = [code for code in codes if code != 0]
        if failed:
            return failed[0]
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check",
        action="store_true",
        help="rebuild prerequisite Wasm and game pages, then verify site/ and studio.html are current",
    )
    args = parser.parse_args(argv)
    return run_build(check=args.check)


if __name__ == "__main__":
    raise SystemExit(main())
