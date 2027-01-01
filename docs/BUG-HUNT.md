# Bug hunt: code review checklist

Owner, Dec 26-27 2026: "Keep checking until you've reviewed all of the code." Clear bugs get fixed on
`claude/any-mac`, one commit per change (no build tag). Everything is from reading: Swift/ObjC is only
syntax-checked here; build-320 compiled it all, not tried on the phone yet. The first two rounds' fixes are in
`docs/NOTES.md` ("Next patch"); the third round's are the commits after `45e86714`.

**How to go on:** take the next item from "Left", read it in slices of 300-400 lines, fix, syntax-check,
commit, tick it here, push.

## Read in full
- Play: `PlayViewController`, `AirPlayViewController`, `GameOptionPerform`, `GameOptionsView`, on-screen
  controls, controller/keyboard input, `ControllerSkin`, focus system core, `ExternalSceneDelegate`
- Games: `GameListView`, `GameListLandscapeView` , `GamesViewController`, `GamesSelectionView`
- Game info: `SaveStateListView`, `GameInfoDetailView`, `GameCoverScrapingView`, `GameCoverModifyView`,
  `LibretroCoreConfigsView`, cheats, looks (`Shader*`), skins (`SkinSettingsView`, `FlexSkinSettingViewController`)
- Data: `Game`, `Database`, `ResourcesKit`, `FilesImporter`, `ShareManager`, `Settings`, `Theme`, `Prefference`, `SpecialCoreOption`
- App: scene/app delegates, `HomeViewController`, `SettingsListView`, `SettingItem`, `ControllersSettingView`, `GlobalCoreSwitchView`
- QoL: widget writer, Live Activity, cool-down, play stats, restore backup, Saves tab, cheat list, Shortcuts, state version, keep-alive
- Tools: web server, paste importer, downloads, cache, music, `ShaderManager`, `StringExtensions`, `OnlineCoverManager`, `ImageFetcher`, `NDSSaveConverter`,
  `ZipHandlerView`, `EmulatorInteractionKit`, `ThreeDS`, `StikJITManager`
- Screens: `HomeTabBar`, `JITSettingView`, `BIOSSelectionView`, `ThemeSettingView`, `GamesToolView`, RetroAchievements, WFC and
  Pretendo, play history, `ShaderOrderView`, `ShaderPreviewView`, `LibretroCoverSearchView`
- RetroArch fork: `LibretroCore.m`; `ui_cocoatouch.m` 395-600, 1040-1280, 1599-2610, 2664-3512 (mostly); every change of ours in
  `runloop.c`, `audio/`, `gfx/`, `save.c`, `task_save.c`, `file_stream.c`, `verbosity.c`
- `QoLAutoBackup`, `QoLBackupFolder`, `QoLDatabaseSafety`, `QoLWidgetShared`, `ManicWidget` (1-420), `GameOptionTypes`, `GameShortCutView`

- Jan 1 2027, the rest of the "partly read" ones: `ControllerMappingView`, `ASListPageView`, `GameOption.swift`, `SteamGridDBKit`

## Left
Nothing: the whole list has been read once (Dec 27 2026), incl. DeltaCore's button views, our ProHUD change, our melonDS DS
changes and both workflows. All of it is in build-320; not tried on a phone yet.

