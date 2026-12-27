# Signal 47: Editable Game Script & Dialogue Manuscript

Every player-facing string currently in **Signal 47** (`scenarios/signal_47/`), organized with its trigger, state conditions, speaker, and exact source line.

## Authoring Guide & Engine Limits

- Edit any quoted string directly here, split a single `say` into multiple sequential beats (`say Maren: "..."`), or add inline revision notes like `[NOTE: ...]` where you want a beat expanded or shifted.
- When you are done editing this file, ask me to sync `SCRIPT.md` back into `.bespoke` and rebuild `site/signal-47.html` and `site/studio.html`.
- **Compiler constraints to keep in mind:**
  - `choice` prompt strings: max **60 characters**, max **8 options** per `dialogue` block.
  - `goal` `hint` strings: max **120 bytes**.
  - Double quotes inside strings are not escaped in `.bespoke`; use single quotes `'...'` inside `"..."` if needed.
  - **No `if` inside `dialogue` choices:** dynamic branches use `choice "..." if <Fact>:` or `if <A> where <B>:` at the choice header.
  - **Multi-speaker stage pacing:** sequential `say` lines inside one `on cue` or `routine` block print together in one tick; to space beats across ticks (for comedic timing or dramatic pauses), convert an `on cue` handler's beats or follow-up into a `routine` with `wait N ticks` (as `Opening` does).

---

## 1. Room Titles, Display Names, Dilemmas, Duel, & Goal Hints (`main.bespoke`)

### Scenes & Display Names

- `main.bespoke:9`: `scene ObsDeck: "Observation Deck"`
- `main.bespoke:15`: `scene RelayHall: "Relay Hall"`
- `main.bespoke:21`: `scene RadioBooth: "Radio Booth"`
- `main.bespoke:26`: `scene GenRoom: "Generator Room"`
- `main.bespoke:32`: `scene BatteryBay: "Battery Bay"` (plus `SpineScreen` at `main.bespoke:42`: `scene SpineScreen: "SPINE-47 Telemetry Console"`)
- `main.bespoke:198`: `name FrostVent: "Frost Grate"`
- `main.bespoke:217-220`: `name BusGauge: "Bus Voltage Meter"`, `name OverrideLatch: "Override 4719 Latch"`, `name ArchiveSlot: "Tape 46 Reader"`, `name ScreenExit: "Exit Console"`
- `main.bespoke:325`: `verbset RelayVerbs:` (`Probes: "PROBE"`, `Splices: "SPLICE"`, `Calibrates: "CALIBRATE"`, `Reads: "DECODE"`, `NormalVerbs: "STD VERBS"`)
- `main.bespoke:111`: `name SpareFuse: "Spare Fuse"`
- `main.bespoke:112`: `name StormWindow: "Aurora Window"`
- `main.bespoke:113`: `name WeatherScope: "Barometer Scope"`
- `main.bespoke:114`: `name ObsEastDoor: "Relay Hall Door"`
- `main.bespoke:115`: `name RelayWestDoor: "Observation Door"`
- `main.bespoke:116`: `name RelayNorthDoor: "Booth Door"`
- `main.bespoke:117`: `name RelaySouthStair: "Generator Stairs"`
- `main.bespoke:118`: `name SpineTerminal: "SPINE-47"`
- `main.bespoke:119`: `name Logbook: "Station Logbook"`
- `main.bespoke:120`: `name BoothSouthDoor: "Relay Hall Door"`
- `main.bespoke:121`: `name StormScope: "Oscilloscope"`
- `main.bespoke:122`: `name Transceiver: "Transceiver"`
- `main.bespoke:123`: `name GenNorthStair: "Relay Hall Stairs"`
- `main.bespoke:124`: `name DieselGen: "Diesel Generator"`
- `main.bespoke:125`: `name BreakerPanel: "Breaker Panel"`
- `main.bespoke:126`: `name GenEastDoor: "Battery Bay Door"`
- `main.bespoke:127`: `name BayWestDoor: "Generator Room Door"`
- `main.bespoke:128`: `name CoolantValve: "Cryo Valve"`
- `main.bespoke:129`: `name ThermalBus: "Battery Racks"`
- `main.bespoke:130`: `name ResetSwitch: "Reset Relay"`
- `main.bespoke:131`: `name ShuntLever: "Shunt Lever"`
- `main.bespoke:132`: `name BrineCan: "Brine Canister"`
- `main.bespoke:133`: `name AmpKey: "Amplifier Key"`
- `main.bespoke:134`: `name Tape46: "Tape From Station 46"`
- `main.bespoke:135`: `name Dispatch: "Central Dispatch"`

### Crew Dilemmas (`Duty` vs `Trust`, `Truth` vs `Trust`)

Triggered when briefing Maren or Toby in Act III; delta = axis - Trust.

#### `dilemma MarenStand` (`main.bespoke:239`)

- `main.bespoke:240`: `actor Maren`
- `main.bespoke:241`: `fires MarenDecided`
- `main.bespoke:242`: `requires BandBriefing(Maren)`
- `main.bespoke:243`: `weighs Duty against Trust`
- `main.bespoke:244`: `leans 1 toward Trust when PowerStable(RelayHall)`
- `main.bespoke:245`: `leans 1 toward Trust when ActTwoComplete(Operator)`
- `main.bespoke:246`: `leans 7 toward Trust when AppealedMaren(Operator)`
- `main.bespoke:247`: `strong Duty: "No. Breaker B and the valley sirens stay locked down." -> BlockAmp`
- `main.bespoke:248`: `moderate Duty: "Power holds, but you have not pledged the valley line." -> StallAmp`
- `main.bespoke:249`: `neutral: "Tell me plainly where Oakhaven stands, Operator." -> WeighAmp`
- `main.bespoke:250`: `moderate Trust: "Here is the Amp Key. Keep Oakhaven in the loop." -> HandAmpKey`
- `main.bespoke:251`: `strong Trust: "The Amp Key is yours, and I will back your call." -> FullBacking`

#### `dilemma TobyStand` (`main.bespoke:253`)

- `main.bespoke:254`: `actor Toby`
- `main.bespoke:255`: `fires TobyDecided`
- `main.bespoke:256`: `requires TapeBriefing(Toby)`
- `main.bespoke:257`: `weighs Truth against Trust`
- `main.bespoke:258`: `leans 2 toward Trust when KnowsBlackBox(Operator)`
- `main.bespoke:259`: `leans 7 toward Trust when AppealedToby(Operator)`
- `main.bespoke:260`: `strong Truth: "Central wants Station 46 erased. Nobody touches this reel." -> HideTape`
- `main.bespoke:261`: `moderate Truth: "Why ask for Station 46 if you plan to bow to Dispatch?" -> WarnTape`
- `main.bespoke:262`: `neutral: "Are you archiving the black box, or burying it?" -> WeighTape`
- `main.bespoke:263`: `moderate Trust: "Load Station 46 into SPINE-47. Let everyone hear." -> ShareTape`
- `main.bespoke:264`: `strong Trust: "Every tape log is yours. Expose what happened at 46." -> FullArchive`

### Radio Duel (`DispatchOverride`)

#### `duel DispatchOverride` (`main.bespoke:266`)

- `main.bespoke:267`: `pair Override1:`
- `main.bespoke:268`: `challenge "Unauthorized carrier on 47.4 MHz. Disconnect immediately."`
- `main.bespoke:269`: `reply "Negative Dispatch. Relief bus calibrated under protocol 4719."`
- `main.bespoke:270`: `variant 1 "Relay 47 is ordered to suspend all alpine uplinks."`
- `main.bespoke:271`: `pair Override2:`
- `main.bespoke:272`: `challenge "Central telemetry requires Station 46 tape purge."`
- `main.bespoke:273`: `reply "Telemetry cannot purge what lives in relational facts."`
- `main.bespoke:274`: `variant 1 "Station 46 logs are classified; surrender key authority."`
- `main.bespoke:275`: `pair Override3:`
- `main.bespoke:276`: `challenge "Relay 47 compliance score is dropping below threshold."`
- `main.bespoke:277`: `reply "Check the State Inspector. Our compliance margin is fine."`
- `main.bespoke:278`: `variant 1 "Manual override from Station 47 violates subclause 9."`
- `main.bespoke:279`: `fatigue DispatchStatic "steady":`
- `main.bespoke:280`: `stage DispatchIrritated 2 80 "irritated"`
- `main.bespoke:281`: `stage DispatchLockout 3 160 "locked"`

### Goals & `[H]` Hint Strings (Max 120 bytes each)

#### `goal LockSignal47` (`main.bespoke:353`)

- `main.bespoke:354`: `need BusPower:`
- `main.bespoke:355`: `room GenRoom`
- `main.bespoke:356`: `met PowerStable(RelayHall)`
- `main.bespoke:357` (104 bytes): `hint 1 "Find the 30-amp Spare Fuse on the Observation Deck and install it in the Generator Room's Breaker Panel."`
- `main.bespoke:358` (119 bytes): `hint 2 "Take the spare fuse in ObsDeck, go east then south to GenRoom, and use the fuse on the breaker (or type: flip breaker)."`
- `main.bespoke:359`: `need SpineClear:`
- `main.bespoke:360`: `room RelayHall`
- `main.bespoke:361`: `met CalibrationCleared(Spine47)`
- `main.bespoke:362` (106 bytes): `hint 1 "With power stable, read the Logbook or talk to SPINE-47 in Relay Hall, then run calibration override 4719."`
- `main.bespoke:363` (84 bytes): `hint 2 "Read logbook (or talk to terminal / check [I]), then use SPINE-47 or type: override."`
- `main.bespoke:364`: `need BandLock:`
- `main.bespoke:365`: `room RadioBooth`
- `main.bespoke:366`: `met ActOneComplete(Operator)`
- `main.bespoke:367` (86 bytes): `hint 1 "Head north from Relay Hall into the Radio Booth and tune the Transceiver to Signal 47."`
- `main.bespoke:368` (84 bytes): `hint 2 "Go north to RadioBooth and click Use on the Transceiver (or type: tune transceiver)."`

#### `goal StabilizeThermalGrid` (`main.bespoke:370`)

- `main.bespoke:371`: `need HasCoolant:`
- `main.bespoke:372`: `room BatteryBay`
- `main.bespoke:373`: `met CoolantChilled(BrineCan)`
- `main.bespoke:374` (102 bytes): `hint 1 "Head east from the Generator Room into the Battery Bay and chill the brine canister at the Cryo Valve."`
- `main.bespoke:375` (114 bytes): `hint 2 "Go south from RelayHall to GenRoom, then east to BatteryBay and click Use on the Cryo Valve (or type: fill valve)."`
- `main.bespoke:376`: `need BusCooled:`
- `main.bespoke:377`: `room BatteryBay`
- `main.bespoke:378`: `met ThermalCooled(BatteryBay)`
- `main.bespoke:379` (96 bytes): `hint 1 "With chilled coolant (35 ticks), pour it onto the Battery Racks. Use Reset Relay if they scorch."`
- `main.bespoke:380` (69 bytes): `hint 2 "Click Use on Battery Racks with chilled coolant (or type: cool rack)."`
- `main.bespoke:381`: `need ShuntLocked:`
- `main.bespoke:382`: `room BatteryBay`
- `main.bespoke:383`: `met ActTwoComplete(Operator)`
- `main.bespoke:384` (87 bytes): `hint 1 "With the Battery Racks cooled, pull the Shunt Lever to stabilize Act II backup reserve."`
- `main.bespoke:385` (51 bytes): `hint 2 "Click Use on the Shunt Lever (or type: lock shunt)."`

#### `goal WinTheBand` (`main.bespoke:387`)

- `main.bespoke:388`: `need HasAmpKey:`
- `main.bespoke:389`: `room GenRoom`
- `main.bespoke:390`: `met Carries(Operator, AmpKey)`
- `main.bespoke:391` (91 bytes): `hint 1 "Earn Maren's trust in GenRoom (appeal maren, then brief maren) to obtain the Amplifier Key."`
- `main.bespoke:392` (67 bytes): `hint 2 "Type: appeal maren, then brief maren (or talk to Maren in GenRoom)."`
- `main.bespoke:393`: `need HasTape46:`
- `main.bespoke:394`: `room RelayHall`
- `main.bespoke:395`: `met TapeDecoded(Spine47)`
- `main.bespoke:396` (88 bytes): `hint 1 "Earn Toby's trust in RelayHall (appeal toby, then brief toby) to decode Station 46 Tape."`
- `main.bespoke:397` (66 bytes): `hint 2 "Type: appeal toby, then brief toby (or talk to Toby in RelayHall)."`
- `main.bespoke:398`: `need DispatchOverridden:`
- `main.bespoke:399`: `room RadioBooth`
- `main.bespoke:400`: `met ActThreeComplete(Operator)`
- `main.bespoke:401` (86 bytes): `hint 1 "Take the Amplifier Key and decoded Tape 46 north to RadioBooth and challenge Dispatch."`
- `main.bespoke:402` (82 bytes): `hint 2 "Go north to RadioBooth and type: challenge dispatch (or click Use on Transceiver)."`

#### `goal FinalBroadcast` (`main.bespoke:404`)

