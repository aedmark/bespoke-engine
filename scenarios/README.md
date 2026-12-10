# Scenarios

Sample games and standalone scripts for the BeSpoke Engine. Full projects pair a script with custom host code and tests; standalone scripts run directly through the stock `bespoke` CLI. Studio bundles the scripts for its showcase examples.

## Full game projects

| Project | Demonstrates | Build and run |
| --- | --- | --- |
| [`harbour/`](harbour/README.md) | Reference game: ten connected harbour stops, script society, native `.sav` checkpoint, browser text parser (`site/harbour.html`) | `zig build harbour` (or `zig build harbour-native`) |
| [`lantern_watch/`](lantern_watch/README.md) | Three-scene storm mystery with optional interactive map and parser routes, packaged as one browser HTML file | `python3 tools/build_lantern_watch.py /tmp/lantern-watch.html` |
| [`paper_kingdom/`](paper_kingdom/README.md) | Featured text-only parser adventure in the classic mould (`site/paper-kingdom.html`, Studio example): fourteen rooms, darkness and light, containers, supporters, wearables, `VisibleFrom` scenery, `BeforeAct`/`AfterAct`/`NotHere` room hooks, scored milestones with ranks, and same-turn room descriptions (D-270) | `python3 tools/build_paper_kingdom.py --force zig-out/paper-kingdom/index.html` |
| [`signal_47/`](signal_47/README.md) | Complete four-act pure-script epic (`site/signal-47.html`, Studio example): 5 palette-cycled 320x180 PNG rooms, 6 custom FM/SID patches (`@(Name)`), cellular thermal `grid`, TTL `forgets`, `Duty`/`Trust`/`Truth` crew dilemmas, `red lines`, `duel`, Act IV `branch TapeLoop`, and 4 endings ([DESIGN.md](signal_47/DESIGN.md)) | `zig-out/bin/bespoke check scenarios/signal_47/main.bespoke && zig-out/bin/bespoke run scenarios/signal_47/main.bespoke` |
| [`sunken_vault/`](sunken_vault/README.md) | Turn-based (`--template text`) parser adventure with six colour-cycled 320x180 PNG backdrops, timed turn hazards, and multi-tier hints (`site/sunken-vault.html`) | `python3 tools/build_sunken_vault.py /tmp/sunken-vault.html` |

## Standalone CLI scripts (`scenarios/scripts/`)

Artwork referenced by these scripts sits under `scenarios/scripts/art/`. Run any script from the repository root:

```bash
zig build run -- run scenarios/scripts/tavern_heist.bespoke
zig build run -- run scenarios/scripts/night_watch.bespoke --headless --ticks 60 </dev/null
```

| Script | Demonstrates | Showcase page / notes |
| --- | --- | --- |
| [`scripts/tavern_heist.bespoke`](scripts/tavern_heist.bespoke) | Facts, ambient patrolling routine, reactive `when` interrupts, drawn tavern backdrop | Compiled into `bespoke-proofs` and shown on [`site/tavern.html`](../site/tavern.html) |
| [`scripts/guard_patrol.bespoke`](scripts/guard_patrol.bespoke) | Ambient patrol routines across courtyard marks and drawn backdrop | Standalone CLI script |
| [`scripts/night_watch.bespoke`](scripts/night_watch.bespoke) | Scene-default and cue-triggered MML `score` transitions (`Calm`, `Chase`, `Wind`) | Bundled with Linux release archives |
| [`scripts/fm_concert.bespoke`](scripts/fm_concert.bespoke) | OPL2-style 2-operator FM presets (`@f0`..`@f7`) in a 16-bar concert and solo auditions | [`site/fm-concert.html`](../site/fm-concert.html) |
| [`scripts/sid_concert.bespoke`](scripts/sid_concert.bespoke) | SID-style subtractive/PWM presets (`@s0`..`@s7`) and `A` frame arpeggios | [`site/sid-concert.html`](../site/sid-concert.html) |
| [`scripts/custom_synth_showcase.bespoke`](scripts/custom_synth_showcase.bespoke) | Custom script-declared FM (`instrument ... fm:`) and SID (`instrument ... sid:`) patches (`@(Name)`) on a tracker-editable 16th-note grid | [`site/custom-synth.html`](../site/custom-synth.html) and Studio examples |
