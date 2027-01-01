# Release Hand-Test Pass

Release verification on Linux, in Firefox and Chromium, and on the uploaded showcase. Automated suites are in [TESTING.md](../TESTING.md); headless checks supplement the play and listening pass. Roadmap items: P34-07, P42-03, and P48-05.

Work through the sections in order. Each step says what to do and what you should see or hear. Tick the box, or write the failure in the results table at the end. A failure does not stop the pass: note it and move on, unless it blocks the steps after it.

Time: about four hours for everything, or about ninety minutes for sections 1, 2, 6, and 8 alone.

## 0. Prerequisites

- Linux x86_64 with Zig 0.17.1, Python 3, Node.js 24, and SDL2 (`libsdl2-dev` or your distribution's equivalent).
- Speakers or headphones. Set the volume low before the first sound check.
- Firefox and a Chromium-based browser (Chrome, Chromium, or Edge). The desktop app's browser pane refuses service workers, so use a real browser for section 7.
- For section 9: a GitHub account and a new empty repository you are willing to push a sample game to.
- For section 8: access to your Neocities account, to upload `dist/site/` by hand.
- For final sign-off, use a clean checkout and write the candidate commit in the results table. For a preliminary pass, record the branch, base commit, and whether the tree has local changes.

## 1. Automated Baseline

Run these first, so that a hand-test failure cannot be a build that was already broken.

```bash
python3 tools/check_docs.py
zig build test
zig build test-conformance
zig build test-fuzz --test-timeout 10s
zig build wasm wasm-proofs harbour && node tools/wasm_smoke.js
python3 tools/build_site.py --check
python3 tools/check_web_budgets.py
python3 -m unittest discover -s tests
zig build test-template
```

- [ ] `check_docs.py` reports 0 errors.
- [ ] `zig build test`, `test-conformance`, and `test-fuzz` pass with the counts in HANDOFF's Verified table.
- [ ] The smoke check prints `ok` for every deck, feature query, and `bespoke-proofs.wasm audio`.
- [ ] `build_site.py --check` and `check_web_budgets.py` are clean, and the unit tests pass.
- [ ] `test-template` passes (about a minute).

Then build the binaries the rest of the pass uses:

```bash
zig build && zig build proofs
```

## 2. Desktop Proofs

Start each proof with `zig-out/bin/bespoke-proofs --<flag>`. Before playing one, run it once with `--headless </dev/null` and read its last lines: that is the ending the window should reach.

### 2.0 The game menu on the desktop (about five minutes)

The pause part passed for 1.16.0 (maintainer, 2026-12-23). The menu (P76-02) has not been played by hand.

1.15.1 left a desktop player paused with no way on, and no automated check saw it. Play this in a real window, with sound:

```bash
zig build && zig-out/bin/bespoke run scenarios/signal_47/main.bespoke
```

- [ ] The window opens on a card reading "Signal 47", over a dim, still room, with no music (P76-07). It lists Start, Sound, Help, and Quit; Continue comes first once a slot is saved. Esc and P leave it up. Pick Start: the room and the music go.
- [ ] Press P while the room is moving and music plays. The menu opens, headed "Paused"; the room and the music stop. It lists Resume, Save, Load, Restart, Sound, Help, and Quit, and no State.
- [ ] Press P again. The room and the music go on, with no other key pressed.
- [ ] Press P, save to slot 2, and read "[Game saved.]". Save to it again: it asks first. Resume; the game goes on.
- [ ] Pick Sound. The music plays while this page is open. Lower Music with the left arrow and Effects with the mouse: each changes alone, and each step clicks at the effects volume. At no cells it is silent.
- [ ] Turn the sound off and on with its switch: silence, then the same volumes. Close the menu; the music goes on from where it stopped.
- [ ] Quit and run the game again: the volumes are as you left them.
- [ ] Pick Restart, then Restart again. The game is back at its start and running, and slot 2 still loads.
- [ ] Play for a few seconds, press P, and load that slot. The game goes on from the save without F8 or Space.
- [ ] Quit and run the game again. Continue loads the newest save and the game runs on.
- [ ] Press F5, play on, then press F9. The game goes back to the F5 moment and keeps running.
- [ ] Stay in the Observation Deck for thirty seconds. The music comes round every ten seconds with no stumble on the first beat.
- [ ] Play to an ending (the [medevac route](demo-playtest.md#signal-47-medevac-route) is the shortest). The finale starts, input is held for eight seconds, and the ending card comes up with a closing sentence, Undo, Restart, and Load; the music plays on under it (D-391). Undo goes back to before the broadcast.
- [ ] With no menu or console open, press Space, N, and R. The clock neither pauses, steps, nor rewinds.
- [ ] Open the console with `` ` ``, type `open trap` and press Enter. The P in the words does not open the menu.

### 2.0b T.R.S. on the same engine (about ten minutes, P76-10)

From `../trs_bespoke/`, which has to build and play on the candidate without the engine repository's help:

```bash
zig build test && zig build run
```

- [ ] The window opens on a card reading "T.R.S.: Trauma Response Simulator". Start, pick a face, and give a name.
- [ ] Turn on the computer and play a session to its ending. The questions sit in the middle of the room, and the Case File is filed.
- [ ] With a question open, press P, save, resume, answer, and load. The same question is back, with the stats it had.
- [ ] Quit and run it again. Continue loads the save, and the face, the name, and the Case Files are kept.
- [ ] `zig build web`, pack the page as the README says, and play a session on a phone by touch: the questions, the verbs, and typing LOOK AT ME all work from the panel under the picture.

### 2.1 Controls every proof shares

| Key | Action |
| --- | --- |
| Left click | Walk to a mark, or use the current verb on what you clicked |
| Right click | Cycle the verb |
| Space | Pause and resume |
| N | Step one tick while paused |
| `-` and `=` | Slower and faster |
| R | Rewind |
| Left and Right arrows | Scrub the timeline one tick |
| F1 or D | Debug overlay |
| P | Game menu (Resume, Save, Load, Sound, Help, Quit, and State with the developer HUD) |
| F2 / F3 | Open the menu on Save / Load |
| F5 / F9 | Quick save / quick load |
| `` ` `` or Tab | Console (C also opens it, unless the proof uses C) |
| 1 to 9 | Answer an open dialogue |
| Esc | Dismiss a dialogue, or quit |

A proof's own keys come first, so a proof that binds D or C hides the debug or console shortcut on that letter. Use F1 and `` ` `` there.

### 2.2 Each proof

For every proof: reach the ending, then check the shared items in 2.3 at least once across the set.

| Flag | Proof's own keys | What to check |
| --- | --- | --- |
| `--tavern` | none | The Guard patrols, the Bard's lute charms him, the Cat takes the Cheese while he is distracted. Rewind mid-heist and watch it replay identically. |
| `--spitting-contest` | C conch, D treacle cider, P pegs, S spit | Each key's effect shows on stage and in speech; the winning spit needs all three plus the wind. In this proof C, D, and P replace the console, debug, and menu keys; `` ` ``, F1, and F2 still open them. |
| `--borrowed-beard` | I inn, Y yard, O office, 0 gather, 1 to 8 steps | Scene changes redraw the room; the disguise combines across three scenes; Purser Wick hands over the berth ticket. |
| `--sword-fighting` | D duel Bosun Pike, G duel Old Gannet, H duel Dory Quill, C duel Mistress Vell, T talk to the barkeep, W wait 50 ticks | Answer barbs or throw your own with 1 to 9; a joke loses the round on purpose, which hands the fencer a new barb to throw. Each launch deals the fencers different barbs and comebacks. Whoever wins a round attacks next; an opponent who parries your barb teaches you that comeback; a lost duel ends with the opponent's victory line; a repeated question tires the barkeep. |
| `--village` | S theft, F feast, G tip | Six villagers run their own days. After S, a witness talks, rumours spread, and the Sheriff arrests someone, with no key presses in between. |
| `--lamp-point` | L Lamp Point, W Wreckers Cellar, 1 to 4 steps | Cudgel shoves Tamsin down on the way to the hatch until his rope is caught on the anchor. |
| `--three-tides` | 1 to 4 switch character | Items sent down the Tide Well arrive in the other era; felling the tree in 1712 frees Juno in 2112. |
| `--weathercock` | V follow the current; walk the attic stairs and the hill road | The borrowed month's countdown runs; the note must be taken from the post box before Hester Quill takes it; closing the loop merges the branch back; letting it run out tears the month away. |
| `--bell-tower` | C D E F G A B notes, Backspace clears | Notes sound and show on the distaff; a four-note draft weaves its effect; played backwards it does the opposite. |
| `--grog` | 1 pour A to B, 2 pour B to C, L unlock | Cups visibly degrade; a late pour spills; enough grog at the lock dissolves it. |
| `--saltmarket` | 1 Cunning, 2 Muscle, 3 Crew, T talk, S solve | Choosing a path locks the rival gates and prunes the dialogue. Play each of the three paths once. |
| `--grid` | 1 fill, 2 torch, 3 throw | Fire spreads on the grid, smoke follows, and water flows back down the corridor and puts it out. |
| `--observatory` | 1 search, 2 take, 3 read, 4 present or talk; Enter opens the command bar | Staff walk their routines and intercept you. Type commands (`go to the archive`, `take the slip`, `present the slip to the rival`); Up and Down recall history; an ambiguous noun asks which you meant. |
| `--long-gallery` | `Q` watch Locked Studio, `G` lantern/door, `B` bell, `F` light fire | Toggling into the watched Locked Studio captures Corin without moving Audra; lantern, bell, and fire clues converge to open the studio door. |
| `--valerius` | 1 to 4 appeal / trial steps | Valerius weighs Justice, Mercy, and Loyalty across four trials; red lines veto forbidden outcomes; learned values teach and sway appeals. |
| `--lamplighter` | 1 to 5 steps, Enter or clicks on art areas | Imported PNG backdrops and sprites draw the streets; clicked props use pixel areas, and the three lamp looks track story state (`Lit`, jackdaw nest, nightfall). |
| `--word-foundry` | LOOK Bellows/ColdHearth/PatternBook, USE Crucible, W Known words, Enter `combine forge ember bolt` | Compiles spellbook vocabularies (`Word`, `Power`, `Element`, `Form`) and casts resolved three-word spells gated by discovery. |
| `--cinder-table` | G Next round, LOOK TallyBoard | Evaluates private hands and scored decisions with deterministic tie-breaking and rising triggers. |

### 2.3 Shared features (check each in at least one proof)

- [ ] **Window scaling:** resize the window and maximise it; the stage scales without stretching text off screen.
- [ ] **Verbs:** right click cycles all five verbs; the cursor label follows.
- [ ] **Player's pause (D-381):** in `bespoke run` without `--dev-hud`, P opens the menu and the clock and music stop; closing it resumes both. Loading a save leaves the game running.
- [ ] **Pause and step:** Space pauses; N advances exactly one tick (the tick counter moves by 1).
- [ ] **Speed:** `-` and `=` change the speed; the HUD shows the change.
- [ ] **Scrub:** pause, scrub back ten ticks with Left, then forward with Right. The stage replays exactly. Scrub back, then act: the future timeline is truncated and a new one starts.
- [ ] **Rewind:** R rewinds and the run replays the same way.
- [ ] **Saves:** F2, save to a slot; the slot shows a small colour thumbnail of the stage. Play on, then F3 and load it: the stage returns to the saved moment. Repeat with F5 and F9.
- [ ] **Temporal save (`--weathercock`):** save while the branch is live, play on past the collapse, load. The countdown, branch facts, and primary facts agree with the moment of the save.
- [ ] **State inspector:** with the developer HUD on, P, then State. Arrows select, Enter centres, Backspace goes back, Home resets, F cycles the relation filter, and E toggles `#` engine bookkeeping relations (`D-180`). Esc resumes play; the inspector never saves or loads.
- [ ] **Console (`--tavern`, `--spitting-contest`, `--village`, and `bespoke run`):** `` ` `` opens it; `help` lists the commands; `facts` lists the live world; `remember Carries(Cat, Cheese)` changes the stage on the next tick; `forget` undoes it.
- [ ] **Party HUD (`--three-tides`):** portraits show, and 1 to 4 switch the active character.

## 3. Listening Pass

Do this on real speakers or headphones, at low volume first.

- [ ] **Music:** every proof plays its own track; scene changes crossfade instead of cutting.
- [ ] **Effects:** clicks, pickups, the conch (`--spitting-contest`), sword clashes (`--sword-fighting`), and the sizzle (`--grog`, `--grid`) sound once per action, without clipping or crackle.
- [ ] **Distaff (`--bell-tower`):** C to B play rising pitches; a woven draft plays its stinger.
- [ ] **Script scores:** `zig-out/bin/bespoke run scenarios/scripts/night_watch.bespoke` moves through Calm, Chase, Calm, Wind, Calm; each change is audible and the loop point is seamless.
- [ ] **Silence:** pausing stops nothing it should not (music may hold); quitting leaves no hanging note.
- [ ] Write down anything harsh, too loud, or out of tune, with the proof and tick.

## 4. Stock Runner and Scenarios

```bash
zig-out/bin/bespoke check scenarios/scripts/tavern_heist.bespoke
zig-out/bin/bespoke run scenarios/scripts/tavern_heist.bespoke
zig-out/bin/bespoke run scenarios/scripts/guard_patrol.bespoke
zig-out/bin/bespoke run scenarios/scripts/night_watch.bespoke
```

- [ ] `check` reports no errors.
- [ ] Each script runs in a window; speech banners appear and fade; dialogue answers work with clicks and number keys.
- [ ] The command bar (Enter) accepts a typed command for the first routine's actor.
- [ ] `bespoke compile scenarios/scripts/tavern_heist.bespoke -o /tmp/th.bspk`, then `bespoke run /tmp/th.bspk`, plays the same as the script.
- [ ] Follow one walkthrough in [`docs/AUTHORING.md`](../AUTHORING.md) by hand, typing the script yourself. The guide's quoted output matches what you see.

## 5. Starter Template (Linux)

In a scratch directory outside the repository:

```bash
<repo>/zig-out/bin/bespoke init demo --engine <repo>
cd demo
zig build test
zig build run
zig build -Dbundle -Doptimize=ReleaseSafe
zig build web && node web/smoke.js
```

- [ ] `init` refuses to run again over the existing `demo`.
- [ ] Tests pass; `zig build run` opens a window and the Keeper speaks with choices.
- [ ] The bundled executable runs from another directory with `scripts/` absent.
- [ ] Serve `zig-out/web/` with `python3 -m http.server`, open it in a browser, click a mark, answer a dialogue, and press Sound: on.

## 6. Browser Builds

### 6.1 The manual

- [ ] Open `docs/manual.html` from `file://` in Firefox and in Chromium. Search finds an entry and section navigation works. The simulator lives on the showcase (D-047).

### 6.2 The showcase page

Open `site/index.html` from `file://`, then again over HTTP (`python3 -m http.server -d site`), in both browsers.

- [ ] Open both games under More games. The Sunken Vault opens at the Keep Courtyard. The Harbour leaves the clock stopped before Start. With the map closed, start the watch, enter `read tide board`, then `go forward`. The transcript reports the tide and the Watch office.
- [ ] Every gallery card opens its proof's own page, and each page loads with no console errors (open the developer tools).
- [ ] All nineteen proof pages load their deck: Tavern, Spit, Beard, Village, Lamp Point, Three Tides, Grog, Barbs, Saltmarket, Copper Weathercock, Bell Tower, Castle Fire Escape, Larkspur Observatory (Enter opens its command bar), Valerius and the Bread, The Lamplighter's Round, The Long Gallery, The Word Foundry, The Cinder Table, and The Tide Beacon.
- [ ] In each page: S plays a solve step and the stage advances; verbs fire on a click; a dialogue answers to number keys; H steps through available hints on Observatory (and Valerius / Harbour); each proof plays its own unique audio arrangement.
- [ ] Saltmarket: choosing a way in with 1, 2, or 3 locks the others.
- [ ] Copper Weathercock: the tick counter never runs backwards; a rewind across the collapse brings the branch back.
- [ ] Bell Tower: act on something, then C to B notes; the DISTAFF line shows notes, reach, and target, and the tower rings.
- [ ] I opens the inspector over the stage, paused; its keys match the desktop's; closing resumes.
- [ ] AUDIO on: music and effects play; AUDIO off: silence.
- [ ] Fire Escape: the three buttons fill, light, and throw water; the door survives when the water arrives in time.
- [ ] The three diagrams render in light and dark mode.
- [ ] **Phone width:** in responsive mode at 375 px, nothing scrolls sideways; the canvas fits; tabs remain usable. Try a real phone if you have one: on Signal 47, the text and buttons under the picture (P76-05) open the menu, pick a verb, answer a choice, and bring up the keyboard to type, and a tap on a door in the picture walks to it.
- [ ] Leave a deck running for ten minutes; the page stays responsive and memory in the task manager does not climb without limit.

## 7. Export and Offline Caching

```bash
python3 tools/deploy_site.py export --site-url https://<your-site>.neocities.org/
python3 -m http.server -d dist/site 8000
```

- [ ] Open `http://localhost:8000/` in Chromium. Developer tools, Application, Service Workers: `sw.js` is activated.
- [ ] Stop the server, reload: the homepage and Harbour still load from the cache. Start the watch and play by parser.
- [ ] Restart the server, change nothing, export again, reload: no second cache appears. After a rebuild that changes the page, the old cache is replaced.
- [ ] View the page source: the OpenGraph and Twitter tags name your site URL.

## 8. Neocities Release

Maintainer only (D-074, 2026-11-21): agents skip this section and do not report it as open.

The maintainer uploads the complete export from section 7 by hand, including all standalone proof pages, and places the manual at `docs/manual.html` (D-074, D-086, D-094).

- [ ] After uploading, open each showcase route listed in `studio/examples.json` (P66-04). Each loads the expected game, proof, or synth showcase.
- [ ] Open the live site in a private window. The Harbour plays, the service worker activates, and audio plays after a click on a proof page.
- [ ] The Manual link in the page header opens the manual. Upload `docs/manual.html` to `docs/manual.html` on the site: the export does not include it (Q-007).
- [ ] Share the URL in a link preview (a chat app, or an OpenGraph checker): the title and description show. The export adds no preview image, so none is expected.

## 9. macOS

The engine has Linux CI. The generated starter project also defines separate GitHub Actions jobs for Linux, macOS, and the web build. These checks cover the starter workflow, not extra target platforms for the engine release. Windows is not a release target until a Windows contributor maintains it (D-143).

1. Generate a project with `bespoke init` (section 5), `git init` it, commit, and push it to your new GitHub repository.
2. Open the repository's Actions tab and wait for the `build` workflow.

- [ ] The `native` job passes on `ubuntu-latest` and `macos-latest`.
- [ ] The web job passes and its smoke check runs.
- [ ] If you have a Mac: clone the engine, run `zig build test` and one proof in a window, and note the result. If not, write "CI only" in the results table.

The generated workflow fetches the published tag in `BESPOKE_ENGINE_REF` (D-110). Record the actual pin when interpreting CI results. It only tests a candidate if that candidate is the engine revision the jobs check out.

## 10. Recording Results

Copy this table into HANDOFF's session log (the "Verified" table holds only the summary), fill it in, and date it.

| Section | Result | Notes (proof, tick, browser, OS) |
| --- | --- | --- |
| Commit tested | | |
| 1. Automated baseline | | |
| 2. Desktop proofs (16 windowed, 2 headless) | | |
| 2.3 Shared features | | |
| 3. Listening | | |
| 4. Stock runner | | |
| 5. Starter template | | |
| 6.1 Manual | | |
| 6.2 Showcase (Firefox / Chromium / phone) | | |
| 7. Export and offline | | |
| 8. Neocities release | | |
| 9. macOS | | |

For each failure:

- A defect with a clear fix becomes a fix with a check that fails without it.
- Anything larger becomes a roadmap item with its origin (`found during P34-07`) and an acceptance line.
- A failure you cannot reproduce goes in HANDOFF under Corrections, with what you saw and where.

For P42-03 and P48-05, record every row, including partial checks and blockers. Keep the item open until its acceptance criteria are met.