- `main.bespoke:405`: `need LoopTested:`
- `main.bespoke:406`: `room RadioBooth`
- `main.bespoke:407`: `met LoopCollapsed(Operator)`
- `main.bespoke:408` (88 bytes): `hint 1 "Open SPINE-47's Tape Loop (loop tape or Use Transceiver) to test all three bands safely."`
- `main.bespoke:409` (94 bytes): `hint 2 "Run loop tape, test medevac, test oakhaven, test station46, then close loop to keep telemetry."`
- `main.bespoke:410`: `need SignalSent:`
- `main.bespoke:411`: `room RadioBooth`
- `main.bespoke:412`: `met BroadcastSent(Operator)`
- `main.bespoke:413` (97 bytes): `hint 1 "Commit Signal 47's final battery charge to one voice (or harmonic split after testing all three)."`
- `main.bespoke:414` (90 bytes): `hint 2 "In RadioBooth type: broadcast medevac, oakhaven, station46, or split (or Use Transceiver)."`

---

## 2. Branching Conversations (`dialogue.bespoke`)

### `dialogue MarenTalk` (`dialogue.bespoke:3`)

- `dialogue.bespoke:4`: `speaker Maren`
- `dialogue.bespoke:5`: `say "Panel B feeds Relay Hall and the valley siren line."`
- **Choice (`dialogue.bespoke:6`, 24/60 chars):** `choice "What blew the relay bus?" if not PowerStable(RelayHall):`
- `dialogue.bespoke:7`: `say Maren: "Geomagnetic spike fried the 30-amp fuse on panel B."`
- `dialogue.bespoke:8`: `say Maren: "Grab the spare fuse upstairs by the locker."`
- **Choice (`dialogue.bespoke:9`, 37/60 chars):** `choice "Is Oakhaven Valley still on our line?" if PowerStable(RelayHall):`
- `dialogue.bespoke:10`: `say Maren: "Their siren relay runs right through this board."`
- `dialogue.bespoke:11`: `say Maren: "You do not gamble with a valley in snow season."`
- **Choice (`dialogue.bespoke:12`, 36/60 chars):** `choice "How do I cool the Battery Bay racks?" if ActOneComplete(Operator):`
- `dialogue.bespoke:13`: `say Maren: "Chill the canister at the valve, then douse the racks."`
- `dialogue.bespoke:14`: `say Maren: "If they scorch, hit Reset Relay and try again."`
- **Choice (`dialogue.bespoke:15`, 37/60 chars):** `choice "Will you hand over the Amplifier Key?" if ActTwoComplete(Operator):`
  - `dialogue.bespoke:16`: `remember BandBriefing(Maren)`
- `dialogue.bespoke:17`: `say Operator: "Reserve power is up. We need the Amplifier Key."`
- **Choice (`dialogue.bespoke:18`, 38/60 chars):** `choice "I pledge Oakhaven sirens stay powered." if not AppealedMaren(Operator):`
  - `dialogue.bespoke:19`: `remember AppealedMaren(Operator)`
- `dialogue.bespoke:20`: `say Maren: "Good. Keep your word and the valley stays safe."`
- **Choice (`dialogue.bespoke:21`, 43/60 chars):** `choice "Only one battery charge left for Signal 47." if ActThreeComplete(Operator):`
- `dialogue.bespoke:22`: `say Maren: "Wait until SPINE-47 splits or test every band first."`
- **Choice (`dialogue.bespoke:23`, 38/60 chars):** `choice "Anything else before I check SPINE-47?":`
  - `dialogue.bespoke:24`: `remember TalkedMaren(Operator)`
- `dialogue.bespoke:25`: `say Maren: "Ignore the mainframe's poetry. Keep it cooled."`

### `dialogue TobyTalk` (`dialogue.bespoke:27`)

- `dialogue.bespoke:28`: `speaker Toby`
- `dialogue.bespoke:29`: `say "SPINE-47 logged three phantom stations at midnight."`
- **Choice (`dialogue.bespoke:30`, 42/60 chars):** `choice "Why is the terminal demanding an override?" if not CalibrationCleared(Spine47):`
- `dialogue.bespoke:31`: `say Toby: "Storm wiped its handshake. Watch the tape console."`
- `dialogue.bespoke:32`: `say Toby: "If it swallows the code fast, open facts with [I]."`
- **Choice (`dialogue.bespoke:33`, 37/60 chars):** `choice "What is Station 46 doing on our band?" if CalibrationCleared(Spine47):`
  - `dialogue.bespoke:34`: `remember KnowsBlackBox(Operator)`
- `dialogue.bespoke:35`: `say Toby: "46 went quiet last winter. Now its black box pings."`
- `dialogue.bespoke:36`: `say Toby: "Central wants us to purge it. Wait until you hear."`
- **Choice (`dialogue.bespoke:37`, 35/60 chars):** `choice "Load Station 46 Tape into SPINE-47." if ActTwoComplete(Operator):`
  - `dialogue.bespoke:38`: `remember TapeBriefing(Toby)`
- `dialogue.bespoke:39`: `say Operator: "Show me what Station 46 recorded before it died."`
- **Choice (`dialogue.bespoke:40`, 39/60 chars):** `choice "I will never purge the Station 46 tape." if not AppealedToby(Operator):`
  - `dialogue.bespoke:41`: `remember AppealedToby(Operator)`
  - `dialogue.bespoke:42`: `remember KnowsBlackBox(Operator)`
- `dialogue.bespoke:43`: `say Toby: "Mean that, and I will pull the reel from the safe."`
- **Choice (`dialogue.bespoke:44`, 37/60 chars):** `choice "How does the magnetic tape loop work?" if ActThreeComplete(Operator):`
- `dialogue.bespoke:45`: `say Toby: "Open the branch loop, test all three, close to carry."`
- **Choice (`dialogue.bespoke:46`, 23/60 chars):** `choice "How are you holding up?":`
  - `dialogue.bespoke:47`: `remember TalkedToby(Operator)`
- `dialogue.bespoke:48`: `say Toby: "Four cups of chicory coffee and a polite mainframe."`

### `dialogue DispatchTalk` (`dialogue.bespoke:50`)

- `dialogue.bespoke:51`: `speaker Spine47`
- `dialogue.bespoke:52`: `say "CENTRAL DISPATCH TELEMETRY INTERLOCK STANDING BY."`
- **Choice (`dialogue.bespoke:53`, 36/60 chars):** `choice "Verify crew backing before override." if not ActThreeComplete(Operator):`
- `dialogue.bespoke:54`: `say Spine47: "CHECK AmpKey, TapeDecoded, THEN TYPE challenge dispatch."`
- **Choice (`dialogue.bespoke:55`, 23/60 chars):** `choice "Log compliance protest.":`
- `dialogue.bespoke:56`: `say Spine47: "PROTEST NOTED IN APPENDIX 47-B."`

### `dialogue SpineTalk` (`dialogue.bespoke:58`)

- `dialogue.bespoke:59`: `speaker Spine47`
- `dialogue.bespoke:60`: `say "SPINE-47 READY. RELATIONAL STORE AT NOMINAL HUMOR."`
- **Choice (`dialogue.bespoke:61`, 33/60 chars):** `choice "Request diagnostic override code." if not CalibrationCleared(Spine47):`
  - `dialogue.bespoke:62`: `remember KnowsOverride(Operator)`
  - `dialogue.bespoke:63`: `remember OverrideCode(Spine47, 4719)`
- `dialogue.bespoke:64`: `say Spine47: "NOTICE: STORED FACT OverrideCode(Spine47, 4719)."`
- `dialogue.bespoke:65`: `say Spine47: "PRESS [I] TO INSPECT FACTS OR TYPE override."`
- **Choice (`dialogue.bespoke:66`, 30/60 chars):** `choice "Run calibration override 4719." if PowerStable(RelayHall) where KnowsOverride(Operator):`
  - `dialogue.bespoke:67`: `remember CalibrationCleared(Spine47)`
  - `dialogue.bespoke:68`: `forget CalibrationLocked(Spine47)`
- `dialogue.bespoke:69`: `say Spine47: "OVERRIDE ACCEPTED. BOOTH TRANSCEIVER UNLOCKED."`
- **Choice (`dialogue.bespoke:70`, 27/60 chars):** `choice "Print compliance audit log.":`
- `dialogue.bespoke:71`: `say Spine47: "STALLS NOTED. COMPLIANCE MARGIN: CHARMINGLY LOW."`
- **Choice (`dialogue.bespoke:72`, 34/60 chars):** `choice "Explain Act IV magnetic tape loop." if ActThreeComplete(Operator):`
- `dialogue.bespoke:73`: `say Spine47: "USE loop tape, PREVIEW THREE BANDS, THEN close loop."`

### `dialogue BroadcastTalk` (`dialogue.bespoke:75`)

- `dialogue.bespoke:76`: `speaker Spine47`
- `dialogue.bespoke:77`: `say "SIGNAL 47 ARMED. SINGLE BATTERY RESERVE REMAINS."`
- **Choice (`dialogue.bespoke:78`, 40/60 chars):** `choice "Open 120-tick magnetic tape loop branch." if not TapeLoopActive(Operator):`
  - `dialogue.bespoke:79`: `remember WantTapeLoop(Operator)`
- **Choice (`dialogue.bespoke:80`, 40/60 chars):** `choice "Test Medevac Chopper 9 band inside loop." if TapeLoopActive(Operator):`
  - `dialogue.bespoke:81`: `remember WantTestMedevac(Operator)`
- **Choice (`dialogue.bespoke:82`, 40/60 chars):** `choice "Test Oakhaven Valley sirens inside loop." if TapeLoopActive(Operator):`
  - `dialogue.bespoke:83`: `remember WantTestOakhaven(Operator)`
- **Choice (`dialogue.bespoke:84`, 43/60 chars):** `choice "Test Station 46 black-box band inside loop." if TapeLoopActive(Operator):`
  - `dialogue.bespoke:85`: `remember WantTestStation46(Operator)`
- **Choice (`dialogue.bespoke:86`, 40/60 chars):** `choice "Collapse tape loop and return telemetry." if TapeLoopActive(Operator):`
  - `dialogue.bespoke:87`: `remember WantCloseLoop(Operator)`
- **Choice (`dialogue.bespoke:88`, 35/60 chars):** `choice "Commit final Signal 47 broadcast...":`
  - `dialogue.bespoke:89`: `talk CommitTalk`
- **Choice (`dialogue.bespoke:90`, 36/60 chars):** `choice "Step back from transmitter controls.":`
- `dialogue.bespoke:91`: `say Operator: "You keep one hand above the knife switch."`

### `dialogue CommitTalk` (`dialogue.bespoke:93`)

- `dialogue.bespoke:94`: `speaker Spine47`
- `dialogue.bespoke:95`: `say "COMMIT BATTERY CHARGE TO ONE FINAL CARRIER:"`
- **Choice (`dialogue.bespoke:96`, 31/60 chars):** `choice "Broadcast to Medevac Chopper 9.":`
  - `dialogue.bespoke:97`: `remember WantSendMedevac(Operator)`
- **Choice (`dialogue.bespoke:98`, 43/60 chars):** `choice "Broadcast Oakhaven Valley avalanche sirens.":`
  - `dialogue.bespoke:99`: `remember WantSendOakhaven(Operator)`
- **Choice (`dialogue.bespoke:100`, 39/60 chars):** `choice "Broadcast Station 46 black-box archive.":`
  - `dialogue.bespoke:101`: `remember WantSendStation46(Operator)`
- **Choice (`dialogue.bespoke:102`, 43/60 chars):** `choice "Send Harmonic Split across all three bands." if LoopCollapsed(Operator):`
  - `dialogue.bespoke:103`: `remember WantSendSplit(Operator)`
- **Choice (`dialogue.bespoke:104`, 29/60 chars):** `choice "Stand down from final commit.":`
- `dialogue.bespoke:105`: `say Operator: "You keep your fingers off the high-voltage switch."`

---

## 3. Opening, Room `look` Surveys, Help, Inventory, & Travel (`puzzles.bespoke`)

### `routine Opening(Operator)` (`puzzles.bespoke:3`)
  - `Operator` (`puzzles.bespoke:5`): "Relay Station 47. The aurora is humming through the steel ribs."
  - `Spine47` (`puzzles.bespoke:6`): "BOOT COMPLETE. PRESS ENTER FOR COMMANDS, [I] FOR FACTS, OR CLICK TO ACT."

