# Manic EMU QoL build: handoff notes

A stripped-down, performance-focused fork of Manic EMU (iOS emulator, Swift + C/C++ cores).
Owner works from Windows + iPhone 17 Pro, **no Mac**: every build runs in GitHub Actions and
is sideloaded (SideStore / AltStore / Sideloadly). See `QOL.md` for provenance and the plan.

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
- Last good build: **build-49** (commit 00fff7d5, from branch `claude/ff-audio`, merged into
  main) = build-40 + fast-forward audio (no crackle, normal pitch; build-47 was the crackle fix
  alone). Tested on the owner's iPhone 17 Pro. IPAs checked against the build before them: only
  the audio code changed. Run numbers count skipped runs too (that's why there's no build-48).
- Before it, build-40 (commit dd174b3) = build-26 (47dbbc6, UI cleanup) + the library crash fix
  below. IPA verified: exactly the Azahar, melonDS DS and mGBA frameworks (+ hidden Citra),
  byte-identical to `Cores/`. Tested on the owner's iPhone 17 Pro (iOS 27.2): Pokémon X (.cci)
  imports and plays; JIT works with Settings > System > JIT > Built-in Debugger and a remote
  (RPPairing) pairing file from idevice_pair, with LocalDevVPN connected (see "JIT on the phone").
- Out for testing: **build-55** (commit c8171879 on `claude/ds-upscaling`, not on main yet) =
  build-49 + DS upscaling (see "DS upscaling" under Done). It's the first IPA with a melonDS DS
  core built by our CI: builds 40-49 shipped Manic's original melonDS DS binary. Compared with
  that binary, ours has all 73 of its core options (+2 for OpenGL), the ARM64 JIT and the same
  melonDS 0.9.5 save-state code; it links OpenGLES and no longer links IOKit/CoreFoundation (the
  original imported nothing from them). IPA checked against build-49: only the app, Libretro, the
  DS core, System.core (the GLSL fix) and Info.plist (build 1055) changed. Assets.car and
  RealmSwift differ only in ordering (same entries; every stub calls the same function). The
  SideStore copy (2.0.55) matches the release except the version numbers.
