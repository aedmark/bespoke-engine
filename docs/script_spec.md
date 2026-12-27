# BeSpoke Script Language Specification

```
entity Guard, Bard, Cat, Cheese
relation Carries(holder, item)
relation CharmedBy(listener, musician)

remember Carries(Guard, Cheese)

routine Patrol(Guard):
  loop:
    walk Guard to Cellar
    wait 120 ticks
    walk Guard to Hearth
    wait 120 ticks

on cue PlayLute(Bard, target):
  if roll 2d6 >= 8:
    remember CharmedBy(target, Bard) for 180 ticks

when CharmedBy(Guard, Bard):
  interrupt Guard with:
    face Guard toward Bard
    wait until not CharmedBy(Guard, Bard)

on cue Steal(Cat, victim) where CharmedBy(victim, _) and Carries(victim, loot):
  forget Carries(victim, loot)
  remember Carries(Cat, loot)
```

> **Implementation note (D-072, D-161):** the `where` guard is evaluated when the cue fires. `victim` is bound to the cue's target, both clauses must hold for that same victim, and `loot` matches any entity the victim carries. If the guard fails, dispatch tries the next handler (D-160), then a less specific one (such as `on cue Steal(thief, victim):`), and runs nothing if none is left. A guard pattern takes one argument (a state) or two (a fact), joined with `and` or a comma; up to eight distinct variables. `or` joins branches (`where Lit(thing) or Hot(thing)`, P73-11, D-349): the handler runs when any branch holds, and the first branch that holds, in the order written, supplies the bindings. A guard follows the rule of an `if`: all `and` or all `or` at one level, parentheses to mix (`A and (B or C)`), no comma beside `or`, and `not` before one fact, never before a group. A variable the guard names in only some branches cannot be read in the body or by a negated fact of another branch (`OrBranchVariable`); a parameter counts in every branch. At most eight branches. A choice's `where` stays `and` only; its `if` takes `or`. A pattern written `!Lit(Lamp)` or `not Lit(Lamp)` is negated (D-271): it holds when no fact matches. A negated pattern binds nothing, so each variable it names must be bound by a parameter or by a positive pattern (`_` matches anything); it is tested after the positive ones, wherever it is written. The body reads the bindings: above, `victim` is the entity robbed and `loot` the thing the guard found it carrying. The runnable form of this slice is [`scenarios/scripts/tavern_heist.bespoke`](../scenarios/scripts/tavern_heist.bespoke).

## Declarations and Facts

Names are case-sensitive, and the first letter decides what a name is (D-161). A name that starts with a capital letter is a thing: an entity, relation, routine, scene, or any other declared name. Any two names of things, relations, routines, or scenes that differ only in ASCII letter case (`LAMP` beside `Lamp`) are refused at compile time with help naming the existing spelling (D-177); identical spellings across distinct namespaces (such as an axis named `Mercy` and an entity named `Mercy`) stay allowed. A name that starts with a lowercase letter, where a thing could stand, is a variable, and something must bind it: a cue handler's parameter, its `where` guard, or a `when` trigger pattern. An unbound one is a compile error whose help offers the capitalised name, and declaring a thing with a lowercase name (`entity hero`) is an error. `_` is the wildcard, and numbers and `true`/`false` are values.

`save version N` (a whole number from 1, at most once; 1 when absent) names which saves this build can load (P48-08, D-162). Every save records the build that wrote it; a save from the same build loads as it was. A save from another build with the same save version loads its facts, entities matched by name, and every routine restarts from its beginning, while `when` rules that already hold count as fired; any other save is refused. A relation's object is always an entity or always a number (D-178): the compiler infers which from how the script writes and tests it, and using one relation both ways is an error.

`title "The Tide Beacon"` names the game on its opening card (P76-07, D-390): 1 to 48 characters on one line, at most once. A game without the line is named by its host: a web page's title, or in the desktop window the script's file, or its folder when the file is `main.bespoke`. `title: none` leaves the opening card out, for a game that draws its own. Stored in the optional `TITL` package section.

`entity A, B` declares names. `relation R(subject, object)` declares a set relation; `property P(subject, value)` declares a single-value relation, so remembering a new value replaces the old one. `kept relation R(...)` or `kept property P(...)` (P74-09, D-360) keeps the relation's facts through UNDO, a rewind, RESTORE, and RESTART: each restore lays the facts as they stand over the restored ones. A script that keeps a relation names its store once with `profile "<key>"`, 1 to 32 letters, digits, `-`, or `_`. The top level cannot `remember` a kept relation, since it runs again at each new run; to reset kept facts, `forget` them in a handler (`forget Unlocked(_)`), or forget everything one thing holds with `forget everything about Player` (P74-22, D-371): one `forget` for each relation the script declares, kept or not. The 1.0 engine relations a script may also declare (`Knows`, `Looks`, and the rest) are shared with the engine and stay. A branch world starts with the real world's kept facts, and its own writes stay in the branch. Kept facts also last between sessions in the game's profile (D-361): `saves/<key>.profile` on the desktop, the browser's storage for a page, the Studio's memory, and `bespoke run --profile <file>` headless (a headless run without it keeps none). The profile arrives after the top level runs and before the first tick, so routines and handlers read kept facts and the top level does not. `property P(subject, value) from A to B` declares a range (P74-06, D-357): every value written while the game runs clamps into it, and a literal outside it, in a `remember` or a comparison, is refused at check (`ValueOutOfRange`). A minimum below 0 makes the values signed (both bounds within -2147483648 to 2147483647), so they compare as signed numbers and print with a minus sign when negative (P74-23, D-372); a minimum of 0 or more lets the maximum reach 4294967295. The range belongs on a `property` with two parameters, and a relation has one range. A ranged property is not an axis: dilemmas, appeals, and drift weigh only `axis` lines. Argument names in declarations are descriptive only, but their count is not: a fact pattern may not give a declared relation more arguments than its declaration lists (P74-01, D-353). A fact pattern is `Relation(A)` or `Relation(A, B)`; a third argument is an error, since a fact holds one subject and one object (a cue in `fire` or `act` may carry two targets). Write parentheses. Square brackets (`Relation[A, B]`) are accepted and mean the same. `_` is a wildcard in guards and triggers.

`remember Fact(...)` asserts a fact. `remember Fact(...) for N ticks` gives it an expiry tick, and `forget Fact(...)` removes it. `_` as the object forgets every object; `_` as the subject forgets the fact for every subject (`forget Holds(_, Key)`, `forget Holds(_)`), which compiles to the opcode `forget_any` (0x6F) that a 1.13 or earlier reader refuses (P74-02, D-354). The stageplay forms `now Actor is State`, `Actor is State`, and their `is not` / `are not` variants assert or remove unary state facts. A state word names the relation with its first letter capitalised, so `now Lamp is lit`, `if Lamp is lit`, and `when Lamp is lit` mean `Lit(Lamp)` (D-161). `in the scene` and `with` may follow a state phrase for readable stage directions; they do not add another fact. A declaration sentence such as `DoorStatus is a state, which can be open or shut.` declares `DoorStatus` as a relation; text after `state` on that line is descriptive. A stage direction may end with a full stop (`Hero is not waiting in the scene.`); a full stop anywhere else is an error (P74-01, D-353).

## Scenes and Execution Blocks

```bespoke
scene Harbour Office:
cast: Hero, Clerk
props: Ledger
marks: Door, Counter

routine Queue(Hero):
  wait 10 ticks

during Crowd:
  wait 1 ticks
```

`scene`, `cast`, `props`, and `marks` describe stages. A scene heading is written `scene Harbour Office:`; the colon before the name (`scene: Harbour Office`) is accepted until 2.0 and means the same. It may end with the name players read, in quotes (`scene Reliquary: "Sunken Reliquary"`, D-216), which is the scene's `name` line and refuses a second one; the other three use `cast:`, `props:`, and `marks:`. Their visual indentation is optional. Each later `cast`, `props`, or `marks` line belongs to the most recent scene. `routine Name(Actor)` declares a fiber owned by that actor, and the name and the actor may be names with spaces; `routine Name:` with no actor belongs to the Scene, as `routine Name(Scene):` does (D-094, D-271), and suits a room hazard that `start Name` sets going. `during Name` is the stageplay shorthand for `routine Name(Name)`. Routine names are unique across top-level, path, and `during` declarations; a repeated name is a compile error at the second declaration. A top-level `transition to scene Name` seeds an initial transition; the same statement in a body changes scene when that fiber reaches it.

`on enter <Scene>:` and `on leave <Scene>:` handle the stage changing scene (D-216), however it changes: a `transition`, a doorway, or a host. Leaving runs first, then entering, on the tick after the change; the opening scene's `transition` is an entry too. They are cue handlers for the engine's `EntersScene` and `LeavesScene` cues with the scene as the one argument, so a lowercase name (`on enter room:`) handles any scene that has no handler of its own, as every cue takes its most specific handler. The engine remembers `Visited(<Scene>)` when the stage leaves a scene, so `if not Visited(Reliquary):` in an `on enter` handler means a first visit; it keeps `Visited` only for a script that reads it and does not declare its own `relation Visited` (D-180). It also keeps `Here(<Scene>)`, true of the scene on stage and of no other, moved as the scene changes and before the leave and enter handlers run (D-217), on the same terms: `if Here(Courtyard):` replaces a script's own record of where the player is.

`on cue Name(parameters)` declares an externally fired handler; `verb Name(parameters)` is accepted until 2.0 and means the same, so write `on cue`. Parameters beginning with an uppercase letter match that entity; lowercase parameters match any entity. An optional `where` clause contains fact patterns joined by `and`. The body reads each lowercase parameter as the entity the cue was fired with, and each variable the guard binds as the entity it matched (D-161), in `remember`, `forget`, conditions, `wait until`, `say`, `face`, `walk`, `animate`, and `interrupt`. A statement that takes a fixed name, such as `transition to scene` or `weave`, refuses a parameter. Rising and expiry one-shot `when` rule bodies also bind their trigger variables (D-324); falling one-shot `when` rule bodies cannot read trigger variables because no active row remains.

Several handlers may share a signature (P48-01, D-160). They are tried in source order: a handler whose guard fails passes the cue to the next one with the same signature, and only when all of them decline does dispatch move to a less specific signature. Write the guarded handlers first and an unguarded default last; a handler after an unguarded one of the same signature can never run and is a compile error naming both lines. Parameters declared as variables share one signature whatever they are called, so `Uses(Hero, thing)` and `Uses(Hero, item)` are the same.

## Statements and Conditions

Routine, cue, rule, dialogue-choice, and `during` bodies accept these statements:

| Syntax | Effect |
| --- | --- |
| `remember`, `forget`, `now X is Y`, `X is Y` | Mutate facts as described above. |
| `walk Actor to Mark`, `face Actor toward Target` | Emit spatial actions for the host; `face` writes the actor's `Faces` fact (D-281). `towards` is also accepted. `walk Actor to <Scene> at <Mark>` names a mark in another scene (D-218): with no walkway to it, the actor is set down there and arrives, so `when Actor arrives at Mark` runs; marks joined by walkways are walked, and a walk whose only walkway is blocked is refused. The mark must be one of that scene's. `walk Actor through <Door> [to <Mark>]` takes an actor out by a room's `exit` mark (D-342): it walks to the door, waits two ticks there, arrives at the exit's mark in the other room, and walks on to `<Mark>` when given. The door names an `exit` mark of exactly one room; none is `UnknownDoor`, two is `AmbiguousDoor`. |
| `wait N ticks`, `wait N`, `wait until condition` | Suspend for time or until a condition holds. `wait 3` is `wait 3 ticks` (D-271). The condition may be compound (D-335) or a dice threshold. |
| `loop:` | Repeat its indented body. |
| `if condition:`, then optionally `else:` | Run its indented body when true; an `else:` block at the same indentation runs when it is false (D-271). For more than two cases, chain `else if condition:` lines before the `else:`; the first condition that holds runs its block and no other runs (D-336). `bespoke check` warns when `if P:` is followed by `if not P:` (or the reverse) and the first block can change P, since both blocks then run; write `else:` there. |
| `stop` | End the routine or handler running it, at once (D-271). `stop` followed by `animate`, `score`, or `watching` is one of those statements instead. |
| `interrupt Actor with:` | Push its indented body over the actor's current routine. |
| `say Speaker: "text"`, `say Speaker to Listener: "text"` | Emit speech; the listener phrase is narrative and does not change dispatch. Parenthesized or unquoted text is also accepted. The text may name values, read as the line is said (D-227): `{who}`, a handler's or a `when each` row's parameter, said by its display name, or as a number when a guard or trigger binds it as the object of a number relation (`where Gold(Hero, n)` then `{n}`, P74-03; a value on an axis or a range below 0 prints with a minus sign when negative, `-2`, and never a `+`, P74-23, D-372); `{Rel(Subject)}`, a property's value, as a number or a thing's display name by what the relation holds, and `?` when the subject has none (`{Coins(Hero)}`, `{Coins(who)}`; a set relation or a second argument is refused; a signed value prints `-2` or `3`; P74-05, D-356, D-372); and `{count Rel(a, b)}`, how many facts match, `_` matching anything and a parameter its value; and `{Name}`, a `text` block's chosen words (D-338, see Text blocks). At most eight values per line; any other `{...}` is refused. |
| `narrate "text"` | Narrate: the stage says the line, and hosts show it without a speaker's name (P73-05, D-340). Write `narrate` for the stage's own lines; `say Scene: "text"` is accepted until 2.0 and means the same. The text takes the same values. Words in quotes are required. |
| `animate Clip`, `animate(Target, Clip)`, `stop animate Clip` | Emit animation cues. The one-name forms target `Scene`. |
| `transition to scene Name` | Change the active scene. Write it without a colon after `scene`; a colon is accepted. After the tick, the host places a player who stands in another room on the scene's first mark (D-208); a top-level `transition` only picks the opening room. `transition to scene Name at Mark` places the player on that mark instead, even within the room (D-214); a name holding " at " is split there only when the whole is not a scene. |
| `choice ...` | Open the consecutive choice set described below. |
| `done` | End an interruption body and resume the interrupted routine. `resume ...` is accepted until 2.0 and means the same; words after `resume` are descriptive. |
| `weave Draft on Target` | Cast a declared musical draft. |
| `echo Draft`, `echo(n1, n2, n3, n4)`, `echo n1, n2, n3, n4` | Echo a declared draft's 4-note motif, or four literal notes (`C`..`C5`), in world audio (`D-328`). `echo is <State>` remains a state phrase. |
| `watch Scene`, `stop watching` | Show the player another room, read-only, from where they stand, or stop (D-228). As the tick ends the engine keeps `Watching(<Scene>)`, one fact at most, so a handler that tests it reads the watch as it was, and saves and rewinds keep it. `Watching` is new in 1.3. |
| `duel Player with Foe` | Start the script's duel between them as the tick ends (D-226); its rounds are choice sets the host answers. |
| `choose path Name`, `start Routine` | Select a stageplay path, as a host's `select_path` does, or run a declared routine for the actor its declaration names (D-225). Both take effect as the tick ends: the path's facts run on the next tick, and a routine already running is left to run. A second path is refused, as `select_path` refuses it. |
| `fire Cue(Actor)`, `fire Cue(Actor, Target)`, `fire Cue(Actor, Target, Target)` | Fire a cue, as a typed command or a click does (D-223). Its handler runs on the next tick; a cue no handler answers does nothing. Arguments may be the handler's own parameters. `fire` is a word, so a parameter named `fire` still reads `fire is lit`. |
| `act Cue(Actor, Target)`, `act Cue(Actor, Target, Target)` | Walk the actor over as a click does, face, fire the cue, and wait for its tick (D-311); a target out of reach drops the act. `LooksAt` does not walk. |
| `play score Name`, `stop score` | Override or clear script music. |

A condition is a fact (`Carries(Hero, Key)`), its negation (`not Carries(Hero, Key)`; `!Carries(Hero, Key)` is accepted until 2.0 and means the same, a lone `!` always being `not`, D-271), a unary state phrase (`Hero is Ready`, `Hero is not Ready`), a speech fact (`Hero says "Ready"`), a dice threshold (`roll 2d6 >= 8`), an evidence threshold (P44-02), or a number comparison (P73-12, D-350).

Compound conditions (P73-01, D-335). In `if`, `wait until`, and a choice's `if` guard, conditions join with `and` or with `or`, and parentheses group them:

```bespoke
if Carries(Hero, Key) and Door is shut:
  say Hero: "Let's try it."
if Lit(Lamp) or Lit(Torch):
  say Hero: "I can see."
if (Lit(Lamp) and Lit(Door)) or Hero is Ready:
  say Hero: "Now."
if not (Lit(Lamp) or Lit(Torch)):
  say Hero: "Too dark."
choice "Pay the toll." if Carries(Hero, Coin) and not Paid(Hero):
  remember Paid(Hero)
wait until Arrived(Ferry) or Docked(Ferry)
```

- One condition joins its parts all with `and` or all with `or`. Mixing them needs parentheses: `if A and B or C:` is a compile error that asks for `(A and B) or C` or `A and (B or C)`, so no precedence rule decides a line's meaning unseen.
- `not (...)` negates a group; `not Fact(...)` and `!Fact(...)` work as before.
- Parts are read left to right, and reading stops at the first part that decides the result: in `if Lit(Lamp) and roll 2d6 >= 8:` the dice are not rolled while the lamp is unlit.
- A comma does not join conditions here; it does only in `when` rules and `where` guards, which also take `or` (P73-11, D-349).
- `bespoke check` warns that a choice is never offered when its guard is an `and` that requires a relation nothing remembers. A never-remembered relation inside an `or`, under `not (...)`, or negated within an `and` decides nothing alone, so it gives no warning there.
- A `wait until` whose condition has an `and` or `or` compiles to the opcode `wait_until_jumps` (0x66), which a reader from 1.11 or earlier refuses at load (`InvalidBytecode`); `if` and choice guards use existing opcodes and load in every 1.x reader.

Changing a number (P74-07, D-358). `raise Rel(S) by A` and `lower Rel(S) by A` add to or take from the subject's value of a number property. `A` is a whole number from 0 or a property's value, `Boost(Hero)`; a property the subject holds no value of counts as 0. `scaled by X / N` multiplies the amount by `X` (a number or a property) and divides by `N` (a whole number from 1), rounding half away from zero: `raise Rep(Hero) by 5 scaled by 3 / 2` adds 8. A subject with no value starts from 0 clamped into the relation's range, so `raise` on a range `from 5 to 9` starts at 5. The result clamps into the relation's range or axis; a number with no range never drops below 0 or passes 4294967295. `roll 2d6 into Rel(S)` stores the dice's total, and `roll A to B into Rel(S)` a whole number from `A` to `B`, at most 255 values, each end a value the relation can hold; both store through the range like any write. The target is a property with one named subject, never `_`, and the property holds numbers.

Picking a match (P74-21, D-370). `pick z where Zone(z) weighted by Weight(z) into Current(Player)` draws one match of the pattern from the run's dice and stores it in the property. The pattern names a new lowercase variable once, as its subject or its object, with at most one other argument: a thing, a handler's parameter, or a property's value, so `pick e where Unseen(Current(Player), e) into Next(Player)` draws from the zone the first pick chose. Without `weighted by` every match is equally likely; with it, each match's value of a number property of the match is its weight, and a missing or negative weight is 0, so a match drops out of the draw when its weight is 0. Matches are taken in declaration order, as a listed choice's are. When no match has weight the target is forgotten and the dice do not roll. A pick reads at most 256 matches and refuses the statement past that (`TooManyMatches`). The target is a property with one named subject and is never kept (`PickIntoKept`): a rewind replays the draw, and a kept fact would not roll back with it.

Typed free text (P74-10, D-362). `ask Hero "What is your name?" into Name` waits for the player's next typed line and stores it as `Name(Hero)`; `into Name(Guide)` stores it on another subject. The property must hold things and have no range; a set relation or a number property is refused. `ask` stands wherever `wait` may, and its prompt takes placeholders as a `say` line does. When the ask opens, its prompt is narrated, and the command bar shows it, takes focus, and opens in a game that has no bar of its own. The next line answers it, ahead of SAVE, `hands off`, and every command. Leading and trailing spaces are dropped; inner spaces and letter case stay. An empty line, Esc, a character outside plain ASCII (letters, digits, spaces, and punctuation), or more than 24 characters asks again. The answer is a turn, so UNDO after `game over` returns to the open prompt, and a realtime clock holds while an ask is open. One ask is open at a time; a second routine's ask opens once the first is answered. `{Name(Hero)}` prints the answer exactly as typed, `?` before one is given. An answer kept in a `kept` relation lasts in the profile. A game that uses `ask` needs this release.