### `on cue Surveys(Operator)` (`puzzles.bespoke:8`)
  - [if Here(ObsDeck) & if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:11`): "Observation Deck. Through the frost glass, Signal 47 holds a narrow aurora lock. East leads to Relay Hall."
  - [if Here(ObsDeck) & if not ActOneComplete(Operator) & if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:14`): "Observation Deck. Aurora curtains sweep past the weather scope, and the fuse locker stands empty. East leads to Relay Hall."
  - [if Here(ObsDeck) & if not ActOneComplete(Operator) & if not Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:16`): "Observation Deck. Snow scratches the frost glass beside a glowing barometer scope and a steel locker holding a Spare Fuse. East leads to Relay Hall."
  - [if Here(RelayHall) & if CalibrationCleared(Spine47)] `Operator` (`puzzles.bespoke:19`): "Relay Hall. SPINE-47's twin tape reels click calmly beside Toby and a stained Logbook. Doors lead west, north, and south."
  - [if Here(RelayHall) & if not CalibrationCleared(Spine47)] `Operator` (`puzzles.bespoke:21`): "Relay Hall. Toby hovers beside SPINE-47's amber-locked racks and a Logbook. Doors lead west to ObsDeck, north to RadioBooth, and south to GenRoom."
  - [if Here(GenRoom) & if PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:24`): "Generator Room. The diesel settles to a steady purr beside Maren, the green Breaker Panel, and the east Battery Bay door. Stairs lead north."
  - [if Here(GenRoom) & if not PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:26`): "Generator Room. Maren eyes a sluggish diesel beside the red-lit Breaker Panel and sealed east door. Stairs lead north to Relay Hall."
  - [if Here(RadioBooth) & if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:29`): "Radio Booth. Three overlapping distress bands pulse on the oscilloscope above the warm transceiver. South leads back to Relay Hall."
  - [if Here(RadioBooth) & if not ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:31`): "Radio Booth. Static hisses over the glowing oscilloscope and main Transceiver desk. South returns to Relay Hall."
  - [if Here(BatteryBay) & if ActTwoComplete(Operator)] `Operator` (`puzzles.bespoke:34`): "Battery Bay. Chilled copper busbars glow green beside the locked Shunt Lever. West leads back to Generator Room."
  - [if Here(BatteryBay) & if not ActTwoComplete(Operator) & if ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:37`): "Battery Bay. Steam wisps off the cooled Battery Racks beside the unlatched Shunt Lever and Coolant Valve. West returns to Generator Room."
  - [if Here(BatteryBay) & if not ActTwoComplete(Operator) & if not ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:39`): "Battery Bay. Amber heat bars pulse along the Battery Racks beside the frost-rimmed Coolant Valve and Reset Relay. West returns to Generator Room."

### `on cue Help(Operator)` (`puzzles.bespoke:41`)
  - `Operator` (`puzzles.bespoke:42`): "Act I-III: look, n/s/e/w, take/read/talk/use/flip/override/tune/fill/cool/reset/lock, appeal/brief <who>, challenge dispatch."
  - `Operator` (`puzzles.bespoke:43`): "Act IV: loop tape, test medevac|oakhaven|station46, close loop, broadcast medevac|oakhaven|station46|split, inv [I], hint [H]."

### `on cue Inventory(Operator)` (`puzzles.bespoke:45`)
  - [if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:47`): "You carry the 30-amp Spare Fuse."
  - [if Carries(Operator, AmpKey)] `Operator` (`puzzles.bespoke:49`): "You carry Maren's brass Amplifier Key."
  - [if Carries(Operator, Tape46)] `Operator` (`puzzles.bespoke:51`): "You carry Station 46's black-box reel (decoded on SPINE-47)."
  - [if CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:53`): "You carry a frost-chilled Coolant Canister (active chill)."
  - [if not CoolantChilled(BrineCan) & if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:56`): "You carry an empty/warm Coolant Canister."
  - [if not Carries(Operator, SpareFuse) & if not Carries(Operator, AmpKey) & if not CoolantChilled(BrineCan) & if PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:61`): "Your pockets hold only cold chalk and the station key."
  - [if not Carries(Operator, SpareFuse) & if not Carries(Operator, AmpKey) & if not CoolantChilled(BrineCan) & if not PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:63`): "Your pockets are empty."
  - [if KnowsOverride(Operator)] `Operator` (`puzzles.bespoke:65`): "Noted code in memory: SPINE-47 override 4719."

### `on cue GoesEast(Operator)` (`puzzles.bespoke:68`)
  - [if Here(RelayHall)] `Operator` (`puzzles.bespoke:70`): "Solid insulated bulkhead to the east."
  - [if Here(RadioBooth)] `Operator` (`puzzles.bespoke:72`): "Acoustic panels seal the eastern bulkhead."
  - [if Here(BatteryBay)] `Operator` (`puzzles.bespoke:74`): "High-voltage bus cabinets line the east wall."
  - [if Here(GenRoom) & if not ActOneComplete(Operator)] `Maren` (`puzzles.bespoke:77`): "Battery Bay stays bolted until you lock Signal 47 upstairs."
  - [if Here(GenRoom) & if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:80`): "You unbolt the east bulkhead and step into the Battery Bay."
  - *Effect (if Here(GenRoom) & if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)) (`puzzles.bespoke:82`):* `remember BaySurgeStarted(BatteryBay)`
  - *Effect (if Here(GenRoom) & if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)) (`puzzles.bespoke:83`):* `remember CellBurning(ThermalRack, 2) for 12 ticks`
  - [if Here(GenRoom) & if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)] `Spine47` (`puzzles.bespoke:84`): "THERMAL ALERT: CELL RACK 2 EXCEEDING NOMINAL TEMP."
  - [if Here(ObsDeck)] `Operator` (`puzzles.bespoke:87`): "You push east through the airlock into Relay Hall. SPINE-47 whirrs ahead."

### `on cue GoesWest(Operator)` (`puzzles.bespoke:89`)
  - [if Here(ObsDeck)] `Operator` (`puzzles.bespoke:91`): "Only three inches of frost glass stand west over the ridge."
  - [if Here(RadioBooth)] `Operator` (`puzzles.bespoke:93`): "No corridor opens west from the Radio Booth."
  - [if Here(GenRoom)] `Operator` (`puzzles.bespoke:95`): "Concrete cistern footings block the west wall."
  - [if Here(RelayHall)] `Operator` (`puzzles.bespoke:98`): "You step west back onto the frost-rimmed Observation Deck."
  - [if Here(BatteryBay)] `Operator` (`puzzles.bespoke:101`): "You step west back out into the Generator Room."

### `on cue GoesNorth(Operator)` (`puzzles.bespoke:103`)
  - [if Here(ObsDeck)] `Operator` (`puzzles.bespoke:105`): "Only three inches of triple glazing separate you from a blizzard north."
  - [if Here(RadioBooth)] `Operator` (`puzzles.bespoke:107`): "Acoustic panels and antenna conduit seal the north wall."
  - [if Here(BatteryBay)] `Operator` (`puzzles.bespoke:109`): "Frozen exterior conduit runs along the north wall."
  - [if Here(RelayHall)] `Operator` (`puzzles.bespoke:112`): "You climb north into the acoustic hush of the Radio Booth."
  - [if Here(GenRoom)] `Operator` (`puzzles.bespoke:115`): "You climb the steel stairs north back to Relay Hall."

### `on cue GoesSouth(Operator)` (`puzzles.bespoke:117`)
  - [if Here(ObsDeck)] `Operator` (`puzzles.bespoke:119`): "Observation Deck benches block the south bulkhead."
  - [if Here(GenRoom)] `Operator` (`puzzles.bespoke:121`): "Thick concrete foundation walls close off the south."
  - [if Here(BatteryBay)] `Operator` (`puzzles.bespoke:123`): "Cryogenic manifold piping seals the south wall."
  - [if Here(RelayHall)] `Operator` (`puzzles.bespoke:126`): "You head down the south stairwell into the warm rumble of the Generator Room."
  - [if Here(RadioBooth)] `Operator` (`puzzles.bespoke:129`): "You step south back down to Relay Hall."

### `on cue GoesTo(Operator, ObsDeck)` (`puzzles.bespoke:131`)
  - [if Here(RelayHall)] `Operator` (`puzzles.bespoke:134`): "You head back to the Observation Deck."
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:136`): "Return through Relay Hall to reach the Observation Deck."

### `on cue GoesTo(Operator, RelayHall)` (`puzzles.bespoke:138`)
  - `Operator` (`puzzles.bespoke:140`): "You make your way into Relay Hall."

### `on cue GoesTo(Operator, RadioBooth)` (`puzzles.bespoke:142`)
  - [if Here(RelayHall)] `Operator` (`puzzles.bespoke:145`): "You step north into the Radio Booth."
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:147`): "Head to Relay Hall first, then north to the Radio Booth."

### `on cue GoesTo(Operator, GenRoom)` (`puzzles.bespoke:149`)
  - [if Here(RelayHall)] `Operator` (`puzzles.bespoke:152`): "You descend south into the Generator Room."
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:154`): "Head to Relay Hall first, then south to the Generator Room."

### `on cue GoesTo(Operator, ObsEastDoor)` (`puzzles.bespoke:156`)
  - `Operator` (`puzzles.bespoke:158`): "You push east into Relay Hall."

### `on cue GoesTo(Operator, RelayWestDoor)` (`puzzles.bespoke:160`)
  - `Operator` (`puzzles.bespoke:162`): "You step west to the Observation Deck."

### `on cue GoesTo(Operator, RelayNorthDoor)` (`puzzles.bespoke:164`)
  - `Operator` (`puzzles.bespoke:166`): "You step north into the Radio Booth."

### `on cue GoesTo(Operator, BoothSouthDoor)` (`puzzles.bespoke:168`)
  - `Operator` (`puzzles.bespoke:170`): "You return south to Relay Hall."

### `on cue GoesTo(Operator, RelaySouthStair)` (`puzzles.bespoke:172`)
  - `Operator` (`puzzles.bespoke:174`): "You head south into the Generator Room."

### `on cue GoesTo(Operator, GenNorthStair)` (`puzzles.bespoke:176`)
  - `Operator` (`puzzles.bespoke:178`): "You climb north to Relay Hall."

### `on cue GoesTo(Operator, BatteryBay)` (`puzzles.bespoke:180`)
  - [if Here(GenRoom) & if not ActOneComplete(Operator)] `Maren` (`puzzles.bespoke:183`): "Battery Bay stays bolted until you lock Signal 47 upstairs."
  - [if Here(GenRoom) & if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:186`): "You step east into the Battery Bay."
  - *Effect (if Here(GenRoom) & if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)) (`puzzles.bespoke:188`):* `remember BaySurgeStarted(BatteryBay)`
  - *Effect (if Here(GenRoom) & if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)) (`puzzles.bespoke:189`):* `remember CellBurning(ThermalRack, 2) for 12 ticks`
  - [if Here(GenRoom) & if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)] `Spine47` (`puzzles.bespoke:190`): "THERMAL ALERT: CELL RACK 2 EXCEEDING NOMINAL TEMP."
  - [if not Here(GenRoom)] `Operator` (`puzzles.bespoke:192`): "Descend to the Generator Room first, then east to Battery Bay."

### `on cue GoesTo(Operator, GenEastDoor)` (`puzzles.bespoke:194`)
  - [if not ActOneComplete(Operator)] `Maren` (`puzzles.bespoke:196`): "Battery Bay stays bolted until you lock Signal 47 upstairs."
  - [if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:199`): "You open the bulkhead east into Battery Bay."
  - *Effect (if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)) (`puzzles.bespoke:201`):* `remember BaySurgeStarted(BatteryBay)`
  - *Effect (if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)) (`puzzles.bespoke:202`):* `remember CellBurning(ThermalRack, 2) for 12 ticks`
  - [if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)] `Spine47` (`puzzles.bespoke:203`): "THERMAL ALERT: CELL RACK 2 EXCEEDING NOMINAL TEMP."

### `on cue GoesTo(Operator, BayWestDoor)` (`puzzles.bespoke:205`)
  - `Operator` (`puzzles.bespoke:207`): "You step west back to Generator Room."

### `on cue GoesTo(Operator, target)` (`puzzles.bespoke:209`)
  - `Operator` (`puzzles.bespoke:210`): "Look at the doors or compass directions (north, south, east, west) to move between rooms."

### `when Operator arrives at BayWestDoor` (`puzzles.bespoke:718`)
  - *Effect (if not BaySurgeStarted(BatteryBay) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:721`):* `remember BaySurgeStarted(BatteryBay)`
  - *Effect (if not BaySurgeStarted(BatteryBay) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:722`):* `remember CellBurning(ThermalRack, 2) for 12 ticks`
  - [if not BaySurgeStarted(BatteryBay) & if not ThermalCooled(BatteryBay)] `Spine47` (`puzzles.bespoke:723`): "THERMAL ALERT: CELL RACK 2 EXCEEDING NOMINAL TEMP."

---

## 4. Examine / `LooksAt` Descriptions (`puzzles.bespoke`)

### `on cue LooksAt(Operator, GenEastDoor)` (`puzzles.bespoke:252`)
  - [if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:254`): "A warning lamp blinks beside the east bulkhead leading to Battery Bay."
  - [if not ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:256`): "Heavy insulated bulkhead east to the Battery Bay, locked down for Act II."

### `on cue LooksAt(Operator, BayWestDoor)` (`puzzles.bespoke:258`)
  - `Operator` (`puzzles.bespoke:259`): "Steel pressure bulkhead leading west back to Generator Room."

### `on cue LooksAt(Operator, CoolantValve)` (`puzzles.bespoke:261`)
  - [if CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:263`): "The cryogenic tap hisses frost; your Coolant Canister is already stone-cold."
  - [if not CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:265`): "A frost-caked cryogenic valve with a canister clamp ready to fill."

### `on cue LooksAt(Operator, ThermalBus)` (`puzzles.bespoke:267`)
  - [if ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:269`): "All three Battery Racks stand drenched in chilled brine, temperatures safe."
  - [if not ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:271`): "Three heavy cell racks along the floor grid are venting heat sparks."

### `on cue LooksAt(Operator, ResetSwitch)` (`puzzles.bespoke:273`)
  - `Operator` (`puzzles.bespoke:274`): "Thermal reset relay: re-arms tripped rack cells if they scorch before cooling."

### `on cue LooksAt(Operator, ShuntLever)` (`puzzles.bespoke:276`)
  - [if ActTwoComplete(Operator)] `Operator` (`puzzles.bespoke:278`): "The main Shunt Lever sits latched green, holding backup power for Act III."
  - [if not ActTwoComplete(Operator)] `Operator` (`puzzles.bespoke:280`): "A heavy copper Shunt Lever linking Battery Bay reserve to Radio Booth transmission."

