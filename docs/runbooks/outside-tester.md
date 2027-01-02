# Outside Tester

How to hand a 2.0 preview to one person outside the project, and what to record when they are done (`P76-10`, `D-396`). The maintainer chooses the tester, sends the preview, and talks with them; an agent prepares the package and records the result.

## 1. Make the package

Commit and push first. The start page links to the guides at the packed commit, and a project the tester makes fetches that commit in its CI, so the tool refuses a commit that is not on `origin/main`.

```bash
python3 tools/package_preview.py --number 1
```

It takes about a minute and writes `dist/preview/bespoke-2.0.0-preview.1.zip` (about 6 MB): `START_HERE.html`, `REPORT.txt`, `studio.html`, the two Linux commands, and the engine source for `bespoke init`. Every part reports `2.0.0-preview.1`; the repository's own version does not change. The words are in `tools/preview/`.

A number goes out once. After any change, pass the next number, so a report always names one build. The tool refuses to replace an existing file.

- [ ] Unpack it somewhere new, open `START_HERE.html`, and follow one of its three ways as far as a game that plays.

## 2. Choose and ask

- Someone who has not read this repository. Having made a game, or written a little code, helps and is not required.
- The Studio runs on any desktop computer. The commands need Linux on x86_64 with glibc 2.36 or newer (Debian 12, Ubuntu 24.04).
- Ask for an hour or two, and say that the places they get stuck are the result you want.

## 3. While they work

- Send the zip and nothing else. What you explain in a message is something the package failed to say.
- If they ask for help, write down the question before you answer it. Then answer; a tester stuck for good reports one snag instead of ten.
- Do not fix and resend during a session. One report, one build.

## 4. Record it

Put the result in HANDOFF's session log, without the tester's name, and quote them only if they said yes in the report.

| Item | Result |
| --- | --- |
| Preview and commit | |
| Computer, browser, and way of working | |
| Time spent | |
| The game: finished, playable, or never ran | |
| What stopped them, most costly first | |
| Questions they had to ask | |

Each snag becomes a fix with a check that fails without it, a roadmap item, or a line saying why it stays. The tester's half of `P76-10` is met when one person has made a small game, or tried to, and every snag they reported has one of those three.
