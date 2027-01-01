# Manic EMU QoL build: handoff notes (short)

A stripped-down, performance-focused fork of Manic EMU (iOS emulator, Swift + C/C++ cores).
The owner works from Windows + iPhone 17 Pro (iOS 27.2), **no Mac**: every build runs in GitHub
Actions and is sideloaded with SideStore. Upstream base: Manic EMU v2.0.2.

**Keep this file short: it's loaded into every session.** Details go in:
- `docs/NOTES.md`: everything known, by topic (building, gotchas, installing, JIT, every build and
  its IPA check, findings). `grep -n` it for the topic **before changing that area**, and read only that part.
- `docs/BUG-HUNT.md`: the code review: what's checked, fixed, open, left. Update it after each area.
- `docs/HISTORY.md`: the plain-language story.

## State (Jan 1 2027)
- **In SideStore: build-394** (2.0.394, Jan 1, code = e5c7092b, made on macos-26, so without the iOS 27 tools: AirPlay untested there): controller, vibration,
  motion and HDR-switch fixes (`docs/BUG-HUNT.md` "Sixth pass"). **The owner can't install it yet:** SideStore's sign-in gives Apple error -20970 since about Dec 25
  (everyone; `docs/NOTES.md` "-20970"). Our fixed SideStore: release `sidestore-fix-2` (`CoreSource/sidestore`), goes on once with iLoader from their PC; not tried yet.
  Before it build-386 (Jan 1, code = 52d0c3ad): nothing draws in the background (likely the rest of the freeze when coming back),
  microphone and sound hangs, Wi-Fi Import. Not tested by the owner yet. Before it build-374 (Jan 1: games that share a file name or 3DS
  title keep their own ROM and save, `QoLGameFiles.swift`), build-365 (Jan 1: Taco Mode), build-356 (Dec 31) and build-350 (Dec 27: faster
  unpacking, `Dependencies/PLzmaSDK` is now our local copy, its `QOL.md`), also not tested yet.
- **`main` = build-394 + swiping between consoles on the skins screen** (not built yet; no build without an OK).
- Build-345 worked without the hang, but 6 of 12 archives failed, most likely a full phone (`docs/BUG-HUNT.md`).
  Security tests: `CoreSource/tests/security/run.sh`. `ipa-signer`'s fixes wait on its `security-review` branch (don't merge without an OK).
- The owner's controllers: a GameSir Pocket Taco (portrait clip-on, Bluetooth; pairs as a DualShock 4) and a PDP Afterglow for the Switch (licensed, RGB); whether iOS accepts it isn't known yet.
- New in build-356: game menu drop-downs (`GameOption.gamingGroups`,
  `GameOptionsView`), HDR per system in the menu (`QoLHDR` in `SettingItem.swift`), live HDR brightness, 120 Hz recovery after
  notifications (`gfx/manic_refresh.h`), game menu from the top, half the
  screen, in portrait (`ASSheetView.topMenuHeight`, ProHUD `dropsFromTop`). Waiting for the owner: whether notifications still slow games.