### `on cue LooksAt(Operator, StormWindow)` (`puzzles.bespoke:281`)
  - `Operator` (`puzzles.bespoke:282`): "Green-blue aurora sheets pulse across the alpine ridge while wind drives horizontal snow."

### `on cue LooksAt(Operator, WeatherScope)` (`puzzles.bespoke:284`)
  - `Operator` (`puzzles.bespoke:285`): "Barometric trace sits at a record trough. Static spikes kick the CRT phosphor every five frames."

### `on cue LooksAt(Operator, SpareFuse)` (`puzzles.bespoke:287`)
  - [if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:289`): "A heavy ceramic 30-amp bus fuse, brass caps still bright."
  - [if not Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:291`): "A spare 30-amp ceramic fuse sits clipped inside the emergency locker."

### `on cue LooksAt(Operator, Maren)` (`puzzles.bespoke:293`)
  - `Operator` (`puzzles.bespoke:294`): "Chief engineer Maren, wool cap pulled low, wrench tucked in her belt."

### `on cue LooksAt(Operator, Toby)` (`puzzles.bespoke:296`)
  - `Operator` (`puzzles.bespoke:297`): "Night archivist Toby, clutching a thermos beside the ticking tape reels."

### `on cue LooksAt(Operator, DieselGen)` (`puzzles.bespoke:299`)
  - [if PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:301`): "The station diesel hums steadily, carrying full load without knocking."
  - [if not PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:303`): "The diesel idles warm, waiting for Breaker B to carry station load."

### `on cue LooksAt(Operator, BreakerPanel)` (`puzzles.bespoke:305`)
  - [if PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:307`): "Breaker Panel B shows clean green continuity across all station racks."
  - [if not PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:309`): "Fuse slot B is scorched open; amber warning LEDs pulse for a 30-amp fuse."

### `on cue LooksAt(Operator, SpineTerminal)` (`puzzles.bespoke:311`)
  - [if CalibrationCleared(Spine47)] `Spine47` (`puzzles.bespoke:313`): "SPINE-47 STATUS: BUS NOMINAL. CALIBRATION CLEARED. BOOTH ARMED."
  - [if not CalibrationCleared(Spine47)] `Spine47` (`puzzles.bespoke:315`): "SPINE-47 STATUS: CALIBRATION LOCKOUT. CONSULT TERMINAL OR INSPECT FACTS [I]."

### `on cue LooksAt(Operator, Logbook)` (`puzzles.bespoke:317`)
  - *Effect (`puzzles.bespoke:318`):* `remember KnowsOverride(Operator)`
  - `Operator` (`puzzles.bespoke:319`): "Toby's penciled margin note reads: 'If mainframe eats the code, try 4719 or press I.'"

### `on cue LooksAt(Operator, StormScope)` (`puzzles.bespoke:321`)
  - `Operator` (`puzzles.bespoke:322`): "The CRT waveform jitter matches geomagnetic bursts straight off the ridge mast."

### `on cue LooksAt(Operator, Transceiver)` (`puzzles.bespoke:324`)
  - [if ActThreeComplete(Operator)] `Operator` (`puzzles.bespoke:326`): "Dispatch lockout is cleared. Signal 47 awaits your final Act IV transmission."
  - [if not ActThreeComplete(Operator) & if ActTwoComplete(Operator)] `Operator` (`puzzles.bespoke:329`): "Reserve needles sit high, waiting on Amp Key and Station 46 Tape to break Dispatch lockout."
  - [if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:332`): "Dual needles hold steady on Signal 47, pulling three faint voices out of the whiteout."
  - [if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if not ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:334`): "A 1986 Collins-style shortwave rig awaiting clean bus power and SPINE-47 calibration."

---

## 5. Act I to IV Interactions, Reactive Alerts, & Endings (`puzzles.bespoke`)

### `on cue Uses(Operator, ObsEastDoor)` (`puzzles.bespoke:212`)
  - `Operator` (`puzzles.bespoke:214`): "You open the bulkhead east into Relay Hall."

### `on cue Uses(Operator, RelayWestDoor)` (`puzzles.bespoke:216`)
  - `Operator` (`puzzles.bespoke:218`): "You return west onto the Observation Deck."

### `on cue Uses(Operator, RelayNorthDoor)` (`puzzles.bespoke:220`)
  - `Operator` (`puzzles.bespoke:222`): "You step north into the Radio Booth."

### `on cue Uses(Operator, BoothSouthDoor)` (`puzzles.bespoke:224`)
  - `Operator` (`puzzles.bespoke:226`): "You step south into Relay Hall."

### `on cue Uses(Operator, RelaySouthStair)` (`puzzles.bespoke:228`)
  - `Operator` (`puzzles.bespoke:230`): "You head south down into the Generator Room."

### `on cue Uses(Operator, GenNorthStair)` (`puzzles.bespoke:232`)
  - `Operator` (`puzzles.bespoke:234`): "You climb north back to Relay Hall."

### `on cue Uses(Operator, GenEastDoor)` (`puzzles.bespoke:236`)
  - [if not ActOneComplete(Operator)] `Maren` (`puzzles.bespoke:238`): "Maren holds the bolt shut until you lock Signal 47 upstairs."
  - [if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:241`): "You push east into the Battery Bay."
  - *Effect (if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)) (`puzzles.bespoke:243`):* `remember BaySurgeStarted(BatteryBay)`
  - *Effect (if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)) (`puzzles.bespoke:244`):* `remember CellBurning(ThermalRack, 2) for 12 ticks`
  - [if ActOneComplete(Operator) & if not BaySurgeStarted(BatteryBay)] `Spine47` (`puzzles.bespoke:245`): "THERMAL ALERT: CELL RACK 2 EXCEEDING NOMINAL TEMP."

### `on cue Uses(Operator, BayWestDoor)` (`puzzles.bespoke:247`)
  - `Operator` (`puzzles.bespoke:249`): "You return west into the Generator Room."

### `on cue Takes(Operator, SpareFuse)` (`puzzles.bespoke:337`)
  - [if Here(ObsDeck) & if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:340`): "You already took the spare fuse."
  - [if Here(ObsDeck) & if not Carries(Operator, SpareFuse) & if PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:343`): "You already installed the spare fuse in Breaker Panel B."
  - *Effect (if Here(ObsDeck) & if not Carries(Operator, SpareFuse) & if not PowerStable(RelayHall)) (`puzzles.bespoke:345`):* `remember Carries(Operator, SpareFuse)`
  - [if Here(ObsDeck) & if not Carries(Operator, SpareFuse) & if not PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:346`): "You lift the 30-amp Spare Fuse from the Observation Deck locker."
  - [if not Here(ObsDeck) & if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:349`): "You already have it in your pocket."
  - [if not Here(ObsDeck) & if not Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:351`): "The spare fuse locker is on the Observation Deck."

### `on cue Takes(Operator, item)` (`puzzles.bespoke:353`)
  - `Operator` (`puzzles.bespoke:354`): "That stays bolted to Relay Station 47."

### `on cue Uses(Operator, SpareFuse)` (`puzzles.bespoke:356`)
  - [if Here(ObsDeck) & if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:359`): "Carry it downstairs to the Breaker Panel in the Generator Room."
  - *Effect (if Here(ObsDeck) & if not Carries(Operator, SpareFuse) & if not PowerStable(RelayHall)) (`puzzles.bespoke:362`):* `remember Carries(Operator, SpareFuse)`
  - [if Here(ObsDeck) & if not Carries(Operator, SpareFuse) & if not PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:363`): "You pocket the 30-amp Spare Fuse for Maren's breaker panel."
  - [if Here(GenRoom) & if not Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:366`): "Breaker Panel B already carries the installed fuse."
  - *Effect (if Here(GenRoom) & if Carries(Operator, SpareFuse)) (`puzzles.bespoke:368`):* `forget Carries(Operator, SpareFuse)`
  - *Effect (if Here(GenRoom) & if Carries(Operator, SpareFuse)) (`puzzles.bespoke:369`):* `remember PowerStable(RelayHall)`
  - [if Here(GenRoom) & if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:370`): "You snap the 30-amp fuse into slot B and throw the lever. Overhead lights steady."
  - [if Here(GenRoom) & if Carries(Operator, SpareFuse)] `Maren` (`puzzles.bespoke:371`): "Clean voltage at last. Go sort out Toby's fussy mainframe."
  - [if Here(RelayHall)] `Operator` (`puzzles.bespoke:373`): "Bring the fuse south to the Generator Room breaker panel."
  - [if Here(RadioBooth)] `Operator` (`puzzles.bespoke:375`): "Bring the fuse south through Relay Hall to the Generator Room."

### `on cue Reads(Operator, Logbook)` (`puzzles.bespoke:377`)
  - *Effect (if Here(RelayHall)) (`puzzles.bespoke:379`):* `remember KnowsOverride(Operator)`
  - [if Here(RelayHall)] `Operator` (`puzzles.bespoke:380`): "Logbook entry 02:14: 'SPINE-47 calibration override 4719. Watch live rows with [I].'"
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:382`): "The station Logbook lies on the desk in Relay Hall."

### `on cue Reads(Operator, SpineTerminal)` (`puzzles.bespoke:384`)
  - *Effect (if Here(RelayHall)) (`puzzles.bespoke:386`):* `remember KnowsOverride(Operator)`
  - *Effect (if Here(RelayHall)) (`puzzles.bespoke:387`):* `remember OverrideCode(Spine47, 4719)`
  - [if Here(RelayHall)] `Spine47` (`puzzles.bespoke:388`): "ROW WRITE: OverrideCode(Spine47, 4719). CALIBRATION PENDING."
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:390`): "SPINE-47's terminal stands in Relay Hall."

### `on cue Reads(Operator, item)` (`puzzles.bespoke:392`)
  - `Operator` (`puzzles.bespoke:393`): "Nothing stamped there needs decoding right now."

### `on cue TalksTo(Operator, Maren)` (`puzzles.bespoke:395`)
  - *Effect (`puzzles.bespoke:396`):* `talk MarenTalk`

### `on cue TalksTo(Operator, Toby)` (`puzzles.bespoke:398`)
  - *Effect (`puzzles.bespoke:399`):* `talk TobyTalk`

### `on cue TalksTo(Operator, SpineTerminal)` (`puzzles.bespoke:401`)
  - *Effect (`puzzles.bespoke:402`):* `talk SpineTalk`

### `on cue TalksTo(Operator, target)` (`puzzles.bespoke:404`)
  - `Operator` (`puzzles.bespoke:405`): "No response on that channel."

### `on cue Talks(Operator, Maren)` (`puzzles.bespoke:407`)
  - *Effect (if Here(GenRoom)) (`puzzles.bespoke:409`):* `talk MarenTalk`
  - [if not Here(GenRoom)] `Operator` (`puzzles.bespoke:411`): "Maren is down in the Generator Room."

### `on cue Talks(Operator, Toby)` (`puzzles.bespoke:413`)
  - *Effect (if Here(RelayHall)) (`puzzles.bespoke:415`):* `talk TobyTalk`
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:417`): "Toby is by the tape racks in Relay Hall."

### `on cue Talks(Operator, SpineTerminal)` (`puzzles.bespoke:419`)
  - *Effect (if Here(RelayHall)) (`puzzles.bespoke:421`):* `talk SpineTalk`
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:423`): "SPINE-47's console sits in Relay Hall."

### `on cue Talks(Operator, Dispatch)` (`puzzles.bespoke:425`)
  - *Effect (if Here(RadioBooth)) (`puzzles.bespoke:427`):* `talk DispatchTalk`
  - [if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:429`): "Central Dispatch only breaks through on the Radio Booth transceiver."

### `on cue Talks(Operator, target)` (`puzzles.bespoke:431`)
  - `Operator` (`puzzles.bespoke:432`): "Even in an aurora storm, metal equipment stays silent until powered."

### `on cue Combines(Operator, SpareFuse, BreakerPanel)` (`puzzles.bespoke:434`)
  - *Effect (if Carries(Operator, SpareFuse)) (`puzzles.bespoke:436`):* `forget Carries(Operator, SpareFuse)`
  - *Effect (if Carries(Operator, SpareFuse)) (`puzzles.bespoke:437`):* `remember PowerStable(RelayHall)`
  - [if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:438`): "You seat the 30-amp fuse into Breaker Panel B and lock the switch."
  - [if Carries(Operator, SpareFuse)] `Maren` (`puzzles.bespoke:439`): "Good work. That brings clean power up to Relay Hall."

### `on cue UsesOn(Operator, SpareFuse, BreakerPanel)` (`puzzles.bespoke:441`)
  - *Effect (if Here(GenRoom) & if Carries(Operator, SpareFuse)) (`puzzles.bespoke:444`):* `forget Carries(Operator, SpareFuse)`
  - *Effect (if Here(GenRoom) & if Carries(Operator, SpareFuse)) (`puzzles.bespoke:445`):* `remember PowerStable(RelayHall)`
  - [if Here(GenRoom) & if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:446`): "You slot the Spare Fuse into Breaker Panel B and close the circuit."
  - [if Here(GenRoom) & if Carries(Operator, SpareFuse)] `Maren` (`puzzles.bespoke:447`): "Power bus green. Now make Toby's computer cooperate."
  - [if Here(GenRoom) & if not Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:449`): "You need to pick up the Spare Fuse from the Observation Deck first."
  - [if not Here(GenRoom)] `Operator` (`puzzles.bespoke:451`): "Head to the Generator Room where Breaker Panel B is mounted."

