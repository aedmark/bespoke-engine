# Signal 47: Four-Act Design Document

**Winter 1986. Alpine Relay Station 47.** A once-in-a-century geomagnetic storm severs all telephone lines above the treeline, leaving one relief operator, two stranded crewmates, an overly bureaucratic 1986 tape-drive telemetry mainframe (**SPINE-47**), and enough dying backup battery power for a single full-strength transmission.

**Design thesis:** Build BeSpoke's flagship full-stack vertical epic inside pure `.bespoke` scripts (`bespoke init` / Studio-editable with zero custom Zig gameplay hooks), escalating one core Engine-as-Spine subsystem per act in the spirit of *Half-Life 2*:

1. **Act I — Calibration & The Storm:** Waypoint rooms, exits, 320x180 palette-cycled PNG art, stage point-and-click + typed parser commands (Enter), custom FM/SID synthesis, and a diegetic **State Inspector (`I`)** meta-fact puzzle.
2. **Act II — The Thermal Grid:** Cellular `grid` heat and short-circuit propagation, `container` battery degradation, `forgets` TTL timers, and `when each` reactive relay cascades.
3. **Act III — Voices on the Band:** Multi-party `dialogue` with conflicting `value` scores and `red line` boundaries, NPC `agenda` and `society` schedules, and a `duel` / `bout` protocol override against Central Dispatch.
4. **Act IV — The Tape Loop & Final Broadcast:** `TemporalHypervisor` copy-on-write branch worlds (`branch`), `dilemma` tradeoffs, and `appeal` resolution across the three mutually exclusive transmissions.

---

## Tone & Meta Layer

- **Dry 1986 bureaucratic comedy:** SPINE-47 stores physical reality, human trust, and emergency overrides as flat 4-tuple relational facts. It treats existential crises as schema compliance issues (e.g., logging that an operator has stalled until a transient fact expires, or refusing a calibration command until its 4-digit code appears cleanly in row storage).
- **Serious stakes underneath:** Jokes come from the machinery and the crew's coping mechanisms, never from mocking the people waiting on the radio. The battery bank really is failing, and the Act IV transmission choice carries permanent human consequences.
- **Tied-in engine controls (`I` and `R`):**
  - **State Inspector (`I`):** In Act I, SPINE-47 emits a live diagnostic fact `OverrideCode(Spine47, 4719)` that scrolls off the status banner during a static burst; inspecting live facts with `I` (or cross-referencing Toby and the station logbook) surfaces the code cleanly. In Acts III–IV, inspecting NPC belief facts reveals hidden motivations before negotiations.
  - **Time-Travel Rewind (`R`):** Act IV weaponizes rewind as SPINE-47's slipping magnetic tape loop, and Track/Dilemma state notes when an operator "already rehearsed that apology" via branch worlds.

---

## Cast & Characters

| Character | Location (Act I) | Role & Voice | Core Dynamic (Acts I–IV) |
| --- | --- | --- | --- |
| **Operator** | Observation Deck (start) | Relief technician, player (`player Operator`) | Dry observer toggling between stage clicks, typed commands, and SPINE-47 quirks. |
| **Maren** | Generator Room | Chief electrical engineer; pragmatic, brusque, fiercely protective of Oakhaven Valley below | Owns diesel/bus stability; holds a red line against letting the valley sirens go unpowered. |
| **Toby** | Relay Hall | Night archivist; coffee-fueled, superstitious about SPINE-47's magnetic tape logs | Tracks coded frequencies and the missing Station 46 black-box tape. |
| **SPINE-47** | Relay Hall (prop/terminal) | 1986 telemetry & dispatch mainframe | Speaks in formal system notices; literally exposes engine behavior inside the fiction. |

---

## World Layout (4 Scenes in Act I, Expanding in Acts II–IV)

```text
  [ObsDeck: Observation Deck]  <--- East / West --->  [RelayHall: 640x180 Relay Hall]  <-->  [SpineScreen: Modal CRT]
                                                          |                        |
                                                   South  |                  North |
                                                          v                        v
                                               [GenRoom: Catwalk]          [RadioBooth: Radio Booth]
                                                          |
                                                    East  |
                                                          v
                                               [BatteryBay: Trench]
```

Five spatial rooms (`ObsDeck`, `RelayHall`, `RadioBooth`, `GenRoom`, `BatteryBay`) plus one full-screen `HudHidden` telemetry scene (`SpineScreen`) link via bidirectional `exit` markers for stage clicks AND standard directional commands (`north`/`south`/`east`/`west`, `n`/`s`/`e`/`w`, `go <place>`), with `console`/`telemetry screen` opening `SpineScreen`.

