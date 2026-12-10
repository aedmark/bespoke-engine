# Demo playtest (P66-06)

Local review on 2026-12-09 with Linux x86_64, Zig 0.17.1, and Chrome 159. The [Studio manifest](../../studio/examples.json) maps all 27 Studio examples to standalone pages. The [homepage](../../site/index.html) features Signal 47 and links the proof gallery, Music Showcase, and both More games entries (D-317). The [state page](../state.html) lists all 27 playable entries.

All 27 examples compiled, entered Play, and started a fresh run with Run again in Studio. All 27 pages in the static export passed the [Chrome parity check](../TESTING.md). It exercises one defining interaction per page. The observations below identify the additional tests that reached an ending or mechanic result. All 27 exported counterparts fit at 375 CSS pixels, and the homepage layout check passed at that width. The touch-target check reported all measured controls at least 44 pixels tall across 30 pages.

## Games

| Game and advertised goal | First action on the website | Recovery on the website | Observed result and host differences |
| --- | --- | --- | --- |
| [The Sunken Vault](../../site/sunken-vault.html). Escape with the Crown of Tides. | Type `look` or use Hint. The picture can be hidden. | Reload to start again. The text page supports typed SAVE and RESTORE when browser storage is available. | Exact export reached the escape in 18 turns and passed the hint, palette, and 375 px checks. Studio uses the graphical stage and reached the same victory fact. |
| [Signal 47](../../site/signal-47.html). Resolve the relay crisis through four acts. | Press Enter or click the command bar to type. Click props or exits to act. | Reload to start again. R rewinds while the command bar is unfocused. | Enter opened the parser on the website and in Studio. The 25-command medevac route reached the first ending in both hosts. The website rendered the ending text and Studio recorded `EndingMedevac(Operator)`. |
| [The Paper Kingdom](../../site/paper-kingdom.html). Find the printer's ornaments and wake the cardboard king. | Type `look` or use Hint. | Restart begins a new run. SAVE and RESTORE provide a browser save slot. | Exact export reached the winning 15/15 score in 72 moves and verified save, reload, and restore after the ending. Studio reached `Restored(Hero)` with all 15 milestones through its stage command bar. |
| [Lantern Watch: The Harbour](../../site/harbour.html). Clear the dawn packet. | Start the harbour watch, then type `read tide board` and `go forward`. | Reload and start a fresh watch. | Exact export cleared the packet through all ten scenes and verified the return door with the map closed. The public page gives the parser and transcript their own controls. Studio reached `PacketClear(Packet)` through its stage command bar. |
| [Lantern Watch](../../site/lantern-watch.html). Repair the bell and complete the watch. | Start watch and enter `look`. The map can stay closed. | Reload and start a fresh watch. SAVE and RESTORE are available when browser storage is available. | Keyboard-only parser play reached the bell repair in the exact export. The standalone page supplies the transcript and optional map. Studio reached `Warned(Ship)` through its stage command bar. |

### Signal 47 medevac route

1. `open locker`, `take fuse`, `east`, `south`, `flip breaker`, `north`, `read logbook`, `override`, `north`, `tune transceiver`.
2. `south`, `south`, `east`, `fill valve`, `cool rack`, `lock shunt`.
3. `west`, `appeal maren`, `brief maren`, `north`, `appeal toby`, `brief toby`, `north`, `challenge dispatch`.
4. `broadcast medevac`. The stage reports `ENDING 1/4 RECORDED`.

Give the crew a few ticks to respond to each briefing. Cool the racks within 35 ticks of filling the canister. The Chrome route checks step the realtime engine between commands.

## Proofs

On the website, Restart reloads the opening state. S or its on-screen button advances the guided route. Most stages also have verbs for pointer play. The [deck tests](../../proofs/wasm_deck.zig) verify the published proof rules in the browser runtime. Chrome also ran the standalone controls and the direct Studio routes. Studio uses the general Play window, where the guide is absent and the same actions use the stage verbs, parser, and authored controls as supported. The timed Chrome routes advanced simulation ticks between actions.

