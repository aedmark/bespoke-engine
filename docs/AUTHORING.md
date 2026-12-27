# Authoring Guide

This guide teaches you to write a BeSpoke game: scenes, dialogue, and reactive puzzles, and the Zig host API underneath them. It assumes you can run a shell command. [`script_spec.md`](script_spec.md) is the complete syntax reference; this guide is the order to learn it in. [`API.md`](API.md) is the supported Zig API contract. [`GLOSSARY.md`](GLOSSARY.md) defines the terms (fact, routine, cue, rule, mark) in plain language.

Every ```` ```bespoke ```` block below is a whole script, and `zig build test` compiles each one and plays the three walkthroughs (`src/authoring_guide_test.zig`, D-064). Fragments are fenced as `text`.

## 1. Start a project

Build the engine once, then generate a project beside it:

```bash
zig build
./zig-out/bin/bespoke init harbour
cd harbour
zig build test
zig build run
```

`bespoke init` writes a standalone Zig project (D-063):

| Path | What it is |
| --- | --- |
| `scripts/main.bespoke` | The starter story; edit it |
| `src/main.zig` | A host that runs the script in a window, or headless with `--headless` |
| `src/game_test.zig` | Tests that compile the script and check its story; add one per puzzle |
| `src/web.zig` | The browser version's host |
| `web/index.html` | The game's page: its title, words, and style; `zig build web` builds the engine's page script into it (`P76-04`, `D-386`) |
| `web/smoke.js` | A check of the browser build in Node |
| `.github/workflows/build.yml` | CI: tests and release builds on Linux and macOS, and the browser build |
| `build.zig`, `build.zig.zon` | The build; the engine is a relative path dependency |
| `LICENSE-BeSpoke` | The BeSpoke MIT notice for the engine and copied starter files |

Pass `--template text` (`bespoke init <name> --template text`) for a turn-based parser adventure with a transcript, command field, hint button, and optional animated room picture (`P49-02`, `D-191`).

No project-wide license is generated. Choose a license for your own contributions and keep
`LICENSE-BeSpoke` with distributions that include the engine or substantial portions of it (D-120).

The loop while writing is: edit the script, `bespoke check` it for syntax and compiler validation, run it headless to read what happens, then add a test for anything the story depends on.

```bash
bespoke check scripts/main.bespoke
bespoke compile scripts/main.bespoke -o game.bspk
zig build run -- --headless --ticks 80
```

In a `bespoke init` project, `image ... from "art/..."` and `include "scripts/..."` paths resolve from the project root consistently across `bespoke check`, `bespoke compile`, `bespoke run`, `zig build`, and BeSpoke Studio (`D-256`). Pass `--root <dir>` when running or compiling a script from outside its project folder, and pass `--no-audio` on desktop runs without an audio daemon. Both `bespoke check` and `bespoke compile` write failure diagnostics to `stderr`, exit with status 1, and point a caret at the offending token with an optional `help:` suggestion.

```text
scripts/main.bespoke:2:3: error: unexpected statement 'wiat 1'
    wiat 1 ticks
    ^
  help: did you mean 'wait'?
```

A headless run prints each line spoken, each change of scene and music, and each set of choices offered, with its tick. The window runs the same script at 20 ticks a second.

To share the game, `zig build -Dbundle -Doptimize=ReleaseSafe` builds one executable with the compiled script inside, and `zig build web` builds a browser version into `zig-out/web/` (D-066). The project's README lists the platform requirements.

### Change the page

Edit `web/index.html` for the title, the words, and the style. The engine's script finds the page's parts by their `id` and leaves out what the page leaves out: remove the button with `id="sound"` and there is no sound button. [The page script](API.md#the-page-script) lists the parts, and the touches a page may add in a script of its own, such as quieter sound:

```html
<script>
window.bespokePage = {
  mix(audio, node) {
    const quiet = new GainNode(audio, { gain: 0.3 });
    node.connect(quiet);
    return quiet;
  },
};
</script>
<script data-bespoke="harbour.wasm"></script>
```

On a phone the picture's own words are too small to read, so the script shows them again beneath it, with buttons for a finger and a field for typing (`P76-05`, `D-387`). You write nothing for this. To match your page, give `#phone-panel`, `#phone-panel button`, and `#phone-panel input` your colours, and use `.bespoke-phone` for what should differ on a phone, such as a line about the mouse to hide. Try it by narrowing the browser's window.

### Move an older page to the engine's script

A page made before `bespoke page` holds its own copy of the script and keeps working. To move it over:

1. In `web/index.html`, replace the page's `<script>` with `<script data-bespoke="<name>.wasm"></script>`, where `<name>.wasm` is the file the old script fetched. Keep the elements' ids.
2. In `build.zig`, take the `web` step and the `engine_tool` helper from a project the new engine makes with `bespoke init`. They run `bespoke page` in place of copying the page.
3. A text game's `src/web.zig` may add the `loaded` function and `.on_load = loaded` from a new project's, so its transcript says when the menu loads a game.
4. Run `zig build web` and `node web/smoke.js`, then play the page.

### Bringing a 1.x script to 2.0

