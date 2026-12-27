# Project history: builds, skins, signing

A plain-language record of what was built, what was learned, and what to watch out for. The
technical handoff notes (file names, code details, tests) are in `docs/NOTES.md`; this file is the
short story of the project for the owner and the next session.

Last updated: Dec 13 2026.

## 1. Builds

Every build runs on GitHub's Macs (the owner has no Mac). A build is published as a release named
`build-N`, signed by `duhdawgg/ipa-signer`, and shows up in SideStore as version `2.0.N`.

| Build | Date | What it added | Tested by owner |
| --- | --- | --- | --- |
| 12 | Nov 2026 | First working build of the QoL fork (3DS Azahar, DS melonDS DS, GB/GBC/GBA mGBA) | yes |
| 26 | Nov 28 | UI cleanup: promo links, Trigger Pro, BitBop/PlayCase ads and removed systems gone; settings regrouped | crashed on launch with games in the library |
| 40 | Nov 30 | Fix for that crash (the game list looked up removed systems) | yes, works |
| 47 | Dec 1 | Fast-forward without crackle | yes |
| 49 | Dec 1 | Fast-forward at normal pitch (time-stretched) | yes |
| 55 | Dec 4 | DS upscaling: Resolution 1x-4x (OpenGL ES renderer), shaders at 2x-4x, faster DS 1x | yes, 4x removes the pixelation |
| 64 | Dec 8 | FPS counter (Settings > Play, and a game-menu switch) | yes |
| 73 | Dec 8 | FSR look (sharp upscaling) | yes |
| 82 | Dec 9 | FSR drawn at the TV's resolution on AirPlay | not yet |
| 88 | Dec 10 | FPS counter shows the game's own rate (DS, GB/GBC/GBA) | not yet |
| 94 | Dec 10 | Same for 3DS + cleanup 3 (help buttons, cloud/network import, About/Terms rows gone) | not yet |
| 101 | Dec 11 | RES crash fix ("Game closed" alert instead of a crash) + game log file | not yet |
| 111 | Dec 11 | DS 2x-4x fixed (the phone rejected a shader word, `smooth`) | not yet |
| 114 | Dec 11 | What's New list (Settings > App) | not yet |
| 122 | Dec 12 | 120 Hz option | not yet |
| 128 | Dec 12 | 3DS texture filter (and xBRZ actually works) | not yet |
| 141 | Dec 12 | Core Settings fix, small memory leak fix, Screenshot at the top of the game menu, faster first haptic tap, Resume Games, Back Up Saves | not yet |
| 152 | Dec 13 | One-tap game-menu switches: FSR, 120 Hz, Battery Saver, High Resolution, Smooth Textures | not yet |
| 157 | Dec 13 | Smaller app (108 to 78 MB): two locked databases the app could never read removed | not yet |
| 162 | Dec 13 | Cover Scraping without a key: Free Covers (libretro box art) | not yet |

On Dec 12 the owner had everything merged into `main` (main = build 141's code; on Dec 13 build 152's). Build 73 is the
last build the owner tested; everything after it is waiting for a test on the phone.

### What was learned about building

- **Tags only count in a commit's first line.** `[build]` builds the app, `[melonds]` rebuilds the
  DS core, `[melonds-gl]` rebuilds it with the OpenGL ES renderer (needed for DS 2x-4x). A tag in
  a commit's body once rebuilt the DS core by accident, which is why this rule exists.
- **Never put a build tag in a commit without the owner's OK.** Compile checks (`publish` off) are
  free to run: they build the app but publish nothing.
- **GitHub often has no free Mac** (since early Nov 2026, worst in the afternoon/evening UTC). The
  job gets cancelled with "The job was not acquired by Runner". Re-run the failed job; it keeps the
  build number. Builds have needed up to 26 tries.
- **Build numbers count every workflow run**, including skipped ones, so numbers jump (no build 48).
- **Every build gets its own build number** (1000 + run number). The app only refreshes its
  bundled files (shaders, skins, keymaps) when that number goes up. Before this, updates kept old
  files.
- **Every published IPA is checked** against the build before it: same file list, cores
  byte-identical to `Cores/`, and only the expected parts changed. The SideStore copy is checked
  too (only the version numbers may differ).