---

## Visual Art & Palette Architecture (`make_art.py` + `art.bespoke`)

Every backdrop is a procedural RGBA PNG sharing one unified palette with unique opaque RGB values (`..` reserved transparent) and 4 60 Hz `cycle` animations:

- **`ObsDeck`, `RadioBooth`, `GenRoom`, `BatteryBay`, `SpineScreen`:** `320x180` frames.
- **`RelayHall` (`640x180`):** Wide scrolling hall panning to follow the player across `SpineTerminal` and `Logbook` (`camera` pan on first entry).
- **Layer masks & heights:** `*_layers.png` masks (`behind` in blue, `no-go` in red, `trigger` in green) drive depth occlusion, obstacle routing, `FrostVent` arrival triggers, the raised `Catwalk` in `GenRoom` (`height 8`), and the recessed `CoolingTrench` in `BatteryBay` (`height -6`).
- **Character sheets & close-up portraits:** 8-frame `24x20` sprite sheets (`Operator`, `Maren`, `Toby`) provide directional walks and `talk:` animation loops; five animated `48x24` (`24x24` frames) portrait sheets drive `96x96 px` `Portrait(...)` dialogue insets (`Operator`, `Maren`, `Toby`, `Spine47`, `Dispatch`).
- **Lighting shifts & fades (`D-299`):** `fade 10` room transitions, `shade Brownout` dimming slate geometry until `PowerStable(RelayHall)` restores Bus B, `palette ThermalAlert` amber-red tinting during active Battery Bay overheating, and `palette AuroraPeak` for Act IV transmission.
- **`g1..g5` (`every 5`):** Phosphor-green CRT oscilloscope waveforms and terminal traces.
- **`a1..a5` (`every 4`):** Amber warning beacons, fuse panel glow, and filament warmth.
- **`s1..s5` (`every 7`):** Geomagnetic aurora curtains and horizontal blowing alpine snow.
- **`r1..r4` (`every 9`):** SPINE-47 tape-reel rotation glint and vertical relay rack activity LEDs.

Art lives in `scenarios/signal_47/art/*.png` and remains directly editable pixel-by-pixel in BeSpoke Studio's Art Editor.

---

## Procedural Audio Direction (`music.bespoke`)

Custom `instrument` patches (all Studio Music Tracker editable, zero audio asset files):

- `AlpinePad` (`fm`, `algorithm additive`): Slow-blooming icy chord pad for exterior wind and tension.
- `TapePulse` (`fm`, `algorithm fm`): Tight analog-computer bassline evoking spinning 9-track tape reels.
- `AuroraBell` (`fm`, `algorithm fm`): Crystal harmonic chimes triggered by geomagnetic flares and signal lock.
- `ShortwaveLead` (`sid`, `wave pulse`, slow PWM + low-pass sweep): Singing C64-style carrier lead for radio tuning themes.
- `ThermalBass` (`sid`, `wave saw`, low-pass filter sweep): Pulsing synth bassline for the Battery Bay thermal cascade.
- `BeaconBrass` (`fm`, `algorithm fm`): Warm brass lead backing the final Act IV transmission broadcast.

Tracked interactive scores (16th-note grid editable in Studio, using `!Name` marks, `leave at mark`, `jump`, dynamic `while` layers, and conditional `fade` targets):
- `StationHum`: Relay Hall, Observation Deck, Generator Room, and `SpineScreen` underscore (`AlpinePad`, `TapePulse`, `AuroraBell`, with `drums` entering at `!BarA`/`!BarB` once `PowerStable(RelayHall)` holds, rising tempo on `CalibrationCleared`, and transposing on `ActTwoComplete`).
- `StormBand`: Radio Booth high-altitude shortwave score (`ShortwaveLead`, `TapePulse`, `AlpinePad`, with `!Carrier -> !Open` loop hold and conditional `drums` gated on `CalibrationCleared(Spine47)`).
- `ThermalSurge`: Battery Bay cooling crisis theme (`ShortwaveLead`, `ThermalBass`, `AlpinePad`, looping `!Spike -> !Rack` with `drums` and world-clock `MusicAt(ThermalSurge, Spike)` screen thumps while `!ThermalCooled(BatteryBay)`, dropping to calm `!Cooldown` tempo once cooled).
- `FinalBroadcast`: Act IV finale underscore played on broadcast commit (`BeaconBrass`, `AuroraBell`, `TapePulse`, `AlpinePad`, drums, transposing at `!Chorus` on `EndingSplit(Operator)`).