2.0 keeps one spelling for each form ([the list](script_spec.md#key-grammar-notes)). `bespoke check` stops at the first old one; the command below rewrites them all:

```bash
bespoke upgrade scripts/main.bespoke --dry-run
bespoke upgrade scripts/main.bespoke
```

The first lists the changes. The second makes them, in the script and every file it includes, only when the game still compiles to the same package. Comments, spacing, and line endings stay. Name the main script: a file that only makes sense inside another cannot be checked alone. If the script has another mistake, the command reports it and changes nothing; fix that and run it again.

Then read what the upgrade leaves to you: a game with no `log:` line now clears its message log after ten seconds, so add `log: stays` if the log should always show ([The opening and the ending](#the-opening-and-the-ending) covers the title and ending cards, which every drawn game now has).

## 2. The model in five terms

| Term | What it is | Written as |
| --- | --- | --- |
| Entity | A named thing: a person, a prop, a mark, a scene | `entity Lamp`, or listed in a `scene` block |
| Fact | A row `(subject, relation, object, expires_at_tick)` in the World | `remember Carries(Hero, Key)`, `forget Carries(Hero, Key)` |
| Routine | An actor's script, paused by `wait` and `walk` | `routine Patrol(Guard):` |
| Cue | An event with an actor and up to two targets, answered by a handler | `on cue TalksTo(Hero, Pilot):` |
| Rule | A handler that runs when facts start or stop holding | `when Lit(Lantern):`, `when Lantern forgets Lit:` |

Everything a game remembers is a fact, including the open dialogue, the chosen music, and agenda progress. Saving, rewinding, and the state inspector therefore cover the whole story with no extra work.

Time is a whole-number tick. `wait 20 ticks` and `remember X for 20 ticks` count ticks; nothing in a script reads a clock. A cue fired during a tick is handled on the next one, and a rule sees facts as they stood at the end of the previous tick, so order of declaration never changes an outcome.

Names of things start with a capital letter; a lowercase name is a variable, and the compiler refuses one that nothing binds (D-161). A state word after `is` is the capitalised relation: `Lamp is lit` is `Lit(Lamp)`. A relation declares its argument names only for the reader; `relation Carries(holder, item)` and `relation Carries(a, b)` are the same relation.

```bespoke
# Facts: plain, timed, and property relations.
entity Hero, Lamp, Key
relation Carries(holder, item)
relation Lit(lamp)
property Mood(who, feeling)
entity Calm, Wary

remember Carries(Hero, Key)
remember Lit(Lamp) for 40 ticks
remember Mood(Hero, Calm)

routine Day(Hero):
  wait 10 ticks
  # A property holds one object per subject: this replaces Calm.
  remember Mood(Hero, Wary)
  if Carries(Hero, Key):
    say Hero: "Still have the key."
  wait until not Lit(Lamp)
  say Hero: "Dark already."
```

## Find a feature by task

Each entry names a job, the form that does it, and where the full rules are. The scripts are whole and compile as written; the table beside each lists the other forms in the group. [`script_spec.md`](script_spec.md) holds the exact syntax.

### Decide

| How do I... | Write | Rules |
| --- | --- | --- |
| Test several things in one line | `if A and B:`, `if A or B:`, `if not (A or B):`; mixing `and` with `or` needs parentheses | [Statements and conditions](script_spec.md#statements-and-conditions) |
| Choose between three or more cases | `if A:`, then `else if B:`, then `else:` | [Statements and conditions](script_spec.md#statements-and-conditions) |
| Compare a number | `if Gold(Hero) >= 3:` (also `>`, `<=`, `<`; a Hero with no Gold fails all four) | [Statements and conditions](script_spec.md#statements-and-conditions) |
| Ask "at least N of these" | `if 3 of Clue(_, _):`, or `if 5 points of Clue(_, _):` to add the third slot | [Statements and conditions](script_spec.md#statements-and-conditions) |
| Leave a result to chance | `if roll 2d6 >= 8:`; `rewinds reroll` makes a rewound roll fall again | [Statements and conditions](script_spec.md#statements-and-conditions) |

Write `else:` for the opposite case. Two lines `if P:` then `if not P:` run both blocks when the first one changes P, and `bespoke check` warns where it can.

```bespoke
# Decide: several tests in one line, three or more cases, a count, a roll.
entity Hero, Lamp, Torch, Door, Key, Diary, Page
relation Carries(holder, item)
relation Lit(lamp)
relation Paid(who)
relation Clue(item, weight)

remember Carries(Hero, Key)
remember Clue(Diary, 3)
remember Clue(Page, 2)

on cue Uses(Hero, Door):
  if Carries(Hero, Key) and not Paid(Hero):
    say Hero: "The key fits."
  else if Lit(Lamp) or Lit(Torch):
    say Hero: "I can see the lock."
  else:
    say Hero: "Too dark to try."
  if 2 of Clue(_, _):
    say Hero: "Two clues is enough."
  if 5 points of Clue(_, _):
    say Hero: "The clues add up."
  if roll 2d6 >= 8:
    say Hero: "The lock gives."
```

### Words

| How do I... | Write | Rules |
| --- | --- | --- |
| Say different words for each state | `text Name:` with `if` rows and an `else:` row, then `{Name}` in a `say` | [Text blocks](script_spec.md#text-blocks-p73-03-d-338) |
| Answer a verb on a prop in one line | `respond Door:` with `Takes: "..."` rows, and `look Door: "..."` | [Verb responses](script_spec.md#verb-responses-p59-02-d-272) |
| Reuse one conversation for several people | `dialogue Ask(who):` and `talk Ask(Ines)` | [Dialogue blocks](script_spec.md#dialogue-blocks-p47-15-d-206) |
| Show lines in click-through boxes, or over the speaker's head | `speech: click`, `speech: timed`, or `speech: above` | [Speech boxes and balloons](script_spec.md#speech-boxes-and-balloons-p72-03-d-332-p72-04-d-352) |
| Break a line, or leave an empty row for a pause | `narrate "Fine.\n\nNot fine."` | [Line breaks](script_spec.md#line-breaks-p74-24-d-377) |
| Answer `look at me` and `hug me` | `look Hero: "..."`, and `on cue Hugs(Hero, Hero):` for `command Hugs: "hug <thing>"` | [Typed commands](script_spec.md#typed-commands-p26-01-d-057-d-260) |
| Keep the message log on screen, where it otherwise fades ten seconds after its newest line | `log: stays` | [Speech boxes and balloons](script_spec.md#speech-boxes-and-balloons-p72-03-d-332-p72-04-d-352) |
| Name the game on its opening card, or open without one | `title "Harbour Lights"`, or `title: none` | [Declarations and facts](script_spec.md#declarations-and-facts) |
| Centre dialogue and message cards in the stage | `cards: centred` | [Speech boxes and balloons](script_spec.md#speech-boxes-and-balloons-p72-03-d-332-p72-04-d-352) |
| Give a speaker a close-up | `portrait Operator: OperatorPortrait` | [Pixel art](script_spec.md#pixel-art-p46-03-d-152-d-155-d-166) |

```bespoke
# Words: one line for every state, one reply per verb, one dialogue for several people.
entity Hero, Ines, Pell, Lamp
relation Lit(lamp)
relation Asked(who)

scene Hall:
  cast: Hero, Ines, Pell
  props: Door
  marks: Steps, Gate

text LampState:
  if Lit(Lamp): "a lit lamp"
  else: "a cold lamp"

look Door: "A heavy oak door."

respond Door:
  Takes: "It is bolted to the wall."
  otherwise: "The door ignores you."

on cue Surveys(Hero):
  say Hero: "I see {LampState}."

dialogue Ask(who):
  speaker Hero
  say "Anything to tell me, {who}?"
  choice "Not now.":
    remember Asked(who)

on cue TalksTo(Hero, Ines):
  talk Ask(Ines)

on cue TalksTo(Hero, Pell):
  talk Ask(Pell)
```

### People and rooms

| How do I... | Write | Rules |
| --- | --- | --- |
| Hear only what is said in this room | `hearing: room` | [Hearing](script_spec.md#hearing-p73-06-d-343) |
| Send someone out by a door | `walk Guard through Door to Well` | [Statements and conditions](script_spec.md#statements-and-conditions) |
| Have someone act as a click would | `act TalksTo(Hero, Purser)` | [Acting as a click does](script_spec.md#acting-as-a-click-does-p64-05-d-311) |
| Replace the verb bar for a scene | `verbset Spirits:` with `verb` lines, switched on by `remember Verbs(Spirits)` | [What players read](script_spec.md#what-players-read-p48-09-d-163-d-179) |
| Lock input for a beat, or end the game | `hands off` and `hands on`; `game over "text"` | [Hands off and game over](script_spec.md#hands-off-and-game-over-p59-04-p59-05-d-274-d-275) |

```bespoke
# People and rooms: leave by a door, hear only what is said here, act like a click.
hearing: room
speech: click

scene Hall:
  cast: Hero, Guard
  props: Lever
  marks: Steps, Door

scene Yard:
  marks: Well, Gate

room Hall:
  mark Steps at 40 120
  mark Door at 200 120
  prop Lever at 120 100
  walkway Steps to Door
  exit Door to Yard at Gate

room Yard:
  mark Gate at 30 140
  mark Well at 250 140
  walkway Gate to Well
  exit Gate to Hall at Door

routine Rounds(Guard):
  say Guard: "Off to the yard."
  walk Guard through Door to Well

on cue Uses(Hero, Lever):
  hands off
  narrate "The floor tilts."
  hands on
```

### When something changes

| How do I... | Write | Rules |
| --- | --- | --- |
| React when a state ends | `when Wind stops blowing:` | [Reactive rules](script_spec.md#reactive-rules) |
| React when a state begins | `when Lamp is lit:` | [Reactive rules](script_spec.md#reactive-rules) |
| React when either of two facts holds | `when Carries(Wren, Crank) or Carries(Wren, CrankProp):` fires when the whole condition turns true, not once per side | [Reactive rules](script_spec.md#reactive-rules) |
| React when a timed fact runs out | `when Valve forgets Tampered:` fires on expiry only, never on `forget` | [Reactive rules](script_spec.md#reactive-rules) |

```bespoke
# Time and the end: react when something stops, end the game, keep dice from repeating.
rewinds reroll
entity Hero, Wind, Lamp
relation Lit(lamp)

when Wind stops blowing:
  say Hero: "The wind drops."

when Lamp is lit:
  say Hero: "Light at last."

on cue Jumps(Hero):
  game over "You fall a long way."
```

## 3. Walkthrough: a scene

A `scene` block declares a room and what is in it. `cast` are people, `props` are things to look at and use, and `marks` are the places people stand and walk between. Each cast member starts on the first mark of the first scene that lists it; an actor no scene lists starts on the script's first mark. `transition to scene X` changes the room the window shows, and the player goes with it, onto the first mark of X (D-208); the opening `transition` only picks the first room.

<!-- example: scene -->
```bespoke
# Walkthrough 1: two scenes, a wandering keeper, and an arrival rule.
scene Quay:
  cast: Hero, Pilot
  props: Bollard, Lantern
  marks: Steps, Pier, Office

scene Ferry:
  marks: Deck, Wheelhouse

relation Boarded(who)

transition to scene Quay

routine Errands(Pilot):
  loop:
    walk Pilot to Office
    wait 6 ticks
    walk Pilot to Pier
    wait 6 ticks

routine Arrive(Hero):
  walk Hero to Pier
  remember Boarded(Hero)

when Hero arrives at Pier:
  say Pilot: "Mind the gap."

when Boarded(Hero):
  transition to scene Ferry
```

What happens, tick by tick:

1. The top-level `transition` runs first, so the window opens on the Quay.
2. Every routine starts on its actor. `Errands` loops forever; `Arrive` walks the Hero to the Pier, which takes a few ticks, and then records `Boarded(Hero)`.
3. `when Hero arrives at Pier` fires on arrival. `say` shows its line in the window's banner and in the headless log.
4. `when Boarded(Hero)` fires once, when the fact starts holding, and changes scene.

Run it headless to read the story:

```text
[Tick   1] Scene: Quay
[Tick   4] Pilot: "Mind the gap."
[Tick   6] Scene: Ferry
```

To build out a scene:

- `walk X to Mark` plans a route over the marks and finishes when the actor arrives. `face X toward Y` turns one actor to another.
- `wait N ticks`, `wait until <condition>`, and `loop:` shape a routine. A routine that ends simply stops.
- `when X arrives at Mark:` reacts to any arrival; it is the usual way to make a place do something.
- A `grid` gives a room cells with fire, smoke, and water ([Grids](script_spec.md#grids)). An `agenda` sends one actor after another (section 6).

## 4. Walkthrough: a dialogue

A conversation is a cue handler. The player starts it with a typed command or a click, the handler speaks with `say`, and a run of `choice` statements offers options. Each `choice` may carry an `if` condition; an option whose condition fails is not offered, and when none is eligible the handler simply carries on.

<!-- example: dialogue -->
```bespoke
# Walkthrough 2: a conversation whose options depend on what the hero carries.
scene Quay:
  cast: Hero, Pilot
  props: Ticket
  marks: Steps, Pier

relation Carries(holder, item)
relation Paid(who)
relation Refused(who)

routine Wait(Hero):
  wait 1 ticks

on cue TalksTo(Hero, Pilot):
  say Pilot: "Crossing tonight?"
  choice "Show the ticket." if Carries(Hero, Ticket):
    remember Paid(Hero)
    say Pilot: "Step aboard."
  choice "I have no ticket." if not Carries(Hero, Ticket):
    remember Refused(Hero) for 20 ticks
    say Pilot: "Then come back with one."
  choice "Not yet.":
    say Pilot: "Suit yourself."

on cue TalksTo(Hero, Pilot, Ticket):
  say Pilot: "The office sells them."

on cue Takes(Hero, Ticket):
  remember Carries(Hero, Ticket)
  say Hero: "One ticket."

command Takes: "take <thing>"
```

How a player reaches it:

- **Typing.** The window's command bar opens with Enter. `talk to pilot` fires `TalksTo(Hero, Pilot)`, `ask pilot about ticket` fires `TalksTo(Hero, Pilot, Ticket)`, and `take ticket` fires `Takes(Hero, Ticket)` through the script's own `command` line. Articles and case are ignored, and only things in the player's room or carried by the player can be named.
- **Choosing.** The window draws the offered options; click one or press its number key, which works straight after a typed command while the bar is empty (D-142). The chosen body runs on the next tick, and the handler then continues after the whole set of choices.
- **The player** is the actor of the first routine in the script, here the Hero (D-064). Clicks on marks walk the player; typed commands act for the player.
- **The Pilot needs no routine.** Every cast member starts on the first mark of its scene, so a person who only talks can simply stand there (D-065).

Things to know:

- A handler runs for the exact names in its signature. `TalksTo(Hero, Pilot)` and `TalksTo(Hero, Pilot, Ticket)` are two handlers; the engine tries the most specific match first.
- `remember Refused(Hero) for 20 ticks` is a short memory: the Pilot forgets the refusal after 20 ticks.
- An option's `if` condition is read when the set is offered. Conditions may use `not`, `and`, and `or`; a condition that mixes `and` with `or` needs parentheses, such as `(A and B) or C` (D-335). Through 1.11 this line was untrue: a choice guard took one condition.
- The open set of choices is World state, so a save or rewind in the middle of a conversation restores it.
- A headless run prints the offered options but cannot answer them; tests answer with `VM.choose` (section 7).

An agenda starts a conversation from the other side: the Keeper walks to the Hero, and the engine fires `Intercepts`, which a handler answers like any cue.

```bespoke
scene Lighthouse:
  cast: Hero, Keeper
  marks: Door, Gallery

relation Investigated(who, place)
relation Warned(who)

agenda WarnOff:
  actor Keeper
  target Hero
  requires Investigated(Hero, Gallery)
  unless Warned(Hero)

routine Explore(Hero):
  walk Hero to Gallery
  remember Investigated(Hero, Gallery)

on cue Intercepts(Keeper, Hero, WarnOff):
  remember Warned(Hero)
  say Keeper: "The gallery is no place for visitors."
```

## 5. Walkthrough: a reactive puzzle

A reactive puzzle is a few facts and the rules that watch them. The player acts through cues; cues change facts; rules notice combinations of facts and move the story on. Here the Hero must light the lantern and ring the bell while it still burns.

<!-- example: puzzle -->
```bespoke
# Walkthrough 3: light the lantern, then ring the bell while it still burns.
scene Quay:
  cast: Hero, Pilot
  props: Lantern, Bell, Matches
  marks: Steps, Pier, Office

relation Carries(holder, item)
relation Lit(lamp)
relation Rung(bell)
relation Signalled(quay)

entity Fog

alias Matches: "match", "matchbox"

score Waiting: "t80 o4 l4 @4 v8 L e2 d2 c1"
score Arrival: "t128 o4 l8 @2 v9 L c e g e c e g4"

remember Carries(Hero, Matches)
play score Waiting

routine Wait(Hero):
  wait 1 ticks

routine Errands(Pilot):
  loop:
    walk Pilot to Office
    wait 8 ticks
    walk Pilot to Pier
    wait 8 ticks

on cue Uses(Hero, Matches, Lantern):
  remember Lit(Lantern) for 30 ticks
  say Hero: "The wick takes."

on cue Uses(Hero, Bell):
  remember Rung(Bell) for 3 ticks
  say Hero: "Clang."
  if not Lit(Lantern):
    say Pilot: "Nobody sees a bell in the fog."

when Rung(Bell) and Lit(Lantern):
  remember Signalled(Quay)

when Lantern forgets Lit:
  say Hero: "The lantern is out."

when Signalled(Quay):
  play score Arrival
  interrupt Pilot with:
    face Pilot toward Hero
    say Pilot: "The ferry has seen you."
    wait 4 ticks
```

How it works:

1. `use match on lantern` fires `Uses(Hero, Matches, Lantern)`. The word "match" names the Matches through the `alias` line. The lantern burns for 30 ticks.
2. `use bell` fires `Uses(Hero, Bell)`, which rings for 3 ticks. Rung alone draws a remark from the `if not` check in the handler.
3. `when Rung(Bell) and Lit(Lantern)` notices the two facts holding together and records the solution as a fact, `Signalled(Quay)`. Another rule reacts to that fact: it changes the music and interrupts the Pilot's errands to speak. After the interruption the Pilot's routine resumes where it paused.
4. `when Lantern forgets Lit` reacts to the light expiring, so the player learns the window has closed.

Patterns that keep puzzles honest:

- **Record outcomes as facts.** `Signalled(Quay)` is something other rules, tests, and the state inspector can see. A puzzle solved only by a side effect cannot be tested.
- **Use timed facts for windows.** `remember ... for N ticks` expires by itself; there is no timer to cancel.
- **`when` triggers list facts, joined by `and` or `or`.** A trigger may say `not` before a fact (`when Lit(Lamp) and not Jammed(Door):`). `when A or B:` fires when the whole condition turns true, so B turning true while A already holds fires nothing.
- **Prefer facts over flags in routines.** A routine that waits with `wait until Signalled(Quay)` resumes correctly after a rewind; a counter in the host does not.
- **Decide what the dice are for.** A rewind restores the dice with everything else, so a player cannot rewind out of a bad roll. When rolls are for variety, write `rewinds reroll` once in the script. Tests pin a run with `bespoke run --seed N`; without it a headless run always uses seed 42.

Music follows the same idea. A score declared with `scene` is that scene's default; `play score X` overrides it everywhere until `stop score` ([Scores](script_spec.md#scores-p28-03-d-062)).

```bespoke
scene Quay:
  marks: Steps

relation Alarm(who)
entity Watch

score Calm:
  lead "t96 o4 l8 v8 @2 e g a g e4 d4 L c4 e4 g2"
  bass "o3 l4 v9 @7 c g a e L f c g c"
  scene Quay

score Chase: "t140 o4 l8 @2 v9 L [c d e d]2"

when Alarm(Watch):
  play score Chase

when Watch forgets Alarm:
  stop score

routine Sound(Watch):
  wait 5 ticks
  remember Alarm(Watch) for 20 ticks
```

## 6. More mechanics

Each of these is a declaration a script carries; [`script_spec.md`](script_spec.md) gives the full syntax.

| Mechanic | Declaration | Use it for |
| --- | --- | --- |
| Typed commands | `command Pours: "pour <thing> into <thing>"`, `command GoesNorth: "north", "n"`, `alias`, `limit commands N` | New verbs and nouns for the command bar; several phrases on one line (D-210) |
| Party | `party Ossie, Nell, Juno` | Characters the player switches between by portrait or number key; the stage follows each to their scene (D-222) |
| Duels | `deal among BosunPike, OldGannet`, `stumped BosunPike: "..."` in the duel block; `duel Tamsin with BosunPike` in a handler | The engine deals the fighters' knowledge, takes the turns, and fires `WinsDuel` at the end (D-226) |
| Choosing a path, starting a routine | `choose path Cunning`, `start SolveCunning` | A choice picks the way in, and a handler runs that way's solution (D-225) |
| Where actors stand | `if StandsAt(Ines, Archive):`, `if Ines is near Pell:`, and a grid's `place Archive 2 1 up 1` | Refuse an action away from its place, or a word with someone out of reach (D-229) |
| Watching another room | `watch Locked Studio`, `stop watching`, and `if Watching("Locked Studio"):` | The page shows that room read-only while the player stays put; a button can toggle it (D-228) |
| Narration | `narrate "The tide turns."` | A line from the stage, shown without a speaker's name (D-340) |
| Values in text | `narrate "{who} plays {card}."`, `"{count Played(_, _)} of 12 played"` | A line names a handler's parameter or counts facts, read as it is said (D-227) |
| Text that depends on the world | `text LampState:` with `if Lit(Lamp): "lit"` and `else: "cold"` rows; `say Hero: "The lamp is {LampState}."` | One line for every state instead of an `if` tree that repeats the line; the first row that holds gives the words (D-338) |
| Firing a cue | `fire Spits(Tamsin)` in a handler or a choice body | Runs another handler on the next tick, so a menu's choice can do what a button or a typed command does (D-223) |
| Buttons | `button Spits: "Spit" key P` | A button beside the stage, on the page, in the Studio, and as a desktop key, that fires the cue for the player and closes an open choice set (D-221) |
| A button that waits | `button Helps: "Help" key E waits` | Does nothing while a choice set is open, so a menu button never ends a choice a routine waits on (D-373) |
| Agendas | `agenda` | An actor who pursues and intercepts another |
| Goals and hints | `goal` | The next need, phrased from what the character knows |
| Paths | `path` | Mutually exclusive approaches to a scene, chosen by the host |
| Grids | `grid` | Room cells that burn, smoke, flood, or block |
| Society | `society` | Needs, work, trade, and routines for a population; the engine runs it each tick (D-219) |
| Duels | `duel` | Insult or riddle contests with tiers and fatigue |
| Degradation | `degradation` | Containers whose contents age, spill, and fail |
| Scores | `score` | Four-part music in Music Macro Language |
| Pixel art | `palette`, `cycle`, `image`, `backdrop`, `sprite`, `area` | Rooms, people, and props drawn from PNG files or typed rows, with optional 60 Hz palette colour cycling |

A `goal` declares what the player must make true and what to say when they ask for help. Knowledge is script-asserted: `Knows` and `Believes` facts about the player are what the character could reason about, and `Rejects` cancels either (P44-01, D-134).

```bespoke
# Goals: the next need, phrased from what the character knows.
scene PlateArchive:
  cast: Ines
  props: ExposureSlip, TelescopeLog
  marks: Table

relation Carries(holder, item)
relation Read(who, item)
relation Knows(who, what)

remember Knows(Ines, ExposureSlip)
remember Knows(Ines, PlateArchive)

goal RecoverThePlate:
  need TakeTheSlip:
    met Carries(Ines, ExposureSlip)
    room PlateArchive
    hint 1 "The slip is filed under the ledger."
  need ReadTheLog after TakeTheSlip:
    met Read(Ines, TelescopeLog)
    room PlateArchive
    hint 3 "The log opens once the slip is in hand."
```

- `met` is one fact pattern, with `_` as a wildcard. `after` lists needs of the same goal that must hold first, so a hint never points past a step the player has not taken.
- `room` names the place the room tier points at. Without it, the need inherits the scene that declares the prop or mark it names.
- `hint 1`, `hint 2`, and `hint 3` replace the generated text for the room, thing, and relation tiers. A tier without text is generated from the names in `met`. A puzzle that wants more steps of help writes `hint 4` and up, with `limit hints 6` (or however many) once in the script; asking past a need's last tier repeats that tier.
- A query answers with the first unmet need whose terms the character knows and records which path answered. When no such need is on the frontier, it answers as the author, which may name a place or thing the character has not met.
- Hints are never stored, so a save, a rewind, and a replay give the same hint for the same world (D-003). Goals travel in the package.

### Turns instead of seconds

A classic parser adventure measures time in turns: `clock: turns` makes the clock move only when the player does something the game understands, so a boat that lands three turns after you board is `wait 3 ticks` in its routine. A mistyped command costs nothing, and saving or asking for a hint never takes a turn (D-188). Walking still passes time, one tick a step, until the walker arrives.

For projects generated with `bespoke init <name> --template text`:

- **Opening text belongs in `on enter <OpeningScene>:`**, not in `src/web.zig`: the text template runs an opening tick in setup so `on enter` prints straight into the transcript while stage HUD chrome stays hidden (`Deck.stage_chrome = false`).
- **Bare Enter fires `Continues`:** submitting an empty line emits `Continues(player)` (`host.run_command`), which is useful for title screens and pacing prompts between scenes.
- **Resetting the visible turn counter:** `reset turns` zeroes the text shell's displayed turn count on that tick (for example when leaving a Welcome screen) while the engine's tick count keeps growing for saves and rewinds (D-346).

```bespoke
clock: turns

entity Scene

scene Welcome: "Harbour Gate"
  cast: Hero

scene Quay: "Stone Quay"
  marks: Pier

relation ResetTurns(scene)

player Hero
transition to scene Welcome

on enter Welcome:
  narrate "Press Enter to begin your watch."

on cue Continues(Hero):
  if Here(Welcome):
    reset turns
    transition to scene Quay at Pier

on enter Quay:
  narrate "Cold spray drifts across the stone quay."
```

### Dropping and moving things

The engine does not drop things for you; a `drop` command is the script's own, and it says where the thing lies with an `At(thing, room)` fact (D-209). Typed commands then find it there: an `At` fact puts a thing in that room, and a prop someone carries, or whose `At` facts name only other rooms, is gone from the room its scene listed. Its picture and click spot stay where the scene put them.

```bespoke
relation Carries(who, what)
relation At(what, room)

command Drops: "drop <thing>"

on cue Drops(Scene, Lamp):
  forget Carries(Scene, Lamp)
  remember At(Lamp, Cellar)
```

### Several files

A larger game can keep its parts apart: `include "scripts/art.bespoke"` (or `include "art.bespoke"` in a standalone folder) reads another file in place, once, with paths resolved from the project root in `bespoke init` projects and Studio, or from the script's folder otherwise (D-169, D-256). Keep what is shared, such as scenes and relations, in the main script and give each act or each kind of thing its own file. [`proofs/scripts/lamplighter/`](../proofs/scripts/lamplighter/lamplighter.bespoke) keeps The Lamplighter's Round's art and talk in `art.bespoke` and `talk.bespoke`. An error names the file it is in.

### Dialogue blocks

A conversation can live in its own `dialogue` block, run with `talk` from any handler or routine (P47-15, D-206). It plays exactly as the same choices written inline, and the Studio's dialogue map shows it on its own.

```bespoke
scene Quay:
  cast: Hero, Guide

relation Paid(who)

dialogue AskGuide:
  speaker Guide
  say "Well, traveller?"
  choice "Pay the toll." if not Paid(Hero):
    remember Paid(Hero)
    say "Thank you kindly."
    choice "Ask the way.":
      say "North, past the mill."
  choice "Goodbye.":
    say Hero: "Farewell."

on cue TalksTo(Hero, Guide):
  talk AskGuide
```

- A dialogue holds `speaker`, `say`, `prompt` (on the line before a choice, D-367), `choice`, `remember`, `forget`, `raise`, `lower`, `roll ... into`, and `talk` lines, plus the staging lines `wait`, `animate`, `act`, `fire`, and `shake screen`; anything else belongs in a handler or routine.
- `talk Other` inside a dialogue hands on to another one; a dialogue that talks round to itself is refused.

### Arriving and leaving

A scene's name for players goes in its header, and `on enter` and `on leave` run when the stage arrives or leaves, however it happens (D-216):

```bespoke
scene Courtyard: "Keep Courtyard"
  cast: Hero
  marks: Gate

scene Reliquary: "Sunken Reliquary"
  marks: Altar

relation AltarSet(altar)

transition to scene Courtyard

on enter Reliquary:
  if not Visited(Reliquary):
    say Hero: "Cold air. I've never been down here."

on leave Reliquary:
  forget AltarSet(Altar)
```

- The engine remembers `Visited(Reliquary)` as the stage leaves the reliquary, so the first visit is the one before it holds. `on leave` is the place to put a puzzle back as the player found it.
- `on enter room:` with a lowercase name answers every scene without a handler of its own.
- `Here(Courtyard)` is true while the Courtyard is on stage, and the engine keeps it (D-217): a parser game's direction commands can ask `if Here(Courtyard):` instead of keeping their own record of where the player is.
- `walk Keeper to WatchRoom at Desk` sends someone to another scene (D-218). Scenes are not joined by walkways, so the Keeper is set down at the desk and arrives there: `when Keeper arrives at Desk:` runs, and a routine waiting on the walk carries on.

### Rooms

A `room` block says where a scene's marks and props stand on its 320x180 art, which marks walkways join, and where exits lead (P47-11, D-199). Without one, a scene's marks stand in a row, each joined to the next.

```bespoke
scene Yard:
  cast: Hero
  props: Bucket
  marks: Gate, Well

scene Hall:
  marks: Door, Hearth

room Yard:
  mark Gate at 40 120
  mark Well at 200 132
  prop Bucket at 214 128
  walkway Gate to Well
  exit Well to Hall at Door

room Hall:
  mark Door at 30 140
  mark Hearth at 250 140
  exit Door to Yard at Well

routine Stroll(Hero):
  walk Hero to Well
```

- Positions are art pixels, the units `area` uses, so a mark goes where it is painted on the backdrop; the compiler snaps each to within 2 art pixels.
- Every mark and prop the scene lists needs a line in its room block, and the compiler names the first one missing. A mark a grid's `place` line puts on a cell is the exception: it needs no room line, and may not have one (D-201).
- `start CaptainRook at Room7` in a room block starts a cast member on that mark instead of the scene's first, and a top-level `speed CaptainRook 11` sets how fast they walk (10 is standard) (D-215).
- A walk that ends on an exit mark moves the player to the other scene. Here the Hero walks to the Well and arrives in the Hall at the Door; walking to the Door again leads back.
- The Studio's room editor (P47-03) rewrites a room block whole, so comments inside one do not survive an edit there.

Three lines say who plays and what they find (D-214):

```bespoke
scene Base:
  cast: Maren
  props: Stairwell
  marks: Doorway, StairFoot

scene Belfry:
  marks: StairTop, Loft

player Maren
look Stairwell: "A spiral stair up to the belfry."

on cue Uses(Maren, Stairwell):
  transition to scene Belfry at StairTop
```

- `player Maren` names the actor clicks and typed commands act for. Without it the player is the actor of the first routine. The player must be in some scene's cast. `player Maren unseen` is first person: Maren is never drawn and never walks, and every verb acts from where she stands (D-375).
- `look <Prop>: "text"` is what LOOK says of a prop when no `LooksAt` handler answers, by click or typed. The prop must be in some scene's `props:` line. (`look <Name>: <Image>`, with an image after the colon, is an appearance; see Pixel art.)
- `transition to scene X at Mark` places the player on that mark of X after the tick, rather than X's first mark (D-208), and moves them there even when they are already in X.

### One-line forms

Four forms replace handlers that only say a line or flip a switch (Phase 59); the script spec has the details.

```bespoke
scene CastleGate:
  cast: Hero
  props: Door
  marks: Arch, Bridge

scene Courtyard:
  props: Lever
  marks: Well, Steps

region Castle: CastleGate, Courtyard

respond Door:
  Takes: "It is bolted to the wall."
  Opens, Closes: "It does not move."
  otherwise: "The door ignores you."

on enter Castle:
  narrate "Paper banners stir as you pass under the gate."

on cue Uses(Hero, Lever) where Here(Courtyard):
  game over "The drawbridge drops, and so do you."
```

- `respond <Prop>:` answers verbs from a table (D-272). A handler naming the prop answers first; the table answers before the engine's own verb, so `Takes:` refuses a take. A line with a speaker, such as `Takes: Scout: "Too hot to hold."`, is spoken when that speaker acts (D-276).
- `region <Name>: <Room>, ...` groups rooms (D-273): `Here(Castle)` holds in any of them, `on enter` and `on leave` fire at the region's edge, and a region's `BeforeAct` guards every room in it.
- `hands off` locks the player's input for a scripted beat and `hands on` gives it back (D-274).
- `game over "text"` ends play and offers RESTART, RESTORE, and UNDO (D-275).

### Pixel art

A script can carry its own art (P46-03 to P46-05). Put the PNG files beside the script and name them; a backdrop draws a scene, a sprite draws a person or prop standing on its spot, and an area makes something painted on the backdrop clickable:

```text
scene Tallow Lane:
cast: Nell
props: ShopDoor
marks: Doorstep
backdrop: TallowLane

image TallowLane from "tallow_lane.png"
image NellSheet from "nell.png" frames 12x24

sprite Nell: NellSheet
  idle: 0 for 40, 1 for 20
  walk right: 2 for 8, 3 for 8
  walk left: 4 for 8, 5 for 8

area ShopDoor: 96 54 24 28
```

- Art is 320x180 pixels, drawn 4x in the window, in full colour (D-166). A backdrop is one 320x180 frame; a sheet is cut into equal frames numbered from 0. A game holds at most 1,024 images and 2,097,152 pixels of art in all (D-182).
- PNG pixels keep their colours, and a pixel is either opaque or fully transparent; a partly transparent pixel is a compile error naming the file and the pixel (D-156). To hold a game to a fixed set of colours, declare a `palette:` of up to 256: every colour in its art must then come from it, and the compiler names any pixel that does not.
- Only a compile from the command line (or BeSpoke Studio) reads PNG files, resolved from the project root for `bespoke init` projects (`scripts/` beside `build.zig.zon`, or `--root <dir>`) and beside the script for standalone folders (D-256). `bespoke compile` writes a package that carries the art, which is how a browser page loads it; `bespoke import <art.png> --name <Image> --script <script.bespoke>` prints the same art as inline rows for a script compiled in the browser.
- A click anywhere in a sprite's frame or a prop's area acts on it, and the player walks to the mark nearest its foot (D-158). Box outlines appear only in the debug overlay.
- Animation is presentation only: a sprite idles, or plays the walk toward the mark it is heading to, and nothing about it is written to the world.
- Art that follows facts is a look (P48-11, D-181). Name each way a sheet can show with `look`, point the sprite at one, and write `show <Thing> as <Look>` when the story changes it (which writes the `Looks` fact); the display reads the fact each frame, so saves and rewinds show the right look:

```text
image LampSheet from "lamp.png" frames 12x20
look LampDark: LampSheet
  idle: 0
look LampLit: LampSheet
  idle: 1 for 50, 0 for 4
sprite Lamp: LampDark

on cue Uses(Player, Lamp):
  remember Lit(Lamp)
  show Lamp as LampLit
```

- `part Flame of Lamp at 0 -14` draws the flame's sprite above the lamp, offset in art pixels from the lamp's bottom centre; a click on the flame acts on the lamp. A prop with both a sprite and an area draws at the area's top-left. [`proofs/scripts/lamplighter/lamplighter.bespoke`](../proofs/scripts/lamplighter/lamplighter.bespoke) lights its lamps this way.
- Palette colour cycling (`P49-01`, `D-190`): declare a `palette:` and list `cycle "w1" "w2" "w3" every 6` (2 or more quoted palette codes, optional `every N` display frames from `1` to `600`, default `6`) at top level to rotate those colours forward at 60 Hz across all drawn art without touching `World` state. Cycles are stored in an optional `CYCL` package section that 1.0 readers skip cleanly; see [`proofs/scripts/tide_beacon/tide_beacon.bespoke`](../proofs/scripts/tide_beacon/tide_beacon.bespoke) and [`scenarios/sunken_vault/main.bespoke`](../scenarios/sunken_vault/main.bespoke).

### Scenes in depth

Five forms give a scene depth and keep its people moving (Phase 60). [`proofs/scripts/lamplighter/lamplighter.bespoke`](../proofs/scripts/lamplighter/lamplighter.bespoke) uses all of them on Market Steps.

```text
scene Yard:
  cast: Hero, Dog
  props: Puddle
  marks: Gate, Well, Barn
  backdrop: YardArt
  layers: YardLayers

room Yard:
  mark Gate at 40 120
  mark Well at 160 132
  mark Barn at 240 100
  prop Puddle at 160 132
  behind 40 40 200 at 132
  trigger 200 40 40: Puddle
  no-go 0 0 0
  scale 100 at 160 to 50 at 60
  walk area 20 90, 300 90, 300 170, 20 170

sprite Hero: HeroSheet
  walk right: 2 for 8, 3 for 8
  walk left: mirror walk right
  walk up-right: 6 for 8, 7 for 8
  stand down: 0

routine Trot(Dog):
  follow Dog after Hero
```

- Movers (D-278): `wander <Actor>`, `follow <Actor> after <Target>`, and `chase <Actor> after <Target>` keep an actor moving across its room's marks on the tick clock until `stop <Actor>` or another walk; a chase that catches its target fires `Catches(Actor, Target)`.
- Layers (D-279): `layers: <Image>` names a 320x180 frame laid over the backdrop. Its `behind` colour draws over anyone whose feet stand above the given row, a `trigger` colour fires `Steps(Walker, Prop)` when a walker's feet enter it, and a walkway that crosses a `no-go` colour is never walked.
- Scalers (D-280): `scale <percent> at <y> to <percent> at <y>` draws a person at the size the row under their feet gives, so people shrink as they walk away from the front.
- Direction loops (D-281): a walk shows the loop for its heading in four or eight directions, `stand` loops show the way a person faces at rest, and `mirror` draws one loop as another flipped. The facing is kept as `Faces(Actor, Direction)`, which `face` also turns.
- Palette effects (D-299): `shade Lamps: "y" "o" to 30` darkens those colours while `Shaded(Lamps)` holds; `palette Dusk over 120:` with `"s" 60 40 120` lines blends to new colours while `Palette(Dusk)` holds; `fade 20` fades between rooms. Remember and forget the facts as any other; a save keeps them.
- Talk loops (D-298): `talk:` and `talk <direction>:` loops play while a person talks, for a time set by each `say` line's length and while their click-through message waits; a walking speaker keeps walking. A sprite with no talk loop shows its stand loop.
- Walk areas (D-282): `walk area` corner lines mark the floor, so a WALK click anywhere on it walks the player there by the shortest way over the floor, round its corners and other people's feet (D-285); a click off it walks to the nearest point on it. Scripts still name marks, and their walks route over the floor too (D-287). A mark shut with `WaypointBlocked` takes room on the floor, so routes go round it (D-289).
- Shut and ruled walk areas (D-297): `walk area Gangway: <corners>` names an area, and `remember AreaShut(Gangway)` takes it off the floor until the fact is forgotten; walks find a new way at once. `facing Up` after the corners turns everyone on the area that way (stairs, a ladder), and `scale P at y to P at y` sizes them by the area's own ramp.
- Walk-to points (D-295): `walk to <Prop> at <x> <y> facing <Direction>` in the room block says where a walk to the prop ends, on the floor or at the mark nearest it, and which way the walker then faces; without `facing` they face the prop. Put a door's point on its exit mark and a WALK click on the door's picture goes through it (D-337).

### Music and synth voices

A `score` block declares up to four MML tracks (`lead`, `bass`, `chords`, `drums`) plus an optional default `scene` (D-062). Melodic tracks accept chiptune envelopes (`@0`..`@7`), OPL2-style 2-operator FM presets (`@f0`..`@f7`, D-253), or SID-style subtractive/PWM presets (`@s0`..`@s7`) with frame-rate arpeggios `A<o1>,<o2>` (`A0` to clear, D-254). You can also inspect and edit scores interactively in BeSpoke Studio's Music Tracker (`D-255`). Pass `--no-audio` on the command line when testing on a desktop system without audio hardware.

### The engine's relations

The engine's bookkeeping lives under `#` names a script cannot type, and the state inspector hides it until its `E` key. A few engine relations are reserved words a script may test, such as `Knows`, `Chose`, `PathActive`, and `AgendaState`; the script spec lists them (D-180). `bespoke check` prints a warning when a script declares a relation a later release of the engine also uses; the game keeps its own. It also warns about names that look like slips (D-339): a relation tested and never written, a walk to a name that is no mark, and a thing, speaker, or cue handler one letter from a declared or fired name.

### What players read

`name ExposureSlip: "the slip from the darkroom"` sets what players read for an entity, everywhere it is shown; without it, `ExposureSlip` reads "Exposure Slip". `phrase HintRoom: "Seek out the {room}."` replaces one sentence the engine writes, such as a hint, a command reply, or a walk line; the script spec lists every key and its placeholders (D-179). Write whole sentences: the engine fills in names but never counts, plurals, or articles, so a translation controls every word. A build has one language, and the window's font draws printable ASCII, Latin-1 Supplement, and common Latin Extended-A letters and punctuation (with unsupported scripts shown as `?`).

### The opening and the ending

A drawn game opens on a card with its title, Start, and, once a game is saved, Continue; `game over` ends on a card with what you said there, Undo, Restart, and Load (D-390). Write the title at the top of the script:

```bespoke
title "The Tide Beacon"
```

The world is loaded behind the opening card and its clock waits, so your first line is still said after Start. In a browser, Start is also the click that lets sound begin: a player who has never touched the sound switch gets your music, and the card has the switch. `title: none` leaves the opening out, for a game whose first room is its own title. `phrase MenuStart`, `MenuContinue`, `MenuUndo`, and `MenuEnded` reword the cards.

### The game menu

Every game has one, on P and the page's Menu button: Resume, Save, Load, Restart, Sound, and Help (D-384). You write nothing to get it. To reword an entry, give its phrase new text; to leave one out, give it none:

```bespoke
phrase MenuTitle: "The tide waits"
phrase MenuRestart: "Begin again"
phrase MenuLoad: ""
phrase MenuHelpText: "Click to walk. Talk to everyone twice."
```

Restart goes back to the start of play and fires `Restarted(<Player>)`, so a game that keeps facts between runs answers it there.

Sound opens a music and an effects volume (D-385). They scale the levels your scores and effects are written at, and the full setting is your own mix, so balance the game there. The player's choice is kept between visits and is never part of a save.

### Saves across updates

Every save records which build of the game wrote it (P48-08, D-162). A player's save loads into the same build; a later build refuses it, and the window says the slot is from another version. Declare `save version N` at the top of the script. When a patch fixes something without changing what saved facts mean, keep the number: the new build loads older saves, keeping their facts (matched by name) and restarting every routine from its beginning, and a `when` rule whose condition already holds does not fire again. Write routines so they can pick up from the facts. Raise the number when old saves should no longer load. Each relation holds either entities or numbers in its second slot, never both.

## 7. Test the story

`src/game_test.zig` in a generated project compiles the script and runs it headless. Its `Game` helper starts routines, ticks, and asks whether a fact holds. Test what the story depends on, not every line:

```text
test "the bell only counts while the lantern burns" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try game.start("Wait", "Hero");
    const hero = game.world.lookup_entity("Hero").?;
    const bell = game.world.lookup_entity("Bell").?;
    _ = try game.vm.fire_cue(&game.compiled, "Uses", hero, bell, null);
    try game.run(3);
    try testing.expect(!game.holds("Signalled", "Quay", null));
}
```

From the command line, `bespoke run game.bespoke --headless --ticks 20 --input moves.txt --facts` plays typed commands for the player (each line of `moves.txt` is `<tick> <command>`, such as `3 use the lamp`) and prints the facts the run left, sorted; `bespoke check --kind` adds the error's kind to a diagnostic. The conformance suite in `tests/conformance/` is written this way.

To fire what a player types, use `host.run_command` with a `command.Interpreter`. To answer a dialogue, call `vm.choose(index)` and tick. `src/authoring_guide_test.zig` drives this guide's walkthroughs exactly that way and is a working reference.

### Build, check, and publish checklist

1. `bespoke check scripts/main.bespoke` (syntax, includes, images, and warnings; fails to `stderr`).
2. `bespoke compile scripts/main.bespoke -o /tmp/game.bspk` (verifies full package build cleanly).
3. `zig build test` (runs `src/game_test.zig` headless story tests).
4. `zig build run -- --headless --ticks 50 </dev/null` (or interactive `zig build run`, adding `--no-audio` if needed).
5. `zig build web` and `python3 <engine>/tools/pack_game_page.py zig-out/web dist/index.html` to produce one self-contained HTML file for static hosting.

## 8. Host API

A host is the Zig program that owns the window, the clock, and the player's input. The stock runner (`bespoke run`) and a generated project's `src/main.zig` are hosts; write your own when the game needs its own controls. Import the engine as the `bespoke` module.

Functions that touch files or the clock take `io`, the `std.Io` that `main` receives from `std.process.Init` (Zig 0.16 and later, D-104); `writer` is a `*std.Io.Writer`.

| Call | Contract |
| --- | --- |
| `bespoke.compile_source(allocator, &world, &spatial, source)` | Compiles a script into a `CompiledProgram`, interning its entities and marks |
| `bespoke.compiler.check_source(allocator, source)` | Syntax and semantic check; `.diagnostic()` gives line, column, and message |
| `bespoke.package.load_package(allocator, reader, &world, &spatial)` | Loads a `.bspk` package written by `bespoke compile` |
| `bespoke.runner.run_file(allocator, io, path, config, writer)` | The stock runner: window, or headless with `config.is_headless` |
| `host.init_vm(allocator, &world, &spatial, &compiled)` | Constructs and binds a VM without exposing compiled bytecode or rule tables |
| `host.initialize_subsystems(&world, &compiled)` | Seeds declared grids, agendas, and containers; safe to repeat |
| `host.start_script(&world, &spatial, &vm, &compiled)` | Starts a script as every stock host does: top-level statements, the cast, every routine; returns the player |
| `host.start_routine(&world, &spatial, &vm, &compiled, routine, actor, speed)` | Starts one named routine without reading the program's internal routine map |
| `bespoke.runner.run_bytes(allocator, io, name, data, config, writer)` | The stock runner on a script or package already in memory, such as an embedded one |
| `bespoke.wasm.script_deck(title, program)` | A browser deck that runs an embedded script or package |
| `host.run_initial_statements(&world, &vm, &compiled)` | Runs the script's top-level statements |
| `host.place_cast(&spatial, &compiled)` | Puts each cast member on its scene's first mark, unless already placed; call before starting routines |
| `host.tick(&vm, &compiled)` | One lifecycle tick: VM, containers, grids, agendas, weaves. Never call `vm.step_tick` alone (D-033) |
| `host.speech_this_tick(&world, &vm, buf)` / `host.SpeechLog` | What `say` produced on the latest tick; read it after every tick |
| `host.run_command(&vm, &compiled, &interp, actor, line, buf)` | Interprets a typed line and fires its cue; returns a reply to show |
| `host.command_words(&vm, &compiled, actor, &words)` | Words the command bar may complete |
| `vm.fire_cue(&compiled, cue, actor, target, target2)` | Fires a cue; the handler runs on the next tick |
| `bespoke.dialogue.view(&world)` / `vm.choose(index)` | The offered choices, and answering one |
| `vm.select_path(&compiled, name)` | Chooses a `path` |
| `host.Session` | The interactive loop: timeline, rewind, scrub, saves, pause, single step |
| `host.ScriptSoundtrack` | The script's scores as a soundtrack for the window's audio |

A window host follows the loop documented on `host.Session`: poll an action, let `handle_common` take pause, step, rewind, and save, handle the game's own actions, and `advance` when a tick is due. The complete supported symbol list is [`API.md`](API.md); a reachable `pub` declaration not listed there is internal. Engine code never names a game (D-031); everything specific to your story lives in your script and your host.

## 9. Known limits

These are recorded under Claims vs. code in [`ARCHITECTURE.md`](ARCHITECTURE.md):

- A rising or expiry one-shot `when` rule binds the first matching row in canonical name order (or the expired fact) if its body reads trigger variables (`D-324`), while a falling one-shot `when` rule cannot read trigger variables because no active row remains (`D-161`). Write `when each <trigger>:` to fire once per matching (or departing) row with each row's variables bound (`D-170`, `D-325`).
- The stock window answers dialogue and typed commands, but clicking a person does not talk to them; type `talk to <name>`.
