# Proofs of Concept

Playable vertical slices that exercise engine features end to end with deterministic verification, render hashes, audio goldens, and standalone browser pages.

## How proofs differ from scenarios

- **Boundary rule (`D-031`):** Proofs live in `proofs/` and import the engine strictly through `@import("bespoke")`. Engine code in `src/` never references a proof or its entities.
- **Scenarios vs. proofs:** [`scenarios/`](../scenarios/README.md) holds standalone CLI scripts and full end-user game projects; `proofs/` holds feature-verification slices built into the `bespoke-proofs` binary and the browser `bespoke-proofs.wasm` module.

## Directory layout

| Path | Contents |
| --- | --- |
| `proofs/*.zig` | Zig proof hosts, `main.zig` launcher, shared theme (`art.zig`), browser decks (`wasm_deck.zig`), and test harnesses |
| `proofs/scripts/*.bespoke` | Narrative scripts for seventeen of the nineteen proofs, plus `proofs/scripts/art/` for Studio backdrop snapshots and drawn PNG art (`D-213`, `D-232`) |
| `proofs/scripts/lamplighter/` | Multi-file script (`include`) and PNG art sheets for The Lamplighter's Round |
| `proofs/scripts/tide_beacon/` | Script and colour-cycled 320x180 backdrop PNG for The Tide Beacon |
| `proofs/golden/` | Expected headless transcripts (`*.txt`), SDL pixel hashes (`render.txt`), audio hashes (`audio.txt`), and browser frame digests (`wasm.txt`) |

## Run and verify

```bash
zig build run-proof -- --bell-tower             # open interactive desktop window
zig build run-proof -- --bell-tower --headless  # run headless self-check and transcript
zig build test-proofs                           # verify all transcripts, render goldens, audio goldens, and wasm goldens
```

See the full list of `--<proof>` flags and demonstrated engine features in the root [`README.md`](../README.md#proofs-of-concept), or open any proof's standalone page from [`site/index.html`](../site/index.html).
