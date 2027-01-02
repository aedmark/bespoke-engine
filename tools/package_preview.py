#!/usr/bin/env python3
"""Pack a 2.0 preview for a tester outside the project (P76-10, D-396).

    python3 tools/package_preview.py --number 1

Everything a tester needs is in one zip: a start page, a report form, BeSpoke Studio, the two Linux
commands, and the engine source that `bespoke init` and Zig build against. It is made from a pushed
commit, never from the working tree, so the start page's links and a made project's CI find the same
engine on GitHub. The version is stamped into a copy; the repository keeps its own.
"""

from __future__ import annotations

import argparse
import hashlib
import io
import os
import shutil
import stat
import subprocess
import tarfile
import zipfile
from pathlib import Path

if __package__:
    from .check_version import check_cli, manifest_version
    from .package_linux_release import requirement
else:
    from check_version import check_cli, manifest_version
    from package_linux_release import requirement

ROOT = Path(__file__).resolve().parents[1]
STAGE = ROOT / ".zig-cache" / "tmp" / "preview"
KIT = ROOT / "tools" / "preview"
# What a made project, the tutorial, and `zig build` in the engine's folder read. The rest of the
# repository (decisions, handoff, site, tests) is the project's own paperwork.
ENGINE = (
    "build.zig", "build.zig.zon", "LICENSE", "src", "studio", "proofs", "scenarios", "tools", "editors",
    "docs/AUTHORING.md", "docs/script_spec.md", "docs/FIRST_GAME.md", "docs/API.md", "docs/GLOSSARY.md",
    "docs/COMPATIBILITY.md",
)
EXECUTABLES = ("linux/bespoke", "linux/bespoke-headless")


def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def replace_once(path: Path, old: str, new: str) -> None:
    text = path.read_text(encoding="utf-8")
    if text.count(old) != 1:
        raise SystemExit(f"{path}: expected one {old!r}, found {text.count(old)}")
    path.write_text(text.replace(old, new), encoding="utf-8")


def stamp(tree: Path, version: str, commit: str) -> None:
    """Give the copy its preview version, and pin a made project's CI to this commit."""
    current = manifest_version(tree / "build.zig.zon")
    replace_once(tree / "build.zig.zon", f'.version = "{current}"', f'.version = "{version}"')
    replace_once(tree / "build.zig", f'const VERSION = "{current}";', f'const VERSION = "{version}";')
    replace_once(tree / "src" / "scaffold" / "workflow.yml.tmpl", f"BESPOKE_ENGINE_REF: refs/tags/v{current}", f"BESPOKE_ENGINE_REF: {commit}")


def make_stage(commit: str, version: str) -> Path:
    tree = STAGE / "engine"
    if tree.exists():
        # Only this script's copy goes; its build cache stays for the next run.
        for entry in tree.iterdir():
            if entry.name != ".zig-cache":
                shutil.rmtree(entry) if entry.is_dir() else entry.unlink()
    tree.mkdir(parents=True, exist_ok=True)
    data = subprocess.check_output(["git", "archive", "--format=tar", commit], cwd=ROOT)
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        archive.extractall(tree, filter="data")
    stamp(tree, version, commit)
    return tree


def engine_files(tree: Path, commit: str) -> dict[str, bytes]:
    names = git("ls-tree", "-r", "--name-only", commit, "--", *ENGINE).splitlines()
    return {f"engine/{name}": (tree / name).read_bytes() for name in names}


def fill(text: str, values: dict[str, str], where: str) -> bytes:
    for key, value in values.items():
        text = text.replace("{{" + key + "}}", value)
    if "{{" in text:
        raise SystemExit(f"{where}: a placeholder was not filled")
    return text.encode("utf-8")


def write_zip(path: Path, folder: str, files: dict[str, bytes]) -> None:
    sums = "".join(f"{hashlib.sha256(data).hexdigest()}  {name}\n" for name, data in files.items())
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for name, data in {**files, "SHA256SUMS": sums.encode()}.items():
            # A fixed date keeps two packs of one commit identical; the mode keeps the commands runnable.
            entry = zipfile.ZipInfo(f"{folder}/{name}", (2027, 1, 1, 0, 0, 0))
            entry.compress_type = zipfile.ZIP_DEFLATED
            entry.create_system = 3
            entry.external_attr = (stat.S_IFREG | (0o755 if name in EXECUTABLES else 0o644)) << 16
            archive.writestr(entry, data)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--number", type=int, required=True, help="the preview's number, 1 for the first")
    parser.add_argument("--commit", default="HEAD", help="the pushed commit to pack (default: HEAD)")
    parser.add_argument("--output-dir", type=Path, default=ROOT / "dist" / "preview")
    args = parser.parse_args()
    commit = git("rev-parse", "--verify", f"{args.commit}^{{commit}}")
    if not git("branch", "-r", "--contains", commit, "--list", "origin/main"):
        raise SystemExit(f"{commit[:7]} is not on origin/main; push it first, since the start page links to it")
    version = f"2.0.0-preview.{args.number}"
    folder = f"bespoke-{version}"
    output = args.output_dir.resolve() / f"{folder}.zip"
    if output.exists():
        raise SystemExit(f"{output} exists; a preview someone may hold keeps its number, so pass the next one")

    tree = make_stage(commit, version)
    subprocess.run(["zig", "build", "release-linux", "studio"], cwd=tree, check=True)
    subprocess.run(["python3", "tools/build_studio.py"], cwd=tree, check=True)
    files: dict[str, bytes] = {}
    needs = ""
    for name, kind in zip(EXECUTABLES, ("desktop", "static")):
        executable = tree / "zig-out" / "release" / f"linux-{kind}" / "bespoke"
        elf = subprocess.check_output(["readelf", "-WhldV", executable], text=True, env={**os.environ, "LC_ALL": "C"})
        requires = requirement(elf, kind == "desktop")
        needs = needs or requires
        check_cli(executable, "bespoke", version)
        files[name] = executable.read_bytes()
    values = {"version": version, "commit": commit, "short": commit[:7], "needs": needs}
    for name in ("START_HERE.html", "REPORT.txt"):
        files[name] = fill((KIT / name).read_text(encoding="utf-8"), values, name)
    files["studio.html"] = (tree / "site" / "studio.html").read_bytes()
    files["LICENSE"] = (tree / "LICENSE").read_bytes()
    files |= engine_files(tree, commit)
    write_zip(output, folder, dict(sorted(files.items())))
    print(f"{output} ({output.stat().st_size / 1e6:.1f} MB, {len(files)} files, from {commit[:7]})")


if __name__ == "__main__":
    main()