Second reading (owner, Jan 1 2027: "keep rereading the code"): done: Wi-Fi Import, sound and microphone drivers, everything that can draw
or resume while the app is in the background, real controllers and vibration (`mfi_joypad.m` isn't compiled into this app). `vulkan.c`'s
swapchain after a resize or HDR change is done. Idea, not a bug: every fast-forward press rebuilds all pipelines (`cocoa_vk_gfx_ctx_set_resize`
always marks the swapchain invalid), as upstream does; `tests/hdr/screen.c` could measure it.

Skipped on purpose (can't be reached in this build): removed systems' code, iCloud sync, removed import services, PSP/J2ME/Symbian.

## Security pass (Dec 27 2026, after build-320; on `claude/any-mac`, unbuilt)
Attack surface = a malicious file a user imports (ROM, save, skin, cheat, patch), since a hijacked ROM
hack is the worry. Found and fixed one real class of bug:
- **Zip-slip in archive import (fixed).** Zip entries were unpacked with `appendingPathComponent(entry.path)`
  and extracted to that path, with no `..` check, so a crafted `.zip` with an entry like
  `../../../Documents/<id>.sav` wrote **outside** the work folder and could clobber a save, the library or
  settings (and plant files a core later reads). An entry only needed a recognized extension to pass.
  The 3DS save path's `hasPrefix("sdmc")` check did not help (`sdmc/../../x` passes it). Fix: one guard,
  `FileManager.safeUnpackURL(base:entryPath:)`, that resolves the path and skips any entry escaping its
  folder; applied to the game inner-zip import, the 3DS save import and the PSP save import. A later sweep
  (Dec 27) found the same hole in three more sinks and fixed them the same way: the inner **7z** game import
  and the N-Gage **7z** and **rar** extraction (PLzma's `extract(to:)` and the manual rar join both keep each
  entry's own path, `usingItemsFullPath` defaulting true). The `.zip` N-Gage path uses `SSZipArchive`, which
  sanitizes `..` itself. Linux path test `CoreSource/tests/zipslip` (8 cases incl. the sdmc bypass and a
  sibling-prefix trick): all pass.
- **Checked, left as is:** skin import unpacks entries in memory (`extract(entry){…}`) with named lookups,
  no disk path from entry names, so it's not zip-slippable (and still works). RomPatcher `WKWebView` loads
  only `127.0.0.1`/`localhost` and sends other links to Safari. `ZIPFoundation.unzipItem` (restore backup)
  guards traversal itself. The upload web server (port 6969) is LAN-only, user-started, limited to known
  extensions, into a wiped folder — out of scope for the ROM-hack threat.
- **Cheat + save-state parsing (checked Dec 27, no bug found):** cheat codes are hex/length-validated and
  formatted before the core sees them (`AddCheatCodeView.checkCheat`, `formattedCWCheat/BeetleRaw`), no
  format strings; our C logs use fixed format strings. The RZIP save-state reader (`QoLStateVersion`) bounds
  `chunkSize` (>0, <=16 MB), length-checks every read and is bounded by EOF, so no divide-by-zero or OOB. An
  imported state's name is built from the game (DS) or a clamped slot (`titleId.NN.cst`, 3DS), not the file's
  own name, so no `CreamAsset` path traversal. Residual risk is the native deserializer, below.
- **Can't fix by reading:** memory-safety bugs *inside* the cores (DS/3DS). The real defense there is the
  fuzzing + hardening plan, not a code read.

## Open: importing 2+ games at once hangs (owner, Dec 27; worked in earlier versions)
Ruled out so far (by reading): `importFiles` group enter/leave is balanced; every exit of `importGame`
and `importSave` calls its completion; cover matching is off the main thread (~0.2 s a game, queue of 1);
`reloadIndexView` loop ends; the game list loop and spinner changes look fine. Not checked yet:
`importSkin`; `handle3DSGameSave` (its completion on every path); `handleZip` with 2+ zips (the
ZipHandlerView sheet, `needToHandleUrls`); 3DS ROMs hashed/read by Citra on several threads at once;
`markSaveReplaced` (a Realm write) called from a background thread in `importSave`. Next: ask the owner
which systems/files (zips? 3DS?) and get a game log (`Documents/Logs`) from a hang.
Owner's case: three Zelda games, each in a .7z. Checked since: the 7z unpack in `handleZip` is upstream's
code plus only the zip-slip guard (no new exit; completion always runs); 7z needs no ZipHandlerView;
Info.plist type lists match upstream; `QoLBoxArts` locks don't nest; library-safety `Database.realm` and
`backUp` don't block imports; PlatformSelectionView isn't reached for .gb/.gbc/.gba. Still no cause found
by reading. Import steps only go to `Log.debug` (not to any file), so a hang leaves no trace. Next: ask
which system the Zeldas are, whether it's an endless spinner or a frozen screen, and whether 3 unpacked
ROMs (or 3 plain .zip) at once also hang; option: log each import step to `Documents/Logs`.
Fix tried (owner: "just fix it", cause still unproven): `importGame` now runs on one serial queue
(`importGameQueue`), so games are added one after another instead of all at once; each step (start,
7z/zip, each game start/done, all done) goes to `Documents/Logs/import-log.txt`. If it still hangs, that
log shows the last step reached. Not built yet.

**Build 341 (one game at a time) still hangs with 2 games** (owner; one game works), so that wasn't it. No import-log.txt seen yet.
Next build: new unpacker `QoLUnpacker.swift` (owner's OK: "build that from scratch", ignore .txt, any number of files), test
`CoreSource/tests/unpack/run.sh`. Measured on Linux with the app's own libraries: 7z 18-200 MB/s depending on the data, zip ~270;
2-3 archives at a time; solid 7z in one pass. No deadlock seen in the 7z library. Also: no .zip tick list, `MAMEKit` no longer opens a
missing MAME.db per archive, `GameListView` doesn't call reloadItems right after reloadData (only happened with 2+ games: a cover
arriving with the next game). **The cause is still not proven.** Not read closely: `ASListPage`, Citra with several 3DS ROMs.

**Owner's import-log.txt from build-341 (Dec 27):** single unpacked games import in 0-2 s. Both multi-game tries
stopped *inside a .7z*, before any game was added: 12 files stopped in Pokemon Ultra Sun.7z (next try 32 s later);
3 Zeldas: Ocarina 7 s, Link Between Worlds 14 s, then Majora's Mask never logged done (next try 68 s later). No error
lines. So it's the unpacking, not the import, list or covers. Not known: slow with no progress shown, paused by
auto-lock (nothing kept the screen on), or really stuck. PLzma is built single-threaded (Z7_ST), so a 4 GB game is slow.
Fixed after build-345 started (so not in it): screen kept on while unpacking, a log line per archive start/end.
**Build-345 on the owner's phone (video, Dec 27):** no hang; 12 archives, 6 in. Majora's Mask and 5 .zip failed ("Failed to extract",
bar 69% -> 88% at once) while one .zip worked: most likely a full phone, as everything stayed unpacked (~10 GB) to the end (not proven:
`import-log.txt` has the error). Next build: each game is imported and its copy removed as soon as it's unpacked, free space is checked
and waited for, games already in the library (name, size, CRC) aren't unpacked, errors go in the one sheet at the end, .7z on all cores
(`Dependencies/PLzmaSDK/QOL.md`; 1 GB LZMA2: 6.0 -> 1.7 s on 4 cores here; LZMA (old) archives can't be split).

**In-game options that don't reach the running game (Dec 31, unbuilt):** every `GameOption` shown while playing with a 3DS, DS or
GB/GBA game was reread from the menu to the core. Found: HDR Brightness (the Vulkan driver reads it only at its start; now told by
`setHDREnabled`), AirPlay Scaling picked again from a shortcut left the game paused (fixed). The rest reach the game or say why not.
Not reread this time: settings for removed systems, AirPlay drawing itself.

## Open: game frozen after coming back to the app with a GameSir Pocket Taco (owner, Dec 31, build-350 or 356)
The skin is back to touch controls, but the game doesn't respond. Not proven on the phone, but the mechanism is confirmed in
MoltenVK 1.2.8's machine code (`MVKQueue::handleMTLCommandBufferError`): when iOS refuses GPU work in the background (Metal error 7),
the whole Vulkan device is lost for good (`MVKDevice::markLost(true)`), and RetroArch can't come back from that. **One frame drawn in
the background = the picture is frozen until the game is opened again.** Causes found and fixed:
- build-365: the controller drops in the background -> `updateSkin` -> `setShader` builds the look (`skinUpdateWaiting`).
- unbuilt (fifth pass, "Nothing draws in the background"): a game resumed after the app was left, and five other ways.
- unbuilt: the microphone (fifth pass), only for games that use it.
If it still happens: `game-log.txt`: a "resume" line, status lines after it, "Failed to acquire from swapchain (err = -4)" (device lost)?

## Fourth pass (Jan 1 2027, after the code of build-365; unbuilt, type-checked and tested on Linux, not on a phone)
- **Games losing files to each other** (`QoLGameFiles.swift`, test `game_files`; the test fails with the old delete code):
  - ROM and save are stored by file name, a 3DS save, update and DLC by title ID. Deleting one of two games that share them
    deleted the other's too. Now they stay until the last one goes.
  - Importing another game with a file name that's in the library replaced that game's ROM and shared its save. Now it's
    "Name (2)" with its own files; a new version of the same game (ROM header) starts with a copy of the newest save.
    Brackets because "Pokemon Black 2" is another game; covers and cheats ignore brackets.
  - A CIA that failed to install had the title's whole folder deleted, with the save (and game) that was there before. Now only
    what the install added. The core itself only removes empty folders (checked in its machine code).
- A save picked together with its game (loose files) was looked up before the game was added: saves now go last, in the same queue.
- Files of one name opened, pasted or dropped together overwrote each other; opened files never gave their access back.
- SteamGridDB's `"data": null` crashed; Battery Saver off showed "Resolution x1" in GBA/GBC/GB; High Resolution and Texture
  Filter for several games at once; Taco Mode's exit tap can't be cancelled by other tap detectors.
- Build 365's whole diff was reread: nothing found.

## Fifth pass (Jan 1 2027, after the code of build 374; in build 386)
- **Wi-Fi Import** (`WebServer.swift`): on right after off was ignored (the old one was still closing); after one failed start it
  couldn't be switched on again until the app restarted; without Wi-Fi it showed an empty address; two uploads of one name
  overwrote each other.
- **Nothing draws in the background** (`gfx/manic_background.h`, `manic_app_in_background`; test `CoreSource/tests/background/run.sh`, where
  build 374's code loses the picture in 8 of 9 situations). Only `UIScene.willDeactivate` paused the game; what came after it went on
  drawing: the game menu finishing its closing, a saved spot loading (5 s after a 3DS game starts), the end of a rotation, a DS game that's
  online (never paused), a pause in the background (draws the last frame again), a look set at the game's start. Now the frame loop,
  `resume`, `video_driver_cached_frame`, the snapshot, `setShaderWith:` (done on the next resume), a 3DS state and a reload ask first.
  A game that waited for JIT (up to a minute) started itself in the background: `startWhenActive` (`PlayViewController`).
- After any other GPU error (a timeout while the phone is hot) MoltenVK gave up the device too: `MVK_CONFIG_RESUME_LOST_DEVICE` is set now
  (`vulkan_common.c`), so only the failed frame is missing. Checked that this MoltenVK reads it, and only at its first use.
- **A game could hang for good when iOS took the microphone** (a call, Siri, an alarm, the app in the background): a game that uses it
  (3DS: always allowed; DS: with Microphone on) waited in an endless loop on the main thread (`microphone_driver_read`). Now it takes
  what's there, and silence when nothing comes. The microphone also came back dead from the background (`QoLKeepAlive` changes the sound
  session): `coreaudio_mic.m` sets it up again, from `resume` and at the end of a call.
- **iOS stops the sound without saying so**: every frame waited 0.3 s (`coreaudio.c`, 3 frames a second). Now only the first one
  waits, and the sound is started again at most once a second. RetroArch only starts the sound again when its own menu closes, and all
  its menus are left out of this app, so `resume` does it now. A start that failed (during a call) switched the sound off until the
  next game.
- While a game used the microphone, its sound went to the earpiece, and Bluetooth headphones dropped out (a `||` that should be `|` in
  the session's options). Apple's pages disagree on whether the option DefaultToSpeaker also wins over headphones, so it's not used:
  `handleAudioSessionRouteChange` (`ui_cocoatouch.m`) picks the speaker only when iOS has picked the earpiece.
- Microphone, small: old sound was
  overwritten when the buffer was full (a big callback could write past it), with a log line each time; leaks when it didn't open.
- Tests: `CoreSource/tests/sound/run.sh` (the real files on a stand-in for iOS; build 374's code hangs there). Not tried on a phone:
  how iOS itself behaves is from Apple's documentation and from memory.

## Sixth pass (Jan 1 2027, controllers, after the code of build 386; unbuilt)
Tests: `CoreSource/tests/controllers/run.sh` runs the app's own controller code on stand-ins for iOS; build 386's code fails 7 of its 9
parts. Nothing of it was tried on a phone.
- **Crash when a controller is taken off in the middle of a press** (`MFiGameController`): the handlers held it `unowned`, and a press can
  still wait on `ExternalInputDispatch.queue` when it's gone.
- A press while it connects could make a second `GameControllerStateManager` (an associated object made at first use, on two threads), and
  the receivers were in the other one: no button worked. It's made before the handlers are set now.
- The same controller reported twice, or a keyboard next to it: player 2. Keyboards and controllers are numbered separately now (someone
  who wants the keyboard as player 2 picks it in the controller settings).
- `AnalogInputCoalescer` handed over a frame's changes in any order: "left let go" after "right pushed" put the axis back in the middle.
- `EmulatorCore` ignored buttons, letting go too, while `hasKeyboardFocus` is false: now only on an iPad (two windows), only presses.
- Held when a game closes or the skin changes: see `releaseHeldInputs`, `letGo()`, `manic_input_release_all` (RetroArch's button state and
  the bridges' stick positions live on between games).
- **Vibration** (off by default in Settings): `manic_joypad.m` took clock ticks for nanoseconds (2.08 s instead of 50 ms), used its state from
  another thread, lost the first one after iOS stopped the engine. Made anew, `manic_rumble.h` decides what starts a buzz.
- **Motion sensors** (`cocoa_input.m`, `manic_motion.h`): RetroArch prefers a controller's sensors to the phone's. iOS goes by what a
  controller says it is, and the Pocket Taco says DualShock 4; no spec of it names a gyroscope. If it sends constant numbers, aiming by
  turning the phone in 3DS games did nothing with the Taco on (not seen on a phone). Now they only count while they change. The phone's
  sensors also go off when a game closes. The DS core doesn't use them.
- **HDR switched during a game** (`vulkan_common.c`, `vulkan.c`): `vulkan_create_swapchain` kept the old swapchain because the size was the
  same. Switched on: dull (white 108 nits instead of about 1000); off: far too bright; until the phone was turned. Also: a look chosen while
  HDR was off after an HDR look was overexposed once HDR came on, and the stock look kept pipelines for the old pixel format while another
  look was on. Fixed; `CoreSource/tests/hdr/switch.sh` runs RetroArch's own Vulkan driver on lavapipe with a pretend phone screen (also
  turning, fast-forward, save-state pictures; the validation layer finds nothing). MoltenVK 1.2.8's source: each new swapchain sets
  format, colour space and HDR mode. Not seen on a phone.
- `KeyboardResponder.swift` isn't used any more (the keyboard comes through `GCKeyboard`); the rest of `cocoa_input.m`: nothing found.
- Judged fine: `ButtonsInputView`, `GameControllerStateManager`, `KeyboardGameController`, presses on their way when the game pauses.
  Idea, not started: vibration in the controller itself.

## Known, not fixed
- Tilt games on GBA/GBC (Kirby Tilt 'n' Tumble, Yoshi Topsy-Turvy): held sideways, left/right and up/down are swapped, because mGBA gets the
  phone's axes as they are (the 3DS core is told how the phone is turned, `citra_motion_rotation`). The same turn is wrong there for a real
  controller's sensors, which don't turn with the phone.
- Covers and icons are saved as JPEG, so see-through icons lose their transparency.
- Left as is: resume spot on leaving at most every 30 s; sessions under 2 minutes count no play time;
  settings of deleted games stay stored.
- Second pass (Dec 27): the whole unbuilt patch reread, no new bug. A second quit while a game closes does no harm; save import isn't in the in-game menu.
- Third pass (Dec 27, after build-320; commits `56e3530f..`, unbuilt, only syntax-checked): build-320's compiler
  warnings, delete-then-write spots, every `DispatchGroup`, every `makeLoading` (it has no time limit, so each path
  must hide it), screen data changed off the main thread, list index and partial list updates. Judged fine: the
  JITSession "weak reference" warning, widget version warning, game and skin list indexes (hardened earlier).
