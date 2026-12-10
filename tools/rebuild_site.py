#!/usr/bin/env python3
"""Rebuild the Wasm modules, packed game pages, showcase pages, and BeSpoke Studio in order.

    python3 tools/rebuild_site.py
    python3 tools/rebuild_site.py --check

Use this after engine, proof, scenario, or Studio changes so browser artifacts and generated
HTML pages stay current before running browser smoke tests or exporting with `deploy_site.py`.
"""
from __future__ import annotations

import argparse
import subprocess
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


def run_build(*, check: bool = False, runner=subprocess.run, cwd: Path = ROOT) -> int:
    """Execute each rebuild step in sequence, stopping on the first non-zero exit."""
    for cmd in build_steps(check=check):
        print(f"+ {' '.join(cmd)}", flush=True)
        result = runner(cmd, cwd=cwd)
        if result.returncode != 0:
            return result.returncode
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