### `on cue UsesOn(Operator, first, second)` (`puzzles.bespoke:453`)
  - `Operator` (`puzzles.bespoke:454`): "Those two station fittings do not mate cleanly."

### `on cue Flips(Operator, BreakerPanel)` (`puzzles.bespoke:456`)
  - [if Here(GenRoom) & if PowerStable(RelayHall)] `Maren` (`puzzles.bespoke:459`): "Leave it! Bus B is holding clean voltage right now."
  - [if Here(GenRoom) & if not PowerStable(RelayHall) & if not Carries(Operator, SpareFuse)] `Maren` (`puzzles.bespoke:462`): "Throw it empty and it arcs. Grab the Spare Fuse from the Observation Deck."
  - *Effect (if Here(GenRoom) & if not PowerStable(RelayHall) & if Carries(Operator, SpareFuse)) (`puzzles.bespoke:464`):* `forget Carries(Operator, SpareFuse)`
  - *Effect (if Here(GenRoom) & if not PowerStable(RelayHall) & if Carries(Operator, SpareFuse)) (`puzzles.bespoke:465`):* `remember PowerStable(RelayHall)`
  - [if Here(GenRoom) & if not PowerStable(RelayHall) & if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:466`): "You snap the Spare Fuse into slot B and throw the main breaker."
  - [if Here(GenRoom) & if not PowerStable(RelayHall) & if Carries(Operator, SpareFuse)] `Maren` (`puzzles.bespoke:467`): "There we go! Relay Hall bus is live and steady."
  - [if not Here(GenRoom)] `Operator` (`puzzles.bespoke:469`): "The Breaker Panel is mounted downstairs in the Generator Room."

### `on cue Flips(Operator, target)` (`puzzles.bespoke:471`)
  - `Operator` (`puzzles.bespoke:472`): "That toggle stays put."

### `on cue Uses(Operator, BreakerPanel)` (`puzzles.bespoke:474`)
  - [if PowerStable(RelayHall)] `Maren` (`puzzles.bespoke:476`): "Breaker B is latched green. Do not tempt fate."
  - [if not PowerStable(RelayHall) & if not Carries(Operator, SpareFuse)] `Maren` (`puzzles.bespoke:479`): "Slot B is blown clean out. Grab the Spare Fuse upstairs on the Observation Deck."
  - *Effect (if not PowerStable(RelayHall) & if Carries(Operator, SpareFuse)) (`puzzles.bespoke:481`):* `forget Carries(Operator, SpareFuse)`
  - *Effect (if not PowerStable(RelayHall) & if Carries(Operator, SpareFuse)) (`puzzles.bespoke:482`):* `remember PowerStable(RelayHall)`
  - [if not PowerStable(RelayHall) & if Carries(Operator, SpareFuse)] `Operator` (`puzzles.bespoke:483`): "You fit the Spare Fuse into slot B and snap Breaker Panel B shut."
  - [if not PowerStable(RelayHall) & if Carries(Operator, SpareFuse)] `Maren` (`puzzles.bespoke:484`): "Bus voltage is solid. Relay Hall and SPINE-47 have clean power."

### `on cue Uses(Operator, Logbook)` (`puzzles.bespoke:486`)
  - *Effect (`puzzles.bespoke:487`):* `remember KnowsOverride(Operator)`
  - `Operator` (`puzzles.bespoke:488`): "You flip open the Logbook: Toby underlined calibration code 4719 and circled '[I]'."

### `on cue Uses(Operator, SpineTerminal)` (`puzzles.bespoke:490`)
  - [if CalibrationCleared(Spine47)] `Spine47` (`puzzles.bespoke:492`): "CALIBRATION NOMINAL. PROCEED NORTH TO RADIO BOOTH."
  - [if not CalibrationCleared(Spine47) & if not PowerStable(RelayHall)] `Spine47` (`puzzles.bespoke:495`): "POWER BUS BROWNOUT DETECTED. RESTORE BREAKER PANEL B IN GENROOM."
  - *Effect (if not CalibrationCleared(Spine47) & if PowerStable(RelayHall) & if not KnowsOverride(Operator)) (`puzzles.bespoke:498`):* `remember KnowsOverride(Operator)`
  - *Effect (if not CalibrationCleared(Spine47) & if PowerStable(RelayHall) & if not KnowsOverride(Operator)) (`puzzles.bespoke:499`):* `remember OverrideCode(Spine47, 4719)`
  - [if not CalibrationCleared(Spine47) & if PowerStable(RelayHall) & if not KnowsOverride(Operator)] `Spine47` (`puzzles.bespoke:500`): "HANDSHAKE MISSING. DIAGNOSTIC ROW: OverrideCode(Spine47, 4719)."
  - [if not CalibrationCleared(Spine47) & if PowerStable(RelayHall) & if not KnowsOverride(Operator)] `Operator` (`puzzles.bespoke:501`): "SPINE-47 practically spilled its own password into row storage. Use terminal again or type override."
  - *Effect (if not CalibrationCleared(Spine47) & if PowerStable(RelayHall) & if KnowsOverride(Operator) & if not CalibrationCleared(Spine47)) (`puzzles.bespoke:504`):* `remember CalibrationCleared(Spine47)`
  - *Effect (if not CalibrationCleared(Spine47) & if PowerStable(RelayHall) & if KnowsOverride(Operator) & if not CalibrationCleared(Spine47)) (`puzzles.bespoke:505`):* `forget CalibrationLocked(Spine47)`
  - [if not CalibrationCleared(Spine47) & if PowerStable(RelayHall) & if KnowsOverride(Operator) & if not CalibrationCleared(Spine47)] `Spine47` (`puzzles.bespoke:506`): "CODE 4719 VERIFIED. CALIBRATION CLEARED. RADIO BOOTH RELAYS ONLINE."
  - [if not CalibrationCleared(Spine47) & if PowerStable(RelayHall) & if KnowsOverride(Operator) & if not CalibrationCleared(Spine47)] `Toby` (`puzzles.bespoke:507`): "Nice! Head north to the Radio Booth and tune the transceiver!"

### `on cue Overrides(Operator)` (`puzzles.bespoke:509`)
  - [if Here(RelayHall) & if not PowerStable(RelayHall)] `Spine47` (`puzzles.bespoke:512`): "CANNOT WRITE OVERRIDE UNDER BROWNOUT. RESTORE BUS POWER IN GENERATOR ROOM."
  - [if Here(RelayHall) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)] `Spine47` (`puzzles.bespoke:515`): "CALIBRATION ALREADY CLEARED."
  - [if Here(RelayHall) & if PowerStable(RelayHall) & if not CalibrationCleared(Spine47) & if not KnowsOverride(Operator)] `Spine47` (`puzzles.bespoke:518`): "NO OVERRIDE CODE KNOWN BY OPERATOR. CHECK LOGBOOK OR TALK TO SPINE-47."
  - *Effect (if Here(RelayHall) & if PowerStable(RelayHall) & if not CalibrationCleared(Spine47) & if KnowsOverride(Operator)) (`puzzles.bespoke:520`):* `remember CalibrationCleared(Spine47)`
  - *Effect (if Here(RelayHall) & if PowerStable(RelayHall) & if not CalibrationCleared(Spine47) & if KnowsOverride(Operator)) (`puzzles.bespoke:521`):* `forget CalibrationLocked(Spine47)`
  - [if Here(RelayHall) & if PowerStable(RelayHall) & if not CalibrationCleared(Spine47) & if KnowsOverride(Operator)] `Spine47` (`puzzles.bespoke:522`): "OVERRIDE 4719 COMMITTED. ACT I TRANSMISSION PERMISSION GRANTED."
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:524`): "SPINE-47's terminal is back in Relay Hall."

### `on cue Uses(Operator, Transceiver)` (`puzzles.bespoke:526`)
  - [if ActThreeComplete(Operator) & if BroadcastSent(Operator)] `Operator` (`puzzles.bespoke:529`): "Signal 47's final transmission has already gone out across the alpine ridge."
  - *Effect (if ActThreeComplete(Operator) & if not BroadcastSent(Operator)) (`puzzles.bespoke:531`):* `talk BroadcastTalk`
  - *Effect (if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)) (`puzzles.bespoke:536`):* `remember DispatchBroken(Spine47)`
  - *Effect (if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)) (`puzzles.bespoke:537`):* `remember ActThreeComplete(Operator)`
  - [if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)] `Spine47` (`puzzles.bespoke:538`): "DISPATCH INTERLOCK BROKEN BY PROTOCOLS 4719 + TAPE 46 + AMP KEY."
  - [if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)] `Operator` (`puzzles.bespoke:539`): "Three clean voices fill the booth, each demanding the single remaining battery charge."
  - [if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)] `Spine47` (`puzzles.bespoke:540`): "ACT III COMPLETE. TYPE talk dispatch OR PREPARE FOR ACT IV BRANCH SELECTION."
  - [if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if not TapeDecoded(Spine47)] `Operator` (`puzzles.bespoke:542`): "Central Dispatch's purge order blocks the carrier. Brief Toby in Relay Hall for Tape 46 first."
  - [if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if not Carries(Operator, AmpKey)] `Operator` (`puzzles.bespoke:544`): "High-power boost stays dead without Maren's Amplifier Key from Generator Room."
  - [if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:547`): "Three weak carriers pulse on 47.4 MHz. Stabilize Battery Bay power (Act II) first."
  - [if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if not ActOneComplete(Operator) & if not PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:550`): "The transceiver needles stay dead without clean Generator power."
  - [if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if not CalibrationCleared(Spine47)] `Operator` (`puzzles.bespoke:553`): "SPINE-47's mast interlock clicks shut. Clear calibration in Relay Hall first."
  - *Effect (if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)) (`puzzles.bespoke:555`):* `remember ActOneComplete(Operator)`
  - *Effect (if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)) (`puzzles.bespoke:556`):* `forget WaypointBlocked(GenEastDoor)`
  - *Effect (if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)) (`puzzles.bespoke:557`):* `remember Carries(Operator, BrineCan)`
  - [if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)] `Operator` (`puzzles.bespoke:558`): "You sweep the dial to Signal 47. Three calls crackle out of the whiteout at once:"
  - [if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)] `Operator` (`puzzles.bespoke:559`): "Medevac Chopper 9 blind over the ridge, Oakhaven Valley's siren loop, and Station 46's black box!"
  - [if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)] `Toby` (`puzzles.bespoke:560`): "Battery bank temperature just spiked below! Head east from GenRoom into Battery Bay."

### `on cue Tunes(Operator, Transceiver)` (`puzzles.bespoke:562`)
  - [if Here(RadioBooth) & if ActOneComplete(Operator)] `Operator` (`puzzles.bespoke:565`): "Signal 47 is already locked across all three storm bands."
  - [if Here(RadioBooth) & if not ActOneComplete(Operator) & if not PowerStable(RelayHall)] `Operator` (`puzzles.bespoke:568`): "No plate voltage on the transceiver. Restore Breaker Panel B in the Generator Room."
  - [if Here(RadioBooth) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if not CalibrationCleared(Spine47)] `Operator` (`puzzles.bespoke:571`): "Mast interlock holds. Clear SPINE-47's calibration in Relay Hall first."
  - *Effect (if Here(RadioBooth) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)) (`puzzles.bespoke:573`):* `remember ActOneComplete(Operator)`
  - *Effect (if Here(RadioBooth) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)) (`puzzles.bespoke:574`):* `forget WaypointBlocked(GenEastDoor)`
  - *Effect (if Here(RadioBooth) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)) (`puzzles.bespoke:575`):* `remember Carries(Operator, BrineCan)`
  - [if Here(RadioBooth) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)] `Operator` (`puzzles.bespoke:576`): "You lock the dial on 47.4 MHz. Medevac 9, Oakhaven Siren, and Station 46 break through at once!"
  - [if Here(RadioBooth) & if not ActOneComplete(Operator) & if PowerStable(RelayHall) & if CalibrationCleared(Spine47)] `Toby` (`puzzles.bespoke:577`): "Power load just surged in the battery bay! Head east from GenRoom into Battery Bay."
  - [if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:579`): "The shortwave Transceiver is upstairs in the Radio Booth."

### `on cue Tunes(Operator, target)` (`puzzles.bespoke:581`)
  - `Operator` (`puzzles.bespoke:582`): "Only the main Transceiver tunes shortwave bands."

### `on cue Fills(Operator, target)` (`puzzles.bespoke:585`)
  - [if not Here(BatteryBay)] `Operator` (`puzzles.bespoke:587`): "The cryogenic Coolant Valve is in the Battery Bay east of Generator Room."
  - [if Here(BatteryBay) & if CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:590`): "Your Coolant Canister is already frosted solid (35-tick window active)."
  - *Effect (if Here(BatteryBay) & if not CoolantChilled(BrineCan)) (`puzzles.bespoke:592`):* `remember Carries(Operator, BrineCan)`
  - *Effect (if Here(BatteryBay) & if not CoolantChilled(BrineCan)) (`puzzles.bespoke:593`):* `remember CoolantChilled(BrineCan) for 35 ticks`
  - [if Here(BatteryBay) & if not CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:594`): "You crank the valve; frost coats the Coolant Canister for 35 ticks before it warms."

### `on cue Uses(Operator, CoolantValve)` (`puzzles.bespoke:596`)
  - [if CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:598`): "Canister already chilled; pour it onto the Battery Racks!"
  - *Effect (if not CoolantChilled(BrineCan)) (`puzzles.bespoke:600`):* `remember Carries(Operator, BrineCan)`
  - *Effect (if not CoolantChilled(BrineCan)) (`puzzles.bespoke:601`):* `remember CoolantChilled(BrineCan) for 35 ticks`
  - [if not CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:602`): "Chilled brine hissed into your canister. You have 35 ticks before ambient heat warms it."

### `on cue Cools(Operator, target)` (`puzzles.bespoke:604`)
  - [if not Here(BatteryBay)] `Operator` (`puzzles.bespoke:606`): "Head to the Battery Bay to douse the thermal racks."
  - [if Here(BatteryBay) & if ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:609`): "The Battery Racks are already cooled and safe."
  - [if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if not CoolantChilled(BrineCan)] `Spine47` (`puzzles.bespoke:612`): "ERROR: COOLANT TOO WARM. REFILL CANISTER AT COOLANT VALVE."
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:614`):* `forget CoolantChilled(BrineCan)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:615`):* `remember CellLiquid(ThermalRack, 2)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:616`):* `remember CellLiquid(ThermalRack, 3)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:617`):* `remember CellLiquid(ThermalRack, 4)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:618`):* `remember ThermalCooled(BatteryBay)`
  - [if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:619`): "Cryogenic brine floods all three Battery Racks, quenching the thermal arc in thick steam."
  - [if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)] `Spine47` (`puzzles.bespoke:620`): "THERMAL GRID NOMINAL. SHUNT LEVER CLEARED FOR ENGAGEMENT."