- **Taco Mode** (controller skin on connect, regular skin on disconnect): `docs/NOTES.md` "Taco Mode". Next: the skin session adds the `toggleSkinPair` button to the skins.
- Later (owner's idea, not started): PS2 with a Bluetooth controller; first make sure controllers work well.
- Waiting for the owner: tests of build-394, build-386, build-374, build-365, build-356, build-350, build-320 and build-299 (lists in `docs/NOTES.md`).
- UI ideas not picked (don't start without an OK): a big Continue card on Games, a Settings search box.

## Systems
3DS = Azahar (libretro; Citra.framework stays linked but hidden, used for CIA import and titles).
DS = melonDS DS. GBA/GBC/GB = mGBA. Core choices: `GameType.supportCores`; a game's `defaultCore` is
an **index** into it, so removed cores stay as `""` slots. Never reorder those lists.
App code: `ManicEmu/ManicEmu/Sources`. RetroArch fork: `Dependencies/Libretro` (our parts: `runloop.c`,
`ui/drivers/ui_cocoatouch.m`, `ui/drivers/LibretroCore.m`, `gfx/`, `audio/`). DS core: `CoreSource/melonds-ds`.

## Hard rules
- **No `[build]`, `[melonds]`, `[melonds-gl]` or `[azahar]` in a commit's first line, and no build
  started, without the owner's OK.**
- **Don't edit the 3DS settings files** (`System.core` Azahar.opt, 3DS.ini). Reading is fine.
- Importing custom skins must keep working.
- Enum cases (`GameOption`, `ExtraKey`, `SettingItem.ItemType`, `ImportServiceType`, `Manufacturer`) are
  stored by raw value: only append, never delete or reorder. A new game-menu `GameOption` also goes in
  `gamingGroups`.
- New code that replaces a game's save must call `Game.markSaveReplaced()`.
- Never delete the user's library or saves on an error; set aside and keep a copy.
- A removed Swift file also leaves `project.pbxproj` (every target). Swift packages stay locked.
- The 3DS core can't be rebuilt; the DS core can (`[melonds-gl]`, never plain `[melonds]`: no OpenGL).
- DS OpenGL: ES 3.0 only, no extension aliases, no `smooth` in shaders.
- No private info (email, team IDs) in the repo or in requests. No model names except the
  attribution line in commits. No PRs unless asked.
- Commits end with the attribution lines given in the session's system reminder.

## Checks on Linux
- C code: `CoreSource/tests/<gl|fps|fsr|audio|sound|background|core_stop|timing|refresh|texture_filter|variables|hdr|covers|cheats|autostates|unpack|taco|game_files|controllers>/`
  (`run.sh` or `check.py`). Run the matching ones after touching that code. `timing` can fail when run in parallel.
- Swift, **before every build**: `SWIFTC=.../usr/bin/swiftc CoreSource/tests/swift_check/run.sh [last built commit]` (40 s) type-checks the
  changed files on stand-ins for the iOS SDK; read by eye what it lists as NOT LOOKED AT. `swiftc -frontend -parse` alone missed an
  error that fails the build. Toolchain: download.swift.org, `swift-6.1.2-RELEASE-ubuntu24.04.tar.gz`. A failed build publishes nothing.

## Making a build (only with the owner's OK)
1. What's New (`Business/Settings/Views/WhatsNewView.swift`): give the last `build: nil` entry its number,
   add the new one (plain words, a line or two per change).
2. `gh api -X POST repos/duhdawgg/manic-emu-QoL-changes/actions/workflows/build-ipa.yml/dispatches -f ref=<branch> -F 'inputs[publish]=true' -f 'inputs[mac]=xcode-27'`
   (`macos-26` when no xcode-27 Mac is free; `publish=false` only compiles). About 20 minutes once a Mac is free.
3. "Not acquired by Runner" = no free Mac: `rerun-failed-jobs` (15 min per try, 50 per run). Recheck every
   30-45 minutes. Several builds of the same code at once: when one compiles, cancel the others.
4. Compare the IPA (release `build-N`) with the previous build's: `python3 -I CoreSource/tests/ipa_check/compare.py old.ipa new.ipa "a new text"`
   (same files, only expected changes, App Group).
5. Sign: `gh api -X POST repos/duhdawgg/ipa-signer/actions/workflows/manic-source.yml/dispatches -f ref=main`
   (attach the repo with `add_repo` first), then check `altstore.json` on its `apps` branch.
6. Send the owner the direct link (their phone gets no notifications from Claude):
   `https://github.com/duhdawgg/ipa-signer/releases/download/manic-builds/ManicEmu-QoL-build-N.ipa`
7. Update the State section here, add the build to `docs/NOTES.md` (Done), fast-forward `main`.
Build number = 1000 + run number; SideStore shows 2.0.N. Releases can't be edited or deleted from sessions.

## Working style the owner asked for
- No mistakes: verify what can be verified, and say plainly what wasn't.
- Plain words, short answers (they read on a phone). Short progress notes during long work; for builds
  waiting on a Mac, only every 5 tries.
- Small changes go together in one build, one commit per change. Big or risky ones get their own build.
- **Save tokens:** search before reading, read in small slices, keep tool output short, commit and update
  `docs/BUG-HUNT.md` after each area, so a new session can take over at any point.
