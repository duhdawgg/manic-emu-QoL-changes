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
  (RPPairing) pairing file from idevice_pair, with LocalDevVPN connected.
- A build job cancelled with "The job was not acquired by Runner of type hosted" means GitHub's
  `xcode-27` Macs were all busy (often 18:00-21:00 UTC; build-49 needed 9 tries): re-run the
  failed job, which keeps the run number and so the release name. Only `xcode-27` and
  `xcode-27-xlarge` have the iOS 27 SDK (`macos-26`/`macos-latest` stop at Xcode 26.6), and
  `-xlarge` is billed per minute: ask the owner before using it.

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

- **Fast-forward audio (RetroArch fork):** `audio_fastforward_speedup` must stay on (Manic sets
  it in `PlayViewController`), or fast-forward overflows the output buffer and crackles. The
  speed is measured over time windows in `audio_driver_flush`; the audio is time-stretched in
  `Dependencies/Libretro/audio/audio_ff_stretch.h` (included only by `audio_driver.c`, so no Xcode
  project change; the framework is one unity build through `griffin/griffin.c`). Each flush hands
  out exactly input / speed, the amounts the old resampling gave: don't hand out slices whole as
  they're made (that put the buffer a slice ahead or behind at every fast-forward, and gaps or
  crackles built up over short taps). Tests: `CoreSource/tests/audio/run.sh` (Linux, gcc): pitch,
  clicks, lengths, memory safety (ASan/UBSan), and the real fast-forward block of `audio_driver.c`
  in 9 buffer scenarios. Run them after touching the audio driver.

## Installing on the iPhone
Signing and installing is a separate repo, `duhdawgg/ipa-signer`. It checks hourly for new
`build-N` releases here and signs them, using a read-only token, so this repo can stay private.
Keep the release naming (`build-N`, one `.ipa` asset). The SideStore copy of build N gets version
2.0.N (SideStore only offers updates when the version goes up; Manic reads the version as the
number 20N when deciding to refresh System.core and to run migrations). ipa-signer also hosts the SideStore
source (`raw.githubusercontent.com/duhdawgg/ipa-signer/apps/altstore.json`), since this repo is private.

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
- Fast-forward audio, every core (builds 47 and 49):
  - No crackle (build-47): the speedup measures the game speed over time windows instead of
    single flushes, and starts each fast-forward at the target speed.
  - Normal pitch (build-49): resampling by the speed raised the pitch with it (2 octaves at 4x);
    now slices of the audio play at normal speed and what lies between is skipped (WSOLA with
    SoundTouch's settings: 40 ms slices, 15 ms search, 8 ms crossfade at 2x+). Pitch within 0.3%
    at 1x-5x; buffer levels identical to build-47 in every simulated scenario. At 4-5x it sounds
    choppy (short bits of a lot of audio), as in any emulator that does this.

## Findings that drive the next work
- **DS upscaling:** done and tested on `claude/modest-galileo-eeyepu` (see Next steps); its
  CLAUDE.md has the details. What it took: melonDS DS's iOS build disables OpenGL, and only the
  GL renderer can upscale. The renderer targets desktop GL 3.1 (`#version 140`); iOS has GLES 3.0. Biggest
  blocker: `glColorMaski` (26 uses, not in ES 3.0); a likely route is
  `GL_EXT_shader_framebuffer_fetch` (Apple GPUs) to apply masks in the shader. Also needed:
  `glMapBuffer` → `glMapBufferRange`, `glBindFragDataLocation` → layout qualifiers, and the
  2D compositor shaders. The app also sends DeSmuME's resolution key for DS, which melonDS ignores.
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
   (imports while a game is open show no message at all, even on failure).
2. **DS upscaling build:** done and tested on `claude/modest-galileo-eeyepu` (GLES 3.0 port of
   melonDS's GL renderer, DS Resolution 1x-4x, shader twins at 2x-4x, faster 1x). Its own build:
   `[melonds-gl][build]` in a commit's first line (rebuilds the DS core with OpenGL ES, commits
   it, then builds the IPA). Its commits are mixed with the FPS counter's on that branch, so
   cherry-pick them onto main first.
3. **FPS counter build** (Settings > Play > FPS Counter): done on that branch too; its own build.
4. Better texture filtering; async shader compilation (Azahar core rebuild, `Daiuno/azahar`).
5. Pokémon Omega Ruby compatibility on Azahar.

## Working style the owner asked for
- No mistakes: verify everything you can (parse the project file, check file lists, inspect the IPA).
- Short progress notes every 5-10 minutes during long work.
- One feature per build, so failures are easy to pin down.
- Plain language and short answers; they're on a phone.
