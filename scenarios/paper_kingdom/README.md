# The Paper Kingdom

A text-only parser adventure in the classic mould (P58-02), built with `bespoke init --template text` and written entirely in `main.bespoke`. Shrunk to the height of a thimble on a bookbinder's bench, the player has one night to recover five brass printer's ornaments and print the colophon that wakes a cardboard king.

It uses the built-in world model rather than host code: `Portable` things, containers (`Contains`, `Openable`, `Closed`, `Transparent`), supporters, wearables, dark rooms lit by a carried or distant light (`LightSource`, `VisibleFrom`), the room hooks `BeforeAct`, `AfterAct`, and `NotHere`, and the built-in `Waits`, `Listens`, and `Smells` verbs. Scoring is fifteen `Scored(<Milestone>)` facts; `score` reports a rank. Every move ends with `fire Surveys(Hero)`, and the turn settles (D-270), so the room is described in the same move.

## Build and test

From the engine checkout:

```bash
python3 tools/build_paper_kingdom.py --chrome --force zig-out/paper-kingdom/index.html
```

The builder generates a project with `bespoke init paper_kingdom --template text`, copies in `main.bespoke`, `walkthrough.txt`, `game_test.zig`, `web.zig`, and `page.html`, then runs `bespoke check`, `zig build test web`, `check_wasm.js`, and `tools/pack_game_page.py`. With `--chrome` it also runs `check_chrome.js` against the packed page. `python3 tools/build_site.py` copies the packed page to `site/paper-kingdom.html`.

| File | Purpose |
| --- | --- |
| `main.bespoke` | The whole game |
| `walkthrough.txt` | A 72-move winning route, one command per line |
| `golden.txt` | The browser transcript of the walkthrough; `--update-golden` rewrites it for an intended change |
| `game_test.zig` | Native tests: the win, same-move room text, refusals, the drip, the silverfish, and save and restore |
| `web.zig` | The browser host: no picture, speaker display names, a heading mark on room names, and `game_score()` |
| `page.html` | The page: its words, its style, and how its lines and sound are set; the engine supplies the script (`D-386`) |
| `check_wasm.js` | Node check: the golden transcript and the turn rules |
| `check_chrome.js` | Chrome check at 375 px: touch targets, hint, refusal, same-move room text, the game menu, and the full win |

## Notes for authors

- The game was written before negated guards (D-271), so its guards test what holds and its handler bodies test what does not. New scripts may write `where !Lit(Lamp)` and `if ...: else:` instead.
- A custom `Takes` handler must `forget` the thing's `At` and `Contains` facts itself.
- Anything dropped in the dark gap is moved to the shelf ledge, so the candle cannot be lost where it cannot be seen.