### `on cue Uses(Operator, ThermalBus)` (`puzzles.bespoke:622`)
  - [if ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:624`): "Battery Racks hold steady cool temperatures across cells 2, 3, and 4."
  - [if not ThermalCooled(BatteryBay) & if not CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:627`): "Hot metal crackles under your glove. Fill the canister at the Coolant Valve first."
  - *Effect (if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:629`):* `forget CoolantChilled(BrineCan)`
  - *Effect (if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:630`):* `remember CellLiquid(ThermalRack, 2)`
  - *Effect (if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:631`):* `remember CellLiquid(ThermalRack, 3)`
  - *Effect (if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:632`):* `remember CellLiquid(ThermalRack, 4)`
  - *Effect (if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:633`):* `remember ThermalCooled(BatteryBay)`
  - [if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:634`): "You spray chilled brine across Racks A, B, and C. Warning LEDs drop cleanly to green."
  - [if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)] `Spine47` (`puzzles.bespoke:635`): "THERMAL GRID COOLED. PULL SHUNT LEVER TO COMPLETE ACT II."

### `on cue UsesOn(Operator, BrineCan, ThermalBus)` (`puzzles.bespoke:637`)
  - [if not Here(BatteryBay)] `Operator` (`puzzles.bespoke:639`): "Bring the Coolant Canister into the Battery Bay."
  - [if Here(BatteryBay) & if ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:642`): "The Battery Racks are already cooled."
  - [if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if not CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:645`): "The canister warmed up. Chill it again at the Coolant Valve."
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:647`):* `forget CoolantChilled(BrineCan)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:648`):* `remember CellLiquid(ThermalRack, 2)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:649`):* `remember CellLiquid(ThermalRack, 3)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:650`):* `remember CellLiquid(ThermalRack, 4)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)) (`puzzles.bespoke:651`):* `remember ThermalCooled(BatteryBay)`
  - [if Here(BatteryBay) & if not ThermalCooled(BatteryBay) & if CoolantChilled(BrineCan)] `Operator` (`puzzles.bespoke:652`): "You douse the Battery Racks cleanly with chilled coolant."

### `on cue Combines(Operator, BrineCan, ThermalBus)` (`puzzles.bespoke:654`)
  - *Effect (if CoolantChilled(BrineCan) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:657`):* `forget CoolantChilled(BrineCan)`
  - *Effect (if CoolantChilled(BrineCan) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:658`):* `remember CellLiquid(ThermalRack, 2)`
  - *Effect (if CoolantChilled(BrineCan) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:659`):* `remember CellLiquid(ThermalRack, 3)`
  - *Effect (if CoolantChilled(BrineCan) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:660`):* `remember CellLiquid(ThermalRack, 4)`
  - *Effect (if CoolantChilled(BrineCan) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:661`):* `remember ThermalCooled(BatteryBay)`
  - [if CoolantChilled(BrineCan) & if not ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:662`): "Chilled coolant splashes across all three battery racks, quenching the surge."

### `on cue Resets(Operator, target)` (`puzzles.bespoke:664`)
  - [if not Here(BatteryBay)] `Operator` (`puzzles.bespoke:666`): "The thermal Reset Relay is inside the Battery Bay."
  - [if Here(BatteryBay) & if ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:669`): "Thermal racks are already stabilized; no reset needed."
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:671`):* `forget CellLiquid(ThermalRack, 2)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:672`):* `forget CellLiquid(ThermalRack, 3)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:673`):* `forget CellLiquid(ThermalRack, 4)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:674`):* `remember CellFlammable(ThermalRack, 2)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:675`):* `remember CellFlammable(ThermalRack, 3)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:676`):* `remember CellFlammable(ThermalRack, 4)`
  - *Effect (if Here(BatteryBay) & if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:677`):* `remember CellBurning(ThermalRack, 2) for 12 ticks`
  - [if Here(BatteryBay) & if not ThermalCooled(BatteryBay)] `Spine47` (`puzzles.bespoke:678`): "THERMAL GRID RESET COMPLETE. RE-IGNITING DIAGNOSTIC LOAD ON CELL 2."

### `on cue Uses(Operator, ResetSwitch)` (`puzzles.bespoke:680`)
  - [if ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:682`): "No reset needed while Battery Racks are cooled."
  - *Effect (if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:684`):* `forget CellLiquid(ThermalRack, 2)`
  - *Effect (if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:685`):* `forget CellLiquid(ThermalRack, 3)`
  - *Effect (if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:686`):* `forget CellLiquid(ThermalRack, 4)`
  - *Effect (if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:687`):* `remember CellFlammable(ThermalRack, 2)`
  - *Effect (if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:688`):* `remember CellFlammable(ThermalRack, 3)`
  - *Effect (if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:689`):* `remember CellFlammable(ThermalRack, 4)`
  - *Effect (if not ThermalCooled(BatteryBay)) (`puzzles.bespoke:690`):* `remember CellBurning(ThermalRack, 2) for 12 ticks`
  - [if not ThermalCooled(BatteryBay)] `Spine47` (`puzzles.bespoke:691`): "THERMAL RELAY RESET. CELL RACKS RE-ARMED FOR COOLING."

### `on cue Shunts(Operator, target)` (`puzzles.bespoke:693`)
  - [if not Here(BatteryBay)] `Operator` (`puzzles.bespoke:695`): "The high-current Shunt Lever stands at the east end of Battery Bay."
  - [if Here(BatteryBay) & if ActTwoComplete(Operator)] `Operator` (`puzzles.bespoke:698`): "The Shunt Lever is already latched; backup transmission reserve is ready for Act III."
  - [if Here(BatteryBay) & if not ActTwoComplete(Operator) & if not ThermalCooled(BatteryBay)] `Spine47` (`puzzles.bespoke:701`): "INTERLOCK REFUSED: COOL BATTERY RACKS BEFORE ENGAGING SHUNT."
  - *Effect (if Here(BatteryBay) & if not ActTwoComplete(Operator) & if ThermalCooled(BatteryBay)) (`puzzles.bespoke:703`):* `remember ActTwoComplete(Operator)`
  - [if Here(BatteryBay) & if not ActTwoComplete(Operator) & if ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:704`): "You throw the heavy copper Shunt Lever. Backup capacitor banks hum to full reserve charge."
  - [if Here(BatteryBay) & if not ActTwoComplete(Operator) & if ThermalCooled(BatteryBay)] `Maren` (`puzzles.bespoke:705`): "Battery reserve holds! Now upstairs to deal with the three voices waiting on Signal 47. (Act II Complete)"

### `on cue Uses(Operator, ShuntLever)` (`puzzles.bespoke:707`)
  - [if ActTwoComplete(Operator)] `Operator` (`puzzles.bespoke:709`): "The Shunt Lever holds locked in transmission reserve mode."
  - [if not ActTwoComplete(Operator) & if not ThermalCooled(BatteryBay)] `Spine47` (`puzzles.bespoke:712`): "INTERLOCK REFUSED: THERMAL BUS OVERHEATING. COOL RACKS FIRST."
  - *Effect (if not ActTwoComplete(Operator) & if ThermalCooled(BatteryBay)) (`puzzles.bespoke:714`):* `remember ActTwoComplete(Operator)`
  - [if not ActTwoComplete(Operator) & if ThermalCooled(BatteryBay)] `Operator` (`puzzles.bespoke:715`): "You haul down the Shunt Lever. Green reserve LEDs sweep steady across the bay."
  - [if not ActTwoComplete(Operator) & if ThermalCooled(BatteryBay)] `Maren` (`puzzles.bespoke:716`): "Clean reserve! Head back up when ready for the three storm transmissions. (Act II Complete)"

### `when CellBurning(ThermalRack, 3)` (`puzzles.bespoke:725`)
  - `Spine47` (`puzzles.bespoke:726`): "WARNING: THERMAL CASCADE SPREADING TO RACK B (CELL 3)."

### `when CellBurning(ThermalRack, 4)` (`puzzles.bespoke:728`)
  - `Spine47` (`puzzles.bespoke:729`): "ALERT: RACK C (CELL 4) OVERHEATING. CHILL AND POUR COOLANT."

### `when BrineCan forgets CoolantChilled` (`puzzles.bespoke:731`)
  - `Spine47` (`puzzles.bespoke:732`): "NOTICE: CoolantChilled(BrineCan) EXPIRED. REFILL AT COOLANT VALVE IF NEEDED."

### `on cue AppealsTo(Operator, Maren)` (`puzzles.bespoke:735`)
  - [if not Here(GenRoom)] `Operator` (`puzzles.bespoke:737`): "Maren is stationed down in the Generator Room."
  - [if Here(GenRoom) & if AppealedMaren(Operator)] `Maren` (`puzzles.bespoke:740`): "You already gave your word on Oakhaven Valley. Brief me when ready."
  - *Effect (if Here(GenRoom) & if not AppealedMaren(Operator)) (`puzzles.bespoke:742`):* `remember AppealedMaren(Operator)`
  - [if Here(GenRoom) & if not AppealedMaren(Operator)] `Operator` (`puzzles.bespoke:743`): "Oakhaven Valley stays wired on priority. No siren line gets pulled tonight."
  - [if Here(GenRoom) & if not AppealedMaren(Operator)] `Maren` (`puzzles.bespoke:744`): "That changes the math between protocol and trust. Try briefing me again."

### `on cue AppealsTo(Operator, Toby)` (`puzzles.bespoke:746`)
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:748`): "Toby is by the SPINE-47 tape racks in Relay Hall."
  - [if Here(RelayHall) & if AppealedToby(Operator)] `Toby` (`puzzles.bespoke:751`): "I believe you on Station 46. Brief me for the reel."
  - *Effect (if Here(RelayHall) & if not AppealedToby(Operator)) (`puzzles.bespoke:753`):* `remember AppealedToby(Operator)`
  - *Effect (if Here(RelayHall) & if not AppealedToby(Operator)) (`puzzles.bespoke:754`):* `remember KnowsBlackBox(Operator)`
  - [if Here(RelayHall) & if not AppealedToby(Operator)] `Operator` (`puzzles.bespoke:755`): "Telemetry cannot erase lived truth. Station 46 stays in the archive, unpurged."
  - [if Here(RelayHall) & if not AppealedToby(Operator)] `Toby` (`puzzles.bespoke:756`): "Solidarity over coverup. Ask me for Tape 46 now."

### `on cue AppealsTo(Operator, target)` (`puzzles.bespoke:758`)
  - `Operator` (`puzzles.bespoke:759`): "Appeal to Maren in GenRoom or Toby in RelayHall."

### `on cue Briefs(Operator, Maren)` (`puzzles.bespoke:761`)
  - [if not Here(GenRoom)] `Operator` (`puzzles.bespoke:763`): "Maren holds station in the Generator Room."
  - [if Here(GenRoom) & if not ActTwoComplete(Operator)] `Maren` (`puzzles.bespoke:766`): "Stabilize the Battery Bay reserve first. Nobody touches the Amp Key during a surge."
  - [if Here(GenRoom) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey)] `Maren` (`puzzles.bespoke:769`): "You already hold the Amplifier Key. Break Dispatch upstairs."
  - *Effect (if Here(GenRoom) & if ActTwoComplete(Operator) & if not Carries(Operator, AmpKey)) (`puzzles.bespoke:771`):* `remember BandBriefing(Maren)`

### `on cue Briefs(Operator, Toby)` (`puzzles.bespoke:773`)
  - [if not Here(RelayHall)] `Operator` (`puzzles.bespoke:775`): "Toby waits beside the SPINE-47 tape racks in Relay Hall."
  - [if Here(RelayHall) & if not ActTwoComplete(Operator)] `Toby` (`puzzles.bespoke:778`): "Too noisy on the line until Battery Bay stabilizes."
  - [if Here(RelayHall) & if ActTwoComplete(Operator) & if TapeDecoded(Spine47)] `Toby` (`puzzles.bespoke:781`): "Tape 46 is already loaded and decoded on SPINE-47."
  - *Effect (if Here(RelayHall) & if ActTwoComplete(Operator) & if not TapeDecoded(Spine47)) (`puzzles.bespoke:783`):* `remember TapeBriefing(Toby)`