Dice (P48-14, D-168, D-184). Every `roll` in a run draws from one generator. A script never seeds it: a headless run starts from seed 42, `bespoke run --seed N` or a host chooses another, and a new game in the desktop window or a browser page takes one from the clock. A save keeps the seed and the generator's state, and so does each rewind snapshot, together with every routine where it stood, so a load or a rewind followed by the same action rolls the same. A script whose dice are for variety rather than risk declares `rewinds reroll` once, at the top level: a rewind then restores everything but the generator, which keeps going, so the same action may roll differently. Loads still restore it. A branch world rolls from dice of its own, seeded from the run's seed and the tick the branch opened, so nothing in a branch changes what the present rolls. `rewinds` and `reroll` stay usable as names.

An evidence threshold counts matching facts or sums their third slot: `2 of Clue(_)` holds when at least two facts match, and `6 points of Clue(_)` holds when the matched facts' third slots total at least six. `_` is a wildcard in either argument, so `2 of Clue(_)` counts every subject and `2 of Clue(Hero, _)` counts the Hero's. A weighted condition reads the third slot as points, so `remember Clue(Diary, 3)` contributes three. Aggregates are conditions in `if`, `wait until`, and choice guards; `when` triggers and `where` guards keep their existing forms.

A number comparison reads the one value of a `property` relation: `if Gold(Hero) >= 3:` (P73-12, D-350). The operators are `>=`, `>`, `<=`, and `<`, the left side names the subject only (`Gold(Hero)`, never `Gold(Hero, _)`), and the right side is a whole number or another property's value, `if Rep(Hero) >= Mask(Hero):` (P74-08, D-359), naming one subject likewise. Each side reads its value signed or unsigned by its own range or axis, so `-3` on a range from -5 is below `2` on an unsigned property. A subject with no value, on either side, fails every operator, so `Gold(Hero) <= 3` is false for a Hero who has no Gold; test `not Gold(Hero, _)` for that. A set relation (several rows) is refused, since it has no single value: total it with `3 points of Gold(Hero, _)`. On an axis the comparison is signed, so `if Mercy(Valerius) >= -3:` and `if Mercy(Valerius) < 0:` read the value as written, and a number outside -10 to +10 is refused. Equality stays `Gold(Hero, 3)` and its negation `not Gold(Hero, 3)`. A comparison joins `and`, `or`, and parentheses like any condition, and is a condition in `if`, `else if`, `wait until`, and choice guards, not in `when` triggers or `where` guards. It compiles to a new opcode, `query_compare` (0x36), so an engine from 1.12 or earlier refuses a package that uses one at load (`InvalidBytecode`).

## Reactive Rules

```bespoke
when Ready(Hero) and Carries(Hero, Key):
  say Hero: "Ready."

when Hero is Ready:
  say Hero: "Now."

when Hero stops Ready:
  say Hero: "Not yet."

when Hero forgets Ready:
  say Hero: "It expired."

when Hero arrives at Door:
  say Hero: "Here."
```

`when` is edge-triggered. It accepts one or more fact patterns joined by `and` (a comma is accepted until 2.0 and means the same), any of them negated with `not` (or `!`) as in a cue guard (D-271), a rising state phrase (`when X is Y`; `when currently X is Y` is accepted until 2.0 and means the same), a falling state phrase (`when X stops Y`; `stops being` is accepted until 2.0 and means the same), an expiry rule (`forgets`), or arrival at a declared mark. `when X forgets Y:` runs only when a `remember ... for N ticks` fact expires, never on a `forget`; for both, write `when X stops Y:`. `bespoke check` warns when nothing remembers the fact for a time, since the rule then never runs (P73-05, D-340). `or` joins fact patterns as it does in a guard (P73-11, D-349): `when Lit(Lamp) or Lit(Torch):` fires when the whole condition turns from false to true, so it fires when the first of them starts to hold and not again while either still does; when the lamp holds and the torch then lights, nothing fires. It fires afresh once neither holds and one does again. The same rules apply as in a guard: all `and` or all `or`, parentheses to mix, a variable only some branches bind cannot be read in the body, and the first branch that holds supplies a one-shot rule's row (the first row in name order across the branches). `when each`, `is`, `stops`, `forgets`, and `arrives at` take no `or`. A package that uses `or` in a rule or guard carries a required `ORGP` section, so a reader from 1.12 or earlier refuses it by name. A bare `when Ready:` is the unary pattern `Ready(Ready)` and exists only for compatibility; prefer an explicit fact or state phrase.

Where actors stand (D-229): the engine keeps `StandsAt(<Actor>, <Mark>)` for each actor at rest on a mark, and none while it walks, refreshed as each tick begins and ends, for a script that reads it. `if A is near B:` holds when the two stand on one mark or on marks a walkway joins (a walking actor counts from the mark it last reached); `if A is not near B:` is its negation. A one-room game uses them to say where an action must happen.

An actor arrives when a walk ends on the mark, including a walk to the mark it already stands on (D-036). The walk a host makes to bring the player over to a clicked person or prop (D-092) is not an arrival: the action it fires decides, so `on cue Uses(Hero, Hatch): walk Hero to HatchMark` arrives once, whether the player clicked from across the room or typed the command (D-220).

A rising or expiry one-shot `when` rule fires once when its trigger starts to hold (or forgets), binding the first matching row in canonical name order (or the expired fact) when its body reads trigger variables (D-324); a falling one-shot `when` rule still cannot read trigger variables (D-161). `when each` fires once for each matching row as that row starts to hold, and its body reads the row's variables as a cue handler reads its parameters (P48-16, D-170, D-186):

```bespoke
when each Holds(who, Sword):
  remember Armed(who)
  say Hero: "Someone has a sword."
```

- Rising, falling (`stops`), and expiry (`forgets`) forms all take `each`; only `when each X arrives at Y:` is a compile error (`D-325`).
- For rising `when each`, a row that stops holding and starts again fires again; for falling `when each`, each row that stops holding fires once (`D-325`); for expiry `when each`, each expired row fires once (`D-325`). Rows that fire on the same tick run in canonical name order, first trigger variable first.
- A row's body runs on the entity its first trigger pattern's subject binds: it interrupts that entity's routine, or runs as a fiber of its own when the entity has none. An `interrupt X with:` body names its own target.
- The rows each rule holds are saved, and rewinds restore them, so a load or a rewind fires only rows that start afterwards.

## Musical Drafts

`draft Name(C, D, E, F)` declares exactly four note names from `C` through `B`, plus octave `C5` (`D-029`, `D-327`). `reverse OtherName` optionally names the reversed sequence. Draft names and note sequences must be unambiguous. `draft Name random [palindrome] [up to <Note>] [needs <Note>...] [reverse OtherName]` derives unique per-run 4-note melodies deterministically from the run seed (`D-329`), forcing mirror-symmetric `(a, b, b, a)` motifs when `palindrome` is set and gating progression via note ceilings (`up to`) and required pitches (`needs`). `weave Name on Target` is valid only in an executable body and the draft may be declared later in the file; `DistaffReach(<Actor>, N)` caps playable notes from `1` to `8`.

Scripts can also play 4-note melodies in world audio and adjust distaff visual feedback (`D-328`):
- `echo Draft` plays a declared forward or reverse draft sequentially at 0.25 s per note; `echo(n1, n2, n3, n4)` and `echo n1, n2, n3, n4` play four explicit note names (`C..C5`). `echo` works in routine, handler, rule, choice, `during`, and `dialogue` bodies.
- `remember DistaffMode(Practice | Standard | Expert)` selects HUD hints: `Practice` (default) shows staff lines, pitch heights, and note letters; `Standard` hides note letters on both noteheads and buttons; `Expert` hides staff lines and pitch contours, leaving a 4-step progress row and unlabelled pads. Do not declare `relation DistaffMode` if you want the engine to read it (`D-180`).

## Text blocks (P73-03, D-338)

A `text` block names words that depend on the world, so one `say` line covers every case instead of a tree of `if`s, each saying the whole line:

```bespoke
text LockerState:
  if Closed(SteelLocker): "a latched locker"
  if Contains(SteelLocker, SpareFuse): "the open locker, a fuse inside"
  else: "the open, empty locker"

on cue Surveys(Operator):
  say Operator: "Snow scratches the glass beside {LockerState}."
```

- A `say` line, in a handler, routine, rule, or dialogue, writes `{Name}` where the words go. As the line is said, the first row whose condition holds gives the words; with none holding, the `else:` row's words, or nothing when there is no `else:`.
- A row is `if <condition>: "words"`, with any condition an `if` takes (`and`, `or`, `not`, `N of`, D-335), or `else: "words"`, which comes last. A block has at least one row and a capitalised name, declared once.
- Conditions and words are read where the line is said: a handler's parameters work in both, and a row's words may hold `{who}`, `{count ...}`, and other blocks' names.
- A block that names itself, directly or through other blocks, is refused (`TextNamesItself`). A line whose blocks could be said more than 64 ways is refused (`TooManyTextLines`); split it into two lines.
- Blocks are written into the line as it compiles, one branch per row: no new opcode or package section, so a compiled game loads in every 1.x reader. `text` stays usable as a name.
- Only `say` lines read blocks; `look` lines, `respond` tables, and phrases do not.

## Status line (P74-19, D-368)

A game may show one line of its numbers across the top of the stage:

```bespoke
status: "REP {Rep(Player)} | MASK {Mask(Player)} | CHILD {Child(Player)}"

scene Stairwell:
  status: none
scene Office:
  status: "Office | REP {Rep(Player)}"
```

- `status:` at the start of a line is the game's; indented under a scene, it is that scene's own line, or `status: none` to show nothing there. A game declares at most one, and so does each scene.
- Each placeholder is `{Rel(Subject)}`: a property and a declared thing. It shows the subject's number, or a thing's shown name, or `?` while the fact is missing; values update every frame. Other placeholders (`{count ...}`, a parameter) are refused (`StatusPlaceholder`), as are an undeclared property (`StatusRelation`) or thing (`StatusSubject`). A signed range prints its minus sign, and the width check counts it (D-372).
- The line holds 76 columns. Check counts the widest it can fill: its own text, a ranged number's widest bound (`from 0 to 99` is two digits), and ten digits for an unranged number. Past 76 it is refused (`StatusTooWide`). A thing's name has no known width, so such a line warns, and at run time a line past 76 ends in `...`.
- It is drawn over the top of the art, in the band the developer HUD's line uses; under F8 the developer line takes the band instead. A headless run prints `Status: ...` whenever the line changes.

## Speech boxes and balloons (P72-03, D-332, P72-04, D-352)

A game's `say` lines go to the message log under the stage by default. One line chooses message boxes instead:

```bespoke
speech: click
```