- **One feature per build** was the rule until Dec 12, so a problem points at one change. The
  owner has since asked for combined builds twice (141 and the switches build).
- **Linux tests** cover the hard parts that can't run on the phone here: DS OpenGL (pixel-identical
  to desktop OpenGL), audio, FSR, FPS counting, 120 Hz pacing, core shutdown, texture filter,
  memory leaks. They can't catch everything: the phone's shader compiler rejected `smooth`, which
  Linux accepted (that broke DS 2x-4x until build 111).
- **The 3DS core can't be rebuilt.** Part of its source was never published (including decryption
  for encrypted games). Features that need the 3DS core changed (async shader compilation) aren't
  possible; the 3DS game rate reads the core's memory instead.
- **Don't edit the 3DS settings files** (`Azahar.opt`, `3DS.ini`) unless the owner asks.

## 2. Skins

All skins were made from the owner's own Boro Sashiko designs (denim, sashiko stitching, Mt Fuji,
torii). Only the final files matter; earlier versions can be deleted in the app.

| Skin | Versions | Notes |
| --- | --- | --- |
| Boro Sashiko GBA | v5 (owner's) | Checked against the app's import rules: valid. Imports fine (owner, Dec 12). |
| Boro Sashiko 3DS | v1-v6 | v2 added a RES button (left of HOME) and a torii patch; v3 moved the torii into the A/B/X/Y pad; v4 made the phone landscape a full-width stacked layout with Fuji strips in the side bars; v5/v6 bigger X/Y/A/B, swapped joystick/D-pad sizes, gold strips. **v6 is the latest.** |
| Boro Sashiko DS | v1-v3 | Made from 3DS v6. No circle pad (D-pad mirrors X/Y/A/B, same size); ZL/ZR became SELECT/START; v2 hugged the top screen to the DS's 4:3 shape (no black bars); **v3 removed RES** and put back HOME and FF. v3 is the latest. |

### What was learned about skins

- **A `.manicskin` is a zip:** `info.json` plus PDF images. `info.json` has the name, an identifier,
  the system (`gameTypeIdentifier`, e.g. `public.aoshuang.game.ds`) and the layouts.
- **Six layouts:** iPhone standard and edge-to-edge (the iPhone 17 Pro uses edge-to-edge), each in
  portrait and landscape, plus iPad portrait and landscape.
- **Every new version needs a new identifier.** Manic refuses to import a skin whose identifier it
  already has ("Identifier … already exists"). That's why each version installs next to the old one.
- **Import with no game open:** Settings > Look & Sound > Assign Skin > pick the system > "+".
  Importing from the game menu fails silently if something is wrong.
- **Buttons must sit exactly on their art,** and neighbouring touch areas must meet exactly (no gap,
  no overlap), or one tap can hit two buttons.
- **Edge-to-edge landscape:** keep controls clear of the Dynamic Island and the rounded corners.
- **DS: don't map ZL.** On DS it switches on the microphone. ZL/ZR became SELECT/START.
- **The RES button (`resolution` input) crashed DS Pokémon games** when it switched 1x to 2x
  (Dec 10). The crash itself is fixed (build 101: a "Game closed" alert instead), and DS 2x-4x was
  fixed in build 111, but the DS skin dropped RES anyway. The 3DS skin still has it.
- **Skin import works** (owner, Dec 12). Custom skin import (`.manicskin`, `.deltaskin`,
  `.gammaskin`, `.playcase`) must keep working in every build.
- The skin files and the scripts used to make them were kept in the working session, not in this
  repo. Ask for a skin file and the latest version gets sent again while that session exists.

## 3. Signing and installing (SideStore)

### How it works

- `duhdawgg/ipa-signer` signs the newest `build-N` release and lists it in the SideStore source
  `https://raw.githubusercontent.com/duhdawgg/ipa-signer/apps/altstore.json` as version `2.0.N`.
- It runs every hour at :41, but GitHub often runs it late or skips it. After a build, Claude starts
  it by hand (the owner OK'd that on Dec 10). It only takes the **newest** build, so a build that is
  replaced before it runs never reaches SideStore.
- SideStore only offers an update when the version number goes up.

### Getting an update onto the phone

- **Open the Browse tab** and tap Update next to Manic. Pulling down on Sources doesn't reload
  anything; Browse, News and My Apps do. The Updates list in My Apps can miss an update.
- **Fallback:** download
  `https://github.com/duhdawgg/ipa-signer/releases/download/manic-builds/ManicEmu-QoL-build-N.ipa`
  in Safari, then SideStore > My Apps > + > **Choose from Files**.
- **Not "Install from URL":** SideStore takes the bundle ID from the file name there, and the
  install fails ("The bundle ID … does not match").
- **Extensions prompt:** pick **"Keep App Extensions (Register App ID for Each Extension)"**. Manic's
  extension is the JIT helper. "Remove App Extensions" deletes it and JIT stops working.

### Free Apple ID limits (the source of most install problems)

- **10 new App IDs per 7 days.** Manic uses 2 (the app and the JIT helper). App IDs expire after 7
  days and SideStore registers them again, which uses up the 10. Removing apps doesn't give any back.
  The error says "Maximum App ID limit reached" or "too many App IDs". Fix: wait for the week to
  reset (SideStore > Settings > App IDs shows the dates).
- **3 apps signed with free Apple IDs per phone.** The error says "This device has reached the
  maximum number of installed apps using a free developer profile". It lists the apps; each one's
  team ID (the letters after the bundle ID) shows which Apple ID signed it.
- **An app signed by a different Apple ID is a different app.** Its bundle ID ends with that
  Apple ID's team ID, so it installs next to the old one and starts empty. It can't update the old
  app in place.

### Dec 11-12: the Apple ID lockout

- The owner's sideloading Apple ID got locked (SideStore: "This Apple Account is not active.
  (-20755)"). Unlocking is at iforgot.apple.com; it stayed locked.
- Advice given: don't use your main Apple ID in SideStore, and don't pay for a developer account
  just for this.
- The owner signed SideStore in with a new free Apple ID. Manic then had to be installed again as a
  new app, which meant:
  1. Copy Files > On My iPhone > Manic EMU into a "Manic backup" folder (games are in **Datas**,
     saves in **3DS**, BIOS files in **BIOS**). The game list and save states don't come across.
  2. Delete the old Manic, then install from SideStore.
  3. iOS asks to trust the new developer: Settings > General > VPN & Device Management > the new
     Apple ID > Trust.
  4. Move saves back (rename the new empty folders first so Files replaces instead of adding
     "3DS 2"), then import the games from the backup's Datas folder.
  5. Delete the SideStore copy signed by the old Apple ID (Settings > General > VPN & Device
     Management > the old Apple ID's profile; check it lists only SideStore first).
- The owner chose to start fresh for testing and keep the backup folder for later.

### SideStore sign-in settings that worked (Apple returned 503 for older SideStore setups)

- User Customizations: On-Device Anisette off, Reset adi.pb.
- Anisette server `mac-ani.jkcoxson.com`, auto-rotation off.
- Anisette Client Configuration: Client Info
  `<MacBookPro13,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>`, User Agent
  `akd/1.0 CFNetwork/811.5.4 Darwin/16.7.0`, then Save Overrides (never Reset to Defaults).
- The RemoteRP pairing file set as preferred, and a certificate activated under Certificate
  Management.

### JIT

- Manic > Settings > System > JIT > Built-in Debugger, import the RemoteRP pairing file made with
  idevice_pair, LocalDevVPN on, Prepare JIT, Enable JIT on Launch.
- Needs Wi-Fi (any network) or the VPN connected on cellular and then Airplane Mode. The VPN has to
  stay on while playing. A Shortcuts automation can turn LocalDevVPN on when Manic opens.
- JIT makes 3DS and DS games noticeably faster; without it, crackle and slowdown are expected.

## 4. Where to find things on the phone

- **What's New:** Manic > Settings > App > What's New (this fork's builds, newest first).
- **Game log** (send it after a freeze or crash): Files > On My iPhone > Manic EMU > Logs >
  `game-log.txt` (`game-log-previous.txt` once a new game has started).
- **Back Up Saves:** Manic > Settings > Library > Back Up Saves (a zip of every save and save
  state; export only).