### `on cue Briefs(Operator, target)` (`puzzles.bespoke:785`)
  - `Operator` (`puzzles.bespoke:786`): "Brief Maren in GenRoom or Toby in RelayHall."

### `on cue MarenDecided(Maren, BlockAmp)` (`puzzles.bespoke:788`)
  - *Effect (`puzzles.bespoke:789`):* `forget BandBriefing(Maren)`
  - `Maren` (`puzzles.bespoke:790`): "Protocol holds! My Trust metric sits way below Duty. Appeal to me first."

### `on cue MarenDecided(Maren, StallAmp)` (`puzzles.bespoke:792`)
  - *Effect (`puzzles.bespoke:793`):* `forget BandBriefing(Maren)`
  - `Maren` (`puzzles.bespoke:794`): "Not yet. Duty still outweighs Trust (check [I]). Pledge Oakhaven sirens stay lit."

### `on cue MarenDecided(Maren, WeighAmp)` (`puzzles.bespoke:796`)
  - *Effect (`puzzles.bespoke:797`):* `forget BandBriefing(Maren)`
  - `Maren` (`puzzles.bespoke:798`): "We are balanced on a knife edge. Give me your word on the valley sirens."

### `on cue MarenDecided(Maren, HandAmpKey)` (`puzzles.bespoke:800`)
  - *Effect (`puzzles.bespoke:801`):* `forget BandBriefing(Maren)`
  - *Effect (`puzzles.bespoke:802`):* `remember Carries(Operator, AmpKey)`
  - `Maren` (`puzzles.bespoke:803`): "Trust carries the weight. Take the Amplifier Key, and watch Oakhaven."

### `on cue MarenDecided(Maren, FullBacking)` (`puzzles.bespoke:805`)
  - *Effect (`puzzles.bespoke:806`):* `forget BandBriefing(Maren)`
  - *Effect (`puzzles.bespoke:807`):* `remember Carries(Operator, AmpKey)`
  - `Maren` (`puzzles.bespoke:808`): "Solidarity earned. Take the Amplifier Key and take Dispatch apart."

### `on cue TobyDecided(Toby, HideTape)` (`puzzles.bespoke:810`)
  - *Effect (`puzzles.bespoke:811`):* `forget TapeBriefing(Toby)`
  - `Toby` (`puzzles.bespoke:812`): "Central purge orders stay shut out. Show solidarity before asking for Tape 46."

### `on cue TobyDecided(Toby, WarnTape)` (`puzzles.bespoke:814`)
  - *Effect (`puzzles.bespoke:815`):* `forget TapeBriefing(Toby)`
  - `Toby` (`puzzles.bespoke:816`): "Truth outweighs Trust right now. Appeal to me and promise never to purge 46."

### `on cue TobyDecided(Toby, WeighTape)` (`puzzles.bespoke:818`)
  - *Effect (`puzzles.bespoke:819`):* `forget TapeBriefing(Toby)`
  - `Toby` (`puzzles.bespoke:820`): "Convince me you will protect Station 46's black box."

### `on cue TobyDecided(Toby, ShareTape)` (`puzzles.bespoke:822`)
  - *Effect (`puzzles.bespoke:823`):* `forget TapeBriefing(Toby)`
  - *Effect (`puzzles.bespoke:824`):* `remember Carries(Operator, Tape46)`
  - *Effect (`puzzles.bespoke:825`):* `remember TapeDecoded(Spine47)`
  - `Toby` (`puzzles.bespoke:826`): "Trust tips the balance. Station 46 Tape loaded: Central cut their relay power deliberately."

### `on cue TobyDecided(Toby, FullArchive)` (`puzzles.bespoke:828`)
  - *Effect (`puzzles.bespoke:829`):* `forget TapeBriefing(Toby)`
  - *Effect (`puzzles.bespoke:830`):* `remember Carries(Operator, Tape46)`
  - *Effect (`puzzles.bespoke:831`):* `remember TapeDecoded(Spine47)`
  - `Toby` (`puzzles.bespoke:832`): "Full archive unlocked on SPINE-47! Take it upstairs to break Central Dispatch."

### `on cue Challenges(Operator)` (`puzzles.bespoke:834`)
  - [if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:836`): "Head up to the Radio Booth transceiver to confront Central Dispatch."
  - [if Here(RadioBooth) & if ActThreeComplete(Operator)] `Spine47` (`puzzles.bespoke:839`): "DISPATCH LOCKOUT ALREADY SHATTERED. AWAITING ACT IV BRANCH CHOICE."
  - [if Here(RadioBooth) & if not ActThreeComplete(Operator) & if not ActTwoComplete(Operator)] `Dispatch` (`puzzles.bespoke:842`): "Relay 47 offline under low reserve. Stabilize Battery Bay before challenging Dispatch."
  - [if Here(RadioBooth) & if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if not Carries(Operator, AmpKey)] `Dispatch` (`puzzles.bespoke:845`): "Carrier unauthorized. You lack Maren's Amplifier Key from Generator Room."
  - [if Here(RadioBooth) & if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if not TapeDecoded(Spine47)] `Dispatch` (`puzzles.bespoke:848`): "Station 46 data restricted. Obtain and decode Tape 46 from Toby in Relay Hall."
  - *Effect (if Here(RadioBooth) & if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)) (`puzzles.bespoke:850`):* `remember DispatchBroken(Spine47)`
  - *Effect (if Here(RadioBooth) & if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)) (`puzzles.bespoke:851`):* `remember ActThreeComplete(Operator)`
  - [if Here(RadioBooth) & if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)] `Dispatch` (`puzzles.bespoke:852`): "Station 47: suspend 47.4 MHz immediately under Compliance Clause 9!"
  - [if Here(RadioBooth) & if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)] `Operator` (`puzzles.bespoke:853`): "Telemetry cannot purge what is logged in relational facts. Override 4719, Amp Key, and Tape 46 engaged!"
  - [if Here(RadioBooth) & if not ActThreeComplete(Operator) & if ActTwoComplete(Operator) & if Carries(Operator, AmpKey) & if TapeDecoded(Spine47)] `Spine47` (`puzzles.bespoke:854`): "CENTRAL LOCKOUT SHATTERED. ACT III COMPLETE: THREE FINAL CARRIERS AWAIT IN ACT IV."

### `when WantTapeLoop(Operator)` (`puzzles.bespoke:857`)
  - *Effect (`puzzles.bespoke:858`):* `forget WantTapeLoop(Operator)`
  - *Effect (`puzzles.bespoke:859`):* `fire OpensLoop(Operator)`

### `when WantTestMedevac(Operator)` (`puzzles.bespoke:861`)
  - *Effect (`puzzles.bespoke:862`):* `forget WantTestMedevac(Operator)`
  - *Effect (`puzzles.bespoke:863`):* `fire TestsMedevac(Operator)`

### `when WantTestOakhaven(Operator)` (`puzzles.bespoke:865`)
  - *Effect (`puzzles.bespoke:866`):* `forget WantTestOakhaven(Operator)`
  - *Effect (`puzzles.bespoke:867`):* `fire TestsOakhaven(Operator)`

### `when WantTestStation46(Operator)` (`puzzles.bespoke:869`)
  - *Effect (`puzzles.bespoke:870`):* `forget WantTestStation46(Operator)`
  - *Effect (`puzzles.bespoke:871`):* `fire TestsStation46(Operator)`

### `when WantCloseLoop(Operator)` (`puzzles.bespoke:873`)
  - *Effect (`puzzles.bespoke:874`):* `forget WantCloseLoop(Operator)`
  - *Effect (`puzzles.bespoke:875`):* `fire ClosesLoop(Operator)`

### `when WantSendMedevac(Operator)` (`puzzles.bespoke:877`)
  - *Effect (`puzzles.bespoke:878`):* `forget WantSendMedevac(Operator)`
  - *Effect (`puzzles.bespoke:879`):* `fire SendsMedevac(Operator)`

### `when WantSendOakhaven(Operator)` (`puzzles.bespoke:881`)
  - *Effect (`puzzles.bespoke:882`):* `forget WantSendOakhaven(Operator)`
  - *Effect (`puzzles.bespoke:883`):* `fire SendsOakhaven(Operator)`

### `when WantSendStation46(Operator)` (`puzzles.bespoke:885`)
  - *Effect (`puzzles.bespoke:886`):* `forget WantSendStation46(Operator)`
  - *Effect (`puzzles.bespoke:887`):* `fire SendsStation46(Operator)`

### `when WantSendSplit(Operator)` (`puzzles.bespoke:889`)
  - *Effect (`puzzles.bespoke:890`):* `forget WantSendSplit(Operator)`
  - *Effect (`puzzles.bespoke:891`):* `fire SendsSplit(Operator)`

### `on cue BranchResolves(TapeLoop)` (`puzzles.bespoke:893`)
  - *Effect (`puzzles.bespoke:894`):* `forget TapeLoopActive(Operator)`
  - *Effect (`puzzles.bespoke:895`):* `remember LoopCollapsed(Operator)`
  - `Spine47` (`puzzles.bespoke:896`): "BRANCH TapeLoop COLLAPSED CLEANLY BACK TO MAIN TIMELINE."
  - `Operator` (`puzzles.bespoke:897`): "SPINE-47 splices the magnetic loop back into present fact storage without draining a volt."
  - [if TestedMedevac(Operator) & if TestedOakhaven(Operator) & if TestedStation46(Operator)] `Spine47` (`puzzles.bespoke:901`): "THREE-BAND PHASE HARMONICS LOCKED IN REAL WORLD. HARMONIC SPLIT READY."

### `on cue BranchExpires(TapeLoop)` (`puzzles.bespoke:903`)
  - *Effect (`puzzles.bespoke:904`):* `forget TapeLoopActive(Operator)`
  - `Spine47` (`puzzles.bespoke:905`): "NOTICE: BRANCH TapeLoop TORE AT 120 TICKS. PRESS [R] TO REWIND OR TYPE loop tape."

### `on cue OpensLoop(Operator)` (`puzzles.bespoke:907`)
  - [if BroadcastSent(Operator)] `Operator` (`puzzles.bespoke:909`): "The final broadcast is already away; the battery reserve is spent."
  - [if not BroadcastSent(Operator) & if not ActThreeComplete(Operator)] `Operator` (`puzzles.bespoke:912`): "Clear Central Dispatch's Act III lockout before threading SPINE-47's tape loop."
  - [if not BroadcastSent(Operator) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator)] `Spine47` (`puzzles.bespoke:915`): "LOOP TELEMETRY ALREADY COMMITTED TO MAIN STORAGE. CHOOSE YOUR FINAL BROADCAST."
  - [if not BroadcastSent(Operator) & if ActThreeComplete(Operator) & if not LoopCollapsed(Operator) & if TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:918`): "TapeLoop ALREADY ACTIVE (120-TICK BUDGET). RUN test COMMANDS, THEN close loop."
  - *Effect (if not BroadcastSent(Operator) & if ActThreeComplete(Operator) & if not LoopCollapsed(Operator) & if not TapeLoopActive(Operator)) (`puzzles.bespoke:920`):* `remember TapeLoopActive(Operator)`
  - *Effect (if not BroadcastSent(Operator) & if ActThreeComplete(Operator) & if not LoopCollapsed(Operator) & if not TapeLoopActive(Operator)) (`puzzles.bespoke:921`):* `open branch TapeLoop`
  - [if not BroadcastSent(Operator) & if ActThreeComplete(Operator) & if not LoopCollapsed(Operator) & if not TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:922`): "BRANCH WORLD TapeLoop OPENED (120 TICKS). REAL BATTERY STANDS BY."
  - [if not BroadcastSent(Operator) & if ActThreeComplete(Operator) & if not LoopCollapsed(Operator) & if not TapeLoopActive(Operator)] `Toby` (`puzzles.bespoke:923`): "Test all three carriers inside the tape loop (test medevac, oakhaven, station46), then close loop."

### `on cue TestsMedevac(Operator)` (`puzzles.bespoke:925`)
  - [if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:927`): "Monitor the branch channels at the Radio Booth transceiver."
  - [if Here(RadioBooth) & if not TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:930`): "RUN loop tape FIRST SO TESTING DOES NOT DRAIN REAL BATTERY RESERVE."
  - *Effect (if Here(RadioBooth) & if TapeLoopActive(Operator)) (`puzzles.bespoke:932`):* `remember TestedMedevac(Operator)`
  - [if Here(RadioBooth) & if TapeLoopActive(Operator)] `Operator` (`puzzles.bespoke:933`): "BRANCH TEST 1: Medevac Chopper 9 drops through clouds on 47.4 MHz and clears the ridge."
  - [if Here(RadioBooth) & if TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:934`): "SIMULATED SIDE EFFECT: OAKHAVEN SIREN RELAY SILENT (-14 MIN WARNING); TAPE 46 UNSENT."