- `click`: each line also opens a box with the speaker's name and portrait (D-330), one at a time in order. While a box waits, a realtime clock holds, so nothing happens behind it; a click, Enter, Space, or S closes it.
- `timed`: the same box closes on its own after the line's talk time (about three display frames a byte, from one to six seconds), and the clock keeps running. It shows no "click to continue" hint; a click still closes it early.
- `above` (P72-04, D-352): each line is drawn in a small balloon over its speaker's head for the line's talk time plus half a second, and the clock keeps running. Long lines wrap (three lines at most, then "..."); a balloon slides inward at the room's edges; balloons from different speakers that would overlap stack upward, the newest highest. A line with no speaker on the stage (narration, or a person who is in another room) opens a timed box instead. The log keeps every line. Browser, desktop, and the Studio play window.
- `log`: the default; lines appear in the log only.
- The log keeps every line in every style. Headless runs ignore the style.
- P, or the page's Menu button, opens the game menu (P75-02, P76-02, D-381, D-384): Resume, Save, Load, Restart, Sound, and Help, and Quit in the desktop window. The clock, the music, and the art's animations stop, and clicks, commands, and buttons wait until the player resumes. A `button` with `key P` keeps the key; the page's Menu button still works. `clock: turns` games have the menu too, except on a text-first page.
- The keys that move the clock (Space to pause, N to step, R to rewind, and the desktop's Left and Right arrows to scrub) answer only while the developer HUD shows, or in a game that opened with it, such as `bespoke run --dev-hud` (D-380).
- Games start with the player HUD (D-333): the log under the stage shows only with the developer HUD (F8) or in a `speech: log` game. Under `click` or `timed`, replies such as LOOK text and "Nothing happens." open boxes too, with no speaker. A game has one speech style; a second `speech:` line is a compile error. `speech` stays usable as a name.
- `cards: centred` (P74-30, D-376) puts dialogue panels and click-through message boxes in the middle of the stage instead of on its bottom edge, still never over the log or the bars; `cards: bottom`, the default, keeps them there. A game says it once. Presentation only, in the optional `CRDS` section; a reader that skips it puts the cards at the bottom.
- The message log of a `speech: log` game goes once it has been read (P74-29, D-379, P76-06, D-388): it stays whole for ten seconds after its newest line, fades out over one more, and comes back with the next line, a repeated one included. After `game over` it stays up, since the ending and what may be typed next are in it. L brings back a faded log, and the page's Log button hides the log or shows it. In a game with no command bar L hides the log too; where a player types, a "look" begun before Enter must not (D-389). While it is hidden, replies and `say` lines open message boxes, and a box holds the clock until it is read. A `button` with `key L` keeps the key, and the page's Log button still works. F8's developer HUD always shows the log. **`log: stays` keeps the log on screen with no switch.** `log: fades`, the default since 2.0, may be written out; a game has one `log:` line, and `fades` under another speech style is a compile error, since the log is already hidden there. The time is counted in display frames, so nothing in the world, a save, or a transcript changes. Presentation only, in the optional `LOGF` section; a reader that skips it keeps the log on screen.

### Line breaks (P74-24, D-377)

`\n` inside quoted text breaks the line there, and `\n\n` leaves an empty row, for a pause:

```bespoke
narrate "You were just fine!\n\nYou are not fine."
```

- It works wherever players read sentences: `say`, `narrate`, a `prompt` and its heading, a choice, a `text` block's row, `look` and `respond` lines, `phrase` lines, `game over`, hints, and duel and dilemma lines. Spaces at either side of a break are not drawn.
- Message boxes, prompts, and choices show empty rows. A balloon, the message log, and a prompt's heading break the line but skip empty rows, since they are small.
- A name, a button or verb label, a verb's phrase, a `status:` line, and an `ask` prompt each show on one row, so a break in one is a compile error.
- A quoted string may also run onto the next script line, which keeps long text tidy: the source's line end and indentation read as one space. Only `\n` breaks the shown line.
- Any other backslash is an ordinary character; there is no other escape.
- A headless run prints a break as `\n`, so each event stays on one line.

### How much of a line shows (P74-17, D-366)

Each surface shows a set number of bytes of a line (`src/text_limits.zig`). A longer line is cut on a whole character and ends in `...`, so a reader sees that something is missing.

| Surface | Bytes |
| --- | --- |
| Message box (`click`, `timed`, and narration or an off-stage speaker under `above`) | 256 |
| Speech balloon (`above`) | 160, then three wrapped lines |
| Message log and banner | 512 |
| A choice in the dialogue panel | 160 |
| A choice set's prompt (D-367) | 480 |
| A prompt's heading (D-367) | 64 |
| An `ask` prompt | 160 |
| A line after its placeholders are filled in | 512 |
| A speaker's name over a box | 32 |
| A status line (D-368) | 76 columns |

- `bespoke check` warns when a `say` or `narrate` line's literal text (its text outside `{...}` placeholders, since a placeholder may print nothing) passes the surface the script's `speech:` style sends it to, and when a choice's text passes 160. A line in a dialogue warns once, however often it is talked.
- Rows are limited too (P74-24, D-377): a message box or a prompt shows 12, a choice 5, a balloon 3, a prompt's heading 2. Text with more ends in `...`, and check warns when the text's own breaks already pass them.
- Eight message boxes wait at most. A ninth is dropped, never holding the clock: its line is in the log already (or is logged then, for a duel's exchange), and the developer HUD (F8) counts the dropped boxes.

## Hearing (P73-06, D-343)

By default every `say` line is heard wherever its speaker stands. One line limits a person's lines to the room on stage:

```bespoke
hearing: room
```

- Under `hearing: room`, a `say` by someone standing on a mark of another room is not said: it is not shown, logged, or boxed. A game needs no `if Here(<Room>):` around lines the player should only overhear in the room.
- Always heard: narration (`narrate`), a speaker with no place in any room (`Dispatch`, `Narrator`), every line of a dialogue, and every line before a scene is on stage.
- `hearing: everywhere` states the default. A game has one hearing rule; a second `hearing:` line is a compile error. `hearing` stays usable as a name.
- The line is dropped as it is said, so `when` rules and goals that read facts are unchanged; only what is shown differs.

## The clock (P48-22, D-188)

A game's clock is realtime by default: it ticks once a second (adjustable while playing) whether or not the player acts. A turn game ticks only when the player acts:

```bespoke
clock: turns
```

- A typed command takes one turn when the parser resolves it to an action on things that are here, even if the script answers "Nothing happens." A refusal takes none: an unknown word, "You don't see that here.", or "Which do you mean".
- A click that acts on something takes one turn, as its typed form would. A walk advances the clock one tick at a time until it arrives, so crossing a room passes time, and the clock stops again on arrival.
- Engine actions never take a turn: saving, loading, rewinding, scrubbing, asking for a hint, or opening the inspector.
- `wait 3 ticks` in a turn game waits three turns, and `remember X for 3 ticks` lasts three turns.
- A turn settles (D-270): a cue fired during a turn runs within that turn. While the last tick queued cue handlers, the host ticks again, up to eight more ticks, before it reads the next command; the move counter still counts one. So a movement handler can end with `fire Surveys(Hero)` and the new room is described at once. Each settle tick is a tick, so a timed fact or a `wait` can run out within a turn that settles.
- `clock: realtime` may be written for the default. A game has one clock; a second `clock:` line is a compile error. `clock` stays usable as a name.
- Headless (`bespoke run --headless --input`), a turn game types its input lines in order: each line that takes a turn runs one tick, a walk runs until it arrives, and the run stops when the lines are spent or `--ticks` is reached. A line's leading number is read only by a realtime game.
- **Text template turn counter:** a `--template text` page shows how many turns the player has taken, kept across saves and rewinds while the engine's own tick count only grows. `reset turns` zeroes it on that tick, for example when leaving an opening title screen (D-346); it is `remember ResetTurns(Scene)`, which still works. The page reads the count with `game_turn_count()`.

## Includes (P48-15, D-169, D-185)

A game may span files. The main script names the others with `include`, and each is read as if pasted at its line:

```bespoke
scene Tallow Lane:
cast: Nell, Hobb
include "art.bespoke"
include "acts/one.bespoke"
```

- An `include` line starts at column 0, between declarations, with one quoted path; an indented one is a compile error.
- Every path, in the main script and in every file it includes, is relative to the project root (for `bespoke init` projects where `scripts/` sits under a directory with `build.zig.zon`, in Studio, or with `--root <dir>`, D-256) or the main script's folder (for standalone scripts), uses `/`, and has no `..` part, the rule PNG paths follow (D-156). So are the PNG paths inside included files.
- An included file may include others. A file already included is skipped, so including a common file twice, or two files that include each other, reads each once.
- Source order is the order after expansion: a handler in an included file stands where its include line does (D-160).
- A diagnostic names the file it is in and that file's line, such as `acts/one.bespoke:3:14: error: ...`.
- Only a compile from the command line reads includes. A package holds the expanded program, so a browser page or a host loading it never reads the other files; the browser compiles no script with an include.

## Key Grammar Notes
1. **`remember` / `forget`:** Declarative database mutations. `remember ... for N ticks` automatically attaches an expiration tick to the relation row, handling temporary buffs and debuffs natively.
2. **`interrupt ... with`:** Pauses an active routine (like `Patrol`), executes the interruption behavior, and automatically restores the instruction pointer once the condition resolves.
3. **Cues & Commands:** External inputs arrive as events (`on cue`), and physical actions (`walk`, `face`) emit lightweight bytecode instructions back to the host display layer.
4. **Names that do nothing (P73-04, D-339):** an undeclared name is legal (D-111), so `bespoke check` warns, without refusing, where a name looks like a slip:
   - a relation a condition reads that neither the script nor the engine writes (`if Lt(Lamp):` when only `Lit` is written), since the condition never changes;
   - `walk <Actor> to <Name>` where no scene has the mark `<Name>`; such a walk goes to the first mark;
   - a thing or speaker declared nowhere, used in one place, and one letter from a declared name (`say Haro:` beside `cast: Hero`); an off-stage voice with a name of its own does not warn;
   - a handler for a cue nothing in the script fires, one letter from a cue that is fired (`on cue Usse(...)` beside the built-in `Uses`). Cues the engine fires on its own, such as `EntersScene`, do not warn.

   It also warns, after any of those, at each spelling 2.0 removes (P76-01, D-383), and names what to write: `verb Name(...)`, `Rel[A, B]`, `!` for `not`, `scene: Name`, `transition to scene: Name`, `resume ...`, a comma between facts, `when currently`, `stops being`, and `say Scene:`. The script still compiles and plays as before. A score's `while` keeps `!`. A check lists 32 warnings and says how many more there are.

   A warning about a name ends in "did you mean ...?" when one name of the same kind is within one edit (D-111). A file included by another is checked with the main script; checked on its own, it may warn about relations the main script writes.
5. **Characters outside quotes (P74-01, D-353):** a character no token starts with is an error, never skipped. Scripts have no arithmetic operators, so `remember Rep(Player, 55 + 5)` is refused with a pointer to write `60` or to change a value with `raise` or `lower` (P74-07); `/` is read only in `scaled by X / N`; text with apostrophes, question marks, or curly quotes belongs inside double quotes. A `?` directly before a name marks a variable (`when Ready(?who):`, D-037) and means the same as the bare name.
6. **Name spelling:** A name in `scene Name:`, `cast:`, `props:`, `marks:`, or `transition to scene` is one or more words joined by single spaces (`scene Charter Yard:`). A name that needs a character a word cannot hold, such as an apostrophe, is written in double quotes and taken whole: `scene "Brine's Boarding House":`, `transition to scene "Brine's Boarding House"` (D-101).

## Dialogue Choices

`choice "text" [if <condition>] [where <pattern>]` statements in an executable body compile into one set for that fiber. A top-level choice set is also accepted and runs during initialisation. At runtime the VM evaluates every guard against World facts and records only the eligible options, up to nine.

- If no option is eligible, execution continues after the set in the same tick.
- Otherwise the fiber suspends. `VM.dialogue_view()` reconstructs the offered set from facts; `VM.choose(index)` clears it and resumes the fiber at the chosen body. The body can `say`, change facts, or call another routine; after it ends, execution continues after the whole set.
- The set is World state: `DialogueOpen`, `DialogueOption`, `DialogueBody`, `DialogueFiber`, `DialogueEnd`, `DialogueRevision`, and `DialogueChosen` facts survive snapshots and rewinds. Hosts that create choices at runtime use `VM.open_generated_dialogue`, whose options carry an opaque action id instead of a compiled body; `VM.choose` returns that action and no fiber is involved.
- A host presents an NPC as the speaker with `VM.set_dialogue_speaker(owner, npc)`. The set stays keyed by `owner`, the fiber's entity, so selection is unambiguous.
- A choice whose guard names a relation the script declares but nothing writes (no `remember` anywhere, not an engine relation) can never be offered, and `bespoke check` warns, naming the choice; a `not` guard on such a relation always holds, which also warns (P47-04, D-204). Scripts with societies or degradations are not checked.
- A `prompt` line directly before a choice set gives the panel a prompt over the choices (P74-18, D-367): `prompt "Which way?"`, or with a heading on its own row under the speaker, `prompt "Night Shift": "{Calls(Hero)} calls are waiting. Which first?"`. Both are filled in as a `say` line is. A `prompt` anywhere but the line before a choice is refused; a set without one shows none, even after a set that had one.
- A choice's text is filled in as the set opens, as a `say` line is (P74-20, D-369): `choice "Pay {Toll(Gate)} coins."`. Choice text past 160 bytes warns and is cut with `...`.
- A choice lists matches when its `where` names a new lowercase variable (P74-20, D-369): `choice "{Label(f)}" where CaseFile(Player, f) from Page(Player) take 7:` offers one choice per match, with `f` bound in its text and its body. Matches come in declaration order, the order the script first names the things, so `S2` comes before `S10`. `from` (a whole number or a property's value) skips that many matches and `take` (1 to 9) offers at most that many; a script pages a long list with its own More and Back choices that raise and lower the property. One pattern may name one variable (`ChoiceEachPattern`); a set of nine offers must fit, so a listed choice without `take` offers what the others leave, and only one may leave it out (`ChoiceEachTake`, `DialogueTooLarge`); `from` and `take` need a variable (`ChoiceWindowWithoutMatch`). A listed choice needs its own stack, so it is refused in an `interrupt with` body and in a `when` body that reads no variable (`ChoiceEachHere`).
- Keep each spoken line and choice within 60 characters (`dialogue_panel.MAX_COLUMNS`, D-084); a choice's `[n] ` number counts toward it. The panel fits its width to the text and wraps longer lines, so a short line reads at a glance.

```bespoke
on cue TalksTo(Hero, Guide):
  choice "Ask about the gate.":
    say Guide: "It opens at dawn."
  choice "Show the sigil." if Carries(Hero, Sigil):
    say Guide: "Then you may pass."
```

### Dialogue blocks (P47-15, D-206)

A `dialogue <Name>:` block holds a conversation, and `talk <Name>` in any handler or routine runs it where it stands, exactly as if its lines were written there: it compiles to the same choice sets, and plays, saves, and rewinds the same way.

```text
dialogue AskGuide:
  speaker Guide
  say "Well, traveller?"
  choice "Pay the toll." if not Paid(Hero):
    remember Paid(Hero)
    say "Thank you kindly."
  choice "Goodbye.":
    say Hero: "Farewell."

on cue TalksTo(Hero, Guide):
  talk AskGuide
```

- A dialogue holds `speaker <Name>` (once, first), `say "<text>"` (the speaker's) or `say <Name>: "<text>"`, `prompt` on the line before a choice (D-367), `choice` with its `if` and `where` guards and nested lines, `remember`, `forget`, the number writes `raise`, `lower`, and `roll ... into` (`D-364`), `talk <Other>` to hand on to another dialogue, and mid-dialogue staging lines: `wait`, `animate`, `act`, `fire`, and `shake screen` (`D-323`). Anything else is an error naming the line; walks and other routine statements stay in handlers and routines.
- A `say` without a name in a dialogue with no `speaker` line is an error. A dialogue is declared once.
- `talk` that names no dialogue is an error at the `talk`, and so is a `talk` that leads back to a dialogue already running (a dialogue may not talk round to itself).
- `talk` is a word of the language only when a name follows it on the line, so `talk` stays usable as a name.
- `dialogue <Name>(who, ...):` takes values (D-344): `talk <Name>(Tellwright, ...)` gives one thing per lowercase name, and inside the dialogue each name stands for its thing in lines (`{who}`, said by display name), conditions, choice guards, `remember`, and a nested `talk`. A `talk` giving the wrong number of values is an error at the `talk`. A dialogue still may not talk round to itself, even with other values: a routine runs several in turn (`talk Ledger(Tellwright)` then `talk Ledger(Marrow)`).

## Stageplay Paths

A `path` block declares one operational approach. It owns the facts changed when the route is selected (`remember`, `forget`, `now`, or a state phrase) and the routines that belong to it.

```bespoke
path Wits:
  remember ChosenWits(Hero)
  routine WitsSolution(Hero):
    say Hero: "I have a plan."
```

The host selects a path with `VM.select_path(compiled, "Wits")`, or a script with `choose path Wits` (D-225). The path entity receives `PathActive(Wits)` immediately, and the block's fact statements run on the next tick. Scripts can test the active route with `if PathActive(Wits):`. Routines declared inside the block carry a generated guard: when another route is active they halt before their first body instruction. Selecting a different path returns `PathAlreadyChosen`; selecting the same path again is a no-op. Path routine names share the top-level routine namespace, and a name already declared anywhere else is a compile error at the second declaration. Path facts are ordinary World facts, so saves and rewind restore them.

Path facts can change the route's topology and NPC repertoire. `WaypointBlocked` is a normal unary relation whose subject is the mark entity with the same name as a waypoint. Scripted walks plan around blocked waypoints. Existing obstacle predicates such as `Trapped` and `PortalBlocked` keep their usual meaning, and `PathActive`-guarded choices prune dialogue. Locks apply when a walk is planned; an in-flight walk keeps its path. In a room with walk areas, a blocked mark takes room on the floor as a person standing on it would, so a route across the floor goes round it too (D-289).

```bespoke
relation WaypointBlocked(mark)
path Wits:
  remember WaypointBlocked(BackAlley)
  remember Trapped(Hero)

on cue Talk(Hero, Guide):
  choice "Read the ledger" if PathActive(Wits):
    say Guide: "Only the wits route knows this."
```

## Mechanic Declarations

Scripts may carry immutable configuration for engine mechanics alongside executable routines and cues. A host selects a declaration from the compiled program and initializes the corresponding runtime module. Runtime progress remains in World facts.

```bespoke
society Hamlet:
  need Hunger:
    worse high
    max 100
    worsens 3, at rest 1
    seeks at 55
    trade from Baker: price 5, relief 50, floor 5
    steals past 80: relief 60, floor 10
    item "a meal"
  need Energy:
    worse low
    max 100
    worsens 2, at rest 0
    seeks at 22
    stay at Cottages: restore 14, until 90
    activity sleeping, unaware
    state "tired", verb "sleep"
  member Baker:
    gold 30, idle working
    need Hunger starts 25
    need Energy starts 85
    routine working every 1 tick at Bakery
    work at Bakery every 5 ticks, earns 1, restocks
    merchant Bakery Bread
    owns Bread
    carries Bread
  enforcer Constable
  holding Jail
  gathering Square
  flight to Farm then Cottages every 4 ticks
  friend Baker Constable

duel RiddleContest:
  pair River:
    challenge "What runs but never walks?"
    reply "A river."
    variant 1 "What has a mouth but never speaks?"
  fallback "I do not know."
  win 3
  tier Sphinx 1
  fatigue Inquiries "calm":
    stage AnnoyedWith 2 100 "annoyed"

degradation ReactiveContainers:
  substance TestReagent
  stage Sound lasts 120 ticks
  stage Etched lasts 80 ticks
  stage Failed lasts forever
  vessel TestVial holds 12, filled 8, starts Sound
  spill 1
  relations Contains Volume ContainerStage ContainerExposure ContainerFailedAt
```

A duel may list several `fallback` lines. A fighter who knows no comeback is offered one of them, in order, one per fumbled round; the fighter's `DuelFumbles` count picks it (D-076).

Society `need` and `member` order is significant. It establishes need and roster indexes, including society tick evaluation order. Duel pairs and tier variants preserve source order. A degradation profile's stage order is its progression order; every nonterminal stage has a positive duration and the final stage has duration zero. Each vessel declares capacity, initial volume, and initial stage. `spill N` removes up to N volume per tick while the vessel or its `Carries` holder is moving. The optional `relations` line supplies five distinct names for contents, volume, stage, exposure, and failure location. Compilation rejects invalid capacities, stages, members, providers, activities, and waypoints.

The engine runs a declared society by itself (D-219): its starting facts are written on the first tick, and every tick moves its members after the script's rules. A host writes no code for it.

### Labelled rows (P73-07, D-345)

Society and degradation rows are written with a word before each value, as above. Each labelled row compiles to the same declaration as the positional row the next table lists, which stays valid (D-173):

- `need Name:` opens a block of parts, in any order, each once, separated by commas or lines: `worse high|low`, `max N`, `worsens N` (pressure added each tick), `at rest N` (added each tick while the member stays for another need), `seeks at N`, and then either `trade from <Provider>|none: price N, relief N, floor N`, `steals past N: relief N, floor N` or `never steals`, and `item "..."`; or `stay at <Place>: restore N, until N`, `activity <Activity>` with `unaware` when a member staying for it cannot witness crimes or hear rumours, and `state "...", verb "..."`. `relief` and `floor` on the `steals` line are the theft's. Every part is required; a missing, repeated, or unknown part is an error naming it, and a trade need takes no stay parts or the reverse.
- `member Name:` takes `gold N` and `idle <Activity>` as lines in its block. A member's `need Name starts N` takes `, worsens N` and `, buys from <Name>` when the member's differ from the society need's; left out, the society need's own apply, as `none` does in the positional row.
- `routine [Activity] every N ticks at Stop, Stop`, `work at Place every N ticks, earns N[, restocks]`, and the society's `flight to Place [then Place] every N ticks`.
- `stage Name lasts N ticks`, `stage Name lasts forever` for the last stage, and `vessel Name holds N, filled N, starts Stage`.
- A flag (`unaware`, `restocks`) is written when true, as `broadcaster` is.

The complete society directive set, in its positional form, is:

| Scope | Directive |
| --- | --- |
| Society | `need Name high|low Max Rate RestingRate Seek trade Provider|none Price Relief Floor Critical|none TheftRelief TheftFloor Item` |
| Society | `need Name high|low Max Rate RestingRate Seek stay Place Restore Until Activity Unaware State Verb` |
| Society | `member Name Gold IdleActivity:`; nested `need Name Value Rate|none Provider|none`, `routine Activity|none Period [Stops...]`, `work Place Every Earn Restock`, `merchant Post Goods`, `broadcaster`, `enforcer` (`D-326`), `owns [Items...]`, and `carries [Items...]` |
| Society | `enforcer Name|none`, `holding Place|none`, required `gathering Place`, required `flight FirstPlace SecondPlace|none Every`, and repeatable `friend A B` |
| Society tuning | `radii Witness Gossip Warrant Arrest`, `grudges WitnessTicks TheftTicks`, `priority N`, `currency Unit`, and `relations Gold Activity Tending Friend Rival Grudge Owns Carries StolenFrom CrimeScene Witnessed KnowsRumor WarrantFor Arrested` |

`true` and `false` are the boolean values in society declarations. A positional optional value uses `none`.

The complete duel directive set is `pair Name:` with required `challenge` and `reply` strings plus contiguous `variant 1`, `variant 2`, and so on; repeatable `fallback` strings; `win N|none`; `tier Opponent N`; `fatigue CountRelation "calm label":` with one or more `stage Relation At TTL "label"` lines; `relations HeardChallenge MasteredReply Counters VariantOf DuelTier Advantage DuelsWon`; and, since D-226, `deal among Name, Name...`, which deals the challenges and replies among those fighters once, from the game's dice, and `stumped Name: "line", "line"...`, a fighter's own lines, in rotation, when it has no reply. The deal and the stumped lines ride in the optional `DBTS` package section.

A script starts its duel with `duel <Player> with <Foe>`, usually in a `TalksTo` handler (D-226). As the tick ends the engine starts the bout: the player leads if she has a challenge to throw and the foe is no master; each round is offered as a choice set of her challenges or replies with joke answers, the foe answers or is stumped, and whoever reaches `win` ends it, firing `WinsDuel(<Winner>, <Loser>)`. A player already in a duel starts no second one. Hosts answer a round with `host.answer_duel`.

A script can `pour CupA into CupB` (D-318). Both vessels must belong to the same degradation profile. The statement transfers all liquid if the target is empty, sound enough to hold it, and large enough for the full amount. A refused pour leaves the vessel facts intact. The source stops degrading when emptied, and exposure starts on the target at its current damage stage. A handler can bind the vessels as cue parameters and inspect the volume property immediately after the transfer. Quote a source name that contains spaces.

The complete degradation directive set is one `substance Name`, two or more ordered `stage Name Duration` lines, one or more `vessel Name Capacity InitialVolume InitialStage` lines, optional `spill N`, and optional `relations Contains Volume Stage Exposure FailedAt`.

### Grids

A room may carry one discrete grid overlay (P25-01, D-054). The grid complements the room's waypoints; it does not replace them.

```bespoke
scene Great Hall:
marks: HallDoor, HallStair

grid HallFloor in "Great Hall":
  size 8 4
  cell 20
  origin 0 0
  flammable 2 1 3 1
  liquid 0 3
  blocking 7 0 1 4
  place HallDoor 0 2
  place HallStair 6 0
```

`size W H` and `cell N` are required; `origin X Y` defaults to `0 0` and may be negative, which a grid over the art's upper or left part needs (art pixel 0, 0 is world -15, -32; D-201). Cell (x, y) covers room coordinates from `origin + x*N` up to, not including, `origin + (x+1)*N`. An attribute line names one cell, or a rectangle when it adds a width and height. The attributes are `flammable`, `liquid`, `blocking`, `burning`, and `smoke`. `place` moves a mark of the same room to the centre of a cell; `place <Mark> <x> <y> up <N>` sets it N world units above the centre, as a row near the message band needs (D-229). A mark has one source of position: a room block that places it and a grid that places it is a compile error naming the room line (D-201), and a mark a grid places needs no line in its scene's room block. A grid holds at most 4096 cells, and a room has at most one grid; quote multi-word room names.

Each set attribute is a fact on the grid entity: `CellFlammable(HallFloor, index)`, `CellLiquid`, or `CellBlocking`, where `index` is `y * W + x`. The host lifecycle writes the declared layout once, so later changes survive save, rewind, and re-initialisation. A script reads and writes the cell facts as any other (D-230): `if CellLiquid(HallFloor, 5):` and `when CellBurning(HallFloor, 4):` read a cell, `remember CellLiquid(HallFloor, 5)` wets one, and a torch lights one as the grid's own fire does, with `forget CellFlammable(HallFloor, 2)` and `remember CellBurning(HallFloor, 2) for 8 ticks`, the `burn` rate. A mark standing in a `blocking` cell is treated like `WaypointBlocked`: scripted walks plan around it, and a walk to it is refused.

### Scores (P28-03, D-062)

A `score` declares four-part music in Music Macro Language (D-060). Each part line holds one MML string; `drums` uses `k`, `s`, and `h`. A `scene` line makes the score that scene's default. The one-line form is a lead-only score.

```bespoke
score Calm:
  lead "t96 o4 l8 v8 @2 e g a g e4 d4 L c4 e4 g2"
  bass "o3 l4 v9 @7 c g a e L f c g c"
  drums "l8 v7 k h h h L k h s h"
  scene Gatehouse

score Chase: "t140 o4 l8 @2 v9 L [c d e d]2 [e f g f]2"

when Alarm(watch):
  play score Chase

when Warden forgets Alarm:
  stop score
```

`play score <Name>` overrides scene music in every scene until `stop score` or another `play score`. Parts loop together from their `L` once every part has ended (D-061). Melodic parts (`lead`, `bass`, `chords`) use chiptune envelopes `@0` to `@7` by default, may select built-in 2-operator FM presets `@f0` to `@f7` (Brass, Organ, Harpsichord, Bell, FM Bass, Strings, Flute, Clav; D-253), built-in SID-style presets `@s0` to `@s7` (PWM Lead, Resonant Bass, Fast Arp Chord, Sync Lead, Ring Bell, Filtered Pad, Acid Lead, Snappy Synth) with optional 3-step arpeggios `A<o1>,<o2>` (`-24` to `24`) or `A0` to clear (D-254), or script-declared custom FM/SID instruments `@(<Name>)` (D-257, D-258). The choice is world state, so saves and rewinds restore it.

A mark `!<Name>` in a part's string names a moment in the score (P63-02, D-301). It takes no time, may not sit inside a repeat, and a part names it once; the same mark in several parts must fall at one score time, and fires once there. While a score with marks plays, the world keeps its position: each tick steps one second of music at the score's tempo, and each mark passed fires `MusicAt(<Score>, <Mark>)`, whose handler runs on the next tick. The position is `#` facts of `Music`, so saves and rewinds keep it, and the music jumps to the world's position at a mark when the two have drifted more than a beat apart. A `clock: turns` game steps no music clock, so its marks fire nothing.

A `jump <From> to <To> while <Fact>` line jumps the score from one of its marks to another while the fact holds (P63-03, D-302). The fact names things or a number, and `!` negates it. As the score reaches `From`, the first such jump whose guard holds sends it on from `To`: the notes sounding end and those sounding at `To` start, `From` fires its `MusicAt` cue, and `To` fires none. A jump acts every time its guard holds, so `remember` arms it and `forget` disarms it. In a `clock: turns` game the music takes the same jumps as it reaches its marks.

```bespoke
score Watch:
  lead "t120 o4 c1 !Calm e1 !Turn g1 !Gale c1 d1"
  jump Turn to Calm while !Storm(Harbour)
```

A score line `leave at mark` makes every change away from the score wait for its next mark (P63-05, D-304): after `play score`, `stop score`, or a scene change asks for other music, the score plays on to the first mark it reaches, and the music asked for starts from its top there. A score without the line changes at once. A jump may also land in another score, `jump <From> to <Score> <Mark> while <Fact>`, which then plays from that mark and becomes the score playing, as if `play score` had named it.

```bespoke
score Watch:
  leave at mark
  lead "t120 o4 c1 !Calm e1 !Turn g1 c1"
  jump Turn to Alarm Siren while Storm(Harbour)

score Alarm:
  lead "t150 o5 c4 e4 !Siren g2 c2"
```

A fade moves a part's volume (`lead`, `bass`, `chords`, `drums`, 0 to 100 percent of what the score writes), the `tempo` (25 to 400 percent of the score's), or the `transpose` (-24 to 24 semitones) over beats at the tempo playing (P63-06, D-305). A script fades with `fade music <what> to <N> [over <beats>]`, in a routine, a handler, or at the top; one beat if `over` is left out, and `over 0` is at once. A score line `fade <what> to <N> [over <beats>] while <Fact>` steers the thing from the next mark while the fact holds, and lets it go back to the script's value at a mark once the fact stops holding; a score with one needs a mark. Fades act on a score with marks, a save keeps them midway, and a new score starts at its written volume, tempo, and key. A transposition moves each new note by the nearest whole semitone.

```bespoke
score Watch:
  lead "t120 o4 c1 !Calm e1 !Turn g1 c1"
  drums "k4 h4 s4 h4 k4 h4 s4 h4"
  fade drums to 30 over 4 while Calm(Harbour)
  fade tempo to 130 over 8 while Storm(Harbour)

when Alarm(Harbour):
  fade music transpose to 2 over 0
```

A part line ending `while <Fact>` is a layer (P63-04, D-303): it plays in time but is heard only while the fact holds (or, with `!`, does not). It comes in and goes out at the score's next mark after the fact changes, fading over one beat, or over the beats a `fade <beats>` names (0 to 64; `fade 0` cuts). A score with a layer needs a mark. A new score starts with the layers whose facts hold, and a save keeps which are heard.

```bespoke
score Watch:
  lead "t120 o4 c1 !Calm e1 !Turn g1 c1"
  drums "k4 h4 s4 h4 k4 h4 s4 h4" while Storm(Harbour) fade 2
```

```bespoke
score Theme:
  lead "t120 o4 c1 !Bridge e1 L !Top g1"
  bass "o3 c1 !Bridge g1"
  scene Gatehouse

on cue MusicAt(Theme, Bridge):
  remember HeardBridge(Watch)
```

Custom 2-operator FM instruments use `instrument <Name> fm:` and custom SID instruments use `instrument <Name> sid:` anywhere at the top level (up to 32 each per script, sharing one unique name table; omitted fields keep defaults):

```bespoke
instrument WarmBrass fm:
  algorithm fm
  feedback 4
  modulator mult 2, detune 0, wave sine, level 180, attack 40, decay 80, sustain 140, release 40
  carrier mult 2, detune 3, wave sine, level 220, attack 30, decay 60, sustain 200, release 50

instrument GlassPulse sid:
  wave saw, pulse
  duty 20480
  pwm rate 120000, depth 8192
  sync hard true, ring false, semitones -5, detune 300
  filter mode low_pass, cutoff 3600, sweep -12, resonance 190
  envelope attack 100, decay 80, sustain 180, release 45
  arp offsets -12 7, samples 735

score Fanfare:
  lead "t112 o4 l4 @(WarmBrass) c d @(GlassPulse) e2"
```

Valid FM operator parameters are `mult` (`1..255` half-steps, `2` = `1.0x`), `detune` (signed phase offset), `wave` (`sine`, `half_sine`, `abs_sine`, `quarter_sine`), `level` (`0..255`), `attack` (`0..65535`), `decay` (`0..65535`), `sustain` (`0..256`), and `release` (`0..65535`); `algorithm` is `fm` or `additive` and `feedback` is `0` to `7`.

Valid SID lines are `wave` (`triangle`, `saw`, `pulse`, `noise`), `duty` (`2048..63488`), `pwm` (`rate <u32>`, `depth <0..65535>`), `sync` (`hard <bool>`, `ring <bool>`, `semitones <-24..24>`, `detune <i32>`), `filter` (`mode off|low_pass|band_pass|high_pass`, `cutoff <128..16384>`, `sweep <-32768..32767>`, `resonance <0..255>`), `envelope` (`attack`, `decay`, `sustain 0..256`, `release`), and `arp` (`off` or `offsets <o1> <o2>` from `-24..24`, plus `samples <1..65535>`).

### Typed commands (P26-01, D-057, D-260)

A typed line such as `> pour the grog into the mug` is matched against sentence shapes (frames) and becomes a cue. The engine provides built-in frames for looking, opening, closing, taking, putting in, using, talking, appealing, presenting, and walking; a script adds its own, which are tried first.

```bespoke
command Pours: "pour <thing> into <thing>"
command Takes: "take <thing>", "get <thing>", "pick up <thing>"
alias ExposureSlip: "slip", "receipt"
```

- One `command` line may give several phrases for its cue, separated by commas on that line; each is its own frame, as if written on its own line (D-210). A script may declare 51 phrases in all, the room the engine always had; `limit commands N` raises that, up to 408, and a phrase past the limit is a compile error rather than a frame dropped.

- A frame is lowercase words and at most two `<thing>` slots, starting with a word and never with two slots side by side. Engine frames (`DEFAULT_FRAMES`): `look at <thing>`, `look <thing>`, `l <thing>`, `examine <thing>`, `x <thing>` (`LooksAt`); `look`, `l` (`Surveys`); `inventory`, `inv`, `i` (`Inventory`); `drop <thing>` (`Drops`); `wear <thing>`, `put on <thing>` (`Wears`); `remove <thing>`, `take off <thing>` (`Removes`); `turn on <thing>`, `switch on <thing>` (`SwitchesOn`); `turn off <thing>`, `switch off <thing>` (`SwitchesOff`); `wait`, `z` (`Waits`); `listen to <thing>`, `listen <thing>`, `listen` (`Listens`); `smell <thing>`, `smell` (`Smells`); `sit on/in <thing>`, `sit down`, `sit` (`Sits`); `stand up`, `get up`, `stand` (`Stands`); `lie down on <thing>`, `lie on/in <thing>`, `lie down`, `lie` (`Lies`); `open <thing>` (`Opens`); `close <thing>` (`Closes`); `take <thing> from <thing>`, `get <thing> from <thing>` (`TakesFrom`); `take <thing>`, `get <thing>` (`Takes`); `put <thing> on <thing>` (`PutsOn`); `put <thing> in <thing>`, `put <thing> into <thing>` (`PutsIn`); `use <thing> with/on <thing>`, `use <thing>` (`Uses`); `ask <thing> about <thing>`, `talk to <thing>`, `talk <thing>` (`TalksTo`); `present <thing> to <thing>`, `show <thing> to <thing>` (`Presents`); `appeal to <thing>`, `appeal <thing>` (`Appeals`, P45-05); `go to <thing>`, `go <thing>`, `walk to <thing>` (`WalksTo`). Submitting an empty line (bare Enter, or `wasm_submit_command(0)`) fires `Continues(actor)` via `host.run_command` if declared, taking a turn when handled.
- Preposition synonyms, verb synonyms, pronouns, replay, and multi-object clauses (`P56-01`, `P56-03`, `P56-04`, `D-261`, `D-263`, `D-264`): `onto` matches `on`, `inside`/`into` match `in`, `using` matches `with`, and `toward`/`towards` match `to`; canonical verb synonyms map `grab`/`get` -> `take`, `discard` -> `drop`, `place`/`set`/`insert` -> `put`, `shut` -> `close`, `inspect`/`check` -> `examine`, `speak` -> `talk`, `don` -> `wear`, and `doff` -> `remove` in frame matching. The pronoun `it` refers to the last resolved single-object command target while still in scope, and also updates automatically when a scripted event grants the actor a new held item (`sync_holdings`, `P57-04`, `D-269`), and `again` / `g` replays the last resolved line (`"Nothing to repeat."` if none). For `Takes`, `TakesFrom`, `Drops`, `PutsIn`, and `PutsOn`, slot 0 accepts `all`/`everything`, optional `but`/`except <exclusions>`, and `and`/comma-chained nouns (`drop all` and `put all in/on` skip `Worn` items); other verbs reject multiple objects (`"You can't use multiple objects with that verb."`), and an empty filtered set replies `"There is nothing to do that with."`.
- Room-level pre-action interception (`BeforeAct`, `P56-04`, `D-264`): before auto-walk, prop handlers, or built-in defaults run on any typed command except `Inventory`, `dispatch_command` tries `BeforeAct(actor, room, target)` (when a primary target exists) and then `BeforeAct(actor, room)`. If a matching script handler (including any `where` guard) fires, normal dispatch stops at once.
- Post-command room hook (`AfterAct`, `P57-01`, `D-266`): after any non-intercepted typed command except `Inventory` completes, `dispatch_command` reads the actor's current room and fires `AfterAct(actor, room, target)` (when a primary target exists) or `AfterAct(actor, room)` if a matching handler exists. Any command reply text is preserved, `reply.fired` becomes true so hosts tick the spawned handler, built-in fact updates are visible immediately to `AfterAct` guards, and script primary handlers run before `AfterAct` in FIFO order on that tick.
- Absent-object hook (`NotHere`, `P57-04`, `D-269`): when a typed command names a unique out-of-scope world entity and the current room defines a matching `NotHere(actor, room, target)` or `NotHere(actor, room)` handler, `interpret_command` dispatches `NotHere` (skipping `BeforeAct` and `AfterAct`) instead of failing with `"I don't know the word ..."` or `"You can't see any such thing."`. Unknown gibberish and rooms with no `NotHere` handler keep the standard fallback replies.
- GWIM inference and orphan prompt merging (`P56-05`, `D-265`): typing a bare single-object command (`take`, `drop`, `open`, `close`, `wear`, `remove`, `turn on`, `turn off`) resolves automatically with `"(the <name>) ..."` when exactly one in-scope entity satisfies the matching state trait. Otherwise, or when any command omits a trailing noun after a verb or preposition (`examine`, `look at`, `take <item> from`, `use <item> on`, `talk to`, `go to`), the parser prompts `"What do you want to <verb>?"` or `"What do you want to <verb> the <name> <prep>?"` and merges a bare-noun follow-up reply against the current scope.
- `me`, `self`, `myself`, and `yourself` name the person typing in any `<thing>` slot of any frame, a script's own included, so `command Hugs: "hug <thing>"` answers `hug me` with the player as its target (P74-25, D-378). A thing in scope or an alias that answers to the word wins, and so does a script's frame that spells it out. The words never become `it`, do not answer a which-one question, and the engine's built-in verbs do nothing to the player: without a handler or a `respond` line, `take me` is "Nothing happens.". `look <Player>: "text"` answers LOOK AT ME.
- Typed input ignores case, punctuation, and the articles `a`, `an`, `the`.
- An entity answers to the words of its name, split at capitals, spaces, and underscores (`ExposureSlip` answers to "exposure slip" and "slip"), and to the words of its `alias` phrases. Only what is in the actor's room (on surfaces or inside open or `Transparent` containers there), visible via `VisibleFrom(entity, room)` (`P57-02`, `D-267`), or carried by the actor (`Carries` or `InInventory`) can be named; in an unlit `Dark` room only carried entities and their visible contents are in scope (`VisibleFrom` landmarks stay hidden in `Dark` rooms unless `Lit` illuminates them). `VisibleFrom` entities stay out of `look`'s `"Hotspots here:"` list, and any `VisibleFrom` item whose `At` facts place it only in other rooms refuses `take` (`"You can't reach the <Name> from here."`) and is skipped by `take all` and GWIM `take`. A script moves a thing between rooms with `At(thing, room)` facts (D-209): an `At` fact puts it in that room's scope, and a prop someone carries (`Carries` or `InInventory`), placed in a container (`Contains`) or on a surface (`Supports`), or whose `At` facts name only other rooms, is no longer in the room its scene listed. If two things match, the command is ambiguous and the game asks which.
- Hosts that enable the window's command bar let the player type these lines: Enter or a click on the bar focuses it, Esc leaves, Up/Down recall history, Tab completes a word. A browser deck turns on the same bar with `command_bar`, and the page made by `bespoke init` has it on.
- Typed interactive verbs (`Opens`, `Closes`, `Takes`, `TakesFrom`, `PutsIn`, `PutsOn`, `SwitchesOn`, `SwitchesOff`, `Uses`, `TalksTo`, `Presents`, `Reads`, `Flips`) walk the actor to the target's mark (or the nearest mark to a room hotspot or its enclosing container/surface) when the actor stands elsewhere, matching `D-092` stage clicks. `LooksAt`, `Surveys`, `Inventory`, `Drops`, `Wears`, `Removes`, `Appeals`, and `WalksTo` do not auto-walk implicitly (`WalksTo` resolves marks, cast, hotspots, and contained items to walk to them).
- What the player sees: a matched, resolved command fires its cue, whose handler speaks on the next tick; if no script `on cue` handler answers, built-in handlers answer `Surveys` (room title, cast, hotspots, open/transparent container contents, and surface items, or `"It is pitch dark. You can't see a thing."` in an unlit `Dark` room), `Inventory` (`Carries`/`InInventory` list with `(worn)` and box contents), `Drops` (moves carried item to `At(item, room)`), `Wears`/`Removes` (`Worn`), `SwitchesOn`/`SwitchesOff` (`On` and `Lit` on `LightSource`), `Waits` (`"Time passes."`), `Listens`/`Smells`/`Sits`/`Stands`/`Lies` (default in-place sensory and posture replies), `LooksAt` (`look` text plus switch/container/surface state), and `Opens`/`Closes`/`Takes`/`TakesFrom`/`PutsIn`/`PutsOn` (with implicit take on accessible items placed into boxes or onto surfaces). Otherwise the reply is one of "I don't know the word \"x\".", "I don't understand that.", "You don't see that here.", "Nothing to repeat.", "Which do you mean: the brass key or the iron key?" (answer with a noun such as "brass"), or "Nothing happens." when nothing answers.

#### Containers, surfaces, and world traits (D-260, D-262)

Containment and object traits are ordinary fact state with no extra syntax or package format changes. Declare whichever of these relations a script uses:

```bespoke
entity SpareFuse, RedRuby, PewterMug
relation Openable(box)
relation Closed(box)
relation Locked(box)
relation Transparent(box)
relation Contains(box, item)
relation Supporter(surface)
relation Supports(surface, item)
relation Wearable(item)
relation Worn(actor, item)
relation Switchable(thing)
relation On(thing)
relation Dark(room)
relation Lit(thing)
relation LightSource(thing)
relation Carries(holder, item)

remember Openable(SteelLocker)
remember Closed(SteelLocker)
remember Contains(SteelLocker, SpareFuse)
```

- `Contains(box, item)` places `item` inside `box`; `Supports(surface, item)` places `item` on `surface`. `Scope.gather` hides items inside `Closed` opaque containers until opened, keeps items inside `Closed` `Transparent` containers visible to `look`/`examine` (while refusing `take`), and keeps `Dark` rooms hidden unless `Lit(room)` or a visible entity carries `Lit`.
- Without custom `on cue` handlers, the built-in handlers update `Closed`, `Contains`, `Supports`, `Carries`, `Worn`, `On`, and `Lit` (`LightSource`), refusing `Locked` or `Closed` containers and requiring holding a `Wearable` before `wear`/`put on`. Any script declaring a custom `on cue` handler takes precedence.

#### Classic scenario-craft authoring patterns (P57-05)

These idiomatic patterns compose Phase 56 and Phase 57 mechanisms from flat facts and cues with no custom host hooks:

1. **Timed escalating countdowns (`wait N` routines + `AfterAct`):** Use `on cue AfterAct(Hero, Room)` guarded by `!Escalating(Room)` to arm a multi-beat hazard the first time the player acts there, while the routine exits early if a counter-fact resolves it.

```bespoke
routine PumpFailure:
  say EngineRoom: "Water rises around your ankles."
  wait 3
  if Drained(EngineRoom):
    stop
  say EngineRoom: "The bilge alarms shriek across the deck."

on cue AfterAct(Hero, EngineRoom) where !Escalating(EngineRoom), !Drained(EngineRoom):
  remember Escalating(EngineRoom)
  start PumpFailure
```

2. **Bounded conversational and follow windows (`for N ticks`):** Assert expiring facts when an NPC asks a question or leaves a room so follow-up commands expire naturally with zero cleanup code.

```bespoke
on cue TalksTo(Hero, Gatekeeper) where !Answered(Hero):
  remember AwaitingReply(Hero, Gatekeeper) for 3 ticks
  say Gatekeeper: "Give the passphrase before the bell strikes."

on cue AfterAct(Hero, Courtyard) where AwaitingReply(Hero, Gatekeeper):
  say Gatekeeper: "Wait a moment longer and the gate shuts."
```

3. **Posture and impairment gating (`BeforeAct` + `where`):** Combine `BeforeAct(actor, room)` with posture facts toggled by `Sits`, `Lies`, and `Stands` (remember `Inventory` bypasses `BeforeAct` and `AfterAct` automatically).

```bespoke
on cue Lies(Hero, BunkBed):
  remember LyingDown(Hero)
  say Hero: "You stretch out on the bunk."

on cue Stands(Hero) where LyingDown(Hero):
  forget LyingDown(Hero)
  say Hero: "You swing your boots back onto the floor."

on cue BeforeAct(Hero, Cabin) where LyingDown(Hero):
  say Hero: "You will have to stand up first."
```

4. **Dynamic room descriptions (`Surveys`), cross-room landmarks (`VisibleFrom`), and absent objects (`NotHere`):** Override `on cue Surveys(Hero):` when live world facts change the room overview, link shared doors or distant sights across rooms with `VisibleFrom`, and handle out-of-scope references cleanly with `NotHere`.

```bespoke
remember VisibleFrom(IronDoor, Hallway)
remember VisibleFrom(IronDoor, Courtyard)

on cue Surveys(Hero) where Here(Hallway):
  if Closed(IronDoor):
    say Hallway: "A cold stone hall. The iron door stands shut."
  else:
    say Hallway: "A cold stone hall. Cold air blows through the open door."

on cue NotHere(Hero, Hallway, SilverCoin):
  say Hero: "The coin stays visible only from the yard parapet."
```

5. **Multi-component physical puzzle chains:** Express compound setups as independent facts updated by built-in verbs and joined by one `where` guard or `when` rule, keeping `it` synchronized when rewards are granted via `Carries(Hero, Item)`.

```bespoke
when Supports(Pedestal, Lantern), Lit(Lantern), !Unlocked(VaultDoor):
  forget Closed(VaultDoor)
  remember Unlocked(VaultDoor)
  remember Carries(Hero, VaultBadge)
  say VaultDoor: "Twin bolts draw back as the badge drops into your hand."
```

#### Verb Responses (P59-02, D-272)

A prop answers verbs from a table, beside its `look <Prop>: "text"` line, with no handler:

```bespoke
respond Door:
  Takes: "It is bolted to the wall."
  Pushes, Pulls: "It does not move."
  otherwise: "The door ignores you."
```

- Each line names one or more cues (an engine verb from the frames above, or a script `command`) and the words to answer with. `otherwise:` answers any other verb whose object is the prop. A table names a scene's prop and answers each cue once.
- A line answers as the command's reply, takes the turn the command takes, and fires nothing; `AfterAct` still runs. The command's first object's table is tried, then its second's.
- Most specific wins: a handler that names one of the command's objects (`on cue Takes(Hero, Door)`) answers first when its guard holds; the table answers before handlers that reach the objects only through variables (`on cue Pushes(Hero, thing)`) and before the engine's own verb, so `Takes:` refuses a take.
- `LooksAt` belongs to the `look` line: a reply line may not name it, and `otherwise:` never answers it, nor `WalksTo`, `Surveys`, or `Inventory`.
- A line with a speaker is spoken instead of shown (D-276): `Takes: Scout: "Too hot to hold."` is said by Scout, after the tick, when Scout takes it, as `on cue Takes(Scout, Lamp): say Scout: "..."` would. `Scene: "..."` narrates for anyone, and the table's own entity (`respond Keeper: TalksTo: Keeper: "..."`) answers anyone. A spoken line may name `LooksAt` and an item or mark; `otherwise:` takes no speaker. One cue may have a reply and several speakers' lines; a speaker's line answers first when that speaker acts. Clicks consult the table as typed lines do.

#### Regions (P59-03, D-273)

`region <Name>: <Room>, <Room>...` groups scenes. A room may be in several regions; a region is not a scene.

```bespoke
region Castle: CastleGate, Courtyard, ThroneRoom

on enter Castle:
  narrate "Paper banners stir as you pass under the gate."

on cue BeforeAct(Hero, Castle, thing) where Asleep(King):
  narrate "A paper guard raises a finger to his lips."
```

- `Here(<Region>)` holds while the stage is in any of its rooms.
- `on enter <Region>:` and `on leave <Region>:` fire only on crossing the region's edge, nested around the room's own: the room's leave, the region's leave, the new region's enter, the new room's enter.
- `BeforeAct`, `AfterAct`, and `NotHere` try the room (with the target, then alone), then each region holding the room in source order; the first that answers is the only one.

#### Hands Off and Game Over (P59-04, P59-05, D-274, D-275)

```bespoke
on cue Pulls(Hero, Lever):
  hands off
  narrate "The floor tilts."
  wait 3
  narrate "It settles, and so do you."
  hands on

on cue Jumps(Hero) where Here(TowerTop):
  game over "You fall a long way. *** You have been flattened ***"
```

- `hands off` locks the player's input: typed lines answer "Not now; watch." and take no turn, and buttons and clicks on the world do nothing. `hands on` gives it back. Under `clock: turns` the clock keeps running while it holds, so the beat plays out within the turn that started it (up to 240 extra ticks).
- `game over "text"` says the text as the stage, ends the routine or handler, and ends play. A typed RESTART, RESTORE, or UNDO picks an ending; any other line answers "Would you like to RESTART, RESTORE a saved game, or UNDO your last move?" (without RESTORE where the host keeps no saves, such as a browser page whose storage is blocked). UNDO goes back one turn, to before the move that ended the game; RESTART goes back to the start of play, keeps kept facts and saves, and then fires `Restarted(<Player>)` (P74-22, D-371), so `on cue Restarted(who):` does what a new run needs; the opening does not run again, and the first run starts without the cue. A browser page shows that prompt once when the game ends and stops its clock (D-351); the speed keys `-` and `+` exist in the desktop window only.
- The desktop window and the engine's page show the ending as a card (P76-07, D-390): what `game over` said, with Undo, Restart, and Load as buttons, about a second and a half after the last message box or balloon is read, or at once on P. The typed words stay the whole ending in a text-first page, in a page with a Start button of its own, and in a headless run. A click, a button, and a choice count as moves for UNDO there, as a typed line does.
- The world's clock stops at `game over`, so anything that needs a later tick never happens: a `wait` elsewhere, a `when` rule, or a change of music from a score that says `leave at mark`. To end on a finale, start it, `wait` until it has begun, and then say `game over`, with `hands off` before the wait (D-391).
- `hands` and `game` stay usable names: the statements match only as `hands off`, `hands on`, and `game over "..."`.
- In a browser page, a typed line that is only SAVE or RESTORE keeps or loads the first of the menu's four saved games, held in the page's storage across reloads (P59-07, D-277, D-384); a longer line such as `save the cat` is the script's. In the desktop window F5 and F9 save and load that slot. The menu's Restart does what RESTART does, at any time.
- The phrases `HandsOff`, `GameOverPrompt`, `GameOverPromptNoSaves`, `NoUndo`, `Undone`, `GameSaved`, `GameRestored`, `NoSavedGame`, `SaveRefused`, and `SaveBranched` reword what the player reads, and `AskTooLong` and `AskPlainText` reword why an `ask` asks again (P74-10).

### Presenting evidence (P44-03)

`present <thing> to <thing>` and `show <thing> to <thing>` are engine frames for `Presents`. The first noun is the evidence and the second is the character, matching the cue's roles: `on cue Presents(Ines, Pell, ExposureSlip):`.

The engine records `Presented(person, evidence)` before dispatching, so the presentation is World state whether or not a handler answers. `Presented` is a set relation: it keeps one row per distinct piece of evidence, so `1 of Presented(Pell, _)` counts what the character has been shown, and showing the same thing again runs the handler without adding a row. A routine or readout can follow that count, which lets a character's composure react to evidence as it arrives rather than to a fixed story beat.

The script decides what the character reveals, usually by branching on `Knows(person, evidence)`; `Believes` counts as knowledge and `Rejects` cancels it (D-134). A host calls `host.present(vm, compiled, actor, evidence, person)`, which records the fact and fires the cue. Its parameters take the evidence before the person, the reverse of the cue's target order. No statement or package format change is needed: `Presents` is an ordinary three-argument cue, with the person second.

Cue dispatch still tries the two target arguments in either order, as it does for `Uses`. The typed frames and `host.present` are what fix person-second, so a handler should declare that order: `Presents(Ines, Pell, ExposureSlip)`.

### Movers (P60-01, D-278)

A mover keeps an actor moving on its own, with no routine waiting on it:

```bespoke
routine Kennel(Dog):
  follow Dog after Hero

routine Watch(Guard):
  wait until Alarmed(Guard)
  chase Guard after Hero

on cue Catches(Guard, Hero):
  say Guard: "Got you."
```

- `wander <Actor>` walks the actor to a mark of its room chosen by the game's dice, rests a few ticks, and goes again. `follow <Actor> after <Target>` keeps it near the target (one mark, or marks a walkway joins), walking to the mark one short of it when it is not. `chase <Actor> after <Target>` walks it to the mark the target last reached, re-planning as the target moves; when both stand still on one mark the chase ends and the engine fires `Catches(Actor, Target)`.
- `stop <Actor>` ends the mover; a `walk` statement on the actor ends it too. Each statement sets or clears the mover and carries on at once.
- An actor holds one mover at a time: the newest replaces the last. Movers stay in the actor's room, plan around blocked marks, and wait while an agenda pursues with the actor. They are world state, so saves and rewinds carry them.
- The actor is one word or a quoted name. `wander`, `follow`, and `chase` are statements only with a name after them on the line.

### Layer images (P60-02, D-279)

A scene's layer image is a second picture the room's size, never drawn, whose colours mean something. The room block says what each colour does:

```bespoke
scene Yard:
  cast: Hero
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

on cue Steps(Hero, Puddle):
  say Hero: "My boots!"
```

- `layers: <Image>` under a scene names one frame the room's size (320x180, or as wide as a wide room's backdrop, D-308), from rows or a PNG, laid pixel for pixel over the backdrop.
- `behind <r> <g> <b> at <y>`: the backdrop's pixels under that colour are drawn over anyone whose feet stand above art row `y`, so a person walks behind a hedge until their feet pass the hedge's foot. Paint the colour over the scenery that should hide people and set `y` to the row where that scenery meets the ground. Depth needs a backdrop. In a scene with a backdrop, people are drawn farthest first by their feet, and a prop's sprite standing in front of someone is drawn over them.
- `trigger <r> <g> <b>: <Prop>`: a walker whose feet enter that colour fires `Steps(Walker, Prop)` on the next tick, once per entry. The prop must be one the scene lists; it need not have a sprite. While the feet stay inside, it does not fire again; leaving and stepping back in fires it once more. The check reads each walker's position on the tick clock, so a replay fires the same cues.
- `no-go <r> <g> <b>`: a walkway whose line between its marks crosses that colour is never walked, whether a `walkway` line declared it or it is the default chain, so walks go round and a mark standing in it cannot be reached.
- Every colour must be in the layer image, once. A scene with `layers:` needs colour lines, and colour lines need `layers:`. A layer maps at most 64 colours. The words start a room line only when a number follows.

### Scalers (P60-03, D-280)

A room's `scale` line draws people smaller the farther up the picture they stand:

```bespoke
room Yard:
  mark Gate at 40 160
  mark Well at 200 60
  scale 100 at 160 to 50 at 60
```

- `scale <percent> at <y> to <percent> at <y>`: a person whose feet stand on the first row is drawn at the first size, one on the second row at the second, and one between at a size in proportion. Past either row a person keeps that row's size. Either end may be larger.
- Sizes are 10 to 400 percent, the two rows must differ, and a room has one `scale` line.
- Cast members drawn as sprites scale, with their parts. Props keep their size, as does anything drawn in an area. Clicks and the hover outline follow the drawn size.
- Scaling is drawing only: walks, facts, saves, and replays are the same with or without it.

### Walk areas (P60-05, D-282)

A room's `walk area` lines say where the floor is, so a WALK click anywhere on it walks there:

```bespoke
room Yard:
  mark Gate at 40 160
  mark Well at 200 100
  walkway Gate to Well
  walk area 20 90, 300 90, 300 170, 20 170
```

- `walk area <x> <y>, <x> <y>, ...`: one polygon, its corners in art pixels in order, at least 3 and at most 32. A room may have up to 8; the floor is all of them together, edges included. A polygon has no hole, so a floor round a fountain is several areas side by side.
- A WALK click on open ground goes to the point clicked when it is on the floor, and to the nearest point on the floor's edge when it is not. The player walks the shortest way over the floor, round its corners and other people's feet (P61-05, D-285); a WALK click on a mark and a walk over to a prop or a person take the same kind of route, and so does every other walk in the room (D-287). Where no route over the floor reaches the point, the walk follows walkways to the mark nearest it with a clear straight line to it, then walks the line.
- Marks, people, and props still take a click first: a click on a prop's area walks over to the prop.
- A person standing on a spot off the marks stands on no mark: no `when ... arrives at` rule fires there, no exit is taken, and `StandsAt` holds nothing. Their next walk goes back to the mark they came through first.
- People take room on the floor (P61-04, D-284): everyone on stage but the player blocks a footprint at their feet, 5 art pixels either side and 4 up and down at full size (D-286), scaled as the room's `scale` line draws them. A click inside a footprint walks to its edge, and every walker's route goes round it (D-287). A walker who finds someone stepped into its way routes round them; under way, it gives way to people standing still and, between two walkers, one keeps its way by a fixed order (the lower entity id) while the other goes round; with no way round, it stands for two ticks in case they move, then walks on through, and does not look for a way again until someone it gives way to moves (D-289, D-291). A walk to a point inside someone's room stops at their edge (D-290).
- A verb other than LOOK on a person, in a scene with walk areas, walks the player to stand beside them rather than on their mark: on the side the player comes from, feet a sprite's width apart at the person's size, or the other side when that one is taken or off the floor. When the verb acts, the two turn to face each other (`Faces`, D-281); a person who is walking keeps their heading.
- Scripts still name marks: a script's walk goes to the mark, along the floor of a room that has one (D-287). Marks a route passes are no arrival; the walk's last mark is.

### Walk-to points (P62-02, D-295)

A prop may say where a walk to it ends and which way the walker faces there:

```bespoke
room WatchOffice:
  prop DutyBook at 204 94
  area DutyBook: 188 80 32 28
  walk to DutyBook at 204 110 facing Up
```

- `walk to <Prop> at <x> <y> [facing <Direction>]`: the point in art pixels, and a direction a `Faces` fact names (`Up`, `Down`, `Left`, `Right`, `UpLeft`, `UpRight`, `DownLeft`, `DownRight`). The prop is one the scene lists, and a prop has one `walk to` line. In a room with walk areas the point must be on their floor.
- A walk to the prop, by a click with any verb or a typed command, ends on the point when the room has walk areas, and on the mark nearest it when it has none. Without a `walk to` line it ends on the mark nearest the foot of the prop's area, or nearest the prop, as before.
- A door's picture: when the point stands on an exit's own mark, a WALK click on the prop goes through the exit once the player gets there, as a WALK on the mark does (D-337). Other verbs walk over and fire their cue, and do not leave.
- Whoever stops there, the player or anyone a script walks, faces the direction, or toward the prop when the line names none, in a game that keeps `Faces` (D-281).
- Stored in the optional `WKTO` package section; a reader that skips it walks to the nearest mark.

### Shut and ruled walk areas (P62-03, D-297)

A walk area may have a name a fact shuts it by, a facing, and a scale of its own:

```bespoke
room Quay:
  scale 100 at 170 to 80 at 100
  walk area 20 130, 300 130, 300 170, 20 170
  walk area Gangway: 120 100, 200 100, 200 130, 120 130
  walk area 200 100, 240 100, 240 130, 200 130 facing Up scale 90 at 130 to 60 at 100

routine Tide(Harbourmaster):
  remember AreaShut(Gangway)
```

- `walk area [<Name>:] <x> <y>, ... [facing <Direction>] [scale <percent> at <y> to <percent> at <y>]`: the name is one word, and one area in the whole game answers to it; the facing is a direction a `Faces` fact names; the scale is the room `scale` line's form.
- `AreaShut(<Name>)` shuts the area: it is no floor while the fact holds, and forgetting the fact opens it. Walks under way in the room find a new route the tick it changes, clicks never walk into it, and a mark on it (and on no open area) is blocked as a `WaypointBlocked` mark is, so a walk to that mark is refused. Someone standing on the area when it shuts may still walk off it.
- Whoever's feet are in an area with a facing faces that way, walking or standing, and walks in that direction's loop; it wins over a `face` line while they stay in the area.
- An area's scale sizes people whose feet are in it, in place of the room's `scale` line.
- Stored in the optional `WKRL` package section; a reader that skips it keeps every area open, unturned, and sized by the room.

### Wide rooms and the camera (P64-02, D-308)

A room is as wide as its backdrop, from 320 to 1280 art pixels; the screen shows 320 of it. Marks, props, walk areas, walk-to points, and the layer image use the room's own x, and the camera shows the part around the player.

```bespoke
scene Quay:
  marks: Steps, Crane
  backdrop: QuayWide        # 640x180

on enter Quay:
  pan camera to Crane over 4 ticks

on cue Looks(Hero, Steps):
  camera follows Hero
```

- In a wide room the camera follows the player: it stays put while they stand in the middle third of the screen, moves only as far as keeps them there, and never passes the room's edges. A new room starts with the player centred.
- `pan camera to <Mark> [over <N> ticks]` moves the camera, an even share each tick, until the mark is centred within the room's edges, then holds there; one tick if `over` is left out, at most 60.
- `camera at <Mark>` cuts there at once and holds. `camera follows <Actor>` lets go of a hold and follows that actor.
- The camera is world state, `#` facts of the `Camera` entity, stepped each tick after the walkers, so saves, rewinds, and branch worlds keep it; the display glides between ticks, with the walkers (D-312), and draws a cut, or a move of more than half a screen in one tick, at once. A room one screen wide keeps no camera facts, and the orders do nothing there.
- A click or tap on the stage is read in the room's pixels, the camera's left edge added.
- The camera lines compile to `remember` lines and add no opcode; an older reader refuses a package with a wide backdrop by its image size check.

### Heights above and below the floor (P64-03, D-309)

A person or prop may be drawn above the floor (on a ledge, a ladder, a crate) or below it (wading, in a pit), while their feet stay where they stand:

```bespoke
room Quay:
  walk area 20 130, 300 130, 300 170, 20 170
  walk area Ledge: 120 100, 200 100, 200 130, 120 130 height 24
  walk area 200 100, 240 100, 240 130, 200 130 height -12

on cue Climb(Hero):
  remember Raised(Hero, 30)

on cue Wade(Hero):
  remember Lowered(Hero, 8)
```

- `height <N>` ends a `walk area` line, after any facing and scale: anyone whose feet stand in the area is drawn `N` art pixels above the floor, or below it when `N` is negative, from -64 to 120.
- `Raised(<Thing>, <N>)` draws one person or prop `N` art pixels above the floor, at most 120; `Lowered(<Thing>, <N>)` draws it `N` below, at most 64. A fact wins over the area. Each is a property of one number, and remembering one forgets the other for the same thing; forgetting both puts it back on the floor. Facts hold no negative number outside an axis, which is why sinking is its own relation.
- A height moves only the drawing. Depth order, layers, the floor, routes, triggers, and scale all read the feet's own row, so a raised person still walks behind what stands in front of their feet. A height does not grow or shrink with the person's scale.
- A thing drawn below the floor is cut at its feet's row, so only what stands above the floor shows.
- Clicks, the hover outline, and names follow the figure where it is drawn. A prop painted into the backdrop, with no sprite or look, stays where it is painted.
- A script that declares its own `Raised` or `Lowered` keeps it, and the engine reads no height from it (D-180).
- Area heights ride in the optional `WKHT` package section; a reader that skips it draws everyone on the floor. The facts add no section or opcode.

### Screen shake (P64-04, D-310)

A script shakes the stage for a number of ticks, as presentation only:

```bespoke
on cue Fires(Cannon):
  shake screen for 6 ticks strength 4
```

- `shake screen for <N> ticks [strength <S>]`: 1 to 60 ticks, and a strength of 1 to 8 art pixels, 2 when left out. A new shake replaces one under way.
- The backdrop, people, props, and their names move; the status bar, verb bar, message band, and the rest of the window stay still. The edge the stage uncovers is black.
- The stage wobbles in a fixed pattern on both axes, easing off over the last three ticks, so every host draws the same frames.
- A click on the stage is read where things are drawn, the shake's offset taken off.
- Whether the stage shakes is world state of the `Camera` entity, stepped each tick after the camera, so saves, rewinds, and replays agree; nothing in the game reads it. A shake that ends leaves no facts.
- The line compiles to a `remember` and adds no opcode or section; an older reader keeps the fact and does not shake.

### Acting as a click does (P64-05, D-311)

`act` walks an actor over to a person or prop and acts there, as a click with that verb does:

```bespoke
routine Errand(Hero):
  act TalksTo(Hero, Purser)
  act Gives(Hero, Purser, Coin)
  act Uses(Hero, Lamp)
```

- `act Cue(Actor, Target)` or `act Cue(Actor, Target, Target)`: the actor walks where a click on the target would take them (beside a person on a floor, to a prop's `walk to` point, else to the mark), the two face each other when the target is a person, and the cue fires. The line waits for the tick the cue's handler runs on, so the next line runs after it.
- Any actor may act, not only the player.
- An act on a target in another room or out of reach, or one whose walk does not finish (another walk sent mid-way), is dropped: no cue fires, and the script goes on. Hold the player's hands with `hands off` (D-274) where a click must not cut in.
- `act LooksAt(...)` does not walk, as a click with LOOK does not.
- `act` is a word, as `fire` is: a variable named `act` still reads `act is lit`.

### Motion between ticks (P65-01, D-312)

The world moves walkers once a tick; the window draws them, and the camera, gliding between ticks. There is nothing to write.

- Each person is drawn a tick behind: partway from where the previous tick left them to where this tick put them, by how much of the tick interval has passed. A walker never overshoots a corner or a stop.
- A person new to the stage, a change of room, a rewind, scrub, or load, and a move longer than the walker's own speed (`place`, a door) are drawn where they land.
- A click or hover finds a person where they are drawn.
- Turn games glide the same way while the player walks, since their clock runs at the same interval then (D-188).
- It is drawing only: the world, saves, rewinds, and transcripts are the same as without it. A page that does not pass the fraction (`wasm_set_tick_progress`), an offscreen window, and render tests draw each tick's own positions.

### Agendas (P33-01, D-038, D-056)

An agenda is an actor's intention to intercept a target when its trigger lines hold.

```bespoke
relation Investigated(who, place)
relation Warned(who)

agenda WarnOff:
  actor Keeper
  target Hero
  priority 3
  cooldown 60
  requires Investigated(Hero, Boathouse)
  unless Warned(Hero)
```

- `actor` and `target` are required and must differ; `priority` (default 0) and `cooldown N` (ticks, default 0) are optional, and `once` ends the agenda for good after its first encounter.
- `requires Rel(A, B)` must hold and `unless Rel(A, B)` must not. Arguments are names or `_`; a one-argument line matches any object. There are no variables. An omission window is an expiring prerequisite: `remember Investigated(Hero, Boathouse) for 120 ticks`.
- Each agenda is an entity with `AgendaState(Agenda, Idle | Pursuing | Done)`, so scripts can test or react to it (`if AgendaState(WarnOff, Pursuing):`). A pursuing agenda whose trigger stops holding goes back to `Idle`.
- When several agendas target the same actor, one pursues: highest priority, then the actor with the shorter route, then the first declared.
- A pursuing actor walks to the mark its target last reached and follows when the target moves on. When both stand still on the same mark, the agenda ends (with its cooldown, or for good if `once`) and the engine fires `Intercepts(Actor, Target, Agenda)`. While pursuing, the actor carries `Pursuing`, and society routines do not move it.

```bespoke
on cue Intercepts(Keeper, Hero, WarnOff):
  remember Warned(Hero)
  choice "I was only looking.":
    say Keeper: "Look elsewhere, then."
```

### Goals and hints (P44-01, D-134)

A goal declares what the player has to make true, and a query reports the next need as a hint, in the story's voice while the character can reason about it.

```bespoke
relation Carries(holder, item)
relation Read(who, item)
relation Investigated(who, place)

remember Knows(Ines, Archive)
remember Knows(Ines, ExposureSlip)

goal RecoverThePlate:
  need TakeTheSlip:
    met Carries(Ines, ExposureSlip)
    room Archive
  need ReadTheLog after TakeTheSlip:
    met Read(Ines, TelescopeLog)
    room TelescopeFloor
    hint 3 "The log names the plate once you hold the slip."
```

- `need <Name> [after <Need>, <Need>]:` opens one need. `met <Fact>` is required and takes one or two arguments, with `_` as a wildcard. `after` lists needs of the same goal that must hold first.
- `room <Name>` is the place the room tier names. Without it, the need inherits the scene that declares the prop or mark it names. A proof whose rooms are finer than its scenes names the room.
- `hint <tier> "text"` replaces one generated tier: 1 names the room, 2 the thing, and 3 the relation. Each tier at most once per need. A need may also write tiers above 3, which have no generated text (P48-13, D-183); past 3 the script needs `limit hints N` covering its highest tier, up to 24. Asking for a tier a need lacks answers with its highest tier below the one asked, and the result names the tier it gave, so one hint control can step through any number of tiers.
- Declaration order is the search's order. A goal is done when every need holds; a need is on the frontier when it is unmet and every `after` need holds.
- The query takes the tier and the player entity, and reports the first frontier need whose entities the player knows, together with `holmesian` or `doylian` and whether the text was authored. Knowledge is `Knows` or `Believes` about the player, and `Rejects` cancels either, so a script asserts knowledge when a scene shows the character something.
- When no frontier need is one the character could reason about, the query reports the first unmet need in declaration order as the author: it may name a room or a thing the character has not met.
- The query reads facts and writes none, so a save, a rewind, or a replay reports the same hint for the same world. Cycles in `after`, duplicate need names, an unknown prerequisite, and a missing or invalid tier are compile errors.

### Spellbooks (P44-04, D-136)

A spellbook declares three kinds of words and the combinations that spell something. A combination resolves to the cue named after the spell.

```bespoke
relation Lit(thing)

spellbook Grimoire:
  power Spark, Forge
  element Ember, Water
  form Bolt, Ward
  spell Kindle: Forge, Ember, Bolt
  spell Douse: Spark, Water, Ward

on cue Kindle(Maren, Crucible):
  remember Lit(Crucible)
```

- `power`, `element`, and `form` each take a comma-separated list of words. A word's tier is its position within its kind, counted from one; the tier orders the author's vocabulary and does not gate a cast.
- `spell <Name>: <Power>, <Element>, <Form>` names a combination. The commas are optional. Each word must be declared in the position it occupies, and the spell's name becomes the cue that fires when it resolves.
- One book per script. A word or spell name declared twice, a spell that names an undeclared or misplaced word, two spells over the same triple, and a fourth word in a row are compile errors.
- `spell.cast(book, world, caster, name)` and `spell.combine(book, world, caster, power, element, form)` resolve through `src/spell.zig`, which is program data and reads the fact table without writing any. `host.cast(vm, compiled, caster, name, target)` fires the cue for a resolved spell.
- `at <Prop>` names the prop the book is worked at (D-231). USE or TALK on it, by click or typed, opens the engine's word menu instead of firing `Uses` or `TalksTo`: a power, then an element, then a form, each step offering the words of that kind the caster knows and a way to step back. A full triple fires its spell's cue with the caster and the prop, or says `SpellFizzles`. The prop must be in some scene's `props:` line, and a book has one `at` line. It is carried in the optional `SPAT` package section.
- In a game with a spellbook, the command bar reads `cast <Spell>` and `combine <Word> <Word> <Word>`, the words in any order (D-231). Both fire the spell at the `at` prop, which must be in the caster's room; a word the caster has not learned, a triple the book does not join, or a spell whose words they lack replies with its phrase and changes nothing. Completion offers `cast`, `combine`, the words the caster knows, and the spells whose words they all know. The menu's and the bar's sentences are the `Spell...` phrases below, which a `phrase` line overrides.
- Each word is gated by discovery: the caster knows a word through `Knows` or `Believes`, and `Rejects` cancels either. An unknown word refuses the combination before any cue fires, so a fizzle changes no state. The Word Foundry (`--word-foundry`) teaches the words through three clues and shows two spells and one refusal; its headless transcript is checked against a golden.

#### Fire, smoke, and water (P25-02, D-055)

A grid may also declare `burning` and `smoke` cells and four rates. Each rate is off unless declared.

```bespoke
grid HallFloor in "Great Hall":
  size 8 4
  cell 20
  flammable 1 1 6 1
  burning 0 1
  liquid 7 3
  burn 6
  spread 2
  dissipate 10
  flow 4

when Hero is InBurningCell:
  remember Scorched(Hero)
```

- `burn N`: a fire lasts N ticks, then the cell is spent and cannot relight. Without it, fires never go out.
- `spread N`: a fire that has burned N ticks lights its flammable, dry, unlit neighbours (up, down, left, right). An ignited cell stops being flammable.
- `dissipate N`: every fire keeps smoke in its cell; the smoke clears N ticks after the fire last fed it.
- `flow N`: on every tick divisible by N, liquid spreads into neighbouring cells that are not blocking. Liquid puts out any fire in its cell, and a wet cell cannot catch.

All decisions in a tick read the grid as it stood at the start of that tick, so the result never depends on cell order, and rewinds replay exactly. The engine marks each actor with `InBurningCell`, `InSmokeCell`, and `InLiquidCell` for the cell it stands in; `when Actor is InBurningCell:` and `when Actor stops being InBurningCell:` react to them on the following tick.

### Decisions (P44-05, D-137)

A decision offers an actor the options it knows and fires one cue with the winner.

```bespoke
relation Chose(decision, option)

decision LeadAtTable:
  actor Maren
  fires CardPlayed
  requires Turn(Maren)
  unless Closed(Trick)
  option SaltTwo:
    picks 4 when SuitLed(Salt)
    drops 2 when High(SaltThree)
  option ReedOne:
    picks 1 when SuitLed(Salt)
```

- `actor` and `fires` are required. `requires` and `unless` are the trigger lines, the same shape agendas use, with `_` as a wildcard and no variables.
- An option is offered only when its actor knows the option's entity: `Knows` or `Believes`, with `Rejects` overriding. A hand is the set of cards its seat knows, so another seat's cards are never candidates.
- `picks N when <clause>` adds N when the clause holds, `drops N when <clause>` subtracts, and `unless` inverts the clause. Each line's magnitude is 1 to 100.
- The highest total wins and an equal total keeps the earlier option. A decision whose options are all unoffered resolves to nothing and fires nothing.
- A decision point is a rising edge: the engine chooses once while the trigger holds and re-arms when it falls. The choice is the set fact `Chose(Decision, Option)`, which a script reads by declaring that relation; it clears on re-arm.
- The cue fires with the actor and the winning option. A handler can name the option exactly (`on cue CardPlayed(Maren, SaltTwo):`) or take it as a parameter its body reads (`on cue CardPlayed(Maren, card):`, D-161).
- Scoring reads facts and draws no random number, so a replay makes the same choice.

#### Red lines (P45-02, D-145)

```bespoke
red lines Valerius: Execute, BurnGranary
```

- A red line is an option the character never takes, in any decision where it is the actor. The engine removes a vetoed option before scoring, so it is never chosen, even when it would score highest.
- Each name must be an option that some decision offers that character. A misspelling is a compile error, and so is a decision whose every option is vetoed, since it could never choose.
- A character's red lines are declared once, name each option once, and hold at most 16 options.
- Red lines are fixed when the script compiles: they are not facts, so no `remember`, `forget`, save, rewind, or value drift changes them. A decision point whose offered options are all vetoed chooses nothing and fires nothing, as an empty hand does.
- Red lines veto decision options only; agendas, cues, and typed commands are unaffected.

### Value axes (P45-01, D-144)

An axis is a virtue a character holds from -10 to +10. The script names every axis; the engine names none.

```bespoke
axis Justice between Cruelty and Leniency
axis Mercy between Vengeance and "Condoning Harm"

remember Justice(Valerius, 8)
remember Mercy(Valerius, -3)
```

- `axis <Virtue> between <Pole> and <Pole>` declares the axis. The virtue names it; the two poles name the ways it fails, and a pole may be quoted or run to the end of its phrase. The two poles differ, and neither repeats the virtue.
- The axis is a property relation named after the virtue, so `Justice(Valerius, 8)` is one fact per character and a later `remember Justice(Valerius, 2)` replaces it (D-007). +10 is the virtue held fully; lower values lean toward failure.
- A character holds no value on an axis until a `remember` gives it one; there is no implicit zero.
- A value on an axis must be a whole number from -10 to +10, in a `remember` and in a condition such as `if Mercy(Valerius, -3):`. Anything else is a compile error, and so is `Mercy(Valerius)` without a value. A negative number is a compile error everywhere except on an axis.
- An axis cannot reuse the name of a declared `relation` or `property`, and each axis is declared once.
- At run time every write is clamped into the range, so a host call, a loaded save, or later drift stores -10 or +10 rather than a value past it. The state inspector lists the value as a signed number on its character.
- `drift step N`, indented under the axis, sets how many drift points move a value on this axis one step (P48-13, D-183): 1 to 20, and 5 when omitted. It belongs to the axis because a character's points on it add up across every dilemma that drifts it.
- Scoring a decision by value is not part of this item: `picks` and `drops` lines still read facts, and dilemmas that compare two axes arrive with P45-03.

### Dilemmas (P45-03, D-146)

A dilemma weighs one value axis against another and answers by tier.

```bespoke
axis Justice between Cruelty and Leniency
axis Mercy between Vengeance and "Condoning Harm"

dilemma StolenBread:
  actor Valerius
  fires Judged
  requires Accused(Thief)
  weighs Justice against Mercy
  leans 3 toward Justice when Criminal(Thief)
  leans 4 toward Mercy when Famine(Town)
  strong Justice: "The law is the law." -> Hang
  moderate Justice: "A night in the cells." -> Jail
  neutral: "Show me why I should spare him." -> Wait
  moderate Mercy: "Pay for the loaf." -> Fine
  strong Mercy: "Feed him and let him go." -> Pardon
```

- `actor`, `fires`, `weighs`, at least one `requires` or `unless` line, and all five tier lines are required. Both axes must be declared with `axis`, and they differ.
- The delta is the actor's value on the first axis minus its value on the second, plus each `leans` line that holds (`unless` inverts the fact). A value the actor does not hold counts as 0. Each lean is 1 to 10, at most 8 lines, and leans toward one of the two weighed axes.
- By default 7 or more is strong toward the first axis, 3 to 6 moderate, -2 to 2 neutral, -6 to -3 moderate toward the second, -7 or less strong toward it. `tiers <strong> and <moderate>` sets the two boundaries, mirrored around zero (P48-13, D-183): `tiers 8 and 4` makes 8 or more strong and 4 to 7 moderate. The moderate boundary is from 1 and below the strong one, which is at most 100. A missing or repeated tier is a compile error that names it, such as `dilemma 'StolenBread' has no line for the strong Mercy tier`.
- When the trigger rises, the actor says the tier's line, the engine records `Chose(StolenBread, Jail)`, and the cue fires with the actor and the action: `on cue Judged(Valerius, Jail):`. The dilemma weighs once while the trigger holds and re-arms when it falls.
- A neutral result waits for evidence: each tick on which something new has been presented to the actor (`present <thing> to <person>`), the dilemma weighs again, speaking and firing again. Evidence that turns a `leans` line on can move it to another tier.
- A tier action on the actor's red lines is a compile error. A dilemma may not share a decision's name.

#### Value drift (P45-04, D-148)

```bespoke
  drifts 3 toward Mercy when Repaid(Thief)
  drifts 4 away from Loyalty when Robbed(Baker)
```

- A `drifts` line in a dilemma adds points toward or away from an axis each time its fact becomes true, once the dilemma has been weighed at least once. `unless` inverts the fact. Points are 1 to 10, at most 8 lines, and the axis may be any declared axis.
- Every 5 points move the character's value one step, or the axis's `drift step`. One dilemma moves each axis at most 2 steps over the whole game, or the number its `drift cap N` line gives (1 to 20, P48-13, D-183); further points from it are dropped.
- Drift stops at -10 and +10, and points that would push past the end are discarded rather than saved up. Drift never changes red lines.
- Drift is facts: `Mercy drift(Valerius, 1)` holds the points not yet spent and `Mercy drift steps(StolenBread, 2)` the steps a dilemma has used, so saves and rewinds keep it and a replay reproduces it.

#### Persuasion (P45-05, D-149)

```bespoke
dilemma StolenBread:
  ...
  weighs Justice against Mercy
  appeals 4 to Mercy
  appeals 3 to Justice

on cue TalksTo(Ines, Valerius, Mercy):
  say Valerius: "I was a hungry boy once."
  remember Knows(Ines, "Mercy of Valerius")
```

- `appeals <N> to <Axis>` says the player may appeal to one of the two weighed values, and how far the appeal moves the next weighing toward it (1 to 10). `appeals <N> to <Value> toward <Axis>` lets the player appeal to any declared value, moving the weighing toward one of the two weighed axes: `appeals 8 to Loyalty toward Mercy` (D-150). Each value has at most one appeal line, and a dilemma at most 4.
- The player types `appeal to mercy`, or a host calls `host.appeal`. The appeal reaches the first character in the room whose open dilemma lists that value. It counts at the next weighing and is then spent; while the dilemma waits in neutral, the appeal weighs it again.
- The player must know the value first: `Knows(Ines, "Mercy of Valerius")`. Otherwise the reply is "You don't know what moves them." and nothing changes. A weighing that lands outside neutral teaches everyone in the character's room the value it leaned toward; a script teaches the rest, usually when the player asks (`ask valerius about mercy` fires `TalksTo`).
- An accepted appeal records `Appealed(Valerius, Mercy)` and fires `on cue Appeals(Ines, Valerius, Mercy):`. A goal need `met Appealed(Valerius, Mercy)` is a Holmesian hint once the player knows `Mercy of Valerius`, and a Doylian one before.

### Branch worlds (P50-13, D-235)

A branch world is a copy of the real world the player lives through for a while; the real world waits. The script declares it and opens it.

```bespoke
branch BorrowedMonth:
  for Wren
  keystone WeathercockProp
  converge at "Beacon Hill" WhirlMark
  lasts 280 ticks
  carry MemoryCarried(Wren, Ashe)
  keep CustomsFlooded(Wren, _)

open branch BorrowedMonth

on cue Uses(Wren, Weathercock, FogWhirlProp):
  place WeathercockProp at "Beacon Hill" WhirlMark
  remember ConvergenceReady(Wren, 1)

on cue BranchResolves(BorrowedMonth):
  narrate "The borrowed month folds back."

on cue BranchExpires(BorrowedMonth):
  narrate "The borrowed month tears away."
```

- `for`, `keystone`, `converge at <Scene> <Mark>`, and `lasts N ticks` are required: who lives through the branch, the thing that must come back, where it must stand, and the budget. Quote a scene of more than one word. `carry` lines name facts written to the real world when the loop closes; `keep` lines name facts copied back from the branch then, `_` matching anything. Each takes at most eight; a script declares at most four branches, and one is open at a time.
- `open branch <Name>`, at the top level or in a body, opens it as the tick ends. While it is open, everything runs in the branch. The loop closes on the tick the keystone stands on the convergence mark and `ConvergenceReady` or `LoopClosed` holds: the keystone gets `KeystoneMaterialized`, the `carry` and `keep` facts reach the real world, its clock takes up the branch's, and `BranchResolves(<Branch>)` fires there. When the budget runs out the branch tears: `BranchExpired(<Branch>)` is written and `BranchExpires(<Branch>)` fires.
- The engine keeps `BranchTicksLeft(<Branch>, <N>)` in the open branch, which a host draws as the countdown and a script may read.
- `place <Thing> at <Scene> <Mark>` sets a person on a mark at once, with no walk, or moves a prop's hotspot there, so a click finds it and the convergence check sees it. A prop's area and sprite still draw where they are; pick a look to show it moved.
- Stored in the optional `BRCH` package section, which a reader that does not know it skips; such a reader opens no branch.

### Limits (P48-13, D-167, D-183)

Some counts have a ceiling that is only a sanity check. A script that needs more raises it with one line, anywhere in the script:

```bespoke
limit decisions 48
limit hints 6
```

| Name | Counts | Default | Most |
| --- | --- | --- | --- |
| `goals` | goals | 16 | 128 |
| `needs` | needs in one goal | 16 | 128 |
| `decisions` | decisions | 32 | 256 |
| `options` | options in one decision | 8 | 64 |
| `dilemmas` | dilemmas | 32 | 256 |
| `axes` | axes | 64 | 512 |
| `spells` | spells in the spellbook | 16 | 128 |
| `words` | words of one kind in the spellbook | 12 | 96 |
| `hints` | hint tiers in one need | 3 | 24 |
| `commands` | command phrases (D-210) | 51 | 408 |

- A limit is at least its default and at most eight times it; anything else, a name not in the table, or a second line for one name is a compile error. Going past a limit is a compile error on the first item past it, and its help names the `limit` line the script needs.
- A limit is a compile-time rule: the package does not carry it, and the loader holds every package to the most in the table.
- Other bounds are part of the engine's shape and have no `limit`: three cue parameters, eight guard variables, eight leans and eight drift lines a dilemma, four appeals, one spellbook (D-177), and the three generated hint tiers.

### The engine's relations (P48-10, D-164, D-180)

The engine keeps its own bookkeeping in the World under names that start with `#` (`#DialogueOpen`, `#SceneScore`, `#Mercy drift`), which no script can type, so a script's relations never collide with it. The state inspector and the debug console leave them out until the inspector's `E` key shows them after the story's facts. The reference describes them in words; for reading the State drawer, the ones a game shows most are: `#DialogueOpen` (a choice set waiting), `#SceneScore` and `#PlayingScore` (the music chosen per scene and now), `#Wanders`, `#Follows`, and `#Chases` (movers), `#SteppedIn` (a walker standing in a trigger colour), `#Shake...` (a screen shake), `#HandsOff` and `#GameOver`, `#Mercy drift` and other value-axis drift, and the text template's `#TurnCount` on `Scene` (D-346).

These engine relations are reserved words with fixed meanings, which scripts may test and, where this document says, write (the grid's cell facts, D-230): `AgendaState`, `DecisionState`, `DilemmaState`, `Knows`, `Believes`, `Rejects`, `Presented`, `Chose`, `Appealed`, `PathActive`, `Pursuing`, `CellFlammable`, `CellLiquid`, `CellBlocking`, `CellBurning`, `CellSmoke`, `InBurningCell`, `InSmokeCell`, `InLiquidCell`, `ConvergenceReady`, `LoopClosed`, and `Looks`, which date from 1.0, and `Visited`, `Here`, `Watching`, `StandsAt`, `BranchTicksLeft`, and `BranchExpired`, new in 1.3 (D-216, D-217, D-228, D-229, D-235). If a later release adds one that a script already declares with `relation`, the script keeps its own, the engine feature of that name is off for the game, and `bespoke check` prints a warning.

### What players read (P48-09, D-163, D-179)

```bespoke
name ExposureSlip: "the slip from the darkroom"
phrase HintRoom: "Seek out the {room}."
```

- `player <Name>` names the player actor (D-214): the one clicks and typed commands act for. It must be in some scene's `cast:` line; without the line the player is the first routine's actor. Stored in the optional `PLYR` package section, which a reader that does not know it skips. `player <Name> unseen` makes a first-person game (D-375): the player is never drawn or labelled, a click never hits it, and it never walks, by click or typed line, so every verb acts from where it stands and a WALK click does nothing. Nothing else on the line is allowed. Stored in the optional `UNSN` section; a reader that skips it draws and walks the player as before.
- `speed <Actor> <N>` sets a cast member's walking speed, 1 to 100 (D-215); without it an actor walks at the standard 10. The name is one word or quoted. Stored in the optional `SPED` package section, which a reader that does not know it skips.
- `party <Name>, <Name>...` lists two to four characters the player switches between (D-222), each in some scene's cast. The window draws their portraits; a click on one, or its number key while no dialogue is open, makes that member the player. The stage moves to the scene the member stands in, so `on leave` and `on enter` run on the next tick, and `Switches(<Member>)` fires for the script to answer; no tick passes. A `player` line picks who starts and must name a member; without one the first member starts. Stored in the optional `PRTY` package section, which a reader that does not know it skips. Scripts can also add or remove playable members dynamically with `remember InParty(<Name>)` and `forget InParty(<Name>)`, with or without a `party` line (D-321); removing the active member switches control to the first remaining `InParty` member.
- `button <Cue>: "<Label>" [key <K>]` puts a button beside the stage, on the game page, in the Studio's play window, and as a key in the desktop window (D-221). Pressing it closes an open dialogue offer, fires `<Cue>(<player>)`, and takes a tick, so `on cue Spits(Tamsin):` answers `button Spits: "Spit" key P`. A label is 1 to 24 characters; the key is one letter other than H, I, N, R, and S, which the page keeps; at most eight buttons, each cue and key once. Stored in the optional `BTNS` package section, which a reader that does not know it skips. A button declared `waits` after its key (`button Helps: "Help" key E waits`, P74-26, D-373) does nothing while a choice set is open, so a set a routine waits on is never closed under it: the pages show it disabled, the desktop key ignores the press, and nothing is said and no tick taken. Once no set is open it presses as any button does. A package with a waiting button carries a required `BTWT` section, so an engine from 1.14.0 or earlier refuses it at load rather than close the set.
- `verbset <Name>:` declares 1 to 5 targeted verbs (`verb <Cue>: "<Label>" [word "<Phrase>"] [at range]`) that replace the stock 5-verb bar while `Verbs(<Name>)` holds in the world (D-319); forgetting `Verbs` restores the stock bar. Clicking an actor or prop walks to it first (unless `at range` is set) and fires `<Cue>(<player>, <target>)`, falling back to `respond` tables, then for a verb whose cue is `LooksAt` the prop's `look` line as the stock LOOK shows it (D-374), then `NothingHappens`; carried items in hand still fire `Uses(<player>, <item>, <target>)`. Labels are 1 to 12 characters, optional `word` phrases 1 to 24 characters, at most 16 sets. Stored in the optional `VRBS` package section, which a reader that does not know it skips.
- `HudHidden(<Scene>)` hides the stage chrome (status bar, timeline, party portraits, verb/inventory bar, command bar, footer, and message log) while `<Scene>` is on stage (D-320); leaving the scene or forgetting `HudHidden(<Scene>)` restores the HUD. Clicks in hidden chrome bands pass through to the stage, and with no active `Verbs` set, clicking a prop or actor fires `Uses(<player>, <target>)` immediately without walking.
- `Usable(<Actor>)` marks a standing character so clicking `USE` on them selects them as a tool for the next click on a prop, another actor, or an inventory item, firing `Uses(<player>, <actor>, <target>)` (D-322); clicking them again or right-clicking cancels.
- `look <Prop>: "<text>"` sets what LOOK says of a prop no `LooksAt` handler answers, by click or typed (D-214). The prop must be in some scene's `props:` line, or be the player or a party member, whose line answers LOOK AT ME (P74-25, D-378); that line stands for `on cue LooksAt(<Player>, <Player>):` with a `narrate`, so it beats a general `LooksAt(who, thing)` handler, takes a tick as a handler does, and is refused beside an unguarded handler of its own signature. A string after the colon tells it apart from `look <Name>: <Image>`, an appearance.
- `name <Thing>: "<text>"` sets what players read for an entity: on screen, in speech, in hints, and in replies. Without it the name is derived from the identifier (`HarbourClerk` reads "Harbour Clerk", D-093). A name for something the script never mentions, or a second name for the same thing, is an error. Typed commands still match the identifier's words and `alias` phrases; `name` changes only what is shown.
- `phrase <Key>: "<text>"` replaces one sentence the engine writes. The text may use the key's placeholders, in any order, and no others; an unknown key is refused with a suggestion. A build has one language.
- Text may be any UTF-8. The built-in 5x7 font draws printable ASCII, Latin-1 Supplement (`U+00A0` to `U+00FF`), common Latin Extended-A letters, and typographic punctuation (en and em dashes, curly quotes, ellipsis, and the euro sign) on both the desktop window and the browser canvas; unsupported characters render as `?`, and text measurement and truncation count characters rather than bytes (`D-179`, `P48-21`).
- The game menu reads phrases (P76-02, D-384): `MenuTitle`, `MenuResume`, `MenuSave`, `MenuLoad`, `MenuRestart`, `MenuSound`, `MenuSoundOn`, `MenuSoundOff`, `MenuMusic`, `MenuEffects`, `MenuHelp`, `MenuQuit`, `MenuBack`, `MenuRestartAsk`, `MenuSaveOver`, `MenuSlotEmpty`, `MenuSlotDamaged`, `MenuPlayed` (`{time}`), and `MenuTurns` (`{turns}`), with `SaveFailed` for a save that could not be kept. **An entry with no text is left out:** `phrase MenuSave: ""` removes Save, its keys (F2, F5), and the typed word SAVE; `MenuLoad` does the same for loading, though RESTORE still answers after `game over`. `MenuResume` and `MenuBack` must keep some text. `MenuSound` with no text leaves out the Sound page, and `MenuMusic` or `MenuEffects` one volume on it; a game with no scores shows no Music row (P76-03, D-385). A script cannot read or set a player's volumes. The menu's layout is the engine's.
- The opening card (P76-07, D-390) reads `MenuContinue`, `MenuStart`, the sound and Help phrases, and on the desktop `MenuQuit`; the ending card reads `MenuEnded` as its heading, `MenuUndo`, `MenuRestart`, and `MenuLoad`. `MenuStart` must keep some text; any other with no text is left out, and an ending card with nothing left on it is not shown, so its player types an ending.
- The Help page lists `HelpWalk`, `HelpClick`, `HelpVerb`, `HelpType`, `HelpChoose`, `HelpLog`, and `HelpMenu`, those that hold for the game, then the script's button keys; a text-first game's page holds `HelpTyped` alone; on a phone `HelpTap` stands for the lines about the mouse and keys (D-387); a line with no text is left out, and `MenuHelpText` replaces the whole page.
- Other window chrome (cancellations, developer key hints, debug) stays fixed English. The desktop window's own "You can't get there from here." when a click's walk is blocked is window feedback and does not read `CannotGetThere`.
- `name` and `phrase` are not reserved words.

| Key | English | Placeholders |
| --- | --- | --- |
| `HintRoom` | Look in the {room}. | `{room}` |
| `HintThing` | You need the {thing}. | `{thing}` |
| `HintFact` | You need {relation}({subject}, {object}). | `{relation}`, `{subject}`, `{object}` |
| `HintState` | You need {relation}({subject}). | `{relation}`, `{subject}` |
| `UnknownWord` | I don't know the word "{word}". | `{word}` |
| `NotUnderstood` | I don't understand that. | none |
| `NotHere` | You don't see that here. | none |
| `WhichDoYouMean` | Which do you mean: {choices}? | `{choices}` |
| `ChoiceItem` | the {thing} | `{thing}` |
| `ChoiceJoin` | ,  | none |
| `ChoiceJoinLast` |  or  | none |
| `NothingHappens` | Nothing happens. | none |
| `CannotGetThere` | You can't get there from here. | none |
| `AppealUnknownValue` | You don't know what moves them. | none |
| `AppealNobody` | Nobody here would be moved by that. | none |
| `NarrateWalk` | {actor} walks to {target}. | `{actor}`, `{target}` |
| `NarrateLook` | {actor} looks at {target}. | `{actor}`, `{target}` |
| `NarrateTalk` | {actor} talks to {target}. | `{actor}`, `{target}` |
| `NarrateTake` | {actor} takes {target}. | `{actor}`, `{target}` |
| `NarrateUse` | {actor} uses {target}. | `{actor}`, `{target}` |
| `NarrateUseOn` | {actor} uses {thing} on {target}. | `{actor}`, `{thing}`, `{target}` |
| `ArriveScene` | {scene}. | `{scene}` |
| `WalkingTo` | Walking to {mark}... | `{mark}` |
| `Someone` | Someone | none |
| `PlayerFallback` | You | none |
| `ThingFallback` | it | none |
| `SpellPower` | Choose a power word. | none |
| `SpellElement` | {power}, then an element word. | `{power}` |
| `SpellForm` | {power} and {element}, then a form word. | `{power}`, `{element}` |
| `SpellStepBack` | Step back. | none |
| `SpellNoWords` | {caster} knows no words for that yet. | `{caster}` |
| `SpellFizzles` | {power}, {element}, {form}: no spell answers. | `{power}`, `{element}`, `{form}` |
| `SpellUnlearned` | {caster} does not know the words for {spell}. | `{caster}`, `{spell}` |
| `SpellWordUnknown` | {caster} does not know the word {word}. | `{caster}`, `{word}` |
| `SpellCombineHow` | Combine a power, an element, and a form word. | none |
| `SaveFailed` | The game could not be saved. | none |
| `MenuTitle` | Paused | none |
| `MenuResume` | Resume | none |
| `MenuSave` | Save | none |
| `MenuLoad` | Load | none |
| `MenuRestart` | Restart | none |
| `MenuSound` | Sound | none |
| `MenuSoundOn` | Sound: on | none |
| `MenuSoundOff` | Sound: off | none |
| `MenuMusic` | Music | none |
| `MenuEffects` | Effects | none |
| `MenuHelp` | Help | none |
| `MenuQuit` | Quit | none |
| `MenuBack` | Back | none |
| `MenuRestartAsk` | Start again? | none |
| `MenuSaveOver` | Save over this game? | none |
| `MenuSlotEmpty` | Empty | none |
| `MenuSlotDamaged` | Damaged | none |
| `MenuStart` | Start | none |
| `MenuContinue` | Continue | none |
| `MenuUndo` | Undo last move | none |
| `MenuEnded` | The End | none |
| `MenuPlayed` | {time} played | `{time}` |
| `MenuTurns` | {turns} turns | `{turns}` |
| `MenuHelpText` | (none: the lines below) | none |
| `HelpWalk` | Click the floor to walk there. | none |
| `HelpClick` | Click a thing or a person to use the chosen verb on it. | none |
| `HelpVerb` | Right-click to change the verb. | none |
| `HelpType` | Press Enter to type a command. | none |
| `HelpTyped` | Type what you want to do, and press Enter. | none |
| `HelpChoose` | Press a number, or click, to answer a question. | none |
| `HelpLog` | Press L to bring back what was said. | none |
| `HelpMenu` | Press P to open and close this menu. | none |
| `HelpTap` | Pick a verb, then tap something in the picture. | none |
| `TouchContinue` | Continue | none |
| `TouchType` | Type a command | none |
| `TouchSend` | Send | none |
| `TouchHint` | Hint | none |

### Rooms (P47-11, D-198, D-199)

A `room <Scene>:` block lays out a scene declared with `scene <Scene>:` and links it to other scenes. A scene has at most one.

```text
room Yard:
  mark Gate at 40 120
  mark Well at 200 132
  prop Bucket at 214 128
  area Window: 96 40 24 30
  walkway Gate to Well
  exit Well to Hall at Door
```

- `mark <Mark> at <x> <y>` and `prop <Prop> at <x> <y>` place a mark or prop the scene lists, in art pixels on the room's art (x 0 to the room's width less one, 319 for a room one screen wide; y 0 to 179, D-308). Once a scene has a room block, every mark and prop it lists needs a line there, except a mark a grid's `place` line positions (D-201), which must not have one; naming one the scene does not list is an error. The compiler snaps each position to the nearest world unit, which is 4.5 art pixels across and 3 down, so a mark sits within 2 art pixels of the spot given.
- `walkway <Mark> to <Mark>` joins two of the scene's marks both ways. A scene with any walkway line has only its declared walkways; without one, each mark joins the next in its `marks:` order, as before.
- `exit <Mark> to <Scene> at <Mark>`: a plain walk that ends on the first mark takes the player to the other scene, standing on the second mark; a walk asked for while standing on it leaves at once (D-094). A mark has at most one exit. Exits work on the command line, in the desktop window, and in the browser; a host's own exits are taken first.
- `start <Actor> at <Mark>` starts a cast member the scene lists on one of its marks (D-215), rather than the first mark of the first scene that lists them; an actor starts once. It is carried in the existing `CAST` package section.
- `area <Prop>: x y w h` is the line described under pixel art; it may sit in the room block or at top level.
- `walk to <Prop> at <x> <y> [facing <Direction>]` says where a walk to the prop ends (D-295), described under walk-to points.
- A name in a room line is words up to `at` or `to`; quote one that holds either word or a character a word cannot (`exit "Way to Town" to Town at Gate`).

### Pixel art (P46-03, D-152, D-155, D-166)

A script can declare its own pixel art: images in full colour from PNG files or written as rows of palette codes, a backdrop per scene, and a sprite sheet for a person or prop with its animations. Art pixels are opaque or fully transparent.

```
scene Lamp Room:
cast: Lamplighter
props: Lantern
marks: Door, Window
backdrop: LampRoom

palette:
  "." transparent
  "b" 176 128 56
  "l" 250 214 96

image LanternSheet frames 12x20:
  "....bb..........bb......"
  ...

sprite Lantern: LanternSheet
  idle: 1 for 50, 0 for 4

sprite Lamplighter: LamplighterSheet
  idle: 0 for 40, 1 for 20
  walk right: 2 for 8, 3 for 8
  walk left: 4 for 8, 5 for 8
```

- `palette:` lists up to 256 colours, one per line: a quoted code and three numbers from 0 to 255 for red, green, and blue. The first line is the transparent code (`"." transparent`), palette index 0, which is never drawn. Every code is one or two printable characters, all of the same width. `#` starts a comment, so colours are numbers rather than `#rrggbb`. A game has at most one palette, and it is a style rule (D-166): once declared, every colour in the game's art, rows and PNG files alike, must be one of its colours. A game whose art all comes from PNG files may declare none and use any colours.
- `image <Name>:` lists the image's rows below it, one quoted row per line, each code naming a palette colour. Every row is the same width. `frames <W>x<H>` cuts the image into a grid of equal frames, numbered from 0 left to right, then top to bottom; without it the whole image is one frame. A frame is at most 1280x180, the widest room, and is drawn 4x in the 1280x720 frame, which shows 320 art pixels across.
- `backdrop: <Image>` under a scene draws that image as the room. It must be one frame 180 high and 320 to 1280 wide; a wider one makes a wide room the camera moves over (see Wide rooms and the camera). Over a backdrop the walkways and resting mark discs are hidden; hovering a mark still shows its prompt, and every click target is unchanged.
- `sprite <Person or Prop>: <Image>` draws that cast member or prop from the image, its frame's bottom edge on the spot and centred across it. Indented lines give animations: `idle:` and `walk up:`, `walk down:`, `walk left:`, `walk right:`, each a list of frames, with `for N` showing a frame for N display frames at 60 Hz (6 when omitted, ten a second). A walking person plays the walk toward the mark it is heading to; with no walk for that direction, or standing still, it idles; with no idle it shows frame 0.
- Direction loops (P60-04, D-281): a sprite or look may also declare the diagonal walks `walk up-left:`, `walk up-right:`, `walk down-left:`, `walk down-right:`, and a standing loop for each of the eight directions, `stand up:` through `stand down-right:`. A walking person takes the walk for its heading in eight directions, the distances compared as drawn; with no diagonal walk it takes the four-way walk above. A person standing still takes the stand loop for the way it faces; a diagonal it has no loop for falls back to its left or right half, and then to `idle`.
- `<loop>: mirror <loop>`, such as `walk left: mirror walk right`, draws another loop of the same block flipped left to right, so an artist draws one side. The named loop must have frames of its own, and a loop may not mirror itself.
- Talk loops (P62-04, D-298): `talk:` is played while the person talks, whichever way they face, and `talk up:` through `talk down-right:` play for one way, with `mirror` as for the other loops. Each `say` line makes its speaker talk for a time set by its length (about 20 characters a second, one to six seconds), and longer while a click-through message from them waits. A talking person takes the talk loop for the way they face, then a diagonal's left or right half, then `talk`, then their stand loop; a walking person keeps walking. Talking is drawn only: it adds no fact and is never saved. A talk loop for a direction keeps `Faces`, as a stand loop does; a plain `talk` does not.
- `Faces(<Actor>, <Direction>)` is the way a person faces, one of `Up`, `Down`, `Left`, `Right`, `UpLeft`, `UpRight`, `DownLeft`, `DownRight` (D-281). The engine keeps it, from 1.6, for a game with a stand loop, a `face` line, or a script that reads it: a walking person faces the mark it is heading to, and one that stops keeps the last. `face <Actor> toward <Target>` turns a person toward a person, a mark, or a prop in its room. It is a fact, so a save, rewind, or replay shows the same facing; a script that declares its own `Faces` keeps it, and the engine writes none.
- Animation is presentation only. The display counts its own frames, and nothing is written to the world, so a save, rewind, or replay is unchanged by it.
- `image <Name> from "<file>.png" [frames <W>x<H>]` reads a PNG instead of rows (P46-04, D-156, D-256). Each pixel keeps its colour: fully transparent pixels are transparent, opaque ones keep their red, green, and blue, and a partly transparent pixel is an error. With a declared `palette:`, a colour the palette lacks is an error naming the pixel and its colour. A script whose art all comes from files needs no `palette:` block. Only a compile from the command line (`bespoke run`, `compile`, or `check` on a file) or BeSpoke Studio reads files, resolved from the project root (or the script's folder for standalone scripts): the path is relative, uses `/`, and has no `..`. A game's browser runtime compiles no such script; `bespoke import` writes the rows inline for it.
- `bespoke import <art.png> --name <Image> [--frames WxH] [--script <script.bespoke>]` prints an inline `image` block and the palette lines it needs. With `--script`, the script's codes are kept and only new colours are listed, with codes it does not use; without it, a whole `palette:` block is written. `-o <file>` writes to a file instead.
- `area <Prop>: x y w h` marks where a prop is on the art, in art pixels (P46-05, D-158): a window or door painted on the backdrop, or a lamp a theme draws. A click anywhere inside acts on the prop, hovering shows its prompt (the debug overlay also outlines it), and the player walks to the mark nearest its foot, unless a `walk to` line says where (D-295). A prop with an area and no sprite draws nothing of its own. People and props drawn as sprites are clicked anywhere in their frame.
- Palette effects (P62-05, D-299). `shade <Name>: "<code>" ... to <percent>` draws those palette codes at a percent of their brightness, 0 (black) to 100, while `Shaded(<Name>)` holds. `palette <Name> [over <frames>]:` lists base palette codes, one a line with three numbers for red, green, and blue, and draws them in those colours while `Palette(<Name>)` holds, blending in and back over `over` display frames (60 when omitted, 0 to 600); when several `Palette` facts hold, the one declared first shows, and codes it leaves out keep their colours. `fade <frames>` fades the stage out and in over that many display frames (1 to 600) at every room change; without it rooms cut. Shades and second palettes need a `palette:` block and refuse the transparent code; one shade or palette answers to a name, and a game has one `fade` line. The facts are the state, so saves, rewinds, and replays keep them; the blend and the fade are drawn only, and a reloaded game shows its palette at once. Shades darken what a `cycle` shows now.
- `cycle "<code1>" "<code2>" ... [every N]` rotates a run of `palette:` colours forward every `N` 60 Hz display frames (6 when omitted, 1 to 600), so a highlight painted in `<code1>` travels along `<code1> -> <code2> -> ...` (P49-01, D-190). Cycling requires a declared `palette:`, refuses the transparent index 0 code, and requires disjoint RGB values within and across cycles (at most 64 cycles, and at most 255 cycled colours in all). Cycling is presentation-only and applies across all drawn art without entering the world or saves.
- `look <Name>: <Image>` names one way of showing a sheet, with its own indented animations, the same lines a sprite takes (P48-11, D-181). A look's name is not an image's name. `sprite <Thing>: <Look>` shows that look until a script says otherwise; such a sprite takes no animation lines of its own, since the look carries them.
- `Looks(<Thing>, <Look>)` is the look a thing shows: a property, so a new fact replaces the last, and a script writes it with `show Lamp as LampLit` (D-346), at top level for a starting look or in any body, or as any other fact (`remember Looks(Lamp, LampLit)`). The display reads it each frame, so a save, rewind, or replay shows the same look; a thing with no `Looks` fact shows its sprite's own look or image. The compiler refuses a `Looks` fact that names no declared look (`UnknownLook`, with a suggestion).
- `Portrait(<Speaker>, <LookOrImage>)`, declared with `portrait <Speaker>: <LookOrImage>` at top level (D-346) or written as any fact, attaches an optional `96x96 px` close-up inset inside the left of dialogue and message panels (`D-330`). It names either a declared `look` (playing its `talk` animation when speaking) or a plain `image` (frame 0). It is an engine property unless the script declares its own `relation Portrait` (`D-180`).
- `part <Thing> of <Host> at <dx> <dy>` attaches a cast member or prop to another: its sprite is drawn above the host, its frame's bottom centre at the host's bottom centre plus the offset in art pixels (each at most 320 either way), and a click on it acts on the host. A part that is also cast or a prop is drawn only there, never on its own spot. A part may not be its own host, and a thing has at most one part line.
- A thing with a sprite and an area draws its frame at the area's top-left, so a lamp a script owns sits where the backdrop paints it.
- `palette`, `image`, `sprite`, `look`, `part`, `backdrop`, `area`, and `cycle` are not reserved words: each starts an art declaration only when followed by its colon, a name, or (for `cycle`) a quoted palette code on the same line.
- The compiler names the line of an unknown image, a frame past the end of a sheet, a code the palette lacks, a ragged row, frames that do not tile, a backdrop of the wrong size, a sprite for something no scene lists, and art past the limits: 1,024 images, 2,048 pixels on a side and 1,048,576 pixels per sheet, and 2,097,152 pixels across all images (D-182).

## Test Coverage

The language conformance suite (P48-18, D-173) pins each frozen rule as runnable scripts, independent of engine internals:

| Rule | Conformance cases (`tests/conformance/`) |
| --- | --- |
| Engine relations (D-180) | `src/compiler.zig`: `P48-10: engine bookkeeping cannot be named in a script, and a plain name is the script's own`; `P48-10: a script declaring a relation a later release adopted keeps it, with a warning` |
| What players read (D-179) | `d179-player-text/`: a name and a phrase reach the player, an unknown phrase key and a name for nothing are refused |
| Relation object kinds (D-178) | `d178-object-kinds/`: one kind per relation runs, an entity relation tested with a number is refused |
| Save version (D-162) | `d162-save-version/`: declared once, a whole number from 1, and adds no facts |
| Cue signatures and defaults (D-037) | `d037-cue-signatures/`: specific beats variable, actor-only default, unmatched cue runs nothing |
| `where` guards (D-072) | `d072-cue-guards/`: a failed guard falls to a broader signature, a holding guard runs, a guard binds its parameter |
| Negation, `else`, `stop`, and actorless routines (D-271) | `d271-negation-and-else/`: a negated guard holds without its fact and reads the cue's argument, a negated fact that would bind is refused, `else:` runs when false, a `when` rule negates and takes commas, and `routine Name:` with `wait 2` and `stop` ends early |
| Verb responses (D-272) | `d272-respond-tables/`: a table answers a verb and refuses the engine's take, `otherwise:` answers the rest, a handler naming the prop beats the table, the table beats a catch-all handler, and a `LooksAt:` line is refused |
| Regions (D-273) | `d273-regions/`: entering fires once at the edge and `Here` holds for the region, a region's `BeforeAct` guards a member room, and a region lists only scenes |
| Hands off (D-274) | `d274-hands-off/`: typed lines are refused while it holds, and under a turn clock the beat runs within its turn |
| Game over (D-275) | `d275-game-over/`: the prompt answers other lines, UNDO takes back the fatal move, and `game over` needs its words |
| Spoken replies (D-276) | `d276-spoken-replies/`: a speaker says the line when they act, `Scene` and the table's own entity answer anyone, and `otherwise:` takes no speaker |
| Movers (D-278) | `d278-movers/`: a chase catches and fires `Catches`, a follower stops one mark short, a wanderer leaves its mark from the dice, a walk or `stop` ends a mover, and `follow` needs `after` |
| Scalers (D-280) | `d280-scalers/`: a scaled room plays as an unscaled one would, and a `scale` line needs `to`, two different rows, sizes from 10 to 400, and one per room |
| Walk areas (D-282) | `d282-walk-areas/`: a room with walk areas plays as one without would, and a `walk area` line needs three or more corners, each an x and a y on the art |
| Shut and ruled walk areas (D-297) | `d297-walk-area-rules/`: a walk to a mark on a shut area is refused, an area's facing turns whoever walks in it, a name takes a colon and shuts one area, and a facing names a direction |
| Screen shake (D-310) | `d310-shake/`: a shake plays on as the game would without it, takes 1 to 60 ticks, and a strength of 1 to 8 |
| Acting as a click does (D-311) | `d311-act/`: acts walk, fire, and run in order, and an act needs an actor and a target and takes at most three |
| Heights (D-309) | `d309-heights/`: remembering `Raised` forgets `Lowered` and the reverse, a walk onto a raised area arrives as on the floor, a `Raised` height is at most 120, and an area's height is from -64 to 120 |
| Talk loops (D-298) | `d298-talk-loops/`: a talk loop names a direction or none, each is declared once, one for a direction keeps `Faces`, and a plain `talk` keeps none and changes nothing in the world |
| Palette effects (D-299) | `d299-palette-effects/`: `Shaded` and `Palette` are facts a script remembers; a shade names palette codes and darkens to 0 to 100 percent; shades and second palettes need a `palette:` block; one palette answers to a name; a game has one `fade` line |
| Direction loops (D-281) | `d281-directions/`: a walk leaves a `Faces` fact a script reads, eight ways; `face` turns toward a mark, a person, or a prop; a script's own `Faces` is left alone; a sprite with diagonal, stand, and mirrored loops plays |
| Layer images (D-279) | `d279-layers/`: stepping into a trigger colour fires `Steps` once and leaving forgets `#SteppedIn`, a no-go colour sends a walk round, and a `behind` line needs its baseline, a colour must be in the image, a trigger names a scene prop, and colour lines need `layers:` |
| Handlers sharing a signature (D-160) | `d160-ordered-handlers/`: first holding guard wins, fall-through within a signature, unguarded default last, a handler after an unguarded one is refused |
| Case decides role; bound bodies (D-161, D-324) | `d161-case-and-binding/`, `d324-bound-when/`: a body reads parameters and guard variables, a state word is the relation, lowercase declarations and unbound lowercase names are refused, falling one-shot `when` body variables are refused, and rising/expiry one-shot `when` bodies bind their first matching row in name order or expired fact |
| Case-only name twins (D-177) | `d177-case-twins/`: entity, relation, routine, and scene names differing only in case from an existing name are refused with help naming the existing spelling |
| Colour cycling (D-190) | `d190-colour-cycling/`: valid cycle runs with no extra facts; missing `palette:`, transparent code, and overlapping RGB across cycles are refused |
| Octave distaff (D-327) | `d327-octave-distaff/`: `C5` compiles, reverses, and weaves across forward/reverse drafts, and notes past `C5` are refused |
| By-ear distaff and world motifs (D-328) | `d328-echo-and-distaff-mode/`: `echo` plays declared drafts and four literal notes, `DistaffMode` facts update state, and undeclared drafts or out-of-range notes are refused |
| Seeded randomized drafts (D-329) | `d329-random-drafts/`: constrained `random` drafts honor `palindrome`, `up to`, and `needs`, and conflicting or impossible pools are refused at compile time |
| Dialogue close-up portraits (D-330) | `d330-dialogue-portraits/`: `Portrait` acts as a property unless declared by the script (`D-180`) |

Each later Phase 48 item adds the cases for the rule it builds.

P38-01 audits the accepted grammar against this document. Exact Zig test names are listed so a renamed or removed test makes the table visibly stale. Codegen tests parse their source before compiling it; the parser-coverage column names focused AST tests where one exists and the compiling test otherwise.

| Spec section | Parser coverage | Codegen or integration test |
| --- | --- | --- |
| Opening vertical slice; cue parameters and `where` | `P4-02: parser parses complete tavern heist AST` | `D-072: cue where guards bind cue parameters and fall through to the next handler` (`src/compiler.zig`) |
| Case decides role; bound handler bodies (P48-02) | `P48-02: lowercase names of things and unbound variables are refused where they are written`; `P48-02: a state word and its capitalised relation are one fact` (`src/compiler.zig`) | `P48-02: a cue handler body reads the entities its cue was fired with` (`src/compiler.zig`); `P48-02: a cue handler saved while it waits still reads its arguments after a load` (`src/save.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`) |
| Case-only name twins (P48-20) | `tests/conformance/d177-case-twins/` | `P48-20: case-only twins of entity, relation, routine, and scene names are refused with the existing spelling` (`src/compiler.zig`) |
| Handlers sharing a signature (P48-01) | `P48-01: a handler after an unguarded one of the same signature is refused, naming both lines` (`src/compiler.zig`) | `P48-01: handlers that share a signature run in source order, each failed guard falling through` (`src/compiler.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`) |
| Declarations and Facts | `P4-02: parser parses complete tavern heist AST`; `P10-01: parser parses stageplay taxonomy, state declarations, and falling-edge/expiration rules` | `P4-03: end-to-end compilation from source text to bytecode chunk`; `P38-01: documented core statements parse and compile` |
| Scenes and Execution Blocks | `P12-02: parser groups multiple scenes with scoped cast, props, and marks`; `D-101: a quoted name keeps characters a word cannot, in scene, cast, props, marks, and transitions` | `P12-01: codegen compiles multi-scene transitions and registers scoped marks`; `P38-01: documented core statements parse and compile` |
| Statements and Conditions | `P4-02: parser parses complete tavern heist AST`; `P10-01: parser parses stageplay taxonomy, state declarations, and falling-edge/expiration rules`; `P38-01: parser rejects undocumented top-level text and body statements`; `P44-02: parser recognizes count and points conditions` | `P38-01: documented core statements parse and compile`; `P44-02: count and points conditions compile and read the fact table`; `P44-02: a wait-until aggregate counts facts and sums their third slots` (`src/vm.zig`); `D-335: and, or, parentheses, and not (...) in if; parts read left to right and stop early` (`src/host.zig`); `D-335: eval_expr reads and, or, and not (...)` and `D-335: a wait-until condition with an opcode its evaluator lacks is an error` (`src/vm.zig`); `tests/conformance/d335-compound-conditions/` |
| Reactive Rules | `P8-01: multi-clause when rule parsing`; `P10-01: parser parses stageplay taxonomy, state declarations, and falling-edge/expiration rules` | `P8-02: codegen compiles multi-clause when rules into reactive rules executed on VM`; `P32-18: an arrival rule fires once per completed walk, not while resting or when placed` (`src/compiler.zig`) |
| Musical Drafts | `P22-01: parser parses draft declarations with reverse and weave statements`; `P69-02: parser parses echo draft, literal notes, dialogue echo, and rejects invalid echo forms`; `P69-03: parser parses constrained random drafts and rejects conflicting rules` | `P22-01: weaving by notes, reversed notes, in-script weaves, and fizzles end to end`; `P69-01: C5 octave notes compile, reverse, and weave end to end`; `P69-02: echo draft and literal notes compile and queue pending echoes on VM`; `P69-03 / D-329: random drafts resolve deterministically, echo, weave, and survive save/rewind` |
| Key Grammar Notes | `P4-02: parser parses complete tavern heist AST`; `D-101: a quoted name keeps characters a word cannot, in scene, cast, props, marks, and transitions` | `P7-02: codegen compiles verb declarations and say statements into cue emitters`; `P38-01: documented core statements parse and compile` |
| Dialogue Choices | `P13-01: parser parses conditionally guarded dialogue choice blocks`; `P13-01: parser parses relational where-clause guarded dialogue choices` | `P32-30: a scripted choice set suspends, prunes, and resumes at the chosen body`; `P69-04 / D-330: layout_inset shifts text right, grows height to frame portrait, and excludes portrait box from hits` (`src/display/dialogue_panel.zig`); `P69-04 / D-330: Portrait renders close-up inset in dialogue and beat panels without affecting message band checks` (`src/display/renderer.zig`) |
| Stageplay Paths | `P24-01: parser parses path declarations with locked facts and path-owned routines` | `P24-01: selecting a path asserts its facts and mutes inactive routines`; `P24-02: active path mutates obstacle facts and prunes rival dialogue choices` |
| Mechanic Declarations | `P32-22/P32-24: society and duel declarations compile into executable program data`; `P23-01: degradation declarations compile into executable container profiles` | The same compiling tests exercise parsing and code generation for each declaration family. |
| Grids; Fire, smoke, and water | `P25-01: grid declarations compile into overlays, layouts, and placed marks` | `P25-01: grid declarations compile into overlays, layouts, and placed marks`; grid automata tests in `src/grid.zig` |
| Spellbooks (P44-04) | `P44-04: a spellbook declaration reads words in three kinds and the rows that combine them`; `P44-04: parser rejects a misplaced or undeclared word, a repeated name, and a fourth word` | `P44-04: a spellbook compiles into tiered words and a resolvable spell`; `P44-04: a valid triple resolves, and an invalid one is refused` and `P44-04: each word is gated by discovery, and Rejects overrides Knows` (`src/spell.zig`); `P44-04: a cast fires the spell's cue only when the caster knows every word` (`src/host.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`); The Word Foundry's `word_foundry.txt` transcript |
| Decisions (P44-05) | `P44-05: a decision declaration reads its actor, cue, trigger lines, and scored options`; `P44-05: parser rejects a decision without a cue, an option without scores, and a repeated option` | `P44-05: a decision compiles into trigger lines and scored options`; `P44-05: the highest-scoring offered option wins, and an equal score keeps the earlier one`, `P44-05: an option the actor does not know is never offered, and Rejects overrides`, and `P44-05: a decision fires its cue with the winning option, once per rising trigger` (`src/decision.zig`, `src/host.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`); The Cinder Table's `cinder_table.txt` transcript |
| Value axes (P45-01) | `P45-01: axis declarations and values are range-checked at compile time` (`src/compiler/codegen.zig`) | `P45-01: an author-declared axis compiles into a bounded property with signed values`; `P45-01: an axis bounds its property and reads signed values` (`src/value.zig`); `P45-01: a bounded property clamps writes, restores, and clones` (`src/world.zig`); `P45-01: the inspector lists an axis value as a signed number, not an entity` (`src/display.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`) |
| Red lines (P45-02) | `P45-02: red lines compile per character and are checked against its decisions` (`src/compiler/codegen.zig`) | `P45-02: a vetoed option is never chosen, even when it would score highest` and `P45-02: red lines must name an option offered to that character and leave one open` (`src/decision.zig`); `P45-02: a red line vetoes the highest-scoring option through host.tick` (`src/host.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`) |
| Dilemmas (P45-03) | `P45-03: a dilemma compiles its axes, leans, and five tiers, and refuses a gap` (`src/compiler/codegen.zig`) | `P45-03: tier boundaries are fixed and mirrored`, `P45-03: each tier boundary selects its line and action`, `P45-03: lean lines read world facts and move the tier`, `P45-03: a neutral weighing waits for evidence and weighs again when it arrives`, and `P45-03: a tier action on the actor's red lines is refused` (`src/dilemma.zig`); `P45-03: a dilemma speaks its tier's line and fires the action through host.tick` (`src/host.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`) |
| Value drift (P45-04) | `P45-04: drift lines compile to signed points on a declared axis` (`src/compiler/codegen.zig`) | `P45-04: drift accumulates whole points and moves a value one step per 5` and `P45-04: one dilemma moves an axis at most two steps, and drift stops at the range` (`src/dilemma.zig`); `P45-04: drift is identical after a save, a rewind, and a replay` (`src/host.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`) |
| Persuasion (P45-05) | `P45-05: appeal lines compile toward a weighed axis and refuse any other` (`src/compiler/codegen.zig`) | `P45-05: one dilemma resolves differently under two appeals the player learns` and `P45-05: watching a weighing teaches the value it leaned toward to those in the room` (`src/host.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`) |
| Prop areas (P46-05) | `P46-03: art mistakes are reported on their own line` (`src/compiler.zig`, the area cases) | `P46-05: a sprite is clicked anywhere in its frame, and an area anywhere in its rectangle` (`src/display/renderer.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`); `P46-05: clicks in the window act and their replies reach the banner` (`proofs/lamplighter.zig`) |
| PNG import (P46-04) | `P46-04: a script compiled from its file reads the PNGs beside it in their own colours`; `P46-04: a script cannot read a file outside its folder, and a missing or bad file is named` (`src/runner.zig`) | `P46-04: import writes an indexed and a true-colour PNG as inline blocks, joining a script's palette` (`src/runner.zig`); decoder tests in `src/png.zig` |
| Looks and parts (P48-11) | `P48-11: looks and parts compile, and their mistakes are named` (`src/compiler.zig`); `tests/conformance/d181-looks/` | `P48-11: a Looks fact picks what a thing shows, and a part is drawn above and clicked as its host` (`src/display/renderer.zig`); `P48-11: a package carries looks and parts, and refuses a part hosted by itself` (`src/package.zig`); the Lamplighter's lamps and the `lamplighter` render golden lines (`proofs/`) |
| Pixel art (P46-03) | `P46-03: art declarations compile into the program with their bindings`; `P46-03: art mistakes are reported on their own line` (`src/compiler.zig`) | `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`); `P46-03: the image stage's script declares its art and compiles it into the program` and the `image_stage/replay` render golden lines (`proofs/`) |
| Colour cycling (P49-01) | `P49-01: colour cycles compile with explicit or default intervals and reject invalid declarations` (`src/compiler.zig`); `tests/conformance/d190-colour-cycling/` | `P49-01: colour cycles rotate forward and validate bounds and disjoint RGBs` (`src/image.zig`); `P49-01: draw_image_cycled rotates cycled palette pixels forward and keeps uncycled and transparent pixels untouched` (`src/display/canvas.zig`); `P49-01: desktop and browser draw identical cycled frames and leave world and saves unchanged` (`src/wasm.zig`); `P49-01: colour cycles round-trip in optional CYCL section and 1.0 readers skip it cleanly` (`src/package.zig`) |
| Room blocks (P47-11) | `D-199: a room block places marks and props in art pixels, and its walkways replace the chain` and `D-199: room block refusals name the line and the missing thing` (`src/compiler.zig`); `tests/conformance/d199-rooms/` | `D-199: art pixels snap to the nearest world unit` (`src/spatial.zig`); `D-199: art_to_world inverts world_to_screen within half a unit` (`src/display/renderer.zig`); the D-199 exit tests in `src/runner.zig`, `src/host.zig`, `src/wasm.zig`, and `src/package.zig` |
| Dialogue blocks (P47-15) | `D-206: a dialogue run by talk compiles to exactly the code of the same lines written inline`, `D-206: dialogue refusals name the line`, and `D-206: the dialogue map lists a dialogue block, then the handler that talks it` (`src/compiler.zig`); `tests/conformance/d206-dialogue/` | the authoring guide's dialogue example |
| Goals and hints | `P44-01: goal declarations compile and reject malformed goals` | `P44-01: goal declarations compile and reject malformed goals`; `P44-01: a goal with no hint text yields room, thing, and relation tiers` and `P44-01: a need waits behind its prerequisite, and Rejects beats Knows` (`src/hint.zig`); `P48-17: every part of a program round-trips through its own section, byte for byte` (`src/package.zig`) |
| Scores | `P28-03: score declarations compile, seed scene facts, and play and stop by World facts` | `P28-03: score declarations compile, seed scene facts, and play and stop by World facts`; `P28-03: score errors name the script position, the part, and the rule broken` |
| Typed commands | `P26-01: command and alias declarations compile and reject malformed ones` | `P26-01: command and alias declarations compile and reject malformed ones`; `P26-02: the interpreter resolves commands, asks which, and explains failures` (`src/command.zig`, including the `Presents` frames) |
| Presentation (P44-03) | Existing three-argument cue grammar; the item adds no statement | `P44-03: a presentation records Presented and reveals only what the character knows` (`src/host.zig`); the Observatory's headless run presents the glove, the slip, and the slip to Moss |
| Agendas | `P33-01: agenda declarations compile and reject malformed agendas` | `P33-01: agenda declarations compile and reject malformed agendas` |
