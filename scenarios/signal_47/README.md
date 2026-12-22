# Signal 47

Winter 1986 alpine relay station thriller and meta-systemic BeSpoke showcase ([DESIGN.md](DESIGN.md)).

## Structure

- `main.bespoke`: Entry point (`ObsDeck`, `RelayHall`, `RadioBooth`, `GenRoom`, `BatteryBay`), cellular `grid ThermalRack`, `Duty`/`Trust`/`Truth` axes, `red lines`, `dilemma`/`duel` blocks, Act IV `branch TapeLoop`, Act I-IV goals, and `include` wiring.
- `art.bespoke`: Shared palette, 4 60 Hz colour-cycling animations (`g1..g5`, `a1..a5`, `s1..s5`, `r1..r4`), backdrop declarations, and character sprites.
- `music.bespoke`: Six custom FM/SID patches (`AlpinePad`, `TapePulse`, `AuroraBell`, `ShortwaveLead`, `ThermalBass`, `BeaconBrass`) and tracker-editable 16th-note scores (`StationHum`, `StormBand`, `ThermalSurge`, `FinalBroadcast`).
- `dialogue.bespoke`: Branching dialogue (`MarenTalk`, `TobyTalk`, `SpineTalk`, `DispatchTalk`, `BroadcastTalk`, `CommitTalk`).
- `puzzles.bespoke`: Act I-IV stage click handlers, parser commands, adversarial crew dilemmas, TTL expiry rules, thermal cascades, branch-world tape loop collapse, and 4 endings (`EndingMedevac`, `EndingOakhaven`, `EndingStation46`, `EndingSplit`).
- `make_art.py`: Regenerates the five 320x180 RGBA PNG backdrops under `art/`.

Also playable directly inside [BeSpoke Studio](../../site/studio.html) (`Project > Open example > Signal 47`) and as a standalone browser page at [`site/signal-47.html`](../../site/signal-47.html).

## Check and run

```bash
python3 scenarios/signal_47/make_art.py
zig-out/bin/bespoke check scenarios/signal_47/main.bespoke
zig-out/bin/bespoke run scenarios/signal_47/main.bespoke
zig build test-signal-47
```

`zig build test-signal-47` plays `walkthrough.txt` to the harmonic split ending and compares everything said with `golden.txt`, and plays each other ending against `golden_medevac.txt`, `golden_oakhaven.txt`, and `golden_station46.txt` (a mismatch writes `<golden>.actual.txt`); `-Dupdate-goldens` rewrites them, for an intended change only. Its stage tests click the browser runtime's canvas as a player does; `tools/showcase_parity.js` clicks the built page in Chrome at the same points.

Press Enter in the graphical window, Studio, or the showcase to focus the on-canvas command bar, `I` to open the State Inspector, `H` for hints, `F8` for the developer HUD (with it, `R` rewinds), or click props, exits, and cast members directly on stage.
