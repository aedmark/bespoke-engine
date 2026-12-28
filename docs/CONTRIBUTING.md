# Contributing

Workflow for contributing to the BeSpoke Engine. Agent-specific standing instructions are in [`AGENTS.md`](../AGENTS.md).

## Before Changing Code

1. Read [`../README.md`](../README.md), the relevant roadmap item in [`../ROADMAP.md`](../ROADMAP.md), [`ARCHITECTURE.md`](ARCHITECTURE.md), and test guidance. Verify the repository's actual conventions rather than importing training-distribution or external defaults (fore-conceptions).
2. Check `git status` to confirm your working directory is clean and will not overlap unrelated work.
3. Surface unstated assumptions. For ambiguous requirements or a large or irreversible change, ask clarifying questions (or record an open question in [`DECISIONS.md`](DECISIONS.md)) and agree on scope and rollback before implementation.
4. For changes introducing new language syntax, runtime opcodes, or architectural primitives, record an entry in [`DECISIONS.md`](DECISIONS.md) before writing code.

## Make the Change

- Keep each change reviewable, focused, and scoped to one outcome.
- If implementation or testing invalidates the agreed scope or exposes an unexpected architectural dependency, pause and re-scope before continuing.
- Preserve deterministic tick semantics and contiguous memory-arena snapshot invariants (D-001, D-003).
- Add or update tests for changed behaviour. Make a new test fail for the intended reason before trusting it.
- Update documentation according to [the documentation triggers](README.md#update-triggers).
- Keep the core runtime and compiler self-contained with zero external dependencies.
- Do not include credentials, personal data, generated caches, or local configuration.

## Verify

```bash
python3 tools/check_docs.py
zig build test
```

Follow [TESTING.md](TESTING.md) for prerequisites and suite limitations. Report the exact checks run and any checks skipped; a partial pass is not a full pass.

## Submit and Review

- Default branch: `main`. Work happens on `main` only (maintainer, 2026-12-13): no feature branches.
- Commit format: Imperative present tense, referencing roadmap IDs where applicable.
- A change is ready when its scope is clear, relevant checks pass, user and migration impact is described, sensitive data is absent, and the documentation it invalidated has been updated.

## Releases

Version tags, release notes, and downloadable artifacts are published through GitHub Releases on the existing repository (D-105). Release notes come from the Unreleased section of [`CHANGELOG.md`](CHANGELOG.md). The showcase remains a separate hand upload (D-074).

For each release, update the semantic version in `build.zig.zon` and `build.zig`, run `zig build version-check` and the full release checks in [`TESTING.md`](TESTING.md), then move the Unreleased entries under a dated version heading. Tag the release commit as `v<version>` and publish that changelog section as the GitHub Release notes.

When advancing the starter project's CI pin, select a published tag and verify a generated project against that tag. Update the workflow template and its generation test together (P39-03, D-110).

For the browser runtime download (P42-01), run `zig build wasm`, then `python3 tools/package_browser_release.py`. The archive in `dist/release/` gets its version from `build.zig.zon` and includes the stock engine module, license, host instructions, and file checksums. It excludes the proof decks and does not upload anything. Extract it before publication and run `sha256sum -c SHA256SUMS` from the extracted directory.

On Linux x86_64 with Zig and the SDL2 development libraries, run `zig build release-linux`, then `python3 tools/package_linux_release.py` (requires GNU `readelf`). This creates the static CLI and SDL2 desktop archives in `dist/release/` without uploading them. Use `python3 tools/check_linux_release.py` with bubblewrap to test the extracted downloads. Each archive lists its runtime dependencies; both portable binaries need `bespoke init <name> --engine <matching source dir>` when scaffolding.

## Changing Formats and Names

There is no compatibility promise until the engine has outside users (D-393). [Script syntax](script_spec.md), the [host API](API.md), packages, and saves may change in any release with no warning release first. Three rules hold:

- Raise the version number in the same commit as a save or package layout change, so another version is refused by name ([File Formats](COMPATIBILITY.md#changing-a-format)).
- Keep every earlier profile version readable (D-361).
- Update the reference, and say in the changelog what changed and what to write instead. A script error for a refused form names the right one where the parser can tell.

## Reporting Security Issues

Do not open a public issue for a suspected vulnerability. Follow [SECURITY.md](SECURITY.md).
