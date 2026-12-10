#!/usr/bin/env python3
"""Check raw byte budgets for BeSpoke's browser artifacts (P41-01)."""

import argparse
import json
from pathlib import Path
import sys

if __package__:
    from .build_site import HARBOUR_PATH, HTML_PATH, LANTERN_WATCH_PATH, MUSIC_HUB_PATH, PAPER_KINGDOM_PATH, PROOF_PAGE_PATHS, ROOT, SIGNAL_47_PATH, SUNKEN_VAULT_PATH, music_examples, music_page_path
    from .build_studio import STUDIO_PATH
else:
    from build_site import HARBOUR_PATH, HTML_PATH, LANTERN_WATCH_PATH, MUSIC_HUB_PATH, PAPER_KINGDOM_PATH, PROOF_PAGE_PATHS, ROOT, SIGNAL_47_PATH, SUNKEN_VAULT_PATH, music_examples, music_page_path
    from build_studio import STUDIO_PATH


def check_sizes(entries: list[tuple[Path, int]]) -> bool:
    ok = True
    for path, limit in entries:
        try:
            if not path.is_file():
                raise FileNotFoundError(path)
            size = path.stat().st_size
        except OSError:
            print(f"FAIL {path}: missing or unreadable", file=sys.stderr)
            ok = False
            continue
        status = "ok  " if size <= limit else "FAIL"
        print(f"{status} {path}: {size:,} / {limit:,} bytes")
        ok &= size <= limit
    return ok


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lantern-page", type=Path, help="also check a freshly built Lantern Watch export")
    parser.add_argument("--sunken-vault-page", type=Path, help="also check a freshly built Sunken Vault export")
    parser.add_argument("--signal-47-page", type=Path, help="also check a freshly built Signal 47 export")
    parser.add_argument("--paper-kingdom-page", type=Path, help="also check a freshly built Paper Kingdom export")
    args = parser.parse_args()
    budgets = json.loads(Path(__file__).with_name("web_budgets.json").read_text(encoding="utf-8"))
    modules = [ROOT / "zig-out" / "bin" / name for name in ("bespoke.wasm", "bespoke-proofs.wasm", "bespoke-studio.wasm", "bespoke-play.wasm")]
    entries = [(p, budgets["wasmModuleBytes"]) for p in modules]
    entries.append((HTML_PATH, budgets["showcasePageBytes"]))
    entries.append((HARBOUR_PATH, budgets["standalonePageBytes"]))
    entries.append((LANTERN_WATCH_PATH, budgets["standalonePageBytes"]))
    entries.append((SUNKEN_VAULT_PATH, budgets["standalonePageBytes"]))
    entries.append((SIGNAL_47_PATH, budgets["standalonePageBytes"]))
    entries.append((PAPER_KINGDOM_PATH, budgets["standalonePageBytes"]))
    entries.append((STUDIO_PATH, budgets["standalonePageBytes"]))
    entries.extend((p, budgets["standalonePageBytes"]) for p in PROOF_PAGE_PATHS)
    entries.append((MUSIC_HUB_PATH, budgets["standalonePageBytes"]))
    entries.extend((music_page_path(ex), budgets["standalonePageBytes"]) for ex in music_examples())
    if args.lantern_page is not None:
        entries.append((args.lantern_page, budgets["standalonePageBytes"]))
    if args.sunken_vault_page is not None:
        entries.append((args.sunken_vault_page, budgets["standalonePageBytes"]))
    if args.signal_47_page is not None:
        entries.append((args.signal_47_page, budgets["standalonePageBytes"]))
    if args.paper_kingdom_page is not None:
        entries.append((args.paper_kingdom_page, budgets["standalonePageBytes"]))
    return 0 if check_sizes(entries) else 1


if __name__ == "__main__":
    raise SystemExit(main())