---

## Act I Vertical Slice (Milestone 1 — Implemented)

**Goal (`LockSignal47`):** Get Relay Station 47 back on the air and decode the storm's first transmission.

1. **Step 1 (`PowerStable(RelayHall)`):** Collect the `SpareFuse` from the Observation Deck (or inspect Maren's stalled diesel panel), speak with `Maren` in `GenRoom`, and install/flip the `BreakerPanel` (`use fuse on breaker` / `flip breaker` / stage `Use` on `BreakerPanel`).
2. **Step 2 (`CalibrationCleared(Spine47)`):** With bus power stable, `Toby` in `RelayHall` unlocks the `SpineTerminal` prompt. Consulting `SpineTerminal` writes `OverrideCode(Spine47, 4719)` as a transient diagnostic and deadpan invites you to inspect row storage (`I`) or read the `Logbook`; enter `override` / `use terminal` (or talk to SPINE-47 with the code known) to clear the calibration lockout.
3. **Step 3 (`ActOneComplete(Operator)`):** Step north into `RadioBooth` and tune the `Transceiver` (`tune transceiver` / click `Transceiver`). With clean power and cleared calibration, Signal 47 locks onto all three emergency bands at once — setting up Act II's failing battery thermal grid.

---

## Milestones

- **Milestone 1 (Complete, Act I: Calibration and the Storm):** `DESIGN.md`, `make_art.py` (`ObsDeck`, `RelayHall`, `RadioBooth`, `GenRoom` 320x180 palette-cycled PNGs), modular Act I scripts (`main.bespoke`, `art.bespoke`, `music.bespoke`, `dialogue.bespoke`, `puzzles.bespoke`), diegetic `[I]` override fact puzzle, and headless playthrough verification.
- **Milestone 2 (Complete, Act II: The Thermal Grid):** Added the 5th room (`BatteryBay`) east of `GenRoom` with `battery_bay.png`, custom SID patch `ThermalBass` and score `ThermalSurge`, 6x1 cellular `grid ThermalRack`, reactive `when` heat cascades, forgiving 35-tick `CoolantChilled` TTL expiry (`when BrineCan forgets CoolantChilled:`), zero-dead-end `ResetSwitch`, and `ShuntLever` completion (`ActTwoComplete(Operator)`).
- **Milestone 3 (Complete, Act III: Voices on the Band and Adversarial Metric):** Added `Duty` / `Trust` / `Truth` axes, `red lines` and backing `decision` rules (`MarenSirenRule`, `TobyArchiveRule`) governing how adversarial vs. collaborative `Maren` and `Toby` are, live stance `dilemma` evaluations (`MarenStand`, `TobyStand`) with appeal drift and non-destructive re-arming, `AmpKey` and Station 46 `Tape46` decoding, and the `DispatchOverride` `duel` / radio lockout showdown (`ActThreeComplete(Operator)`).
- **Milestone 4 (Complete, Act IV: Tape Loop Finale, Studio Example, and Standalone Page):** Added native `branch TapeLoop` (120-tick copy-on-write magnetic tape loop with `carry LoopCollapsed(Operator)` and `keep` cross-branch telemetry), `BroadcastTalk` / `CommitTalk` dialogue menus, four endings (`EndingMedevac`, `EndingOakhaven`, `EndingStation46`, and secret `EndingSplit`), sixth custom FM patch `BeaconBrass` + finale score `FinalBroadcast`, `signal_47` in `studio/examples.json`, and packed standalone browser build `site/signal-47.html`.
- **Milestone 5 (Complete, 1.8 & 1.9 Showcase Expansion, Phase 71):** Upgraded all five rooms with PNG `*_layers.png` (`behind`, `no-go`, `trigger` `FrostVent`), `walk area` floor polygons, `walk to` prop targets, `scale` gradients, raised `GenRoom` `Catwalk` (`height 8`), recessed `BatteryBay` `CoolingTrench` (`height -6`), `640x180` camera-panning `RelayHall`, 8-frame character sprite sheets with `talk:` loops, animated `24x24` `Portrait` close-ups (`96x96 px` dialogue insets), `HudHidden` `SpineScreen` modal CRT console, context-specific `verbset RelayVerbs`, dynamic `InParty` & `Usable` crew teamwork (`Maren`, `Toby`), `Shaded`/`Palette` lighting shifts, `shake screen`, mid-dialogue staging, companion `act` choreography routines (`MarenBusCheck`, `TobyReelCheck`), and interactive `!Mark`/`jump`/`while`/fade scores.
