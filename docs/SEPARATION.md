# Engine / Proof Separation

How the project keeps engine mechanics in `src/` and proof-of-concept code in `proofs/`, and the method for auditing, testing, and extracting each proof. Decisions: [D-031](DECISIONS.md) (module boundary) and [D-032](DECISIONS.md) (emergent society is an engine mechanic). Work items: Phase 32 in [ROADMAP.md](../ROADMAP.md).

## The rule

The engine provides mechanics. A proof employs them and demonstrates that they work. Nothing in `src/` names a proof, its entities, its scenes, or its art, and nothing generic enough for a second game stays trapped in `proofs/`.

Separation fails in two directions, and every audit checks both:

| Direction | Symptom | Example today |
| --- | --- | --- |
| **Leak** (proof content in the engine) | An engine file names a proof's entity, scene, or theme, or branches on it | `SpatialSystem.can_access_portal` special-cases `"Laverne"`; `RenderFrame` carries `goat_is_tangled` |
| **Trap** (engine mechanic in a proof) | A proof contains logic another game would need, parameterized only by that proof's names | `VillageSimulation` (needs, witnesses, rumors, justice); `DialogueDuelSystem` in Insult Sword Fighting |

## Classification rubric

Every unit of code found in an audit (a function, type, table, branch, or block of art) gets exactly one class.

| Class | Test | Home |
| --- | --- | --- |
| **Engine mechanic** | A second game with different names and theme would need the same behaviour. | `src/`, data-driven, named by what it does |
| **Host kit** | Reusable plumbing for driving the engine from a host program (tick and dispatch, reading speech, history and rewind, the interactive loop). | `src/` host-support module, no game names |
| **Theme hook** | Presentation that varies per game (backdrops, props, tokens, music, footer hints, keys) and that the engine must call without knowing the game. | Interface in `src/`; implementations in `proofs/` |
| **Proof content** | Names, scripts, text, art, layout, and tuning specific to one proof. | `proofs/` (scripts in the DSL where possible) |
| **Proof assertion** | Checks that the proof achieved its outcome (`evaluate_*_solved`, headless step checks). | `proofs/` |

Tie-breakers: if a unit mixes classes, split it before moving it. If the only reason to keep logic in Zig is that the DSL cannot express it yet, classify it as proof content and record the missing language feature as a roadmap item rather than moving the logic into the engine.

## Audit procedure (per proof)

Each proof audit is one roadmap item and produces one short findings table in this document. It changes no code.

1. **Inventory leaks.** Run the separation lint (below) and read each hit in non-test engine code. Include comments, which mislead even when harmless.
2. **Inventory traps.** List every type and function in the proof file other than `run_headless`, `run_interactive`, and script constants. For each, ask the rubric's second-game question.
3. **Find duplication.** Compare with the other proofs. Code copied into two or more proofs is a host-kit candidate.
4. **Classify** every finding with the rubric, and name its target home and interface.
5. **File follow-ups.** Each extraction becomes its own roadmap item with acceptance criteria. Language gaps become their own items.

## Extraction procedure (per finding)

Extraction is test-first and behaviour-preserving.

1. **Characterize.** Before touching code, capture the proof's observable behaviour (see Characterization below) and commit the golden output.
2. **Specify the interface** in the roadmap item: the engine API, its configuration data, and what the proof supplies. Ask the maintainer when the interface changes an invariant in [ARCHITECTURE.md](ARCHITECTURE.md).
3. **Extract** into `src/`, renaming by function, not by theme (`EmergentSociety`, not `VillageSimulation`).
4. **Rewire the proof** as a client of the new API.
5. **Verify** with three checks: the characterization output is unchanged, the new engine module has unit tests with no proof names, and a **second-theme test** drives the module with a different roster or setting. A mechanic that works for only one theme has not been extracted.
6. **Ratchet** the lint baseline down by the hits removed.

## Checks

| Check | What it enforces | Status |
| --- | --- | --- |
| Module boundary | `src/` cannot import `proofs/` (compiler: "import of file outside module path") | In place (P32-01) |
| Separation lint | Names declared by each proof (cast, props, marks, scenes, drafts, and `lookup_entity` literals) must not appear in non-test `src/` code beyond a committed baseline; the baseline may only shrink | In place (P32-06): `python3 tools/check_separation.py`, also run by `tools/check_docs.py` |
| Characterization | Each proof's headless transcript matches a committed golden file byte for byte | In place (P32-07): `zig build test-proofs`; final-state digest deferred to P32-16 |
| Audio characterization | Every effect, note, track, crossfade, and scene track choice hashes as in `proofs/golden/audio.txt` | In place (P32-02d): `zig build test-proofs` |
| Browser characterization | Each proof deck, driven through a fixed event script, shows the frames, facts, ticks, and banners in `proofs/golden/wasm.txt` | In place (P32-04): `zig build test-proofs` |
| Render characterization | Each proof scene draws the pixels hashed in `proofs/golden/render.txt` | In place (P32-02a): `zig build test-proofs` |
| Second-theme tests | Each extracted mechanic runs under a second, unrelated configuration | Per extraction |
| Review checklist | No proof names in new engine code; new engine code named by function; proof keeps only content and assertions | Every change |

**Separation lint (P32-06).** `tools/check_separation.py`, stdlib Python like the other tools. It parses names from each proof's embedded script (scene, cast, props, marks, entity, and draft declarations) and `lookup_entity("...")` literals, skips names under four characters and a two-entry generic list (`Player`, `Scene`, each with a recorded reason), blanks out top-level `test` blocks with brace matching that ignores strings and comments, and counts whole-word matches in `src/**/*.zig`, comments included. Counts per file and proof are compared with `tools/separation_baseline.json` (currently `0` hits across all proofs): more is an error, fewer is a warning to lower the baseline. `--report` lists every hit as `file:line`; `--update-baseline` only lowers counts unless `--accept-increase` is given. Tests: `tests/test_check_separation.py`.

**Characterization (P32-07).** `proofs/golden_test.zig` runs each proof's headless path into a buffer and compares it byte for byte with `proofs/golden/<proof>.txt`, ending with `final facts: <count>, digest <hex>` (P34-01). No normalization is needed because runs are deterministic. On mismatch the test prints the first differing line and writes `proofs/golden/<proof>.actual.txt` (gitignored). Regenerate with `zig build test-proofs -Dupdate-goldens` and review the diff.

**Historical audit (2026-11-09):** the initial Phase 32 survey (`P32-08` through `P32-15`, `P32-05`) and the baseline ratchet log from `351` down to `0` hits are archived in [`archive/SEPARATION_AUDIT_2026_11.md`](archive/SEPARATION_AUDIT_2026_11.md).