- A build job cancelled with "The job was not acquired by Runner of type hosted" (with the notice
  "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue
  times") means GitHub had no free Mac. Since early Nov 2026 this hits every macOS arm64 label
  (macos-latest, macos-15, xcode-27), worst in the afternoon and evening UTC (GitHub community
  discussion #211885; GitHub hasn't answered). Re-run the failed job (`rerun-failed-jobs`), which
  keeps the run number and so the release name. Each try waits about 15 minutes, and GitHub allows
  50 re-runs per run (after that, start a new run). build-49 needed 9 tries; build-55's DS core
  needed 25 (16:00-22:15 UTC), then its IPA build got a Mac at once. Only `xcode-27` (and
  `xcode-27-xlarge`) have the iOS 27 SDK (`macos-26`/`macos-latest` stop at Xcode 26.6). Larger
  (`-xlarge`) runners are only for organizations on GitHub Team/Enterprise plans, so this
  personal account can't use them.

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
- **melonDS DS + Manic's custom layout** (the only layout Manic uses): the OpenGL screen pass must
  handle `ScreenLayout::Custom` (it drew nothing before). In OpenGL mode the max output for the
  custom layout is 4096: RetroArch makes its framebuffer a power-of-two square of the max, and the
  generic max (8198) meant 16384x16384, about 1.5 GB. The frontend framebuffer has no depth.
- **melonDS DS save states in OpenGL mode:** the console only starts on the first frame, and
  starting it resets it, so a state loaded earlier (Manic's reload-keeping-state, resuming at
  2x+) is kept and loaded right after the start (`CoreState::_pendingSavestate`).
- **Tests (Linux):** `CoreSource/tests/gl/run.sh` (both GL builds, test ROMs, layouts, save
  states, software scaling; needs Mesa + arm-none-eabi-gcc) and `CoreSource/tests/audio/run.sh`
  (fast-forward audio: the time-stretcher's pitch, clicks, lengths and memory safety, and the
  real fast-forward block of `audio_driver.c` in buffer scenarios). Run them after touching
  melonDS or the audio driver.

## Installing on the iPhone
Signing and installing is a separate repo, `duhdawgg/ipa-signer`. It checks hourly for new
`build-N` releases here and signs them, using a read-only token, so this repo could be private
(it is public as of Dec 2026, which also makes GitHub's standard runners free for it).
Keep the release naming (`build-N`, one `.ipa` asset). The SideStore copy of build N gets version
2.0.N (SideStore only offers updates when the version goes up; Manic reads the version as the
number 20N when deciding to refresh System.core and to run migrations). ipa-signer also hosts the SideStore
source (`raw.githubusercontent.com/duhdawgg/ipa-signer/apps/altstore.json`).
- ipa-signer's repack sets 2.0.N / build N in the app's and JITEnabler.appex's Info.plist, and
  garbles one non-ASCII file name (HXPhotoPicker's sample music `天外来物`; our CI zip has no
  UTF-8 flag). Harmless, and the same in every build so far.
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
  App "Manic EMU QoL" Is Opened > Set VPN: Connect LocalDevVPN.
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
    visible), skin import (.manicskin/.deltaskin/.gammaskin/.playcase), PlayCase skins for
    GB/GBC/GBA/DS, Nimbus (3DS Pretendo installer), RetroAchievements, AirPlay.
  - Removing a Swift file: also remove it from `project.pbxproj` (every target's build phase).

- Fast-forward audio, every core (builds 47 and 49, on main, tested by the owner):
  - Fast-forward audio for every core: RetroArch's speedup (now on) was rewritten to measure the
    game speed over time windows instead of single flushes, and to start each fast-forward at the
    target speed. No overflow (the crackle) or gaps in any tested scenario. Shipped in build-47.
  - Fast-forward audio at its normal pitch (on top of the above): the speedup resampled the audio
    by the speed, so the pitch rose with it (2 octaves at 4x). Now it's time-stretched instead
    (`Dependencies/Libretro/audio/audio_ff_stretch.h`, included only by `audio_driver.c`, so no
    Xcode project change): WSOLA with SoundTouch's settings (40 ms slices, 15 ms search, 8 ms
    crossfade at 2x+), slices copied out as their input arrives and placed so the output never
    waits for input. Each flush hands out exactly input / speed, the amounts resampling gave, so
    the output buffer behaves exactly as in build-47 (same levels in every simulated scenario);
    leftovers are paid or dropped when fast-forward ends, with a crossfade back into normal audio.
    If it can't allocate, it falls back to the old resampling. Shipped in build-49. At 4-5x it
    sounds choppy (short bits of a lot of audio), as in any emulator that does this.

- DS upscaling, in **build-55** (out for testing; not on main yet, it's on `claude/ds-upscaling`):
  - DS OpenGL ES 3.0 port of melonDS's OpenGL renderer: output pixel-identical to desktop OpenGL
    at 1x/2x/4x; iOS core verified in CI (arm64, OpenGLES.framework, 136 imports, all ES 3.0).
  - DS Resolution option: 1x = software renderer (as now), 2x-4x = OpenGL at that scale. Scale
    changes are live; switching renderers reloads the game keeping its state.
  - Display shaders at DS 2x-4x: RetroArch runs its OpenGL video driver there, which only runs
    GLSL, so the game's slang look is swapped for its GLSL twin (`Shader.glslEquivalent`: the 9
    built-in looks ship in both kinds; RetroArch's downloaded GLSL pack mirrors the slang one).
    Looks without a twin (saved custom tweaks) show no shader at 2x-4x and the layout uses device
    pixels. The twin goes on after the renderer-switch reload (`setShaderAfterNextLoad`, applied at
    the end of `loadGame` in the RetroArch fork). All 28 built-in GLSL passes compile as OpenGL ES
    (`adaptive-sharpen-pass1.glsl`, used by Cartoon, had `##` token pasting, which ES lacks).
  - DS 1x (software) speedup: Manic's device-pixel layout was scaled with a division per pixel
    and fully cleared every frame; now a column table, row copies, and a clear only on layout
    changes. About half the frame time at device resolution on the Linux test machine (16 ms
    to 7.5 ms, emulation included); output verified identical.
- Built and checked, **not shipped yet** (on this branch only, commit e92838ec):
  - FPS counter: Settings > Play > FPS Counter (`ExtraKey.fpsCounter`, off by default). A label in
    the top corner of the game screen, refreshed twice a second from RetroArch's frame count
    (`LibretroCore.framesPerSecond`), so fast-forward shows its real rate; frozen while paused.
    The owner dropped the "higher FPS cap" idea (games run at their native rate; above it is
    fast-forward; the app is also limited to 60 Hz: no `CADisableMinimumFrameDurationOnPhone`).

## Findings that drive the next work
- **DS OpenGL, known limits:** melonDS's OpenGL renderer splits quads into two triangles, so
  quads with very different corner colors shade differently than on hardware. Its "Improved
  Polygon Splitting" option fixes that but adds texture seams (upstream behavior), so it stays
  off (users can turn it on per game). At 2x-4x the frontend framebuffer is 4096x4096 (device
  pixels, either orientation); if fast-forward at 2x-4x is slow on the phone, a smaller output
  is the first thing to try. Not yet tried on a device: 2x-4x frame pacing, AirPlay.
- **3DS shaders:** disk shader cache (preloading) is already on by default. Background
  (async) shader compilation exists in Azahar's settings but isn't exposed through the
  libretro core: it needs an Azahar core rebuild (`Daiuno/azahar` fork exists).
- GBA/GBC/GB are 2D: no internal resolution, only display filters.

## Next steps (in order)
Done: UI cleanup (two builds: removals, then settings regrouped into Play / Look & Sound /
Controllers / System / Library / App in `SettingsListView.SectionIndex`, same art style);
fast-forward audio (build-49, tested).
1. **Skin import** (owner's custom GBA skin, `BoroSashikoGBA_v5.manicskin`, doesn't import
   "through the app"): the file passes every check the app's parser makes (zip, info.json, all
   6 layouts incl. iPhone edge-to-edge, 11 buttons each, 31 PDFs). Waiting for the exact message
   when importing from Settings > Look & Sound > Assign Skin > GBA > + with no game open
   (imports while a game is open show no message at all, even on failure: `FilesImporter`
   `silentMode` = `PlayViewController.isGaming`).
2. **DS upscaling build**: out for testing as build-55 (`claude/ds-upscaling` = main + the DS
   commits + the CI's core commit c8171879). When the owner confirms it works, merge
   `claude/ds-upscaling` into main and make build-55 the last good build.
3. **FPS counter build** (Settings > Play > FPS Counter, done, see above): its own build, after
   the DS merge (cherry-pick e92838ec onto main on a new branch).
4. Better texture filtering; async shader compilation (Azahar core rebuild, `Daiuno/azahar`).
5. Pokémon Omega Ruby compatibility on Azahar.

## Working style the owner asked for
- No mistakes: verify everything you can (parse the project file, check file lists, inspect the IPA).
- Short progress notes every 5-10 minutes during long work.
- One feature per build, so failures are easy to pin down.
- Plain language and short answers; they're on a phone.
