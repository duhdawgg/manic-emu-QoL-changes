# Full technical notes (moved from CLAUDE.md on Dec 27 2026)

Not loaded automatically. Search it (`grep -n "<topic>" docs/NOTES.md`) and read only the part you need.

A stripped-down, performance-focused fork of Manic EMU (iOS emulator, Swift + C/C++ cores).
Owner works from Windows + iPhone 17 Pro, **no Mac**: every build runs in GitHub Actions and
is sideloaded (SideStore / AltStore / Sideloadly). See `QOL.md` for provenance and the plan.
Upstream base: Manic EMU v2.0.2 (tag `v2.0.2` = commit 5840a80, Nov 2 2026). To pick up newer
upstream features, compare `v2.0.2...main` there (link in README.md's top box); public
upstream repos can be fetched anonymously from these sessions (`add_repo` says so).

Everything is on `main`. Claude sessions work on a `claude/...` branch and merge to `main` when
the owner approves.

## Target lineup
| System | Core | Notes |
| --- | --- | --- |
| 3DS | Azahar (libretro) | Citra.framework stays linked but hidden: the app uses it for CIA import / title lookups even on Azahar |
| DS | melonDS DS (libretro) | DeSmuME removed |
| GBA, GBC, GB | mGBA | GB/GBC moved off Gambatte |

Core choices live in `GameType.supportCores` (`ManicEmu/ManicEmu/Sources/Tools/Extensions/GameTypeExtensions.swift`).
A game's `defaultCore` is an **index** into that list, so removed cores are left as `""` slots
(e.g. 3DS = `["", Azahar]`). Don't reorder these arrays.

## Building
- `.github/workflows/build-ipa.yml`: runs only when a commit message contains `[build]` (or
  manually). Runs on `xcode-27` (Manic uses iOS 27 SDK APIs: UIHinge, UISceneAccessory).
  Scheme `ManicEmuSideload`, unsigned, arm64. Publishes a prerelease `build-N` with the IPA.
- `.github/workflows/build-melonds.yml`: `[melonds]` in a commit message rebuilds
  `CoreSource/melonds-ds` (+ `CoreSource/melonDS`) and commits it to
  `Cores/melondsds.libretro.framework`. `[melonds-gl]` turns the OpenGL ES renderer on.
  If the message has both `[melonds]` and `[build]`, the IPA build is started by the melonDS
  workflow after the new core is committed (so it never ships the old core).
- Manual runs without side effects: `build-melonds.yml` with `commit` off builds and checks the
  core (OpenGL ES builds: every GL import must be in the iOS SDK's ES 3.0 header) and uploads it
  as an artifact only; `build-ipa.yml` with `publish` off compile-checks the app without making a
  `build-N` release (so ipa-signer ignores it). Tags only count in a commit's **first line**.
- Build number (CFBundleVersion) = 1000 + the IPA workflow's run number (checked after the
  build). The app only unpacks its bundled `System.core` (shaders, keymaps, skins, default
  configs) again when its version or build number goes up. SideStore's copy also gets version
  2.0.N from ipa-signer (see Installing), which does the same; the build number covers IPAs
  installed any other way (the IPA itself says 2.0.2). Exceptions: `Libretro/config/Azahar/
  Azahar.opt` is only copied if missing (so the Azahar.opt key fix below reached fresh installs
  only), and files the user added are never deleted.
- Swift packages are locked to `Package.resolved` (`-onlyUsePackageVersionsFromResolvedFile`).
- Build results go to the `ci-logs` branch (`latest.txt`, `errors.txt`, `error-context.txt`,
  `build.log.gz`; melonDS in `melonds/`), so they can be read with plain git.
- **main = build-394**; before that build-386 (`claude/any-mac`, Jan 1 2027: build-374 + background, sound and microphone fixes); before that build-374 (`claude/any-mac`, Jan 1 2027: build-365 + games that share a file name keep their own files); before that build-365 (`claude/any-mac`, Jan 1 2027: build-356 + Taco Mode); before that build-356 (`claude/any-mac`, Dec 31 2026: build-350 + game menu work); before that build-350 (`claude/any-mac`, Dec 27 2026: build-345 + faster unpacking); before that build-345 (`claude/any-mac`, Dec 27 2026: build-341 + the new unpacker); before that build-341's (`claude/any-mac`, Dec 27 2026: build-320 + import fix, third bug pass, security fixes); before that build-320's (`claude/any-mac`, Dec 27 2026: build-299 + the bug hunt's fixes); before that build-299's (`claude/any-mac`, Dec 26 2026: build-290 + Assign Skins, auto-save history, the menus, building without the iOS 27 SDK); before that build-290's (`claude/restore-spinner`, Dec 25 2026: build-266 + library safety, the safety items, the widget game switch + app icon quick actions, the unlock gate, Free Covers retries, spinner fix, `.state` import, DS wrong-version warning); before that build-266's (`claude/keep-open`, Dec 20 2026: build-262 + Keep Game Open); before that build-262's (`claude/widget-resume`, Dec 20 2026: build-257 + resume saved on leaving a game, game links continue without asking, CI caches); before that build-257's (`claude/quicksave-stats`, Dec 20 2026: build-248 + Quick Save button and play stats (build-253) + Settings in foldable groups (build-257)); before that build-248's (`claude/ui-pass`, Dec 20 2026: build-243 + the UI pass); before that build-243's (`claude/slim-shortcuts`, Dec 19 2026: build-235 + stripped binaries, English only, Auto Backup, Siri & Shortcuts, built-in cheat list); before that build-235's (`claude/widget-launch`, Dec 19 2026: build-231 + widget taps start the game); before that build-231's (`claude/ds-shared-frames`, Dec 19 2026: build-224 + DS 2x-4x shared frames); before that build-224's (`claude/island-backup-cool`, Dec 19 2026: build-215 + Dynamic Island, Restore Backup, Auto Cool-Down); before that build-215's (`claude/sharper-motion`, Dec 19 2026: build-202 + Sharper Motion, Pokémon hack covers, `claude/ds-gl-60hz`'s sound fixes and timing line, the DS core timing line, and the widgets of `claude/quirky-shannon-kx5g64` (build-206); owner: "push this combined patch together"); before that build-202's (`claude/hack-covers`, Dec 18 2026); before that build-195's (`claude/covers`, owner: "build it, merge it to main and ship it"); before that build-191's (`claude/ds-readback`, owner: "Merge it to main we aren't gonna test until it's all merged"; it holds `claude/hdr`, builds 176/179/184); before that build-162's (`claude/free-covers`, Dec 13 2026); before that build-157's (`claude/trim`), before that build-152's (`claude/fsr-switch`), and before
  that: build-141's branch, (`claude/backup`, fast-forwarded Dec 12 2026, owner: "Fuck it merge
  it ALL together"): every build since build-73 (82, 88, 94, 101, 111, 114, 122, 128, 141) is on
  main now, none of them tested by the owner yet. Left off main: `claude/review` (REVIEW.md, a chat
  log) and the superseded `claude/fsr-on-hold`, `claude/game-fps` and `claude/modest-galileo-eeyepu`
  (their work is on main through `claude/fsr` and `claude/game-rate`; the rest is old notes).
- Last good (tested) build: **build-73** (commit edc57a8c, from branch `claude/fsr`, merged into main by
  fast-forward on Dec 8 2026) = build-64 + the FSR look (see "FSR 1 look" under Done). Tested on
  the owner's iPhone 17 Pro: works (smoothing visible in zoomed screenshots; no difference seen at
  normal size on the phone). The IPA check against build-64 is under Done.
- Before it, build-64 (commit 824c2f5a, from branch `claude/fps-counter`) = build-55 + the FPS
  counter (see "FPS counter" under Done). Tested on the owner's iPhone 17 Pro: works. The IPA
  check against build-55 is under Done.
- Before that, build-55 (commit c8171879, from branch `claude/ds-upscaling`) = build-49 + DS
  upscaling (see "DS upscaling" under Done). Tested on the owner's iPhone 17 Pro: works, and 4x
  removes the pixelation. It's the first IPA with a melonDS DS core built by our CI: builds 40-49
  shipped Manic's original melonDS DS binary.
  Compared with that binary, ours has all 73 of its core options (+2 for OpenGL), the ARM64 JIT
  and the same melonDS 0.9.5 save-state code; it links OpenGLES and no longer links
  IOKit/CoreFoundation (the original imported nothing from them). IPA checked against build-49:
  only the app, Libretro, the DS core, System.core (the GLSL fix) and Info.plist (build 1055)
  changed. Assets.car and RealmSwift differ only in ordering (same entries; every stub calls the
  same function). The SideStore copy (2.0.55) matches the release except the version numbers.
- Before that, build-49 (commit 00fff7d5, from branch `claude/ff-audio`) = build-40 + fast-forward
  audio (no crackle, normal pitch; build-47 was the crackle fix alone). Tested on the owner's
  iPhone 17 Pro. IPAs checked against the build before them: only the audio code changed. Run
  numbers count skipped runs too (that's why there's no build-48).
- Before that, build-40 (commit dd174b3) = build-26 (47dbbc6, UI cleanup) + the library crash fix
  below. IPA verified: exactly the Azahar, melonDS DS and mGBA frameworks (+ hidden Citra),
  byte-identical to `Cores/` at the time. Tested on the owner's iPhone 17 Pro (iOS 27.2): Pokémon
  X (.cci) imports and plays; JIT works with Settings > System > JIT > Built-in Debugger and a
  remote (RPPairing) pairing file from idevice_pair, with LocalDevVPN connected (see "JIT on the
  phone").
- A build job cancelled with "The job was not acquired by Runner of type hosted" (with the notice
  "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue
  times") means GitHub had no free Mac. Since early Nov 2026 this hits every macOS arm64 label
  (macos-latest, macos-15, xcode-27), worst in the afternoon and evening UTC (GitHub community
  discussion #211885; GitHub hasn't answered). Re-run the failed job (`rerun-failed-jobs`), which
  keeps the run number and so the release name. Each try waits about 15 minutes, and GitHub allows
  50 re-runs per run (after that, start a new run). build-49 needed 9 tries; build-55's DS core
  needed 25 (16:00-22:15 UTC), then its IPA build got a Mac at once; build-82 needed 26 (17:10 Dec 8
  to 00:08 Dec 9 UTC). A background watcher that re-runs it stops after 2 hours (the tool's limit);
  after that, a check-in every 16 minutes (send_later) does the re-runs. Only `xcode-27` (and
  `xcode-27-xlarge`) have the iOS 27 SDK (`macos-26`/`macos-latest` stop at Xcode 26.6). Larger
  (`-xlarge`) runners are only for organizations on GitHub Team/Enterprise plans, so this personal
  account can't use them.

## Gotchas already solved (don't undo)
- **R.swift on Xcode 26+:** when the R.swift plugin and the app both use RswiftResources, Xcode
  builds it for the Mac only, so the app can't import it. The sideload target no longer runs the
  plugin; CI generates `ManicEmu/ManicEmu/Resources/R.generated.swift` with rswift 7.8.0 and
  the target compiles it (the file is gitignored).
- `Package.resolved`: Daiuno/Device rewrote its history; pinned to `5f1e758` (additive change).
- `Cipher.swift` (public stub) was missing `CoverTranslate`; added as an empty key.
- Dependencies were submodules upstream (and gitignored); they're vendored here as plain folders.
  Nested `.gitignore` files hid 247 files, which were force-added; file lists match upstream exactly.
- Binaries were Git LFS upstream. Only the 3DS/DS/GB* ones were downloaded (SHA-256 checked);
  this repo stores them as normal files, no LFS.
- melonDS CI must copy `build/**/melondsds.libretro.framework/melondsds.libretro` (it once
  grabbed a 120 KB dependency dylib; now there are size/symbol/option checks).
- CMake 4 on runners needs `-DCMAKE_POLICY_VERSION_MINIMUM=3.5`.
- **Library crash with removed systems:** the game list's system order
  (`GameListView.sortDatasKeys`, `GameListLandscapeView.predefinedGameTypeOrder`) force-unwrapped
  the index of DOS/PCE/NGP/WSC to place their virtual types, so the app crashed on every launch
  as soon as the library had any game (crash report: `GameListView.sortDatasKeys()`). Now
  `Array<GameType>.insertVirtualGameTypes()` skips systems that aren't registered. Code that
  looks up a removed system must handle it missing.
- **Don't edit the 3DS settings files** (`System.core/Azahar.opt` and friends) unless the owner
  asks. Known: `citra_shaders_accurate_mul` is `enabled` (what Azahar used before the key
  rename); upstream Manic meant `disabled`. Owner chose to leave it.
- **melonDS DS OpenGL (iOS):** only core OpenGL ES 3.0 functions, no extension aliases (they're
  null pointers on iOS). glsm needs `CORE` defined for GLES3 or it breaks other VAOs (black
  screen). `glBindFragDataLocation` is declared in `glsym_private.h` (Apple clang rejects implicit
  declarations; Linux GCC 13 only warns) with a no-op in `glsym_private.cpp`.
- **melonDS DS shaders on iOS:** no `smooth` qualifier (it's the default anyway). The phone's GLSL ES
  compiler rejects it (build-101, owner's "Game closed" alert, Dec 11: "CompositorShader: ERROR: 0:12:
  'smooth' : syntax error", then "Failed to initialize OpenGL renderer!"), while Mesa and glslang
  accept it, so the Linux tests can't catch this kind of thing. DS 2x-4x was broken by it.
- **melonDS DS + Manic's custom layout** (the only layout Manic uses): the OpenGL screen pass must
  handle `ScreenLayout::Custom` (it drew nothing before). In OpenGL mode the max output for the
  custom layout is 4096: RetroArch makes its framebuffer a power-of-two square of the max, and the
  generic max (8198) meant 16384x16384, about 1.5 GB. The frontend framebuffer has no depth.
- **melonDS DS save states in OpenGL mode:** the console only starts on the first frame, and
  starting it resets it, so a state loaded earlier (Manic's reload-keeping-state, resuming at
  2x+) is kept and loaded right after the start (`CoreState::_pendingSavestate`).
- **Tests (Linux), DS:** `CoreSource/tests/gl/run.sh`: both GL builds (ES must match desktop
  GL pixel for pixel), test ROMs, Manic's layouts and live changes, save states, software scaling,
  the game frame count (`retro_manic_game_frame_count`: test ROMs drawing 3D at 60/30/20/0).
  Symbols are hidden by default there, as with the iOS toolchain. Needs Mesa (EGL, llvmpipe) and
  arm-none-eabi-gcc. Run it after touching melonDS.
- **FPS counter's game rate (RetroArch fork):** cores that count their own frames export
  `uint64_t retro_manic_game_frame_count(void)` (DS core: `RETRO_API`, or the iOS build hides
  it; the core CI checks the export). For other cores, `video_driver_frame` compares software
  frames with the one before (`Dependencies/Libretro/gfx/video_game_frames.h`, included only by
  `video_driver.c`), only while `gameFramesPerSecond` (`ui_cocoatouch.m`) keeps asking: it stops
  2 s after the last ask. Tests: `CoreSource/tests/fps/run.sh` (Linux, gcc + clang): the counter
  with frames shaped like mGBA's, and the real code extracted from `video_driver.c` and
  `ui_cocoatouch.m`, also under ASan/UBSan. Run them after touching any of it.
  The 3DS core can't export a count (it can't be rebuilt: `CoreSource/azahar/README.md`), so for
  that exact binary (its LC_UUID) `manic_azahar_game_frames` (`ui_cocoatouch.m`) reads Azahar's
  own `PerfStats::game_frames` from its memory with `vm_read_overwrite` (a bad address fails, no
  crash). The test reads the UUID and offsets from `Cores/azahar.libretro.framework` again
  (llvm-nm, llvm-objdump) and fails if they don't match the code. If that core is ever replaced,
  the 3DS game number just disappears (any other binary isn't read) until the constants are
  redone from the new binary.
- **Tests (Linux), FSR look:** `CoreSource/tests/fsr/run.sh`: both kinds of the look compile
  (GLSL ES 3.00, SPIR-V) and match a numpy reference pass by pass, through RetroArch's OpenGL
  path (power-of-two textures, software and OpenGL-core frames) and the slang path; the twins
  must give identical pictures. Needs Mesa (EGL, llvmpipe) and glslang-tools. Run it after
  touching the look (edit `gen/core_*.glsl`, then `gen/gen.py`; see its README).
- **AirPlay with FSR (drawing scale):** RetroArch sizes its frame as the game view's points
  times the phone's native scale (`cocoa_screen_get_native_scale`) and maps touches the same way.
  With an upscaler look on AirPlay, `AirPlayViewController.setDrawingScale` lays the view out m
  times bigger and shrinks it by m on the TV (m = TV pixels per point / phone scale, at most
  4096 px on a side), so the frame is drawn at the TV's resolution. The DS/3DS layout is worked
  out in TV-layout points, then scaled per axis (`airPlayUpscalerScales`); the touch frame
  (`touchInputFrame`) is in the game view's points (times m). The RetroArch fork's
  `MetalLayerView` (Vulkan) and `ManicGLKView` (OpenGL, DS 2x-4x) keep their drawable at the
  phone's native scale in `didMoveToWindow`: UIKit can give a view the scale of its window's
  screen (Apple's QA1909 says to set a GLKView's scale after it's in a window), and the picture
  would then be drawn at another size than RetroArch expects. Not seen on a device yet whether
  UIKit does that on the TV; keeping the scale is harmless either way (no change on the phone at
  standard zoom). Read layout strings with `Double(_:)`: SwifterSwift's `String.cgFloat()` uses
  the region's decimal separator.
- **Fast-forward audio (RetroArch fork):** `audio_fastforward_speedup` must stay on (Manic sets
  it in `PlayViewController`), or fast-forward overflows the output buffer and crackles. The
  speed is measured over time windows in `audio_driver_flush`; the audio is time-stretched in
  `Dependencies/Libretro/audio/audio_ff_stretch.h` (included only by `audio_driver.c`, so no Xcode
  project change; the framework is one unity build through `griffin/griffin.c`). Each flush hands
  out exactly input / speed, the amounts the old resampling gave: don't hand out slices whole as
  they're made (that put the buffer a slice ahead or behind at every fast-forward, and gaps or
  crackles built up over short taps). While fast-forwarding, the output buffer is also steered
  back to half full (DS fix build, Dec 16: `AUDIO_FF_STEER` 0.25 in `audio_ff_stretch.h`, up to 25%
  more or less audio by the driver's free space, the reading rate control uses): the speed
  measurement's small errors add up over a fast-forward, and at normal speed only rate control
  (at most 0.5%, a 20 s time constant) refills a buffer left low, so the sound could break up for
  a while after going back to 1x (owner, Dec 16; a model of the device found buffers left at
  20-60 ms). Tests: `CoreSource/tests/audio/run.sh` (Linux, gcc): pitch, clicks, lengths, memory
  safety (ASan/UBSan), and the real fast-forward block of `audio_driver.c` in 9 buffer scenarios,
  which must also end each fast-forward with the buffer 30-70% full (3 fail without the
  steering). Run them after touching the audio driver.
- **A core that stops itself (RetroArch fork):** when a core asks to shut down
  (RETRO_ENVIRONMENT_SHUTDOWN), RetroArch unloads it at the next frame, before the queued tasks
  are gathered (the draw observer in `ui_cocoatouch.m` skips `task_queue_check` when the loop
  quits), and the app's quit (`-[RetroArch_iOS stop]`, `main_exit`) gathers them after the core's
  functions were cleared. A state queued just before (Manic's reload keeping the state) crashed
  the app there (build-94, Dec 10: `content_load_state_cb` > `content_save_state` >
  `core_serialize_size`, a call through null). Now `content_load_state_cb` (`tasks/task_save.c`)
  skips when no game is loaded, and the state helpers in `runloop.c` (`core_serialize_size` & co.,
  `core_get_memory`) return nothing when the core's functions are null. The core's last errors
  (its error-level log lines and error messages; Manic shows no on-screen messages and its log
  monitor is off) are kept in `runloop.c` (`manic_core_errors_*`, cleared when a core loads) and
  go with `LibretroDidShutdownNotification` as its object (`LibretroCore.m` `shutdownCallback`);
  `PlayViewController` shows them in a "Game closed" alert once the game screen is gone. Tests:
  `CoreSource/tests/core_stop/run.sh` (Linux, gcc + clang, ASan/UBSan, TSan): the error list,
  the helpers and the callback, and the build-94 code must still crash the same way. Run them
  after touching any of it.
- **Game log (RetroArch fork, from the RES fix build):** a text file the owner can send from the
  Files app: On My iPhone > Manic EMU > Logs (the app's name on the phone is "Manic EMU",
  `CFBundleDisplayName`; with the App Store Manic EMU installed too, ours is the folder with Logs).
  `game-log.txt` starts over the first time RetroArch starts in a launch (a game, or a look's
  preview in `ShaderInfoView`), and the one before becomes `game-log-previous.txt`: after a freeze
  and a force-close, the frozen launch's log is `game-log.txt` until a game is started again,
  then `game-log-previous.txt`. Written by
  `runloop.c` (`manic_game_log*`): the core's messages (info and up, from `libretro_log_cb`),
  RetroArch's own (`RARCH_LOG/WARN/ERR` in `verbosity.c`, written before their checks because
  RetroArch's log is off in the app), the frontend's steps (`ui_cocoatouch.m`: load game, load
  state, reload, pause/resume, stop, shader; `LibretroCore.m`: app/build/phone line, DS layout,
  core stop), the app's notes (`-[LibretroCore logGameNote:]`, from `PlayViewController`: DS
  setup and resolution changes) and a status line every 5 s while a game runs
  (`manic_game_log_heartbeat`, after `runloop_iterate` in the draw observer: frames shown, the DS
  3D count, video driver). Set up in `startGameLog` (`LibretroCore.m`) before RetroArch starts;
  nothing is written before that. Each line is flushed at once (survives a crash or force-close);
  over 200 lines a second are counted, not written; at 2 MB the file starts over. Its lock is a
  leaf lock: nothing called under it may log. Tests: `CoreSource/tests/core_stop/run.sh` (the
  `game_log_test.c` part, plus checks that each hook is where it should be).
  From the DS fix build (Dec 16), a timing line every 5 s after the status line ("timing (5 s):
  core run N times, X ms on average, longest Y; video frame ...; sound write waited ...; sound
  buffer A-B% full; U underruns (M ms of silence); sound driver coreaudio; phone heat
  normal/fair/serious/critical[, Low Power Mode]"), from `manic_timing_*` in `runloop.c`: the time
  around `core_run()` (includes the video frame and sound writes the core makes inside it), around
  the video driver's frame (`video_driver.c`: drawing + waiting for a screen buffer) and the sound
  driver's write (`audio_driver.c`: waiting for room), the buffer's fill before each write (only
  with rate control on), and underruns reported by both CoreAudio drivers' playback
  (`manic_timing_audio_underrun`, two atomics; declared in `audio_driver.h`). No line when nothing
  ran. `rarch_start_draw_observer` starts it over (`manic_timing_reset`), since a pause doesn't
  stop the sound driver and its underruns meanwhile aren't the game's (a few right after a start
  or resume are normal). `fastForward:` logs "fast-forward at R" / "fast-forward off". The iOS
  build's sound driver is **`coreaudio`** (`audio/drivers/coreaudio.c`; checked in build 365: `LibretroConfig.xcconfig` defines
  HAVE_COREAUDIO3 for the Mac only, so these notes were wrong until Jan 1 2027). It and the microphone (`coreaudio_mic.m`,
  `microphone_driver.c`) when iOS stops them: `CoreSource/tests/sound/run.sh`. The Mac's driver, which this app doesn't contain
  (`coreaudio3.m`), got two fixes in its ring buffer: after an underrun the rest is silence (upstream's `continue` in
  a do-while(0) left the loop, so the rest kept old sound) and `rb_len` is an acquire load (was
  relaxed: ThreadSanitizer reports a race). Tests: `CoreSource/tests/timing/run.sh` (the line's
  text and timing, the ring buffer alone and with a writer and a reader thread, ASan/UBSan, TSan,
  TSan on the old ring buffer must find the race; hook checks; `audio_driver.c` syntax).
- **DS core timing line (Sharper Motion build, Dec 18; owner: DS 2x+ stays at 30 FPS with 120 Hz off, FSR on and JIT
  on, Blue Rescue Team):** melonDS DS logs every 300 frames (info level, so it's in the game log) "timing (300 frames):
  whole frame, emulation (NDS::RunFrame), of which waiting for 3D captures (GLRenderer::GetLine's map,
  `ManicCaptureWaitNs`), drawing + hand-over (RenderState::Render), of which read-back start / read-back wait / frontend
  copy (own context), sound; renderer, scale, JIT (the console's)": `render/manic_timing.hpp`,
  `CoreState::LogManicTiming`. Next: read the owner's log and fix the part that takes the time.
- **DS shared frames (branch `claude/ds-shared-frames`, Dec 19; owner's game log of build 215, Blue Rescue Team at 3x, JIT
  off, 120 Hz on: emulation 1.4 ms, "read-back start" 20-35 ms a frame, worse in fast-forward; the FPS counter showed 26-28 at
  2x+ and fast-forward couldn't raise it, the owner's screen recording):** on iOS `glReadPixels` into a pixel buffer waits for
  everything the GPU has queued. The own-context path now flips each frame into one of two shared frames
  (`OpenGLRenderState::OwnFrame`, `PresentSharedFrame` in `render/opengl.cpp`), sets a fence, and hands over the previous
  frame once its fence has passed (`glClientWaitSync`). On iOS a frame is a texture over an IOSurface (CoreVideo
  `CVPixelBufferCreate` 32BGRA + `CVOpenGLESTextureCacheCreateTextureFromImage` on `OwnGl::NativeContext()`), which the CPU
  reads directly (`CVPixelBufferLockBaseAddress`, its own pitch); the core links CoreVideo and CoreFoundation. Since a BGRA
  frame stores B, G, R itself, the screen shader drops `MANIC_READBACK` in shared mode (`_ownShared`). If the cache, the
  pixel buffer, the framebuffer or the first blit fails, plain textures read back at hand-over (logged). Game log line: "Frames
  for the frontend: WxH, shared with the CPU (IOSurface), no read-back" (or "textures read back when handed over"). Linux:
  the old pixel-buffer path unless `MELONDSDS_TEST_SHARED_FRAMES=1`; `CoreSource/tests/gl/run.sh` runs every own-context
  check both ways (shared frames as plain textures with rows padded to 64 bytes) and checks which path each took.

- **Slim + Shortcuts build (branch `claude/slim-shortcuts`, owner Dec 19: "1, 2, 5, 6, 7 ... Make this one build"):**
  - Stripped binaries: `build-ipa.yml`'s Package step runs `xcrun strip -x` on every Mach-O before the ad-hoc signing
    (exports stay: the cores' `retro_*`, `retro_manic_game_frame_count` are checked; LC_UUIDs don't change, so the Azahar
    UUID checks still match) and uploads the unstripped binaries as the `ManicEmu-QoL-symbols` artifact for crash reports.
    Installed size 190 -> 140 MB, IPA 79 -> 71 MB (build-243).
  - English only: the same step deletes every `*.lproj` except `en`/`Base` in folders that have `en.lproj` (app root,
    HXPhotoPicker, KeyboardKit). The development region is `en`.
  - Auto Backup (`ExtraKey.autoBackup`, on by default, Settings > Library, `QoLAutoBackup.swift`): when a game screen closes
    (`PlayViewController.viewDidDisappear`, 3 s later), at most every 30 min (UserDefaults `QoLAutoBackupLast`), not under
    1 GB free: `ShareManager.writeBackup` (shared with Back Up Saves; files hard-linked into the staging folder where
    possible) with `newestStatesOnly` (each game's newest manual + newest auto state) and deflate, into
    `Documents/Backups/Auto Backup <time>.zip`, keeping the newest 5.
  - Siri & Shortcuts (`QoLShortcuts.swift`, iOS 17+): App Intents "Play Game" (`QoLGameEntity` from the library,
    `EntityStringQuery`) and "Continue Playing", both `openAppWhenRun` and through `launchPendingGameWhenReady`; an
    `AppShortcutsProvider` with Siri phrases; `updateAppShortcutParameters` at `sceneDidBecomeActive`.
  - Built-in cheat list (`QoLCheatList.swift`): Cheat Codes > search > Built-in Cheat List (DS/GBA/GBC/GB). libretro-database's
    cht file names are bundled (`System.core/Cheats/<repo>.txt`, 7,176 names, 304 KB, from 2e90a30 by
    `CoreSource/tests/cheats/make_lists.py`), matched with `CoverNameMatch.candidates`, the file fetched from
    raw.githubusercontent.com, parsed (cheatN_desc/code), and the ticked cheats added off, typed by
    `AddCheatCodeView.checkCheat`. Checks: `CoreSource/tests/cheats/check.py <libretro-database checkout>`.

- **UI pass (branch `claude/ui-pass`, owner Dec 20: "1,2,4,5" + "Add 3"):** home's middle tab is **Saves**
  (`QoLSavesViewController`: Back Up Now, Restore Backup, Auto Backup switch, the zips in Documents/Backups with
  restore/share/delete (`QoLRestoreBackup.restore(zipAt:)` copies first), games with save states -> `SaveStateListView`, a
  picked state starts the game; reloads on GameSaveState changes and `.QoLBackupsChanged`). The tab enum keeps its name
  `.imports` (HomeTabBar shows "Saves" with tray.full). Import is a sheet (`QoLImport.show`) from the + button on Games
  (`GamesNavigationView.importButton`) and wherever the app posts `HomeSelectionChange` with `.imports` (HomeViewController
  catches it; `.games` closes the sheet). Dark text: `LabelSecondary` dark #A6A6AD (was #8F8F92), `LabelTertiary` dark
  #7C7A85 (was #403E46). `ASSheetView` mask in dark mode 0.65 (first sheet), 0.35 (stacked; was clear). Game menu while
  playing (`GameOptionsView`, scene .gaming): 68 pt rows, 30 pt icons. OLED Black (Settings > Look & Sound,
  UserDefaults `QoLOLEDBlack`, `QoLAppearance.oledBlackAtLaunch`): `BackgroundPrimary`/`SideList` dark #000000 from the
  next launch (DarkModeKit colors are made once).

- **What's New (app, from the changelog build):** Settings > App > What's New lists this fork's
  builds and their changes, newest first (`QoLChangelog.entries` in
  `Business/Settings/Views/WhatsNewView.swift`); the row shows the running build number. 5 s after
  launch (`GamesViewController.viewDidLoad`; not when opened from a game link or while a game
  runs, then at a later launch), a toast "Build N · What's New is in Settings > App" shows once per
  new build (UserDefaults `QoLWhatsNewLastSeenBuild`). N = CFBundleVersion minus 1000 (the release
  IPA says 1000 + N, SideStore's copy N). **Every build that ships gets an entry:** the first entry
  has `build: nil` (shown as the running build); before adding a newer one, write the published
  build number into it. Plain words, a line or two per change (the owner reads it on the phone).
  Upstream's What's New text (`WhatsNew-*.strings`) stays unused.
- **120 Hz option (from the 120 Hz build, branch `claude/120hz`):** Settings > Play > 120 Hz
  (`ExtraKey.highRefreshRate`, off by default; listed only when `UIScreen.main.maximumFramesPerSecond
  > 60`). The Info.plist has `CADisableMinimumFrameDurationOnPhone` (without it an iPhone app stays
  at 60 Hz). The game loop is paced by the screen (vsync) and the sound, so at 120 Hz each frame of
  a ~60 fps game must be shown twice (swap interval 2: the Vulkan driver repeats the frame, and
  `gl2_frame` now does too on iOS, `gl->manic_swap_interval`); shown once, frames come out uneven
  (the simulation: 33 of 42 uneven). `manic_refresh_tick` (`ui_cocoatouch.m`, from the draw
  observer before each frame) measures the screen every 0.5 s of normal play and sets swap
  interval 2 + `video_refresh_rate` 120 while the screen shows frames at 120 Hz, else 1 + 60
  (`manic_refresh_apply`, `RARCH_DRIVER_CTL_SET_REFRESH_RATE`: the sound's rate control gets the
  same 60 a second either way). Measured by MoltenVK's frame present times
  (`VK_GOOGLE_display_timing`, an optional device extension; `vulkan_common.c` collects them after
  each present, `manic_vulkan_take_present_stats`; a gap of one 8.3 ms refresh only exists at
  120 Hz) and, with the option on, a CADisplayLink asking iOS for 120 Hz (its interval: what iOS
  gives, 60 in Low Power Mode). Decisions in `gfx/manic_refresh.h`: down at once, up after two
  windows in a row, after going down it rests at 60 (4 s, doubling, up to 30 s) and then tries again. Since Dec 31
  (unbuilt) it also counts frames a second: a window with 8.3 ms gaps but well under 120 frames a
  second (missed refreshes, suspected when a notification shows) goes down too, unless the game
  itself needs 13 ms or more a frame (`manic_timing_take_busy_us`). Simulated: with 10-50% of
  refreshes missed, about a second slow, then 60 FPS (was slow for the whole notification). Not
  proven on the phone. With the option
  off the measuring is a safety net: whether iOS runs the game screen at 120 Hz unasked now that
  the app may isn't known. OpenGL (DS 2x-4x) has no present times, so it always runs at 60 Hz
  (swap 1) and never asks for 120 (from the DS fix build, Dec 16; `manic_refresh_update_link` and
  `manic_refresh_tick` check `manic_refresh_is_vulkan()`). Before, with the option on, the display
  link's 120 Hz was taken on trust for OpenGL too and each frame was shown twice; the owner saw DS
  2x and up at 30-36 FPS with choppy sound and flicker (Dec 16), which is what that does if the
  OpenGL screen stays at 60 Hz. (If iOS ran OpenGL at 120 Hz unasked, DS 2x-4x frames would be
  uneven; nothing can measure it.) AirPlay: no display link (it measures the phone's screen);
  Vulkan measures the TV's frames, OpenGL is taken as 60. Reset to 1/60 at each `loadGame` and at
  `stop`; only for games Manic set up (`setHighRefreshRate:` before each load and on changes).
  The FPS counter adds "· 120 Hz" (and "· 60 Hz" while the option is on); game log lines start
  "120 Hz". Tests: `CoreSource/tests/refresh/run.sh` (Linux: the header; the controller and the gl2
  block extracted and run in a simulated phone: 60/120 Hz, Low Power Mode, iOS at 120 unasked,
  AirPlay, OpenGL (60 Hz with the option on, also after a Vulkan game at 120), fast-forward,
  pauses, heavy frames; the Vulkan collector with a stand-in for MoltenVK 1.2.8's history;
  ASan/UBSan, TSan; hook checks). Run it after touching any of it.
- **3DS texture filter (from the texture filter build, branch `claude/texture-filter`):** game menu
  and game settings > Texture Filter, Azahar games only (`GameOption.azaharTextureFilter`, right
  after `fpsCounter`; the enum's last case until build-152 added the switches): Off, Bicubic, ScaleForce, xBRZ, MMPX (`GameOption.AzaharTextureFilter`). It's
  Azahar's `citra_texture_filter`, kept in the game's own Core Settings store (Prefference
  `.coreOptions`, per game; read merged with the 3DS-wide store, `SpecialCoreOption.storedCoreConfigs`),
  so the Core Settings screen shows the same; the boot path (`SpecialCoreOption.resolvedCoreConfigs`) already applies
  it, and a change applies at once (`updateRunningCoreConfigs`; the core compares the filter every
  frame in `RasterizerCache::TickFrame` and rebuilds its texture cache). Filters only run when the
  core enlarges textures (Resolution 2x-4x; `Surface::Upload` at `res_scale != 1`). Left out:
  Anime4K (the core says OpenGL only). The shipped core lists "xBRZ" but its parser
  (`LibRetro::ParseCoreOptions`) only takes "xBRZ freescale", so `runloop.c`
  (`manic_core_variable_value`, in GET_VARIABLE) hands that core "xBRZ freescale" for "xBRZ",
  only for its exact LC_UUID. Tests: `CoreSource/tests/texture_filter/run.sh` (the UUID, the option
  values and the parser's compared names read from the shipped binary; the block on its real Mach-O
  header; the app's values and enum position).
- **Core Settings, per game and per system (fixes branch `claude/fixes`):** a game's Core Settings
  are the system's (all games of its type, `.coreOptionsKey(gameType:)`) with the game's own on
  top (`SpecialCoreOption.storedCoreConfigs`, used at game start by `resolvedCoreConfigs`), as the
  Core Settings screen shows them. Upstream read them with `getPrefference(..., bestEfforts: true)`,
  which returns the game's store whole if it exists, so one setting of a game's own dropped all
  the system's for that game.
- **GET_VARIABLE copies (fixes branch):** the values the app hands cores through GET_VARIABLE
  (DS/3DS layouts, WFC DNS, PSP server) were `strdup`'d at every request and never freed (a few
  dozen bytes per settings change). `runloop.c` `manic_variable_copy` keeps one copy per key,
  freed when the key is asked again (cores copy the value at once: melonDS DS `ParseConfig`,
  Azahar `FetchVariable`). Test: `CoreSource/tests/variables/run.sh` (ASan/LeakSanitizer).
- **Combined build (owner, Dec 12: "Merge all of those into one build"; branch `claude/backup` =
  `claude/fixes` + `claude/menu-screenshot` + `claude/haptics` + `claude/resume` + backup, each
  branch on the one before):**
  - Screenshot on top of the game menu: `GameOption.defaultGroupAndSort` puts `.screenShot` in its
    own first group (`screenShotOnTop`). A menu order saved before is shown with it moved to the top
    until an order is saved or reset in this build (UserDefaults `QoLMenuScreenShotOnTop`, set by
    `GameOptionsSortView`); from then on the saved order is used as it is.
  - Haptics: DeltaCore's `ButtonsInputView` and `ThumbstickInputView` call `prepare()` when the
    style is set and after each tap (the first tap no longer waits for the Taptic Engine). Owner
    turned down a strength setting and a release tap.
  - Resume Games (`ExtraKey.resumeGames`, on by default, Settings > Play): `PlayViewController.quit`
    saves an auto save state first (`saveResumeStateIfNeeded`, libretro games, not in hardcore or
    safe mode; at most 4 s, then it closes anyway; `isSavingResumeState` ignores a second quit),
    then `closeGame` (upstream's quit). `startGame` asks Continue / Start Fresh when the game's
    newest auto save state is from its current core (`resumeState(for:)`), then starts with that
    state through the normal `loadSaveState` path. Auto save states are capped at
    `R.Numbers.AutoSaveGameCount` as before.
  - Back Up Saves (Settings > Library): `ShareManager.backupSavesAndStates` copies each game's save
    (`gameSaveUrl`; 3DS: its save folder) and save states (+ thumbnails) into
    `Saves/<system>/<game>` and `States/<system>/<game>` under ShareWorkSpace/Backup, zips it
    (ZIPFoundation) and opens the share sheet. Export only; nothing restores from it.
  - Already in upstream Manic (nothing built): per-game haptic styles, library search, "last
    played" sort.
- **FSR switch (owner asked Dec 13; branch `claude/fsr-switch`, from main = build-141):** game menu >
  FSR (`GameOption.fsrToggle`, the enum's last case when added, right after Shaders; a switch, per game; only
  for libretro games on slang looks, i.e. every system this build ships). On: the game's own look
  becomes `default/slang/upscale/FSR.slangp` and the look it had of its own is kept in UserDefaults
  `QoLFSRPrevious.<gameId>` ("<none>" = it used its system's or the global look). Off: that look
  comes back (or the game's own look is removed); if FSR would still apply through the system's or
  global look, the game gets Original (""). While playing it applies at once
  (`PlayViewController.updateShader`, which also redoes the upscaler layout) and closes the menu.
  Same build, more game-menu switches (owner, Dec 13: "Add it all"; all after `fsrToggle`, in this
  order): `highRefreshToggle` (Settings > Play > 120 Hz's key, ProMotion only, game menu only),
  `textureFilterToggle` (3DS: Off <-> last filter, UserDefaults `QoLLastTextureFilter.<id>`,
  ScaleForce at first), `highResToggle` (DS/3DS: 1x <-> last higher, `QoLLastHighRes.<id>`, 2x at
  first; goes through `performResolution` like the Resolution item) and `batterySaver` (per game,
  game menu only: keeps resolution, own look and the 120 Hz setting in `QoLBatterySaver.<id>`,
  sets 1x + Original + 60 Hz; off puts them back). Mute already existed: the Volume item is a
  switch.
- **Trim (branch `claude/trim`, Dec 13, owner: "Find more bloat to get rid of"):** `System.core/Extras.db`
  (25 MB, game metadata) and `Games.db` (4.6 MB, MobyGames links) are gone: both are SQLCipher files
  keyed with `R.Cipher.ManicKey`, which is empty in this public build, so they could never be read
  (`GameMetadataKit`/`MobyGamesKit` already failed). The resource refresh no longer checks for
  Extras.db (`ApplicationSceneDelegate`, `ResourcesKit`), or it would refresh at every launch.
  Also gone: `System.core/PSV.keymapping` (PS Vita, unused) and `Dependencies/CollectionViewPagingLayout/Samples`
  (38 MB sample apps, not part of the package's `Lib` target). Kept on purpose: Citra.framework
  (CIA import), sounds (button clicks; library background music), Nimbus, RomPatcher, languages.
  Owner said merge, push and build it (Dec 13).
- **Free Covers (branch `claude/free-covers`, on `claude/trim`; owner asked Dec 13 for a free cover
  key):** SteamGridDB keys only come with the user's own Steam login, and a key built in would be
  public. Cover Scraping without a key now offers Free Covers: `GameCoverScrapingView.startFreeCovers`
  runs `Game.matchCover(force: true)` (libretro's Named_Boxarts through `OnlineCoverManager`, the
  matcher imports already use) for every game with no cover. Icons and banners still need SteamGridDB.

- **HDR (branch `claude/hdr`, owner asked Dec 17: "start both", HDR first, then DS read-back):**
  Settings > Look & Sound > HDR (`ExtraKey.hdr`, off by default) and HDR Brightness (`ExtraKey.hdrBrightness`:
  paper white 120/200/300 nits, Dim/Normal/Bright, tap cycles), listed only when
  `UIScreen.main.potentialEDRHeadroom > 1` (`SettingItem.screenSupportsHDR`). RetroArch's own Vulkan
  HDR code is switched on (`-DVULKAN_HDR_SWAPCHAIN` in `LibretroConfig.xcconfig`): with
  `video_hdr_enable` it picks an HDR10 (A2B10G10R10 / ST2084 PQ) swapchain format when the surface
  offers one, draws the look into an intermediate buffer and inverse-tonemaps SDR to PQ
  (`hdr.frag`; max 1000 nits, contrast 5, expand gamut on: RetroArch's defaults), or passes an
  HDR look's own output (Sony Megatron, in the downloaded slang pack). MoltenVK 1.2.8 (iPhone slice)
  has `VK_EXT_swapchain_colorspace` and maps ST2084 to `kCGColorSpaceITUR_2100_PQ` with
  `wantsExtendedDynamicRangeContent`. The game's start reads the values from retroarch.cfg
  (`PlayViewController`'s config dict); `-[RetroArch_iOS setHDREnabled:paperWhiteNits:]` changes
  them live (the driver rebuilds its swapchain when the flag changes and reads the brightness every
  frame; up to build-386 it kept the old swapchain because the size was the same, so the picture was dull or
  far too bright until the phone was turned: `vulkan_swapchain_hdr_matches`, `vulkan_hdr_follow_chain`). The game log has "Frontend: HDR: on/off ..." and "Vulkan: swapchain WxH, format N, HDR10
  (PQ)/SDR ..." (what the screen got). OpenGL (DS 2x-4x) stays SDR until the DS read-back build.
  Two crashes opening a game with HDR on, both fixed (owner, Dec 17): build-176 drew the first frame
  into `vk->main_buffer` (the HDR intermediate), which upstream only makes in the resize block at the
  end of a frame; now that frame goes straight to the screen and sets `VK_FLAG_SHOULD_RESIZE`. Build-179
  then crashed one step earlier (owner's crash report: `vulkan_filter_chain_get_preset` <
  `vulkan_init_default_filter_chain` < `vulkan_init`): upstream's HDR check there read
  `vk->filter_chain`, still NULL when the driver starts; it now reads `vk->filter_chain_default`. Its
  game log showed the swapchain itself was fine: "Vulkan: swapchain 1206x2622, format 64, HDR10 (PQ)"
  (64 = A2B10G10R10). Checks: `CoreSource/tests/hdr/run.sh`.
  Same build (owner, Dec 17: "Switch to 60/120/240"; 60/80/120 was tried first): fast-forward 2x is
  ratio 2 (120 fps, one frame per 120 Hz refresh, frame skip off; was 1.35) and 3x is 4 (240 fps,
  was 3), in `PlayViewController.updateFastforward`; 4x (5) and 5x (7) unchanged. At 3x frame skip
  stays on: RetroArch's frame skip renders at most `video_refresh_rate` frames a second
  (`video_info->frame_time_target`), which the 120 Hz controller keeps at 120 while the screen runs
  at 120, so every other frame is shown (60 Hz screen: every fourth). The audio stretcher starts from
  the same ratio (`runloop_get_fastforward_ratio`).

- **DS read-back (branch `claude/ds-readback`, on `claude/hdr`; owner: "start both", Dec 17):** melonDS DS's
  OpenGL renderer (DS 2x-4x) runs in a context of the core's own (`MANIC_OWN_GL_CONTEXT`, CMake option, on
  for iOS and passed by the core CI, which also checks the core imports `_objc_getClass`;
  `src/libretro/render/own_context.{hpp,cpp}`: an EAGLContext made through the Objective-C runtime, so no
  .mm file and the core links `objc`; EGL on Linux). glsm's SET_HW_RENDER goes to the core's own
  environment hook (`OwnEnvironment` in `render/opengl.cpp`), never the frontend, so RetroArch keeps its
  Vulkan driver for DS 2x-4x (HDR, slang looks, 120 Hz measuring). The frame is drawn exactly as for the
  frontend into the core's framebuffer, flipped with a 1:1 `glBlitFramebuffer` (flipping in the vertex
  shader changed which texel nearest sampling picks at 2x-4x: ~1% of pixels differed), read into one of two
  pixel buffers, and the previous frame's buffer is mapped and handed over as an XRGB8888 software frame
  (one frame late; the screen shader already writes melonDS's BGR order as XRGB8888 bytes under
  `MANIC_READBACK`). No frontend reset reaches that context, so `CoreState::Run` calls
  `HardwareContextReset` itself while `NeedsOwnContextReset()`. The app keeps the game's slang look at DS
  2x-4x (`PlayViewController.dsOpenGLKeepsVulkan`); switching renderers still reloads keeping the state.
  Tests: `CoreSource/tests/gl/run.sh` builds it as a third core and requires every scene at 1x/2x/4x, the
  phone layouts, live layout changes, save states loaded into it and the game frame counts to equal the
  frontend-context build one frame later, pixel for pixel, with no SET_HW_RENDER and only ES 3.0 imports
  (all pass, Dec 17). iOS core check: run 162 passed (26th try for a Mac). Not seen on a device yet.

- **Covers (branch `claude/covers`, Dec 18; owner: "I need to see cover art ... build it, merge it to main and ship it"):**
  thumbnails.libretro.com's folders are empty (Dec 2026: "Index of /" with nothing in it, every `<System>/Named_Boxarts`
  a 404), and Manic read its list of cover names from there, so no game matched (Free Covers found nothing; the app also
  cached the empty list for 7 days). Upstream Manic moved off it too (Nov 27, d7caceb: a bundled `boxarts.db` + jsDelivr).
  Now `QoLBoxArts` (end of `OnlineCoverManager.swift`) reads the names from `System.core/BoxArts/<repo>.txt` (the 3DS, DS,
  GBA, GBC and GB rows of upstream's boxarts.db, sha256 041f8c8a..., 18,616 names, 928 KB) and loads the pictures from
  `raw.githubusercontent.com/libretro-thumbnails/<repo>/master/Named_Boxarts/<file>`. Not jsDelivr: it refuses files of
  repos over 50 MB it hasn't cached (the DS repo: "Package size exceeded the configured limit of 50 MB"). Links already
  saved on games (thumbnails.libretro.com) are moved to GitHub at launch (`migrateStoredCoverURLs`, `Database.setup`).
  Matching is upstream's `CoverNameMatch` (word sets, score above 70) plus: accents ignored, spacing-only differences
  match ("Fire Red" = "FireRed", "the"/"version" left out), a one-word box title never matches a longer name, scene
  numbers ("0001 - ") ignored, demos/prototypes last, USA > World > Europe on ties. Its Python twin and checks:
  `CoreSource/tests/covers/run.sh` (28 names, 6 covers fetched from GitHub; keep `match.py` the same as the Swift).
  **Dec 27: links are pinned.** libretro-thumbnails keeps renaming files on master (495 of our names were a 404 there), so
  `QoLBoxArts.revisions` holds, per repo, the commit whose Named_Boxarts is exactly our list. 94 names are git symlinks
  (GitHub serves those as text): `System.core/BoxArts/links.txt` maps them to the real file. Saved "master" links are
  moved at launch. New lists = new commits + new links.txt, together.
  Same branch: the skin parsing fix from upstream DeltaCore 003a87e (`ControllerSkin.parsedRepresentations`: an unknown
  key next to known display types no longer drops the skin's layouts).

- **ROM hack covers (branch `claude/hack-covers`, on `claude/covers`; owner, Dec 18: "Frame with name banner, build it
  after covers ship"):** when a game's name matches no box, `MatchOperation.main` runs `QoLHackCover.coverFromRom`
  (end of `OnlineCoverManager.swift`) on its own thread: (1) the ROM's CRC32 (files up to 512 MB, not 3DS) in
  `System.core/BoxArts/<repo>.ids.txt` (No-Intro/libretro-database: `code<TAB>crc<TAB>name`, made by
  `CoreSource/tests/covers/make_ids.py`) = a retail dump under another name: its plain box as `onlineCoverUrl`;
  (2) else the header's game code (GBA 0xAC, DS 0x0C, 3DS NCSD partition 0's NCCH product code at +0x150) = a ROM
  hack: the base game's box (USA/World/Europe first) drawn with a gold frame and a black bottom banner with the game's
  name, stacked (`render`; a series word like POKEMON small on top, else the words split in half), saved as the game's
  `gameCover` (JPEG) with the base box's URL in extras `qolHackCoverBase`; renaming the game (GameInfoDetailView)
  redraws it (`redrawAfterRename`); (3) GB/GBC (no codes): the header title ("POKEMON RED") as a name. Only games with
  no cover at all; Free Covers runs it for the library. (4) A Pokémon hack with its own header (Polished Crystal: title
  "PKPCRYSTAL", code PKPC): a version word in its name, file name or GB title picks the base box
  (`pokemonBaseBox`, table `pokemonVersions`; only when a name says poke/pkmn or the GB title starts PK/PM; short words
  like Red/Black/X whole-word only). Checks: `pokemon.py` (the table's files are in the lists, 15 hack names). Checks: `CoreSource/tests/covers/run.sh` (check_ids.py: codes,
  CRCs and titles to boxes; banner.py: the banner's name cleanup and line split, Python twins of the Swift).

- **Sharper Motion (branch `claude/sharper-motion`, on `claude/hack-covers`; owner, Dec 18: "Sharper motion make it a
  toggle"):** Settings > Play > Sharper Motion (`ExtraKey.sharperMotion`, off by default, ProMotion only, under 120 Hz) and
  the game-menu switch `GameOption.sharperMotionToggle` (the enum's last case, after `batterySaver`). RetroArch's black frame
  insertion at 120 Hz: `manic_refresh_apply` (`ui_cocoatouch.m`) sets swap interval 1 + `video_black_frame_insertion` 1 +
  `video_bfi_dark_frames` 1 instead of swap interval 2 while the 120 Hz controller has measured 120 Hz, the driver is Vulkan
  and `manic_bfi_wanted` (`-[RetroArch_iOS setSharperMotion:]`, set before each game and on changes; it switches at once
  while at 120 Hz). RetroArch's rate control divides the refresh by (BFI + 1) x swap interval, so it stays 60 a second.
  `vulkan_frame` already skips BFI in fast-forward, slow motion, pause and the menu; at 60 Hz (Low Power Mode) it's off.
  The app asks for 120 Hz while it's on (`PlayViewController.highRefreshRateEnabled` includes it); Battery Saver turns it
  off and back on like 120 Hz. Tests: `CoreSource/tests/refresh/run.sh` (`sharper_test.c`: the real `manic_refresh_apply`
  and `_reset_for_load`, extracted).

- **Widgets (branch `claude/quirky-shannon-kx5g64`, owner asked Dec 18: "Both + Lock Screen"):** a WidgetKit
  extension, `ManicWidget.appex` (target `ManicWidget`, `Sources/Tools/QoLWidget/ManicWidget/`, settings in
  `Resources/ManicWidgetExtension.xcconfig`: includes Config-Base for the bundle ID/version, links nothing of
  the app's, iOS 17+), embedded in `ManicEmuSideload` only. Continue Playing (`QoLContinuePlaying`: small,
  medium, Lock Screen circular/rectangular/inline) and Recent Games (`QoLRecentGames`: medium 4, large 8).
  Taps open `manicemu://launch/<id>` (the "Copy game link" URL; `manicemu://widget` only opens the app);
  While a game runs, a game link goes to `PlayViewController.switchToGame(id:)`: the same game does nothing (the
  app comes back to it); another game closes the running one like the menu's Quit (closing a screen open over
  it first; Resume Games saves its spot), then starts the tapped one from `viewDidDisappear` (`onClosed`, through `launchPendingGameWhenReady` like any game link). Build-206
  ignored such links, so a tap with a game still open in the background went back to that game (owner, Dec 22).
  App icon quick actions (owner, Dec 22, same build as that fix): `QoLWidgetWriter.updateQuickActions` sets
  `UIApplication.shared.shortcutItems` to the last 4 games (type `QoLPlayGame`, userInfo `id`) at every refresh,
  App Group or not; `ApplicationSceneDelegate` handles them (`windowScene(_:performActionFor:)`, and
  `connectionOptions.shortcutItem` at a cold start) through `openGameLink`, the same path as game links (skipped before the first unlock: the library is a throwaway list then). Combined with `claude/library-safety` (Dec 23, owner: "add in and combine"). Data: `QoLWidgetWriter` (app) writes `QoLWidget/games.json` + covers (`cover-<sha>.jpg|png`,
  480 px, named by content so a new cover changes the JSON) into the App Group container at game start
  (`updateLatestPlayDate`), `sceneDidBecomeActive` and `sceneDidEnterBackground`, and calls
  `reloadAllTimelines` only when the JSON changed. `QoLWidgetShared.swift` (both targets) finds the group in
  the bundle's own `embedded.mobileprovision` (prefix `group.aoshuang.manicemu`), then tries the plain names.
  **App Group on an unsigned IPA:** SideStore reads entitlements from the binaries (`MachOParser`), registers
  `group.aoshuang.manicemu.<TEAMID>` for each bundle declaring `group.aoshuang.manicemu`
  (`FetchProvisioningProfilesOperation.updateAppGroups`), and SideSign signs with the profile's entitlements
  filtered to the keys the binary declares (+ application-identifier, team-identifier, get-task-allow:
  `CodeSignerAPI.prepare`). So `build-ipa.yml`'s Package step ad-hoc signs inside out (frameworks, dylibs,
  JITEnabler with nothing; the widget and the app with only the App Group: `QoLApp.entitlements`,
  `ManicWidget.entitlements`) and fails if either lacks it. Before this the IPA had no signature at all.
  Each extension is one more free App ID (3 now: app, JITEnabler, widget; choose "Keep App Extensions
  (Register App ID for Each Extension)"). ipa-signer's source has no `version`, so SideStore treats it as v1
  and skips its permission check (`VerifyAppOperation`, `isSourceAtLeastV2`); if the source ever gets
  `"version": 2`, `appPermissions.entitlements` must list `com.apple.security.application-groups`. Check an
  IPA's entitlements on Linux: read the LC_CODE_SIGNATURE superblob's type-5 blob of each main binary.

- **Dynamic Island, Restore Backup, Auto Cool-Down (branch `claude/island-backup-cool`, from main = build-215; owner,
  Dec 19: "Dynamic Island, then back up, and auto cooldown. All in one build"):**
  - Dynamic Island (`ExtraKey.dynamicIsland`, on by default, Settings > Play, iOS 16.2+): a Live Activity
    (`QoLGameActivityAttributes` in `QoLWidgetShared.swift`; drawn by `GameActivityWidget` in the ManicWidget extension;
    app side `Tools/QoLWidget/QoLLiveActivity.swift`). Starts in `PlayViewController.viewDidLoad`, ends in
    `viewDidDisappear` (and leftovers at `sceneDidBecomeActive` with no game open). Session play time counts up while the
    phone's own scene is active and freezes ("Paused") on `willDeactivate` (Manic pauses the game then). Cover: a 160 px
    JPEG `island-<hash>.jpg` in the App Group's QoLWidget folder (the widget writer leaves `island-*` alone). Taps open
    `manicemu://widget`. Info.plist: `NSSupportsLiveActivities`. No entitlement, no extra App ID.
  - Restore Backup (Settings > Library, `QoLRestoreBackup.swift`): unzips a Back Up Saves zip, matches folders to games
    by the manifest's game ID, else `<system short name>/<game name>` (pre-manifest backups); confirms with counts; saves
    replace `gameSaveUrl` (3DS: only when it resolves to `.../data/00000001`), the old one moved to
    `Documents/Before Restore/<time>/<folder>/` first, identical ones skipped; states are added unless a `GameSaveState`
    with that name exists (name, kind, date, core from the manifest; old backups: the file name, its time prefix, manual,
    the game's core). Refused while a game runs. Back Up Saves now writes `manifest.json` (`QoLBackupManifest`).
  - Auto Cool-Down (`ExtraKey.autoCoolDown`, on by default, Settings > Play, `QoLCoolDown.swift`): checks every 5 s and on
    `thermalStateDidChangeNotification` while a libretro game runs. Serious/critical: DS/3DS at 2x+ go to 1x
    (`PlayViewController.applyCoolDownResolution`, not saved on the game; the FSR layout follows `coolDownResolution`) and
    `highRefreshRateEnabled`/`sharperMotionEnabled` read false while `QoLCoolDown.isCooling`. Back after 2 minutes at
    nominal/fair. Waits while the game menu is open or the app is in the background. A resolution the player picks
    meanwhile (`PlayViewController.updateResolution`, the menu path) cancels the restore. Game log: "Auto cool-down: ...".

- **Quick Save + play stats (build-253, branch `claude/quicksave-stats`, owner Dec 20: "4 and 5"):** Settings > Gameplay >
  Quick Save Button (`ExtraKey.quickSaveButton`, on by default): a "Save" pill at the top middle of the game screen
  (`PlayViewController.updateQuickSaveButton`, libretro games, not in hardcore); tap = `saveState(.manualSaveState)`, long press
  (0.6 s) loads the newest manual state through `loadState`. Shown/hidden live through `FPSCounterChange`. Play stats
  (`QoLPlayStats.swift`, UserDefaults `QoLPlayStats` = [game id: [yyyy-MM-dd: seconds]], 60 days kept): added at the same
  120 s tick as `totalPlayDuration` (`calculatePlayTime`); `GameInfoDetailView` shows "This week X · Last 30 days Y" under the
  total (empty until played in this build).
- **Settings groups (build-257, owner Dec 20: "clean up the settings page ... drop menus ... compact and then expands"):**
  `SettingsListView.SectionIndex` = top, gameplay, display, appearance, controls, saves, system, app, bottom. Each group's
  row 0 is its own row (icon, name, one-line list of what's inside, chevron down/up); tapping it opens the group and closes
  any other (`expandedSection`, nil at start). Item rows are `items[section][row - 1]`; `reloadCell` only touches an open group.
  The game menu's 120 Hz / Sharper Motion texts name Settings > Display & Performance.
- **Resume on leaving + game links (build-262, branch `claude/widget-resume`; owner Dec 20: a widget tap after a long time
  in the background showed "Continue?" with a 2-day-old spot):** iOS had closed the suspended app, and the only resume state
  was the last quit's. Now `saveResumeStateOnLeaving` (scene `willDeactivate`, before the pause; at most every 30 s; a
  `UIBackgroundTask`) saves the auto state while the game is still on screen (the snapshot reads the GPU, which iOS doesn't
  allow in the background). `PlayViewController.continueWithoutAskingOnce`, set by `launchPendingGameWhenReady` around
  `handleTapAction` (synchronous) and read once at `startGame`, makes widget taps / game links / Siri start from the resume
  state without the alert; library taps still ask.
- **CI caches (owner Dec 20, "safest options"):** `build-ipa.yml` keeps the R.swift 7.8.0 binary (`/tmp/rswift-bin`, rebuilt if
  it doesn't run) and `build/SourcePackages` (key: hash of Package.resolved) with actions/cache; the app is still compiled from
  scratch (DerivedData caching was offered and left out as not risk-free). Separate compile checks are skipped from now on:
  a failed real build publishes nothing. Builds take ~20 min (15.7 compile, 3.5 R.swift before the cache).
- **Keep Game Open (build-266, branch `claude/keep-open`; owner Dec 20: iOS closes the app after ~20 min in the background,
  "leave out 3DS"):** Info.plist `UIBackgroundModes` + `audio`. `QoLKeepAlive.swift`: at scene didEnterBackground with a game
  open (`PlayViewController` observer) and `ExtraKey.keepGameOpen` on (default), an AVAudioEngine loops a silent buffer with
  the session at Playback + mixWithOthers for up to 1 hour (`limit`), and the Kingfisher memory cache / URLCache memory are
  let go; willEnterForeground stops it and restores RetroArch's category (Ambient with Respect Silent Mode, else Playback;
  options as in `ui_cocoatouch.m` loadGame); game closed stops it. Whenever the app is in the background without keep-alive
  (switch off, the hour up, no game: `ApplicationSceneDelegate.sceneDidEnterBackground`) the category is set to Ambient, since
  RetroArch's Playback session plus the audio mode could otherwise keep the app awake. The 3DS resolution drop while away was
  offered and turned down. Game log: "Keep Game Open: ...".
- **Library safety (build-290; owner's library was wiped Dec 23: the phone died and Siri started the app before the first
  unlock):** before the first unlock after a restart, app files and UserDefaults can't be read. Upstream then deleted the Realm
  database, and `ResourcesKit` deleted `System.bundle` and couldn't unpack it again (no keymappings: RES / FF crashed in
  `StandardGameControllerInput.input(for:)`; no default skins). Now `QoLDatabaseSafety` never deletes the database: unreadable =
  left alone (in-memory list for that launch), broken = moved to `Documents/Library Problems/` and a copy
  (`Library/Realm/Backup/`) is used; `Documents/Logs/library-log.txt`. `ApplicationSceneDelegate` waits for
  `protectedDataDidBecomeAvailable` before launching, and `ResourcesKit` writes `.qol-unpack-complete` (missing = unpack again).
- **Safety items (build-290):** backups hold `library.realm` (Restore Backup on an empty library stages it, applied by
  `applyPendingRestoreIfAny` at the next start); `QoLBackupFolder` copies backups to a folder outside the app (security-scoped
  bookmark); RetroArch writes saves to `<path>.manic-new`, then renames (`file_stream.c`, `save.c`); quick load keeps an auto
  state first; Siri entities are empty before the unlock; Free Covers clears `onlineCoverUrl`s whose picture never downloaded.
- **Loading spinner (build-290):** ProHUD's `Alert { }` shows a moment later (a Task), so a `hideLoading` in the same turn as
  `makeLoading` found nothing and the spinner stayed up for good (Restore Backup). `makeLoading`/`hideLoading` track that now.
- **DS states from another version (build-290, `QoLStateVersion.swift`):** a Europe state (APHP) in the USA ROM (APHE) loaded,
  then froze at the next area and replaced the in-game save. The state has the ROM header's copy in main RAM (0x027FFE00): game
  code + revision are compared with the ROM's at import (refused) and at load ("Load Anyway"). States are RASTATE, usually RZIP.
- **No GitHub Mac, Dec 23 21:58 to Dec 25 11:15 2026:** about 37 hours, about 150 tries over runs 278-290; every macOS label
  (also `macos-26`, `macos-26-intel`, `macos-15-intel`, one try each on Dec 24 16:22, branch `claude/mac-probe`) got "not
  acquired". Cause unknown; githubstatus showed nothing. GitHub drops a try after exactly 15 minutes. The iOS 27 SDK seems to be
  needed only for foldable iPhones (UIHinge, `Duo*`), so building with Xcode 26 is possible in principle (not tried).
- **Building without the iOS 27 SDK (branch `claude/any-mac`, Dec 25; owner: "3 and 4 build"):** `IOS27_SDK` (Config-Base.xcconfig,
  `OTHER_SWIFT_FLAGS[sdk=iphoneos27*]`) guards the only iOS 27 types: UIHinge/UIHingeInteraction (a stand-in struct in
  `DuoHingeKit.swift`), `reservedRegions`, and `UISceneAccessory` (AirPlay's scene registration). `build-ipa.yml` has an input `mac`
  (`xcode-27` default, or `macos-26`: Xcode 26.6). macos-26 got a Mac at once while xcode-27 waited 30 minutes. Its IPA (build-296)
  was published by mistake and is what SideStore lists as 2.0.296 (Dec 25; not tested). It
  compiles and packages, but every binary differs (other SDK) and AirPlay on iOS 27 without the registration is untested: prefer
  xcode-27, use macos-26 when none is free. **Run test builds with `publish` off:** sessions can't edit or delete releases (403), and
  ipa-signer always takes the newest `build-N` by commit date.
- **Same branch:** + > Assign Skins (`ImportServiceType.assignSkins`, never stored; `QoLAssignSkins` in `QoLSavesViewController.swift`: consoles with
  their current skin -> `SkinSettingsView.show(gameType:)`); the empty library's hint shows the + button; Clear Cache keeps
  screenshots; auto saves are thinned out instead of dropping the oldest (`QoLAutoStates` in `QoLAutoBackup.swift`, newest 15 always
  stay, 50 kept; twin and checks: `CoreSource/tests/autostates/check.py`). What's New entry in. build-293 (xcode-27) checked against
  build-290: same 310 files; app, widget, Info.plists (only CFBundleVersion 1293), en strings, app-intents metadata, Assets.car (same size),
  CodeResources; System.core same content; Libretro and all cores byte-identical. App and widget keep the App Group.
- **Menus (branch `claude/any-mac`, after build-296; owner, Dec 25: "1,4,5,6"):** + on Games is a short menu now (`QoLImport.show`, `ChevronSheetView`:
  Add Games, Import a Skin, Assign Skins, Wi-Fi Transfer, Paste, Patch a ROM); the old page (`ImportViewController`, `ImportServiceListView`) is
  unused. Game menu while playing (`GameOptionsView`, scene .gaming): `GameOption.gamingBigButtons` as a pinned row on top
  (`GameMenuBigButtonsView`), left out of the list and of the header's shortcut icons; the list uses `GameOption.gamingGroups` with titles unless the
  player saved an order (Function Layout), which is used as before. **A new `GameOption` for the game menu goes into `gamingGroups` too** (else it lands
  under "More"). After a skin import `QoLUseSkin.offer` asks "Use it now?" (sets the console's skin for the orientations it supports; GB and
  GBC together). The Join Discord buttons are gone.
- **Next patch (on `claude/any-mac`, not built; collect small changes, build with the owner's OK):** toasts close with a short swipe up or a tap
  (`ToastTarget._onPanGesture`/`_onTappedGesture` in ProHUD; owner, Dec 26: couldn't swipe the What's New note away).
  120 Hz at every fast-forward speed (owner, Dec 26: "1 has 120hz the rest have 60"): `manic_refresh_tick` now also measures during fast-forward (display
  link, only up; before, a game that entered fast-forward unmeasured kept `video_refresh_rate` 60, so frame skip showed 60), and `video_driver.c`'s
  frame skip no longer drops an extra frame time on iOS (100-115 shown instead of 120 at 240-420 fps). Tests: `CoreSource/tests/refresh/run.sh`.
  Bug hunt for the same kind (stuck or not applied depending on when; owner, Dec 26), all from reading the code, none seen on the phone, Swift not compiled yet:
  120 Hz stopped for the rest of a game after two drops to 60 (now a pause or switching the option gives it its tries again); Battery Saver switched the
  global 120 Hz setting off (now `PlayViewController.isBatterySaverGame`, that game only; old saved dictionaries still put the setting back);
  held fast-forward did nothing with slow motion set, a released slow-motion button dropped fast-forward, slow motion stayed on when an online game
  started, and rotating brought fast-forward back online (`updateFastforward`, `trySlowMotionIfNeed(speed:)`, `updateSlowMotion`);
  `restorePlaybackSpeedAfterDelay` could undo a speed change made within 0.1 s; `needToLoadStatePath` survived `stop`, so the next game could load
  the last game's state; Keep Game Open's engine wasn't restarted after a sound output change or a call (`QoLKeepAlive.watchForStops`).
  "Disconnect from Nintendo WFC" on every RES press (owner, Dec 26; seen on the phone): the DS core reports its WFC status anew after a reload
  (`lastWfcStatus` starts at -1 in `core.cpp`), and the app showed any "not connected" as a disconnect; now only after a connection.
  Second bug hunt (owner, Dec 27: "Find more bugs."; saves, backups, widgets, Siri, covers, skins), also only from reading, not compiled:
  a restored or imported save was overwritten by the older resume spot (now `Game.markSaveReplaced()`, extras `qolSaveReplacedAt`; `resumeState(for:)`
  skips older auto states; **any new code that replaces a game's save must call it**); a resume spot over a minute older than the in-game save's file
  (`Game.saveFileDate`; crash, dead battery) is always asked about, also for game links; `restoreSave` puts the old save back when the copy fails;
  `QoLAutoBackup.pruneOld` also keeps the biggest one (inside and outside the app); play time and auto saves don't tick in the background (Keep Game
  Open) and auto saves not while paused; Quick Load's "kept" note only when true; Siri uses `ApplicationSceneDelegate.openGameLink` (switches games)
  and Continue Playing leaves the locked library alone; `switchToGame` waits while a spot is being saved; built-in cheats aren't added twice;
  `QoLHackCover.coverReplaced` when a cover is picked or removed; a full phone no longer gets a good library set aside.
- **3DS screen swap keeps shapes (on `claude/any-mac`, not built; owner, Dec 27: "I want the swapping to be able to work on the 3DS skin"):**
  swapping only swaps the screens' inputFrames, so on the 3DS the 5:3 top picture was squashed into the bottom's 4:3 slot and the bottom
  stretched into the top's. `ControllerSkin.screens(for:)` now fits each picture, centred and in its own shape, inside the slot it moves to
  (`ControllerSkin.swappedOutputFrame`, skin points, `controller` placement only); the touch item follows (it already takes the touch screen's
  frame), and so do Azahar's layout and touch frame (`getFrames`). Same-shape slots (DS, 1% tolerance) are unchanged. Swift not compiled yet.
  Skin side: Boro Sashiko 3DS v10 has a swap switch (`reverseScreens`, lit while swapped); in the official app swapping still squashes.
- **Phone notifications:** the session's PushNotification reported "requested" 5 times (Dec 20 and 26) and the owner got none, with
  every permission on and out of the app. Suggested GitHub mobile app > Watch > Releases for build pings.

## Installing on the iPhone
Signing and installing is a separate repo, `duhdawgg/ipa-signer`. At minute 41 of every hour
(GitHub often runs it late) it takes the newest `build-N` release here and signs it, using a
read-only token, so this repo could be private (it is public as of Dec 2026, which also makes
GitHub's standard runners free for it). Only the newest: a build that is superseded before
ipa-signer's next run never reaches SideStore, so start the next build only once the previous one
is listed. ("Newest" is by the release's `createdAt`, which GitHub sets from the commit's date.)
GitHub runs that hourly job late or not at all (Dec 10: the 01:41 and 02:41 runs were skipped,
then one ran at 03:21). Run it by hand once the build is out (owner OK'd it Dec 10): attach the
repo with `add_repo` (push access), then `gh api -X POST
repos/duhdawgg/ipa-signer/actions/workflows/manic-source.yml/dispatches -f ref=main`. It takes
under a minute; raw.githubusercontent.com may serve the old `altstore.json` for up to 5 minutes,
but the download link below works at once. (`gh release download` uses GraphQL, which
these sessions refuse: download release assets by their `browser_download_url`.)
Keep the release naming (`build-N`, one `.ipa` asset). The SideStore copy of build N gets version
2.0.N (SideStore only offers updates when the version goes up; Manic reads the version as the
number 20N when deciding to refresh System.core and to run migrations). ipa-signer also hosts the SideStore
source (`raw.githubusercontent.com/duhdawgg/ipa-signer/apps/altstore.json`).
- ipa-signer's repack sets 2.0.N / build N in the app's and JITEnabler.appex's Info.plist, and
  garbles one non-ASCII file name (HXPhotoPicker's sample music `天外来物`; our CI zip has no
  UTF-8 flag). Harmless, and the same in every build so far.
- SideStore updates (from SideStore's own code, develop branch, Dec 2026): pulling down on the
  Sources tab reloads nothing; Browse, News and My Apps reload the sources. My Apps' Updates
  list can miss an update (it filters on a saved `hasUpdate` field SideStore never writes); the
  button next to the app in Browse ("Update" / "Open") compares the versions directly. Fallback:
  download `https://github.com/duhdawgg/ipa-signer/releases/download/manic-builds/ManicEmu-QoL-build-N.ipa`
  in Safari, then My Apps > + > Choose from Files. **Not Install from URL:** for a web link,
  SideStore takes the bundle ID from the file name (`AppManager.resolveApp`), so its check fails
  (owner, Dec 11: "The bundle ID "com.aoshuang.manicemu" does not match the one specified by the
  source ("ManicEmu-QoL-build-101")"). Choose from Files reads the real ID from the IPA's
  Info.plist (checked on build-101's file with a port of SideSign's zip reader) and, with
  SideStore's default settings, signs it as the same `com.aoshuang.manicemu.<team>`, so it
  installs over the old build and keeps the data. 2.0.73 didn't show up for the owner after
  pulling down on Sources; they got it after these steps (which one worked isn't known).
  2.0.94 (Dec 10): SideStore still showed 2.0.82 (an old copy; the live file listed 2.0.94
  first, and SideStore shows the first entry); it showed up after the owner was told to open Browse.
- App IDs (free Apple ID; from SideStore's code, Dec 2026): Manic needs 2, the app and
  `JITEnabler.appex` (the Built-in Debugger JIT's helper: StikJIT runs in it over XPC,
  `JITEnablerRequestHandler`). Apple allows 10 new App IDs per 7 days, and free App IDs expire after
  7 days. SideStore registers one only when it's gone from Apple's portal (`registerAppID` in
  `FetchProvisioningProfilesOperation`), so an update can fail ("Maximum App ID limit reached") in a
  week when they expired. Its "App Contains Extensions" prompt (every install and update, unless
  a default is set in SideStore's settings): "Keep App Extensions (Register App ID for Each
  Extension)" keeps the JIT helper with its own App ID (2 in all); "Keep App Extensions (Use Main
  Profile)" signs the extension with the app's profile (1 App ID; not tried with Manic's JIT);
  "Remove App Extensions" deletes the JIT helper, so JIT stops working. The owner got "Failed to
  install … App ID" for build-94 on Dec 10 (full message not seen).
- **SideStore sign-in, error -20970** (owner, Jan 1 2027: "password is wrong" though it's right): Apple refuses sideloading tools' logins since
  about Dec 25. SideStore issue 1861 (53 comments); no fix in any published version or on its develop branch on Jan 1; the settings below are for the
  503 and don't help. iLoader 2.4.9 (Jan 1) lists a patch; the owner wants SideStore only. Once SideStore has a fix, it has to be put on the
  phone once from a PC (its updater needs the sign-in). **Our own fixed SideStore** (owner's OK, Jan 1): `CoreSource/sidestore` +
  `build-sidestore.yml` (by hand only), release `sidestore-fix-2`: same 184 files as the official nightly plus the headers; no login could be tested here.
  The owner deleted SideStore from the phone by mistake on Jan 1 (Sideloadly's auto refresh had made a second one); Manic still opens. iLoader and SideStore both
  name an app `<bundle ID>.<team>`, iLoader asks before it revokes a certificate. "Import IPA" places no pairing file: Manage Pairing File > Place, next to SideStore. Unknown: whether iLoader gives Manic the same bundle ID and leaves the certificate alone.
- SideStore sign-in (Apple has returned 503 since Nov 20 for SideStore 0.7.0 and older), what
  worked for the owner: User Customizations: On-Device Anisette off, Reset adi.pb. Anisette
  Servers: `mac-ani.jkcoxson.com`, auto-rotation off. Anisette Client Configuration: Client Info
  `<MacBookPro13,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>`, User Agent
  `akd/1.0 CFNetwork/811.5.4 Darwin/16.7.0`, then Save Overrides (never Reset to Defaults: it
  puts "macOS;" back). Also needed: the RemoteRP pairing file set as preferred in SideStore
  (Lockdown gave "early eof") and a certificate activated under Certificate Management.

## JIT on the phone (iPhone 17 Pro: A19 with TXM, iOS 27.2, free Apple ID)
- Works (Pokémon X noticeably smoother on build 40): Settings > System > JIT > JIT Method:
  Built-in Debugger > Import Pairing File with the RemoteRP file idevice_pair made
  (`PairingFile_RemoteRP.plist`, in On My iPhone > SideStore; Manic says lockdown files fail).
  Then LocalDevVPN on, Prepare JIT, Enable JIT on Launch.
- Needs Wi-Fi (any network, no internet needed; another device's hotspot works), or the VPN
  connected on cellular and then Airplane Mode; cellular alone fails. On TXM devices the
  debugger stays attached for the whole game (`Dependencies/StikJIT/Resources/universal.js`,
  driven by `StikJITHostCoordinator`), so the VPN has to stay up while playing.
- No JIT without the VPN on iOS 27 (TrollStore is dead; StikDebug uses the same debugger + VPN
  method). A tunnel inside Manic (a NEPacketTunnelProvider extension instead of LocalDevVPN) needs
  the Network Extension entitlement, which free Apple IDs can't get: it would need the $99
  account plus ipa-signer turning on NETWORK_EXTENSIONS for the app and extension IDs. The owner
  hasn't committed to that; build it only if they do. Free workaround: a Shortcuts automation,
  App "Manic EMU" (the app's name on the phone) Is Opened > Set VPN: Connect LocalDevVPN.
- The cores' JIT is switched per game at launch from JIT availability (`PlayViewController`):
  `citra_use_cpu_jit` for 3DS (`Azahar.opt` ships `"disabled"`), `melonds_jit_enable` for DS.

## Done
- Full source import; CI IPA build; project trimmed to the three core frameworks + Citra.
- `System.swift`: only 3DS, DS, GBA, GBC, GB registered.
- Saved core that no longer ships falls back to the first available (`GlobalCoreSwitch`).
- Games whose `defaultCore` points at an empty slot (e.g. restored from a regular Manic backup)
  are moved to the shipped core, saves included: at launch (`Database.setup`) and right before
  a game starts (`Game.repairCoreSlotIfNeeded`). Without this, GB/GBC would try Gambatte and
  3DS would run on Citra.
- 3DS: saved per-game resolution is passed to Azahar at boot (`citra_resolution_factor`);
  it used to be sent only at runtime, so every launch reset to 1x. Choices limited to 1x-4x
  (the core accepts up to 18x; higher is too slow on phones).
- `System.core/Azahar.opt`: old Citra key names replaced with the names in the shipped core,
  keeping the values the core already used.

- UI cleanup, build 1 (removals):
  - Settings: community/promo links (FAQ, feedback, QQ, Discord, share, featured items,
    "More from Manic"/BitBop card, donate and rate-us cards) and Trigger Pro are gone.
  - Trigger Pro: all screens deleted. The `Trigger` Realm model is kept (schema + sync).
  - BitBop (Manic's sister-app promo): button, menu entry and `BitBopKit` deleted.
  - In-game menu: `GameOption.hiddenInQoLBuild` hides options for removed features/systems.
    **Never delete `GameOption` cases**: their raw values are saved in preferences. The same
    goes for `Manufacturer` (theme order) and `ImportServiceType`.
  - Deleted screens: PSP networking, multi-disc builder, web/URL games, MAME BIOS, PS1 SBI,
    Citra advanced settings, Flash button binding, J2ME settings, PlayCase promo. Import's
    "More" menu (fetch from MeloNX/XeniOS/etc.) is gone. BIOS list: 3DS, DS, GBA, GBC, GB.
  - Art/data: covers, brand logos, manufacturer logos for removed systems; `System.core`
    keymaps/skins for removed systems, J2ME/Ruffle/jGenesis web cores, NES palettes, 286
    unused libretro `.info` files and `Libretro/system` (PSP/Dolphin/FBNeo/PrBoom, 48 MB).
    `Libretro/system` and `Libretro/config` keep a README so their folders still get created.
  - Kept on purpose: Symbian/J2ME/etc. core code in `Tools/Cores` (deeply wired in, not
    visible), skin import (.manicskin/.deltaskin/.gammaskin/.playcase), Nimbus (3DS Pretendo
    installer), RetroAchievements, AirPlay. (The built-in PlayCase skins went in cleanup build 3.)
  - Removing a Swift file: also remove it from `project.pbxproj` (every target's build phase).

- Fast-forward audio, every core (builds 47 and 49, tested by the owner):
  - No crackle (build-47): RetroArch's speedup (now on) measures the game speed over time windows
    instead of single flushes, and starts each fast-forward at the target speed. No overflow (the
    crackle) or gaps in any tested scenario.
  - Normal pitch (build-49): resampling by the speed raised the pitch with it (2 octaves at 4x).
    Now it's time-stretched (`audio_ff_stretch.h`, see Gotchas): WSOLA with SoundTouch's settings
    (40 ms slices, 15 ms search, 8 ms crossfade at 2x+), slices copied out as their input arrives
    and placed so the output never waits for input. Pitch within 0.3% at 1x-5x; buffer levels
    identical to build-47 in every simulated scenario. Leftovers are paid or dropped when
    fast-forward ends, with a crossfade back into normal audio; if it can't allocate, it falls
    back to the old resampling. At 4-5x it sounds choppy (short bits of a lot of audio), as in any
    emulator that does this.
- DS upscaling, **build-55** (on main since Dec 7 2026; tested by the owner: works, and 4x removes
  the pixelation):
  - DS OpenGL ES 3.0 port of melonDS's OpenGL renderer: output pixel-identical to desktop OpenGL
    at 1x/2x/4x; iOS core verified in CI (arm64, OpenGLES.framework, 136 imports, all ES 3.0).
  - DS Resolution option: 1x = software renderer (as now), 2x-4x = OpenGL at that scale. Scale
    changes are live; switching renderers reloads the game keeping its state.
  - Display shaders at DS 2x-4x: RetroArch runs its OpenGL video driver there, which only runs
    GLSL, so the game's slang look is swapped for its GLSL twin (`Shader.glslEquivalent`: the 9
    built-in looks ship in both kinds; RetroArch's downloaded GLSL pack mirrors the slang one,
    except `edge-smoothing/*`, see Findings). Looks without a twin (saved custom tweaks) show no
    shader at 2x-4x and the layout uses device pixels. The twin goes on after the renderer-switch reload (`setShaderAfterNextLoad`, applied at
    the end of `loadGame` in the RetroArch fork). All 28 built-in GLSL passes compile as OpenGL ES
    (`adaptive-sharpen-pass1.glsl`, used by Cartoon, had `##` token pasting, which ES lacks).
  - DS 1x (software) speedup: Manic's device-pixel layout was scaled with a division per pixel
    and fully cleared every frame; now a column table, row copies, and a clear only on layout
    changes. About half the frame time at device resolution on the Linux test machine (16 ms
    to 7.5 ms, emulation included); output verified identical.
- FPS counter, **build-64** (on main since Dec 8 2026; tested by the owner: works; it got a Mac
  on the 15th try). Branch `claude/fps-counter`, commit 824c2f5a = main 7a5e4cad + the FPS
  counter files of e92838ec + the game-menu switch. IPA checked against build-55, same 471 files.
  Changed: the app, Libretro (adds `framesPerSecond`, no `gameFramesPerSecond`) and Info.plist
  (build 1064). System.core changed only in zip timestamps. RealmSwift changed only its UUID and
  which of two `_objc_msgSend` GOT slots the stubs read; every stub calls the same function. The
  SideStore copy (2.0.64) matches the release except the version numbers.
  - FPS counter: Settings > Play > FPS Counter (`ExtraKey.fpsCounter`, off by default). A label in
    the top corner of the game screen, refreshed twice a second from RetroArch's frame count
    (`LibretroCore.framesPerSecond`), so fast-forward shows its real rate; frozen while paused,
    and the half second in which the game resumes isn't shown (partly paused time).
  - Same switch in the game menu (`GameOption.fpsCounter`, the enum's last case, next to Hide
    Controls; game menu only, not the library's): shows/hides the counter at once and closes the
    menu. Can be a game shortcut like any menu item. The Settings switch follows it.
  - It counts frames the emulator outputs (60 = full speed), not a game's own rate: a 3DS game
    drawing at 30 still shows 60. The game's own rate is the next entry.
- FSR 1 look, **build-73** (on main since Dec 8 2026; published Dec 8 2026, got a Mac at once; owner's first test, 3DS
  1x, Pokémon X: it works (their Original/FSR screenshots, zoomed: the stair-steps are smoothed),
  but they saw no difference at normal size (the phone's 3DS top screen is about 2.5 inches, a
  game pixel about 3 device pixels). The "81 FPS" in both shots was fast-forward set to 2x:
  that scene reached about 1.35x speed at 1x). Branch `claude/fsr`, commit edc57a8c = main 454a6fbb (build-64) + the commits of
  `claude/fsr-on-hold` (FSR code unchanged by the move; tests re-run, all pass). See Findings,
  "DLSS / FSR". IPA checked against build-64, same 471 files. Changed: the app, Info.plist
  (build 1073) and System.core: + the look's 6 files and 4 folders (byte-identical to the repo),
  nothing else changed. Libretro, RealmSwift and Assets.car are byte-identical this time. No
  compiler warnings in the changed Swift files. The SideStore copy (2.0.73) matches the release
  except the version numbers.
  - "FSR" in the built-in looks, slang + GLSL twin (`CoreSource/tests/fsr/README.md`). With it,
    `updateDualScreenViews` lays the DS/3DS screens out at the game's render size
    (`upscalerLayoutScale`: the biggest screen exact, no screen under the console's own
    resolution, 3DS frame at least 400x480, at most device pixels) and again when the
    Resolution changes, so FSR does the whole upscale. `Shader.isUpscaler` also covers
    RetroArch's FSR presets and saved tweaks; `Shader.glslEquivalent` now maps the FSR look and
    the downloaded pack's `edge-smoothing/*` looks for DS 2x-4x. AirPlay kept 1.25 px/pt (see
    the next entry).
- FSR on AirPlay, **build-82** (published Dec 9 2026 after 26 tries for a Mac; not tested yet;
  branch `claude/fsr-airplay`, commit 3992c985, from main f36270ff; the owner asked for it Dec 8 and
  approved its build): with the FSR look, the TV picture is drawn at the TV's own resolution and FSR
  upscales straight to it (before: 3 phone pixels per point of the TV layout, stretched by iOS, and
  the DS/3DS screens laid out at 1.25 px/pt). Each DS/3DS screen gets the game's render size, as on
  the phone. Other looks and the phone screen are unchanged. See Gotchas, "AirPlay with FSR".
  Checked with a one-off Python model of the new math, 7040 cases (DS/3DS, 1x-4x, every AirPlay
  layout and scaling, swapped screens, 1080p and 4K TVs): drawn at the TV's pixels, same size on the
  TV, screens where they were, touch frames matching, Azahar's frame at least 400x480. IPA checked
  against build-73, same 471 files. Changed: the app (adds the `drawingScale` and `gameViewSize`
  fields and its first use of `nativeScale`), Libretro (adds `ManicGLKView`, which `glkitview_init`
  uses; it and `MetalLayerView` now have `didMoveToWindow`) and Info.plist (build 1082). System.core
  changed only in zip timestamps; RealmSwift only in its UUID and which `_objc_msgSend` GOT slot its
  stubs read (every stub calls the same function). No new compiler warnings (same count in every
  file as build-73). The SideStore copy (2.0.82) matches the release except the version numbers.
- Game rate, **build-88** (published Dec 10 2026, not tested yet; owner said go Dec 10; branch
  `claude/game-rate`, commit a2f80cca = `claude/fsr-airplay` (build-82) + the code commit of
  `claude/game-fps` (f30000ad, written Dec 7 on build-64) + the DS core CI built from it, so the
  owner keeps FSR on AirPlay; it applied without conflicts, and `CoreSource/tests/fps/run.sh` and
  `CoreSource/tests/gl/run.sh` pass on this base, Dec 10): the FPS counter also shows the game's
  own rate, "60 FPS · game 30", while the game draws something new (else just "60 FPS").
  - IPA checked against build-82, same 471 files. Changed: the app, Libretro, the DS core (adds
    the `retro_manic_game_frame_count` export; same imports and 75 options; byte-identical to
    `Cores/`) and Info.plist (build 1088). System.core changed only in zip timestamps; RealmSwift's
    binary is identical. Every Info.plist also has a new BuildMachineOSBuild (26A434 to 26B131:
    GitHub updated the runner's macOS; same Xcode). Compiler warnings identical to build-82 (538).
  - DS: melonDS counts the 3D frames the game finishes (`GPU3D::FinishedFrames`: buffer swaps
    taken at VBlank while rendering is on; not saved in states) and the core exports it. A screen
    without 3D shows no game number. Needs a DS core build: `[melonds-gl] [build]` in one commit's
    first line (the shipped core has the OpenGL ES renderer on; plain `[melonds]` builds it without
    OpenGL, which would break DS 2x-4x).
  - GB/GBC/GBA (mGBA, no core change): frames where the picture changed. mGBA hands over RGB565
    rows padded to 256 px (only the picture's bytes are compared), one reused buffer, and NULL
    when its frameskip skips a frame (off by default). A still screen shows no game number, and
    with mGBA's interframe blending (off by default; Manic doesn't set it) every frame differs.
    The shipped mGBA is libretro/mgba affc86e ("0.11-dev affc86e" in the binary).
  - 3DS: no game number in this build (hardware frames, and Azahar doesn't export a count); see
    "3DS game rate" below.
- UI cleanup, build 3 (the owner's picks, Dec 10; branch `claude/cleanup`, on top of the game
  rate build; shipped in **build-94** with the 3DS game rate, the owner's call Dec 10; see the
  3DS game rate entry for the IPA check):
  - Gone: the What's New sheet after updates (it showed upstream Manic's changelog); Settings >
    App's About / Terms of Use / Privacy Policy rows; the "i" after each system's name in the
    library (Manic's console-history web pages) and the long-press on the manufacturer logos
    (Manic's manufacturer pages); the help (?) buttons of Import, Skins, Controllers and Add Cheat
    Code, and the game menu's AirPlay item (`.airplay` in `GameOption.hiddenInQoLBuild`: it only
    opened Manic's AirPlay web guide; AirPlay itself still works). The skin list's "+" opens the
    file picker directly (the alert before it also offered deltastyles.com).
  - Import: the cloud drives (Google Drive, Dropbox, OneDrive, Baidu, Aliyun) and network shares
    (SMB, WebDAV, RomM) are gone: no "+" button, no side menu (swipe from the left edge) and no
    left column on iPad (`AddImportServiceView` is unused now), and services saved earlier aren't
    listed (`ImportServiceListView.removedServiceTypes`; their Realm objects stay). Kept: Files,
    Wi-Fi transfer, Paste, ROM Patcher and the downloads button.
  - `System.core/PlayCase` deleted (4 skins). The sideload build never loaded them (the import in
    `Database.addEmbedSkins` is `#if !SIDE_LOAD`); `.playcase` files can still be imported.
  - Kept, as the owner asked: the membership card (shows "Forever Member": `PurchaseManager.isMember`
    is always true here; the owner is a lifetime member of upstream Manic), the adventurer card,
    button click sounds, and every online feature (Nimbus, DS WFC, RetroAchievements, cover name
    translation). No new extras until 1.0 (owner, Dec 10).
- 3DS game rate, **build-94** with the cleanup (published Dec 10 2026, not tested yet; owner asked
  Dec 10, and to build both at once; branch `claude/3ds-game-rate`, commit 8b5d7039, on top of
  build-88 + the cleanup; got a Mac at once): the FPS counter's game number
  for 3DS too, the frames the game showed on the top screen (the count behind Azahar's own "Game
  FPS"). No core change: the app reads the shipped core's count from its memory, only for that
  exact binary (see Gotchas, "FPS counter's game rate"). The count starts over when a game loads
  (the counter skips one reading then). A rebuild of the core with an exported count was tried
  first and dropped (`CoreSource/azahar/README.md`).
  - IPA checked against build-88, same 471 files. Changed: the app, Libretro (new imports:
    `dladdr`, `vm_read_overwrite`), Info.plist (build 1094) and System.core (minus `PlayCase/`
    and its 4 skins, nothing else). All cores byte-identical to `Cores/`. Warnings 650 to 653: 3
    new `-Wnullability-completeness` in `ui_cocoatouch.m` (the pointer parameters of
    `manic_read_memory` and `manic_azahar_game_frames`; the file is included by griffin as a
    header). Harmless; next time the code changes, annotate them (`_Nonnull`/`_Nullable`; the
    Linux test then needs them defined empty for gcc). The SideStore copy (2.0.94) matches the
    release except the version numbers. ipa-signer was run by hand (see Installing).
- RES crash fix + game log, **build-101** (published Dec 11 2026, not tested yet; the owner said
  yes Dec 11; branch `claude/res-fix`, commit cac34552 = build-94 + the fix and the game log, with
  main's README/QOL notes merged in; got a Mac at once): when a core stops itself, the app no
  longer crashes, a "Game closed" alert shows the core's own error text, and the game log is
  written (see Gotchas, "A core that stops itself" and "Game log").
  - IPA checked against build-94, same 471 files. Changed: the app, Libretro (one new import,
    `freopen`; the log's strings are in it) and Info.plist (build 1101). System.core changed only
    in zip timestamps; all cores byte-identical to `Cores/`; RealmSwift's binary identical. This
    runner had macOS 26A434 again (build-94's: 26B131), so every bundle's Info.plist changed only
    its BuildMachineOSBuild, and Assets.car only the order of two appearance entries (same size,
    same strings). Warnings identical to build-94 (653; same files and text). The SideStore copy
    (2.0.101) matches the release except the version numbers. ipa-signer was run by hand.
- DS OpenGL fix, **build-111** (published Dec 11 2026, not tested yet; owner said build it Dec 11;
  branch `claude/ds-gl-fix`, commit 17fb6292 = build-101 + the `smooth` fix, see Gotchas; the DS
  core got a Mac on the 6th try, the IPA at once): DS 2x-4x should work again.
  - IPA checked against build-101, same 471 files. Changed: the DS core (no `smooth` left in its
    shaders; byte-identical to `Cores/`), the app (only its LC_UUID and build date), Info.plist
    (build 1111), RealmSwift (as before: UUID and GOT slot) and System.core (zip timestamps only).
    The SideStore copy (2.0.111) matches the release except the version numbers. ipa-signer was
    run by hand.
- What's New, **build-114** (published Dec 11 2026, not tested yet; the owner said build it on top
  of the DS fix, Dec 11; branch `claude/changelog`, commit 8d3506ea = build-111 + the changelog;
  got a Mac at once): Settings > App > What's New lists this fork's builds, and after an update a
  short note shows the build number (see Gotchas, "What's New").
  - IPA checked against build-111, same 471 files. Changed: the app (with the changelog's text),
    Info.plist (build 1114), System.core (zip timestamps only) and Assets.car (same size and
    strings, only compressed data, as in the compile check). All cores byte-identical to `Cores/`.
    Compiler warnings identical to build-111 (419 distinct; one moved line in
    `SettingsListView.swift`). The SideStore copy (2.0.114) matches the release except the version
    numbers. ipa-signer was run by hand.
- 120 Hz option, **build-122** (published Dec 12 2026, not tested yet; owner said build it Dec 12;
  branch `claude/120hz`, commit 98619be1 = build-114 + the 120 Hz option; got a Mac at once): see
  Gotchas, "120 Hz option".
  - IPA checked against build-114, same 471 files. Changed: the app (the setting and FPS label's
    text), Libretro (new import: `CADisplayLink`; has `vkGetPastPresentationTimingGOOGLE` and
    `VK_GOOGLE_display_timing`), Info.plist (build 1122 and `CADisableMinimumFrameDurationOnPhone`
    = true), System.core (zip timestamps only) and Assets.car (same size and strings). All cores
    byte-identical to `Cores/`. Compiler warnings identical to build-114. The SideStore copy
    (2.0.122) matches the release except the version numbers and keeps the 120 Hz key.
    ipa-signer was run by hand.
- 3DS texture filter, **build-128** (published Dec 12 2026, not tested yet; owner said build it Dec 12;
  branch `claude/texture-filter`, commit 13857438 = build-122 + the filter; got a Mac at once): see
  Gotchas, "3DS texture filter".
  - IPA checked against build-122, same 471 files. Changed: the app (has "Texture Filter" and the
    filter names), Libretro (no new imports; has "xBRZ freescale"), Info.plist (only CFBundleVersion
    1128), System.core (zip timestamps only) and RealmSwift (as before). All cores byte-identical to
    `Cores/`. The SideStore copy (2.0.128) matches the release except the version numbers.
    ipa-signer was run by hand.
- Combined build, **build-141** (published Dec 12 2026, not tested yet; owner: "Merge all of those
  into one build", Dec 12; branch `claude/backup`, commit 5c4c02fb = build-128 + the fixes, Screenshot
  on top, haptics warm-up, Resume Games and Back Up Saves; got a Mac at once): see Gotchas,
  "Combined build", "Core Settings, per game and per system" and "GET_VARIABLE copies".
  - IPA checked against build-128, same 471 files. Changed: the app (has "Resume Games", "Back Up
    Saves", `QoLMenuScreenShotOnTop`), Libretro (no new imports), Info.plist (only CFBundleVersion
    1141), Assets.car (same size and strings), System.core (zip timestamps only) and RealmSwift (as
    before). All cores byte-identical to `Cores/`. No warnings in the changed Swift files except
    `SettingsListView.swift`'s old "default will never be executed". ipa-signer was run by hand.
- One-tap switches, **build-152** (published Dec 13 2026, not tested yet; owner: "Add it all, compile
  it one build and merge with main when done"; branch `claude/fsr-switch`, commit 81ffecff = build-141
  + the FSR, 120 Hz, Battery Saver, High Resolution and Smooth Textures switches + docs/HISTORY.md; got
  a Mac on the 10th try, 16:20-19:10 UTC): see Gotchas, "FSR switch".
  - IPA checked against build-141, same 471 files. Changed: the app (has "Battery Saver", "Smooth
    Textures", "High Resolution"), Info.plist (only CFBundleVersion 1152), Libretro (19 bytes: ID and
    date; same imports, same code), Assets.car (same size and strings) and System.core (zip timestamps
    only). All cores byte-identical to `Cores/`. ipa-signer was run by hand.
- Trim, **build-157** (published Dec 13 2026, not tested yet; owner: "Merge and push", "Build now";
  branch `claude/trim`, commit 711f100f = build-152 + the trim, see Gotchas, "Trim"; got a Mac at once).
  IPA 108 MB to 78 MB (System.core 43 MB to 14 MB).
  - IPA checked against build-152, same 471 files. Changed: System.core (only Extras.db, Games.db and
    PSV.keymapping gone), the app, Info.plist (only CFBundleVersion 1157) and RealmSwift (as before).
    Libretro byte-identical; all cores byte-identical to `Cores/`. ipa-signer was run by hand.
- Free Covers, **build-162** (published Dec 13 2026, not tested yet; owner asked for a free cover key and
  to build after the trim; branch `claude/free-covers`, commit 7c91bccc = build-157 + Free Covers; got a
  Mac at once): see Gotchas, "Free Covers".
  - IPA checked against build-157, same 471 files. Changed: the app (has "Free Covers"), Info.plist (only
    CFBundleVersion 1162), Assets.car and System.core (zip timestamps only). All cores byte-identical to
    `Cores/`. ipa-signer was run by hand.
- HDR + fast-forward 60/120/240, **build-176** (published Dec 17 2026, not tested yet; owner: "Switch to
  60/120/240 then HDR"; branch `claude/hdr`, commit 0ebd5f19 = main c50762b3 + HDR + the speeds; got a Mac
  at once): see Gotchas, "HDR".
  - IPA checked against build-162, same 471 files. Changed: the app (has "HDR Brightness",
    `video_hdr_paper_white_nits`, the new What's New text), Libretro (has the HDR log lines and
    `VK_EXT_swapchain_colorspace`; same imports), Info.plist (only CFBundleVersion 1176), Assets.car and
    System.core (zip timestamps only; same content). All cores byte-identical to `Cores/`. The SideStore
    copy (2.0.176) matches the release except the two Info.plists and the garbled music file name.
    ipa-signer was run by hand.
- HDR crash fix, **build-179** (published Dec 17 2026; owner: "Yes build it"; branch `claude/hdr`, commit
  10b2fe39 = build-176 + the first-frame HDR fix, see Gotchas, "HDR"; got a Mac at once). IPA checked against
  build-176, same 471 files: the app (UUID/date), Libretro, RealmSwift (as before), Info.plist (only
  CFBundleVersion 1179), Assets.car and System.core (zip timestamps only, same content). All cores
  byte-identical to `Cores/`. ipa-signer was run by hand; SideStore lists 2.0.179.
- HDR start-crash fix, **build-184** (published Dec 18 2026 after 22 tries for a Mac, 16:47 Dec 17 to 01:30
  Dec 18 UTC; owner: "Build that and push it to the store"; branch `claude/hdr`, commit 41128e34 = build-179 +
  the default-chain fix, see Gotchas, "HDR"). IPA checked against build-179, same 471 files: the app, Libretro,
  RealmSwift (as before), Info.plist (only CFBundleVersion 1184), Assets.car and System.core (zip timestamps
  only, same content). All cores byte-identical to `Cores/`. ipa-signer was run by hand; SideStore lists 2.0.184.
- DS read-back, **build-191** (published Dec 18 2026, not tested yet; owner: "Keep working on the DS read-back build";
  branch `claude/ds-readback`, commit b0d845d6 = 41128e34 (build-184) + the read-back + the DS core CI built from ffe7ba6e;
  the core got a Mac on the 3rd try, the IPA at once): see Gotchas, "DS read-back". IPA checked against build-184, same
  471 files: the DS core (byte-identical to `Cores/`, imports `_objc_getClass`), the app (has the new What's New text),
  Info.plist (only CFBundleVersion 1191), Assets.car (same size) and System.core (same content). Libretro byte-identical;
  Azahar and mGBA byte-identical to `Cores/`. ipa-signer was run by hand; SideStore lists 2.0.191.
- Covers, **build-195** (published Dec 18 2026, not tested yet; owner: "I need to see cover art ... build it, merge it to
  main and ship it"; branch `claude/covers`, commit 47f2f09f = build-191 + the cover fix and the skin parsing fix, see
  Gotchas, "Covers"; got a Mac on the 2nd try). IPA checked against build-191, same 471 files: the app, Info.plist (only
  CFBundleVersion 1195), System.core (+ `BoxArts/`, identical to the repo; nothing else changed), Assets.car and
  RealmSwift (as before). Libretro byte-identical; all cores byte-identical to `Cores/`.
- ROM hack covers, **build-202** (published Dec 18 2026, not tested yet; owner: "Frame with name banner, build it after
  covers ship"; branch `claude/hack-covers`, commit 374f1f08 = build-195 + the hack covers, see Gotchas, "ROM hack covers";
  started by hand (workflow_dispatch), got a Mac at once). IPA checked against build-195, same 471 files: the app,
  Info.plist (only CFBundleVersion 1202), System.core (+ the 5 `BoxArts/*.ids.txt`, identical to the repo; nothing else
  changed), Assets.car and RealmSwift (as before). All cores byte-identical to `Cores/`.
- Combined patch, **build-215** (published Dec 19 2026, not tested yet; owner: "push this combined "patch" together", then
  "Yes" to merging the widgets in; branch `claude/sharper-motion`, commit f1f207d9). Contents: Sharper Motion, Pokémon hack
  covers (step 4), the fast-forward buffer steering + underrun silence + game log timing line (`claude/ds-gl-60hz`), the DS
  core timing line (core built by melonDS run 184, 6th try for a Mac) and the widgets (build-206, merged; only CLAUDE.md
  and What's New conflicted). build-214 (same without widgets, commit f7626efc) was published first; an hourly ipa-signer run listed it
  as 2.0.214 before 215 was out. IPA checked: same 480 files as build-206 (widget + `_CodeSignature`s from its ad-hoc signing step);
  against build-214: Info.plist only CFBundleVersion 1215, System.core identical; all three cores and Libretro/RealmSwift
  identical to `Cores/`/build-214 apart from the ad-hoc signature (Mach-O body before LC_CODE_SIGNATURE compared, mGBA
  per slice). App and widget carry `group.aoshuang.manicemu`. ipa-signer was run by hand.
- Dynamic Island + Restore Backup + Auto Cool-Down, **build-224** (published Dec 19 2026, not tested yet; owner: "All in one
  build"; branch `claude/island-backup-cool`, commit 4c39aa86; compile check run 221 failed (a duplicate
  `PlayViewController.currentGame`, a missing `import IceCream`), run 222 passed with no warnings in the changed files; got a
  Mac at once). IPA checked against build-215, same 480 files: the app (has "Restore Backup", "Auto Cool-Down"), the widget
  (has the Live Activity), Info.plist (CFBundleVersion 1224 + `NSSupportsLiveActivities`), the widget's Info.plist (only
  CFBundleVersion), Assets.car, the two CodeResources. Libretro, RealmSwift and all cores byte-identical; System.core same
  content. App and widget still carry the App Group. ipa-signer was run by hand.
- DS shared frames, **build-231** (published Dec 19 2026, not tested yet; owner: "If it passes, make the real build and push
  it"; branch `claude/ds-shared-frames`; core check run 198 passed, the core built by run 200, IPA run 231 got a Mac at once).
  IPA checked against build-224, same 480 files: the DS core (identical to `Cores/` apart from the signature; imports
  `CVPixelBufferCreate`, `CVOpenGLESTextureCacheCreateTextureFromImage`, `glFenceSync`, `glClientWaitSync`; has the "shared
  with the CPU" line), the app and widget (rebuilt; What's New), Info.plist (only CFBundleVersion 1231), RealmSwift (as
  before), System.core same content. Libretro, Azahar, mGBA unchanged. ipa-signer was run by hand.
- Widget launch fix, **build-235** (published Dec 19 2026; owner: "Tapping the widget only opens the app ... fix it", "push
  a store as soon as possible"; branch `claude/widget-launch` from main = build-231, no compile check first). A game link
  (widget tap, Copy game link) was handled before the home screen was in the window (cold start: right after the root view
  was set) or while the app was still coming back, so `startGame` couldn't present anything; now
  `ApplicationSceneDelegate.launchPendingGameWhenReady` waits (0.25 s steps, up to 30 s) until the app is active, the root is
  `HomeViewController` in the window and no game runs; `GamesViewController` calls it too. IPA checked against build-231:
  app, widget, Info.plist (only CFBundleVersion 1235), Assets.car, System.core, CodeResources. ipa-signer was run by hand.
- Slim + Shortcuts, **build-243** (published Dec 19 2026; branch `claude/slim-shortcuts`; compile check 237 failed (the cheat
  list called `QoLBoxArts.candidates`, it's `CoverNameMatch`), 238 passed). IPA checked against build-235: 310 files (177
  language files gone, + `Metadata.appintents`), only `en`/`Base` lproj left, installed 190 -> 140 MB, IPA 79 -> 71 MB;
  cores export their `retro_*` functions (26/25/32) and the DS core `retro_manic_game_frame_count`; Azahar's LC_UUID unchanged
  (c6c274c5...); System.core only + `Cheats/`; app and widget keep the App Group. ipa-signer was run by hand.
- Controller, vibration, motion and HDR-switch fixes, **build-394** (published Jan 1 2027, code = e5c7092b, macos-26 / Xcode 26.6 because no xcode-27 Mac was
  free; run 393 cancelled). Against build-386: same 310 files; every compiled file differs (other SDK), 3DS, DS and GB/GBA cores, Citra and MoltenVK have
  the same code, System.core same content, App Group on app + widget. SideStore 2.0.394. To test: a controller off mid-press, controller + keyboard, vibration,
  3DS gyro with the Taco on, HDR on/off during a game with and without a look, AirPlay (this SDK has no iOS 27 scene registration).
- Background, sound, microphone, **build-386** (published Jan 1 2027, not tested yet; branch `claude/any-mac`, commit 52d0c3ad; xcode-27, got a
  Mac at once, 20 min): nothing draws while the app is in the background, one failed frame no longer loses the picture, games no longer hang
  when iOS takes the microphone or stops the sound, speaker instead of earpiece, Wi-Fi Import (docs/BUG-HUNT.md "Fifth pass"). IPA checked
  against build-374: same 310 files, only the app, Libretro (+400 bytes), the widget, Info.plists (CFBundleVersion 1386) and metadata changed,
  System.core same content, App Group on app + widget, no new compiler warnings. SideStore 2.0.386. To test: leave the app right after closing
  the game menu, or while a 3DS game loads its spot, and come back; Taco off while another app is open; a call, Siri or an alarm during a
  game that uses the microphone; sound from the speaker and on Bluetooth headphones; Wi-Fi Import off and on again.
- Same-named games, **build-374** (published Jan 1 2027, not tested yet; branch `claude/any-mac`, commit f357f986; xcode-27, got a Mac at
  once, 19 min): a game no longer takes over another one's ROM and save (`QoLGameFiles.swift`), a failed .cia install keeps the save, and
  small ones. IPA checked against build-365: same 310 files, only the app, the widget, Info.plists (CFBundleVersion 1374) and metadata
  changed, System.core same content, App Group on app + widget, no new warnings in the changed files. SideStore 2.0.374. To test: import a
  game whose file name is taken (it becomes Name (2)), delete one of the two (the other keeps its save), a new version of a ROM hack
  starts with a copy of the save.
- Taco Mode, **build-365** (published Jan 1 2027, not tested yet; branch `claude/any-mac`, commit 118324a0; xcode-27, got a Mac on the
  first try, 22 min): controller skin on connect, regular skin on disconnect, protection against accidental switches; skin and shader
  updates wait until the app is back on screen. IPA checked against build-356: same 310 files, System.core same content, App Group on
  app + widget, no warnings in the new code. To test: clip the Taco on and off in DS, 3DS, GBA, GBC; take it off and tap the bottom;
  whether it ever switches by itself while clipped on; coming back to the app after using the Taco.
- Game menu, **build-356** (published Dec 31 2026, not tested yet; branch `claude/any-mac`, commit f558ccaa; xcode-27, got a Mac at
  once, 22 min): the menu and the sheets opened from it hang from the top and end at half the screen in portrait
  (`ASSheetView.topMenuHeight`, ProHUD `dropsFromTop`); also drop-downs, HDR per system, live HDR brightness, 120 Hz recovery,
  AirPlay Scaling fix. IPA checked against build-350: same 310 files, System.core same content, App Group on app + widget, no
  warnings in the menu's files. SideStore 2.0.356. To test: slide-in, swipe up to close, turning the phone with the menu open,
  long pop-ups at half height, the Taco (top edge about 510 pt) not covering the menu.
- Faster unpacking, **build-350** (published Dec 27 2026, not tested yet; branch `claude/any-mac`, commit 78252407; xcode-27, got a Mac at
  once, 13 min): .7z on several cores + the ARM64 decoder (local PLzmaSDK), known games skipped, each game imported and its copy removed
  at once, free space check. IPA checked against build-345: same 310 files; the app (+40 KB), widget, app-intents metadata, Info.plists
  (CFBundleVersion 1350), Assets.car (same size), CodeResources changed; System.core same content; cores byte-identical; App Group on both.
- New unpacker, **build-345** (published Dec 27 2026, not tested yet; branch `claude/any-mac`, commit e5680094; xcode-27, got a Mac at
  once, ~22 min): `QoLUnpacker.swift` (.zip/.7z, several at once, progress shown), games list refreshes once. IPA checked against
  build-341: same 310 files; only the app, widget, app-intents metadata, Info.plists (CFBundleVersion 1345) and CodeResources changed;
  System.core same content; all cores byte-identical; App Group on app and widget. altstore.json lists 2.0.345.
- Import fix + third bug pass + security fixes, **build-341** (published Dec 27 2026, not tested yet; branch `claude/any-mac`, commit
  ca46b703; xcode-27, got a Mac on the first try, ~25 min). Holds: games imported one after another + `Logs/import-log.txt`, the third
  bug pass (docs/BUG-HUNT.md), 3DS swap keeps screen shapes, all of docs/SECURITY-REVIEW.md's second review (first Xcode compile of it:
  passed). IPA checked against build-320: same files; CFBundleVersion 1341 (app + widget); Libretro 150 KB smaller (Mbed TLS 2.28.10);
  App Group on app and widget. Signed by ipa-signer `main` (security-review not merged); altstore.json lists 2.0.341.
- Bug fixes, **build-320** (published Dec 27 2026, not tested yet; branch `claude/any-mac`, commit a8ad8418; xcode-27, got a Mac on try 2):
  everything in docs/BUG-HUNT.md. IPA checked against build-299: same 310 files; the app, widget, app-intents metadata, Info.plists (only
  CFBundleVersion 1320), Libretro, Assets.car (same size), CodeResources changed; System.core only + `BoxArts/links.txt`; all cores
  byte-identical. App and widget keep the App Group. SideStore lists 2.0.320.
- Menus, **build-299** (published Dec 26 2026, not tested yet; branch `claude/any-mac`, commit 93c413c4; xcode-27, got a Mac at once; see Gotchas,
  "Menus"). IPA checked against build-293: same 310 files; the app, widget, app-intents metadata, Info.plists (only CFBundleVersion 1299), Libretro and
  RealmSwift (same size), CodeResources changed; System.core same content; all cores byte-identical. App and widget keep the App Group. SideStore lists 2.0.299.
- Safety build, **build-290** (published Dec 25 2026, not tested yet; got a Mac on try 27; see Gotchas: Library safety, Safety
  items, Loading spinner, DS states from another version). IPA checked against build-266: same 310 files; the app, widget,
  Libretro (`.manic-new`), app-intents metadata, both Info.plists (only CFBundleVersion 1290) and CodeResources changed;
  System.core same content; all cores byte-identical. App and widget keep the App Group. No new warnings in the changed files.
  SideStore 2.0.290 matches the release except the Info.plists and the garbled music file name.
- Keep Game Open, **build-266** (published Dec 20 2026; no separate compile check; first build with the caches, which it
  saved). IPA checked against build-262: same 310 files; Info.plist (CFBundleVersion 1266 + `audio` in UIBackgroundModes), the
  app, widget, app-intents metadata, Assets.car, RealmSwift (as before), CodeResources; System.core same content. Only the old
  `default will never be executed` warning in the changed files. SideStore 2.0.266.
- Resume on leaving + game links, **build-262** (published Dec 20 2026; compile check 260 passed, no warnings in the changed
  files). IPA checked against build-257: same 310 files; the app (has the new What's New text), widget, app-intents metadata,
  Info.plist (only CFBundleVersion 1262), RealmSwift (as before) and CodeResources; System.core same content. SideStore 2.0.262.
- Quick Save + play stats, **build-253**, and Settings groups, **build-257** (published Dec 20 2026; compile checks 251 and
  255 passed, only the old `default will never be executed` warning). IPAs checked (253 vs 248, 257 vs 253): same 310 files;
  the app, widget, app-intents metadata, Info.plist (only CFBundleVersion) and CodeResources changed; System.core same content.
  ipa-signer was run by hand; SideStore lists 2.0.257.
- UI pass, **build-248** (published Dec 20 2026; branch `claude/ui-pass`; compile check 246 passed, no warnings in the changed
  files). IPA checked against build-243: same 310 files; the app, widget, app-intents metadata, Info.plist (only
  CFBundleVersion 1248), System.core, RealmSwift and Libretro (only its build date) changed. ipa-signer was run by hand.

## Findings that drive the next work
- **DS 2x+ slow, sound after fast-forward (owner, Dec 16; build not stated, the newest was 162):** "2x resolution and
  up on NDS causes choppy audio and fps fluxs from 36-30 and flickering on bottom screen", and
  "Using fast forward speed and cycling back to 1x cause audio to be choppy" (also DS). Not known
  yet: whether 120 Hz was on, the game, JIT, the look. Fixed on `claude/ds-gl-60hz` (see Gotchas:
  "120 Hz option", "Fast-forward audio", "Game log"): OpenGL never at 120 Hz (the likely cause of
  30-36 FPS if 120 Hz was on: each frame shown twice on a 60 Hz OpenGL screen; flicker effects
  that alternate frames then show at 30 Hz), fast-forward steering its buffer, silence after an
  underrun, and the timing line. If DS 2x+ stays slow with 120 Hz off, the timing line says
  where: a long core run (emulation, e.g. JIT off, or melonDS's OpenGL display-capture readback,
  which waits for the GPU each frame in games that capture 3D), a long video frame, or heat.
  Bottom-screen flicker in games that show 3D on both screens can also be melonDS 0.9.5's OpenGL
  renderer: display capture is read back at 1x, so each screen alternates sharp and 1x frames.
- **RES button crash (owner, Dec 10):** a skin's RES button (the `resolution` input: next
  resolution, live) crashes Pokémon DS games at once, and the game keeps failing until the
  resolution is set back in settings and the app is force-closed. The owner's DS skin (v3, made
  outside the repo) has no RES button any more. Their crash report (build-94, game menu >
  Resolution 1x to 2x, Dec 10): the DS core asked to shut down before the reloaded game's state
  was loaded, then the app crashed while closing the game (fixed on `claude/res-fix`, see
  Gotchas, "A core that stops itself"). Why the core stops isn't known. Its shutdown paths: the
  OpenGL setup throwing (`HardwareContextReset` or the deferred start in `CoreState::Run`, e.g. a
  shader Apple's compiler rejects), an emulated-console error (`Platform::SignalStop`,
  BadExceptionRegion), or a power-off request (no message). Not JIT (its failures abort). All 26
  of its GL shaders pass glslang as ES 3.00 (Linux capture, Dec 10). Since build-55, where the
  owner's DS 4x test through the same menu worked (Dec 7), the DS core only gained the game
  frame count, and the frontend's GL path only `ManicGLKView` (no change on the phone at
  standard zoom). The fix build shows the core's own error text when it stops, which names the
  path. Second try (build-94, Dec 10): no crash, it froze: both DS screens black with the
  "Resolution x2" bubble and "60 FPS" still on screen (screenshot; can't tell a stuck main thread
  from a running black screen). The owner's skin layout isn't it: the Linux GL test with its exact
  layout strings (Original look 936x1518, other looks, FSR 2x), software 1x state loaded at
  OpenGL 2x, ran clean (Dec 10). So the fix build also writes the game log (see Gotchas), which
  shows how far the reload got.
- **DS OpenGL, known limits:** melonDS's OpenGL renderer splits quads into two triangles, so
  quads with very different corner colors shade differently than on hardware. Its "Improved
  Polygon Splitting" option fixes that but adds texture seams (upstream behavior), so it stays
  off (users can turn it on per game). At 2x-4x the frontend framebuffer is 4096x4096 (device
  pixels, either orientation); if fast-forward at 2x-4x is slow on the phone, a smaller output
  is the first thing to try. Not reported yet: AirPlay, fast-forward at 2x-4x.
- **3DS shaders:** disk shader cache (preloading) is already on by default. Background
  (async) shader compilation exists in Azahar's settings but isn't exposed through the
  libretro core: it needs an Azahar core change, and the core can't be rebuilt (next entry).
- **3DS core source (Dec 10):** the shipped Azahar core is `Daiuno/azahar` branch `manic-alpha3`
  (37b58e2: its `libretro.osx.def` matches the core's 32 exports, including Manic's
  `retro_azahar_*` extensions) plus uncommitted, unpublished changes (decryption of encrypted
  games: without them encrypted .3ds/.cci games wouldn't load), and 37b58e2's submodule commits
  for dynarmic (the CPU JIT) and oaknut were never published (a CI checkout failed: "not our
  ref"). A newer revision would break every 3DS save state (they only load in the same revision).
  So it can't be rebuilt as shipped; the 3DS game rate reads the core's memory instead. Details:
  `CoreSource/azahar/README.md`.
- GBA/GBC/GB are 2D: no internal resolution, only display filters.
- **Frame rate (owner asked Dec 7 about 60/90/120):** games run at their console's own rate
  (about 60 fps; many 3DS games are made for 30), and anything faster is fast-forward, so 90/120
  fps gameplay would take per-game patches. The app is capped at 60 Hz: iOS holds an iPhone app
  to 60 unless its Info.plist has `CADisableMinimumFrameDurationOnPhone` (ours doesn't;
  RetroArch's standalone iOS app sets it). RetroArch's display link asks for
  `CAFrameRateRangeDefault` (`cocoa_common.m`) and drives the run loop (`step:` calls
  `runloop_iterate`), so a 120 Hz option must keep each core at its own rate (check with the FPS
  counter). 120 Hz adds no frames at normal speed; it would show more of fast-forward's frames and
  cut a little input lag. The owner decides whether to build it. Owner said start on it Dec 11:
  built on `claude/120hz` (see Gotchas, "120 Hz option").
- **DLSS / FSR (owner asked Dec 7):** DLSS is NVIDIA-only. DLSS 2+, FSR 2/3 and MetalFX's temporal
  scaler need motion vectors and depth from the game engine, which emulated games don't give.
  FSR 1 (EASU upscale + RCAS sharpen, one image in) works on any image, and the RetroArch shader
  packs Manic downloads (`Constants.swift`) have it: slang `edge-smoothing/fsr/fsr.slangp`, GLSL
  `fsr/fsr.glslp`. Two catches: (1) with any look on, `updateDualScreenViews` lays the DS/3DS
  screens out at 1.25 px/pt (device: 3), so the look gets a picture well under screen size and
  3DS/DS 3x-4x are shrunk before it; FSR needs the frame sized to the game's render size (e.g.
  the 3DS top screen 400 x factor px wide) so FSR does the whole upscale. (2) The GLSL pack keeps
  slang's `edge-smoothing/*` folders at its top level (47 of those 93 slang presets exist there)
  and `Shader.glslEquivalent` doesn't map that, so edge-smoothing looks (FSR, xBRZ, ScaleFX...)
  show no shader at DS 2x-4x. FSR gains most on 3DS (1x-2x + FSR instead of 3x-4x); DS 4x leaves
  little to upscale; GB/GBA pixel art isn't what FSR is for.
  **Done on branch `claude/fsr-on-hold` (Dec 7), built as build-73 from `claude/fsr` (Dec 8), merged into main Dec 8:** an
  "FSR" built-in look (slang + GLSL twin); with it the DS/3DS screens are laid out at the game's
  render size (`PlayViewController.upscalerLayoutScale`) and again on Resolution changes, and
  `Shader.glslEquivalent` handles the edge-smoothing folders. Linux test
  `CoreSource/tests/fsr/run.sh`: all checks pass; details in
  `CoreSource/tests/fsr/README.md`. Learned:
  RetroArch's OpenGL driver keeps pictures in power-of-two textures, so an FSR pass must read
  texels clamped to the picture (InputSize), not the texture; EASU's 12-tap pattern changes where
  a pixel centre lands exactly on a texel (every 3rd pixel at 3x), so its position must be worked
  out exactly (whole numbers), not from the interpolated texture coordinate (a Linux test showed
  differences of up to 136 of 255 levels at 3x otherwise); a scale on a preset's last pass makes
  RetroArch add a copy pass (gl2 and Vulkan), so leave that pass unscaled.

## Taco Mode: controller-skin switcher (code done Jan 1 2027)
Owner: auto-switch is the main thing ("taco mode"), as seamless as possible. Code: `PlayViewController` "Taco Mode",
`QoLTacoMode` (`QoLSavesViewController.swift`), picker in `SkinSettingsView.pickTacoModeSkin`.
- On connect (gamepad or keyboard type): Taco Mode skin if one fits the orientation, else as before (full screen).
  Last one gone: regular skin. In the background it waits for the app to come back (`skinUpdateWaiting`).
- Skin: `Prefference` kind `controllerSkin`, per system and orientation ("none" = None picked). Nothing picked: the
  newest imported skin with the word Controller or Taco in its name. "Use it now?" after an import puts those there.
- Seamless: the other skin is read and drawn ahead of time off the main thread (`preloadOtherSkin`), skins and button
  pictures are kept (`loadedSkins`, `ControllerSkin.buttonImage`), and the shader isn't built again if it's the same.
- GameSir's manual: the Taco turns off 5 s after it's closed, or after 10 min without use. iOS only reports a
  disconnect, so the switch back can lag by that much. Hence a tap on the part of the screen it covered.
- Against accidental flips (owner, Jan 1: "make the third protection better"), all in `QoLTacoGuard.swift` (no UIKit,
  tested by `CoreSource/tests/taco/run.sh`): a quick still tap with one finger (`QuickTapGestureRecognizer`), 50 pt or
  more below the skin's lowest item/screen and 24 pt from the edges, not within 1 s of a controller press or release. A
  double tap instead: before 5 presses since it connected, while a button is held (from 3 s, it may lie on one), and
  after a mistake. Back to Taco Mode: 2 presses in a row within 5 s with no touch on the skin in between (folding it can
  press one), or 5 in 5 s whatever touches the screen. Mistake = first press within 3 s after the tap and still
  pressed 8 s after it: double tap until the app is closed, with a toast. The skin button ignores repeats within 0.4 s.
- Skin button for the skin session: switch item `"inputs": "toggleSkinPair"`, `"selfRetracting": false` (else its
  light goes off by itself). The Taco and regular skin need different `identifier`s (pictures are cached by it).
  On the regular skins it must be reachable with the Taco on (above 510 pt): after the button, presses on the Taco
  don't bring Taco Mode back. Taco skins: no buttons or screens below 510 pt, or the tap has nowhere to go.
- Owner tests: connect/disconnect during DS, 3DS, GBA, GBC; Taco on before starting a game; off in another app;
  take it off and tap the bottom; whether it ever flips by itself while clipped on; rotate; import a skin; None; Hide Controls.

## Next steps (in order)
Done: UI cleanup (two builds: removals, then settings regrouped into Play / Look & Sound /
Controllers / System / Library / App in `SettingsListView.SectionIndex`, same art style);
fast-forward audio (build-49, tested); DS upscaling (build-55, tested, merged Dec 7 2026); FPS
counter (build-64, tested, merged Dec 8 2026); FSR look (build-73, tested, merged Dec 8 2026).
1. **Owner tests build-82** (FSR on AirPlay, branch `claude/fsr-airplay`; see Done): FSR vs
   Original on the TV, DS at 1x and 2x-4x, touch on the DS bottom screen. If it works, merge it
   into main, with the owner's OK.
2. **Owner tests build-94** (owner, Dec 10: "Merge clean up with the FPS build"; see Done):
   build-88's game rate (DS + GB/GBC/GBA) + cleanup 3 + the 3DS game rate in one build, from
   branch `claude/3ds-game-rate`. With the FPS counter on, a DS game drawing 3D shows "60 FPS ·
   game 60" (or 30), a GBA game "game 60" while the picture moves, a 3DS game "game 30" in 30 fps
   scenes; plus the cleanup's removals. Merge with their OK.
3. **Owner tests build-101** (RES crash fix + game log, branch `claude/res-fix`; see Done): the
   DS 1x to 2x switch again. If a "Game closed" alert shows, they send its text; after a freeze,
   they force-close, open the app without starting a game and send Files > On My iPhone > Manic
   EMU > Logs > `game-log.txt` (`game-log-previous.txt` once a game has been started again). Fix
   the cause they name.
3b. **Owner tests build-111** (DS OpenGL fix; branch `claude/ds-gl-fix` = build-101 + the `smooth` fix, owner said
   build it Dec 11): DS core rebuilt with `[melonds-gl]`, then the IPA. Owner tests DS 1x to 2x-4x.
4. **Owner tests build-114** (What's New on top of the DS fix; branch `claude/changelog`; see
   Done): DS Resolution 1x to 2x-4x (build-111's fix), Settings > App > What's New, and the note
   after the update. The owner couldn't install it at first: their sideloading Apple ID was locked
   (SideStore: "This Apple Account is not active. (-20755)"; Dec 11, unlocking at iforgot.apple.com).
5. ~~Skin import~~: owner, Dec 12: skin import works fine (the GBA skin imported). Nothing to do.
6. **Owner tests build-122** (120 Hz; see Done): with the FPS counter on, option on shows "60 FPS ·
   120 Hz" in a game (fast-forward shows up to 120), Low Power Mode "· 60 Hz", games at normal speed,
   DS 2x-4x too; option off looks as before (no Hz shown). If "· 120 Hz" shows with the option off,
   iOS raised it unasked (the safety net handled it; note it here).
7. **Owner tests build-128** (3DS texture filter; branch `claude/texture-filter` = `claude/120hz` + the filter; owner
   asked Dec 11 after 120 Hz; code and Linux tests done Dec 12, compile check run 118 passed with no
   new warnings; see Gotchas): owner said build it Dec 12 (its What's New entry is in). Owner tests a
   3DS game at 2x-4x: Off vs ScaleForce/xBRZ. (Async 3DS shader compilation needs a core rebuild,
   which isn't possible: see Findings, "3DS core source".)
8. ~~Pokémon Omega Ruby compatibility on Azahar~~: dropped (owner, Dec 12).
9. **Owner tests build-141**, the combined build (fixes + Screenshot on top + haptics + Resume Games + Back Up Saves, see
   Gotchas, "Combined build"; owner said build them as one, Dec 12; compile check run 139 passed).
   Owner tests: Core Settings per game, the game menu, button taps, closing and reopening a game
   (Continue / Start Fresh), Settings > Library > Back Up Saves.
   Earlier plan: **Fixes build** (branch `claude/fixes` = `claude/texture-filter` + two fixes the owner OK'd Dec
   12, see Gotchas: Core Settings per game/system, GET_VARIABLE copies): build after the texture
   filter build, with the owner's OK, plus its What's New entry.

10. **Owner tests build-152**, the one-tap switches build (branch `claude/fsr-switch`: FSR, 120 Hz, Battery Saver, High
    Resolution, Smooth Textures; see Gotchas): owner said build it as one and merge into main (Dec 13);
    compile check run 150 passed (no warnings in the changed files).
11. **DS fix build** (branch `claude/ds-gl-60hz`, from main = build-162; see Findings, "DS 2x+ slow"):
    build with the owner's OK. Then the owner tests DS 2x-4x (FPS counter on) and fast-forward back to
    1x, and sends `game-log.txt` if anything is still off; the timing lines say where the time goes.

11. **Owner tests build-184** (build-176's HDR + fast-forward 60/120/240, with both HDR start crashes fixed; branch `claude/hdr`, see Gotchas, "HDR"). Owner tests HDR on/off and the three brightness levels in a 3DS and a GBA game, and sends the
    game log if it stays SDR (its "Vulkan: swapchain" line says why).
12. **Owner tests build-191**, the DS read-back build (`claude/ds-readback`, see Gotchas, "DS read-back"): melonDS DS renders OpenGL off-screen and hands the frames over as
    software frames, so DS 2x-4x runs on the Vulkan driver too (HDR, slang looks, 120 Hz measuring).
13. **Widgets build** (branch `claude/quirky-shannon-kx5g64`, see Gotchas, "Widgets"): compile check run 198 passed (IPA: app + ManicWidget.appex carry the App Group, JITEnabler none, widget version/build = the app's; no warnings in the changed files); owner said build it and push it to the store (Dec 18). Published as **build-206** (Dec 18, ~23:50 UTC, after about 25 tries for a Mac from 17:32); release and SideStore copy (2.0.206) checked: app + widget carry the App Group (also after ipa-signer's repack), JITEnabler none, widget version = app's. ipa-signer was run by hand.
    Owner tests: SideStore install (App Group + a third App ID), play a game, add Continue Playing / Recent
    Games / a Lock Screen widget, tap them (cold start and with the app open), a game link while playing.
14. **Owner tests build-215** (everything above in one): Sharper Motion, Polished Crystal's cover (Free Covers), widgets,
    and plays a DS game at 2x for 20 s, then sends `game-log.txt`: the DS "timing (300 frames)" lines say where the
    30 FPS comes from (Blue Rescue Team, JIT on, 120 Hz off). Fix that part next.
23. **Owner tests build-350**: import Majora's Mask and the .zip files that failed in 345, then all 12 again (known ones must be skipped
    fast); how long does a big one take? If one fails: the message and `Logs/import-log.txt`.
22. **Owner tests build-345**: import the 3 zipped 3DS Zeldas (Auto-Lock off, app open): does the percentage reach the end? If not,
    the percentage it stopped at.
21. **Owner tests build-341**: import 3 games at once (7z too; if it hangs, send `Logs/import-log.txt`), achievements connect in a game,
    Wi-Fi import from a computer with the code, Back Up Saves then Restore Backup (sign in again after a whole-library restore).
20. **Owner tests build-320**: covers (FireRed, SoulSilver) load, fast-forward at 120 on every speed, swipe the What's New note away,
    a DS resolution change (no WFC message), Continue and the quick load preview, headphones with Keep Game Open.
19. **Owner tests build-299**: + menu (each row), Assign Skins, "Use it now?" after a skin import, the game menu upright and sideways (big buttons,
    groups), AirPlay to a TV.
18. **Owner tests build-290**: default skins back, RES and fast-forward don't crash, the DS layout, re-import own skins, Saves >
    Copy Backups Outside the App, Restore Backup without the stuck spinner. The Blue Rescue Team state of Dec 21 needs the
    European ROM (they had the USA one).
17. **Owner tests build-243**: Auto Backup (close a game, then Files > Manic EMU > Backups), Siri "Continue playing in Manic
    EMU", the Shortcuts app's Play Game, Cheat Codes > search > Built-in Cheat List; everything still loads (stripped build).
    Then the UI pass the owner picks (dark mode contrast: LabelTertiary #403E46 is 1.4-1.8:1 on the dark backgrounds,
    LabelSecondary 4.6:1 on #27272E; Import tab -> a + button and a Saves tab; bigger game-menu targets; OLED black).
16. **Owner tests build-231**: DS at 2x-4x with the FPS counter (should hold 60, fast-forward should go above it); the game
    log's "Frames for the frontend" line says which path ran and the core's timing line should show read-back start near 0.
15. **Island / Restore / Cool-Down build** (`claude/island-backup-cool`, see Gotchas): owner tests the Dynamic Island
    (start a game, swipe home), Back Up Saves then Restore Backup, and a long 3DS/DS 2x+ session for the cool-down toast.

## Working style the owner asked for
- No mistakes: verify everything you can (parse the project file, check file lists, inspect the IPA).
- Short progress notes every 5-10 minutes during long work.
- Small changes go together into one build (owner, Dec 26: "I'm okay with small builds being put together into one larger patch"; it also leaves
  GitHub's shared Macs to others). Keep one commit per change, so failures are easy to pin down. Big or risky changes still get their own build.
- **Several builds of the same code at once (owner, Dec 25: "If one starts to compile cancel the other keep this persistent"):** as soon as one
  gets a Mac and compiles, cancel the others (stop their watcher first, or it re-runs them). So start them all with `publish` on: the one that
  is left must be one that can ship. If it then fails, start again.
- Plain language and short answers; they're on a phone.