| Proof and advertised interaction | Opening action on the website | Observed outcome and host differences |
| --- | --- | --- |
| [The Tavern Heist](../../site/tavern.html). Steal the guard's cheese by distraction. | Talk to the Bard, then use Take on the Guard during the tune. | The Cat takes the cheese in both browser hosts. The proof test also verifies that the Guard refuses an early theft. The website also offers Next step. |
| [The Pip-Spitting Green](../../site/pips.html). Win the fair's distance contest. | Talk to Judge Marrow, then use Spit or P. | Tamsin takes first place. The website guide wins first place. Studio won after using the cider, conch, and pegs, then pressing P when the breeze returned. |
| [The Borrowed Beard](../../site/beard.html). Bluff a way onto the packet boat. | Talk to Captain Rook, or select Next step. | The deck tests reach the berth ticket by clicks alone. Studio reached it using tray combinations, the stage doors, and a numbered dialogue reply. |
| [The Living Village](../../site/village.html). Watch villagers' needs and resources drive a chain of events. | Use Stir the village or S. | The website's Stir button forces the setup for the theft and arrest. Studio reached both events by advancing the simulation, without the guided button. |
| [The Donkey of Lamp Point](../../site/donkey.html). Get past Cudgel for the wreckers' chart. | Inspect Cudgel or the anchor, or select Next step. | The deck tests and Studio both reach the cellar. Studio displayed the chart description after the player examined it. |
| [The Well of Three Tides](../../site/tides.html). Pass objects between three centuries. | Click a portrait or use 1–3 to change characters. | Juno is freed, the jar charges, and the direct stage route reaches the victory after Juno wears the banner. Studio recorded `TidesSolved(Juno, 1)` using the tray and party keys. |
| [Caustic Grog](../../site/grog.html). Carry four measures to the lock before the grog eats the cups. | Walk to the lock while using Cup A on B and Cup B on C. Use Cup C on the lock when you arrive. | Direct play dissolved the lock in both browser hosts. The website’s guide runs the same transfers. Restart recovers a run that lost its grog. |
| [Brackwater Barbs](../../site/barbs.html). Learn comebacks and work up to Mistress Vell. | Select Next duel or approach an opponent. | Deck tests verify duel progression and learned replies. In Studio, a loss to Pike taught barbs, and Tamsin walked to the fencing yard and completed a bout against Vell. |
| [The Saltmarket](../../site/saltmarket.html). Recover the logbook by one of three routes. | Choose an approach by clicking its line or pressing 1–3. | The selected gate permits entry and Tamsin acquires the logbook. Studio verified this with the Crew choice and a Take click. |
| [The Copper Weathercock](../../site/weathercock.html). Use a borrowed month to change the future. | Explore the attic or select Next step. | The branch merges. Studio used the crank, delivered the note, and returned the weathercock to the whirl. A separate deck test rewinds across the collapse. |
| [The Bell Tower](../../site/bell-tower.html). Play a tune and reverse its effect. | Aim the distaff at a target, then play the note keys, or use Next step. | Maren took the tuning fork with the stock Take verb and used the note keys to ring the bell and light the beacon in both browser hosts. |
| [The Castle Fire Escape](../../site/fire-escape.html). Burn the tapestry and save the door with water. | Fill bucket, Light it, and Throw water have F, L, and T shortcuts. | Wren escapes through the saved door. The website deck tests cover the guided and direct routes. Studio reached the escape with the fill, light, and throw keys. |
| [The Larkspur Observatory](../../site/observatory.html). Find out who took a comet plate. | Press Enter to type or select Next step. | Typed commands corner Pell in the deck test and in Studio. |
| [Valerius and the Bread](../../site/valerius.html). Make a single appeal for Tam and see its consequences. | Ask about the case or use Next step for the typed route. | An earned Mercy appeal carries through to spring. Studio reached spring with `Settled(Tam)`. A deck test covers a refused appeal. |
| [The Lamplighter's Round](../../site/lamplighter.html). Light two lamps so Pike can start his round. | Talk to Hobb or select Next step. | Both lamps are lit. The P66-01 Chrome pass also verified both lamp orders on the public page and in Studio. |
| [The Long Gallery](../../site/long-gallery.html). Observe activity across the gallery and the locked studio. | Use Watch the studio or press V. | The remote view opens and closes, and Pell is located. In Studio the button opened the view, V closed it, and `Found(Pell)` appeared. |
| [The Word Foundry](../../site/word-foundry.html). Discover words and combine them into spells. | Inspect the workshop clues or select Known words (W). | Kindle and Quench take effect. An unknown triple is refused. In Studio, reading all three clues and casting both spells made the crucible glow and then tempered it. |
| [The Cinder Table](../../site/cinder-table.html). Follow four rounds with hidden hands. | Select Next round or press G. | All 12 cards are played across four rounds. Studio reached the same tally by alternating the button and G. |
| [The Tide Beacon](../../site/tide-beacon.html). See four palette cycles and stoke the beacon. | Look at the water, use the brazier, or select Next step. | The animation clock changes the rendered pixels and the brazier is stoked. Studio recorded `Stoked(Brazier)` after `use brazier`. |

## Music Showcase

The [Music Showcase](../../site/music.html) links to all three concerts. On each page turn sound on first. Buttons and their labelled keys select a patch. Ensemble (E) returns to the ensemble and a reload starts a fresh page. P66-05's Chrome checks measured non-silent samples in both the export and Studio after these selections. Listening by ear is pending.

| Concert | Opening audition | Observed outcome |
| --- | --- | --- |
| [OPL2 FM Concert](../../site/fm-concert.html) | Select Brass (B). | FM solo produced non-silent samples. |
| [6581/8580 SID Concert](../../site/sid-concert.html) | Select PWM Lead (W). | SID solo produced non-silent samples. |
| [Custom FM & SID Showcase](../../site/custom-synth.html) | Select FM Brass (W), then SID PWM (P). | Both custom patch families produced non-silent samples. |

## Release checks

Signal 47 leads the homepage. The Harbour and The Sunken Vault are under More games, and the three synth pages share the Music Showcase. The playtest found no additional entries to retire. Device touch, speaker audition, and checks after the maintainer uploads the export are in the [release hand test](release-hand-test.md).