### `on cue TestsOakhaven(Operator)` (`puzzles.bespoke:936`)
  - [if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:938`): "Monitor the branch channels at the Radio Booth transceiver."
  - [if Here(RadioBooth) & if not TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:941`): "RUN loop tape FIRST SO TESTING DOES NOT DRAIN REAL BATTERY RESERVE."
  - *Effect (if Here(RadioBooth) & if TapeLoopActive(Operator)) (`puzzles.bespoke:943`):* `remember TestedOakhaven(Operator)`
  - [if Here(RadioBooth) & if TapeLoopActive(Operator)] `Operator` (`puzzles.bespoke:944`): "BRANCH TEST 2: Oakhaven Valley's alpine sirens wail clear; forty-two families hike above the slide chute."
  - [if Here(RadioBooth) & if TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:945`): "SIMULATED SIDE EFFECT: MEDEVAC 9 LOSES BEACON FIX; TAPE 46 STAYS LOCAL."

### `on cue TestsStation46(Operator)` (`puzzles.bespoke:947`)
  - [if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:949`): "Monitor the branch channels at the Radio Booth transceiver."
  - [if Here(RadioBooth) & if not TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:952`): "RUN loop tape FIRST SO TESTING DOES NOT DRAIN REAL BATTERY RESERVE."
  - *Effect (if Here(RadioBooth) & if TapeLoopActive(Operator)) (`puzzles.bespoke:954`):* `remember TestedStation46(Operator)`
  - [if Here(RadioBooth) & if TapeLoopActive(Operator)] `Operator` (`puzzles.bespoke:955`): "BRANCH TEST 3: Station 46's black-box burst hits international rescue desks, naming who pulled their breakers."
  - [if Here(RadioBooth) & if TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:956`): "SIMULATED SIDE EFFECT: VALLEY SIREN AND MEDEVAC BEACON FADE ON LOCAL BATTERY."

### `on cue ClosesLoop(Operator)` (`puzzles.bespoke:958`)
  - [if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:960`): "Bring the loop calibration back to the Radio Booth transceiver."
  - [if Here(RadioBooth) & if not TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:963`): "NO ACTIVE TAPE LOOP BRANCH TO COLLAPSE."
  - *Effect (if Here(RadioBooth) & if TapeLoopActive(Operator)) (`puzzles.bespoke:965`):* `place Transceiver at RadioBooth BoothDesk`
  - *Effect (if Here(RadioBooth) & if TapeLoopActive(Operator)) (`puzzles.bespoke:966`):* `remember ConvergenceReady(Operator, 1)`
  - [if Here(RadioBooth) & if TapeLoopActive(Operator)] `Spine47` (`puzzles.bespoke:967`): "KEYSTONE Transceiver CONVERGING ON BoothDesk. COLLAPSING TapeLoop..."

### `on cue SendsMedevac(Operator)` (`puzzles.bespoke:969`)
  - [if BroadcastSent(Operator)] `Operator` (`puzzles.bespoke:971`): "Signal 47 already carried your final word out over the mountains."
  - [if not BroadcastSent(Operator) & if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:974`): "Head to the Radio Booth transceiver to key the final transmission."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if not ActThreeComplete(Operator)] `Dispatch` (`puzzles.bespoke:977`): "Radio lockout holds. Complete Act III before transmitting."
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)) (`puzzles.bespoke:979`):* `remember BroadcastSent(Operator)`
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)) (`puzzles.bespoke:980`):* `remember EndingMedevac(Operator)`
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)) (`puzzles.bespoke:981`):* `play score FinalBroadcast`
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Operator` (`puzzles.bespoke:982`): "You throw every remaining coulomb onto the Medevac carrier. Clean Morse guides Chopper 9 clear above the ridge."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Maren` (`puzzles.bespoke:983`): "Chopper's down safe on the pad, sirens held barely long enough on backup trickle. Fair trade tonight."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Toby` (`puzzles.bespoke:984`): "I am hiding Tape 46 in my boot lining for dawn. Someone else can read it tomorrow."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Spine47` (`puzzles.bespoke:985`): "ENDING 1/4 RECORDED: EndingMedevac(Operator). COMPLIANCE FILE SEALED UNDER PROTEST."

### `on cue SendsOakhaven(Operator)` (`puzzles.bespoke:987`)
  - [if BroadcastSent(Operator)] `Operator` (`puzzles.bespoke:989`): "Signal 47 already carried your final word out over the mountains."
  - [if not BroadcastSent(Operator) & if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:992`): "Head to the Radio Booth transceiver to key the final transmission."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if not ActThreeComplete(Operator)] `Dispatch` (`puzzles.bespoke:995`): "Radio lockout holds. Complete Act III before transmitting."
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)) (`puzzles.bespoke:997`):* `remember BroadcastSent(Operator)`
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)) (`puzzles.bespoke:998`):* `remember EndingOakhaven(Operator)`
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)) (`puzzles.bespoke:999`):* `play score FinalBroadcast`
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Operator` (`puzzles.bespoke:1000`): "You latch Oakhaven Valley's avalanche carrier full hot. Across three kilometers of gorge, red strobe towers answer back."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Maren` (`puzzles.bespoke:1001`): "Town marshal just flagged green from the high school gym. Nobody sleeps beneath the east wall tonight."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Spine47` (`puzzles.bespoke:1002`): "ENDING 2/4 RECORDED: EndingOakhaven(Operator). BATTERY CHARGE: 0%. SOLIDARITY: +INF."

### `on cue SendsStation46(Operator)` (`puzzles.bespoke:1004`)
  - [if BroadcastSent(Operator)] `Operator` (`puzzles.bespoke:1006`): "Signal 47 already carried your final word out over the mountains."
  - [if not BroadcastSent(Operator) & if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:1009`): "Head to the Radio Booth transceiver to key the final transmission."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if not ActThreeComplete(Operator)] `Dispatch` (`puzzles.bespoke:1012`): "Radio lockout holds. Complete Act III before transmitting."
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)) (`puzzles.bespoke:1014`):* `remember BroadcastSent(Operator)`
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)) (`puzzles.bespoke:1015`):* `remember EndingStation46(Operator)`
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)) (`puzzles.bespoke:1016`):* `play score FinalBroadcast`
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Operator` (`puzzles.bespoke:1017`): "You thread Station 46's black box straight into the storm skywave. Every shortwave repeater east of the pass picks up the tape."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Toby` (`puzzles.bespoke:1018`): "They could not delete relational truth from every logbook at once. Forty-six finally answered roll call."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Maren` (`puzzles.bespoke:1019`): "Hold tight now, Operator. Dawn rescue won't care much for Dispatch paperwork after what just aired."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator)] `Spine47` (`puzzles.bespoke:1020`): "ENDING 3/4 RECORDED: EndingStation46(Operator). AUDIT EXCEPTION: MORALLY IRREFUTABLE."

### `on cue SendsSplit(Operator)` (`puzzles.bespoke:1022`)
  - [if BroadcastSent(Operator)] `Operator` (`puzzles.bespoke:1024`): "Signal 47 already carried your final word out over the mountains."
  - [if not BroadcastSent(Operator) & if not Here(RadioBooth)] `Operator` (`puzzles.bespoke:1027`): "Head to the Radio Booth transceiver to key the final transmission."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if not ActThreeComplete(Operator)] `Dispatch` (`puzzles.bespoke:1030`): "Radio lockout holds. Complete Act III before transmitting."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if not LoopCollapsed(Operator)] `Spine47` (`puzzles.bespoke:1033`): "HARMONIC SPLIT REFUSED: OPEN AND COLLAPSE TapeLoop SO THREE-BAND PHASE MATCHES."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if not TestedMedevac(Operator)] `Spine47` (`puzzles.bespoke:1036`): "MISSING Medevac PHASE TELEMETRY. REWIND [R] AND TEST ALL THREE IN TapeLoop."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if TestedMedevac(Operator) & if not TestedOakhaven(Operator)] `Spine47` (`puzzles.bespoke:1039`): "MISSING Oakhaven PHASE TELEMETRY. REWIND [R] AND TEST ALL THREE IN TapeLoop."
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if TestedMedevac(Operator) & if TestedOakhaven(Operator) & if not TestedStation46(Operator)] `Spine47` (`puzzles.bespoke:1042`): "MISSING Station 46 PHASE TELEMETRY. REWIND [R] AND TEST ALL THREE IN TapeLoop."
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if TestedMedevac(Operator) & if TestedOakhaven(Operator) & if TestedStation46(Operator)) (`puzzles.bespoke:1044`):* `remember BroadcastSent(Operator)`
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if TestedMedevac(Operator) & if TestedOakhaven(Operator) & if TestedStation46(Operator)) (`puzzles.bespoke:1045`):* `remember EndingSplit(Operator)`
  - *Effect (if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if TestedMedevac(Operator) & if TestedOakhaven(Operator) & if TestedStation46(Operator)) (`puzzles.bespoke:1046`):* `play score FinalBroadcast`
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if TestedMedevac(Operator) & if TestedOakhaven(Operator) & if TestedStation46(Operator)] `Operator` (`puzzles.bespoke:1047`): "Using cross-branch phase data from the collapsed tape loop, you pulse Station 47 across the ridge harmonics!"
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if TestedMedevac(Operator) & if TestedOakhaven(Operator) & if TestedStation46(Operator)] `Maren` (`puzzles.bespoke:1048`): "Valley sirens locked! Chopper 9 has the landing beacon!"
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if TestedMedevac(Operator) & if TestedOakhaven(Operator) & if TestedStation46(Operator)] `Toby` (`puzzles.bespoke:1049`): "And the 46 black-box burst hopped cleanly between every sideband pulse!"
  - [if not BroadcastSent(Operator) & if Here(RadioBooth) & if ActThreeComplete(Operator) & if LoopCollapsed(Operator) & if TestedMedevac(Operator) & if TestedOakhaven(Operator) & if TestedStation46(Operator)] `Spine47` (`puzzles.bespoke:1050`): "ENDING 4/4 UNLOCKED: EndingSplit(Operator). NOTE FROM MAINFRAME: NICE EXPLOIT, ENGINE-AS-SPINE."

### `when BroadcastSent(Operator)` (`puzzles.bespoke:1404`)
Holds the player's input, waits eight ticks for `FinalBroadcast` to start, then ends the game on the ending card (D-391):
  - [if EndingMedevac(Operator)] `game over`: "Chopper 9 is down safe. Oakhaven's sirens held just long enough, and Tape 46 leaves the mountain at dawn in Toby's boot."
  - [if EndingOakhaven(Operator)] `game over`: "Every bed under Oakhaven's east wall is empty tonight. Chopper 9 flies on without its beacon, and Tape 46 stays on the reel."
  - [if EndingStation46(Operator)] `game over`: "Station 46 has answered roll call, and the whole pass heard it. The valley siren and the Medevac beacon fade with the battery."
  - [if EndingSplit(Operator)] `game over`: "One battery, three carriers, and every voice on the mountain got through. Signal 47 signs off."

---

## 5. Phase 71 Expansion (`1.8` & `1.9` Features)

### `SpineTalk` Additions & Mid-Dialogue Staging (`dialogue.bespoke`)
- `dialogue.bespoke:6`: `MarenTalk` `"What blew the relay bus?"` triggers `shake screen`, `act LooksAt(Maren, BreakerPanel)`, `wait 1 ticks`.
- `dialogue.bespoke:61`: `DispatchTalk` `"Verify crew backing before override."` triggers `shake screen`, `animate StormScope`, `wait 1 ticks`.
- `dialogue.bespoke:74`: `SpineTalk` `"Run calibration override 4719."` triggers `animate SpineTerminal`, `shake screen`, `wait 1 ticks`.
- `dialogue.bespoke:79`: `choice "Open SPINE-47 telemetry screen."` -> `fire EntersScreen(Operator)`.
- `dialogue.bespoke:81`: `choice "Switch to relay bench verbs."` (`if not Verbs(RelayVerbs)`) -> `remember Verbs(RelayVerbs)`.
- `dialogue.bespoke:84`: `choice "Restore standard 5-verb HUD."` (`if Verbs(RelayVerbs)`) -> `forget Verbs(RelayVerbs)`.

### Modal Telemetry Screen, `RelayVerbs`, Dynamic Party & Crew Choreography (`puzzles.bespoke:1095-1431`)
- `when PowerStable(RelayHall):` forgets `Shaded(Brownout)`, remembers `InParty(Maren)` & `Usable(Maren)`, and starts `MarenBusCheck`.
- `when CalibrationCleared(Spine47):` remembers `InParty(Toby)` & `Usable(Toby)`, and starts `TobyReelCheck`.
- `Switches(Operator|Maren|Toby)` cues announce the active station crew member.
- `SpineScreen` modal widget handlers (`BusGauge`, `OverrideLatch`, `ArchiveSlot`, `ScreenExit`) answer direct `Uses` clicks while `HudHidden(SpineScreen)` is active.
- `RelayVerbs` bench handlers (`Probes`, `Splices`, `Calibrates`, `NormalVerbs`) and typed shortcuts (`console`, `exit console`, `relay verbs`, `stock verbs`).
- Companion-as-tool `Uses(who, Maren, target)` and `Uses(who, Toby, target)` handlers plus companion navigation & dialogue support (`Uses(Maren|Toby, ...)`, `TalksTo(Maren|Toby, ...)`).
- Atmosphere triggers (`Palette(ThermalAlert)` on `BaySurgeStarted`, cleared on `ThermalCooled`; `Palette(AuroraPeak)` on `BroadcastSent`) and world-clock beat thump (`on cue MusicAt(ThermalSurge, Spike)`).
