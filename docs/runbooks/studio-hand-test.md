# Studio Hand-Test Pass

A focused hand test of BeSpoke Studio (`site/studio.html`, Phase 47, P67-05) covering OS-native browser interactions that headless Chrome (`tools/studio_smoke.js`) cannot drive directly.

Automated smoke coverage in `tools/studio_smoke.js` already verifies window management, tiling at 1280/1920/<900 px, non-FSA `<input type="file">` loading plus blob-download saving and HTML export (`P67-05`), narrow-viewport (`390x844`) Paint/Room touch gestures and undo (`P67-05`), Paint brushes/shapes/modes/palette/cycling/stencils/layers/toolbars, Rooms/Grids, Cast/Dilemmas/Dialogue, the Music Tracker, script editing, and example loading.

This manual pass checks only:
- OS-native File System Access (`showDirectoryPicker` / `showOpenFilePicker`) permission prompts on a real disk folder.
- Real-disk writes verified with `git diff` (including external-edit conflict detection and `Autosave to disk` permission prompts).
- Subjective desktop and physical phone/tablet feel.

Time: about fifteen to twenty minutes.

## 0. Before you start

- **Reload the page.** Press Ctrl+Shift+R (Cmd+Shift+R on a Mac) after pulling or rebuilding. Check `python3 tools/build_studio.py --check`.
- **Browser.** A Chromium-based browser (Chrome, Chromium, or Edge) for real-disk File System Access prompts, plus a physical phone or tablet if checking real-device touch feel.
- **Work on a scratch copy under git.** Copy a project and commit it so `git diff` shows exact disk writes:

```bash
mkdir -p ~/studio-trial
cp -r scenarios/sunken_vault ~/studio-trial/vault
cd ~/studio-trial && git init -q && git add -A && git commit -qm base
```

- **Open the Studio.** Serve `site/` locally:

```bash
python3 -m http.server 8765 -d site
```

## 1. Automated baseline

Run these first, so that a hand-test failure cannot be a build that was already broken:

```bash
zig build studio
python3 tools/build_studio.py --check
CHROME=/usr/bin/google-chrome-stable node tools/studio_smoke.js
```

- [ ] `build_studio.py --check` says `site/studio.html is current`.
- [ ] The smoke check prints `ok` for every step and no `FAIL`.

## 2. File System Access permission dialogs and real-disk saves

1. **New project in OS folder picker:** From the Project menu pick New project -> Text, and in the OS folder picker create an empty folder `~/studio-trial/fresh`. Accept the browser's read/write permission prompt. Repeat against a non-empty folder and verify it is refused.
2. **Open folder and clean save:** Open `~/studio-trial/vault` (`Ctrl+O`), grant view permission, then press Save (`Ctrl+S`) without edits. Reload cleanly (`F5`) and verify Reopen / permission restore works.
3. **Edit and write permission prompt:** Paint one pixel or edit `main.bespoke`, press Save (`Ctrl+S`), accept the browser's OS write-permission dialog, and check `git -C ~/studio-trial status --short`.
4. **Autosave and external conflict:** Enable `Settings > Autosave to disk`, edit a line, and confirm it flushes cleanly. Edit `vault/main.bespoke` in an external editor, then attempt Save in Studio and verify the conflict warning names the modified file without overwriting.
5. **Save example to disk:** Open an example via Project -> Open example, press Save, and pick a new empty OS folder.

- [ ] OS folder pickers grant/refuse as expected; clean Save writes zero bytes on disk (`git status` clean).
- [ ] First dirty Save triggers the OS write prompt and writes only modified files.
- [ ] External disk modification is caught before overwriting.

## 3. Physical device touch and audio/window feel

1. On a phone or tablet (if testing hardware touch), drag a window bar, hold secondary-click/long-press for menus, paint a stroke in Art, and drag a mark in Rooms.
2. Play a project with a `score` (e.g., `vault` or an example in Tracker) and verify Web Audio starts on interaction and mutes/toggles cleanly.
3. Verify closing a tab with unsaved edits prompts before leaving.

- [ ] Real-device touch gestures and virtual keyboard feel responsive without trapped scroll or clipped dialogs.
- [ ] Hardware audio playback and unload confirmation behave cleanly.

## 4. Recording results

Copy this table into `docs/HANDOFF.md` when running a release hand pass:

| Section | Result | Notes (browser, OS, device) |
| --- | --- | --- |
| Commit tested | | |
| 1. Automated baseline (`studio_smoke.js`) | | |
| 2. OS File System Access dialogs & real-disk saves | | |
| 3. Physical device touch & audio feel | | |

For any failure found here, file or fix it with a regression check in `tools/studio_smoke.js` when scriptable, or note it in `ROADMAP.md` / `docs/HANDOFF.md`.
