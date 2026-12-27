# Azahar (3DS core)

The shipped 3DS core (`Cores/azahar.libretro.framework`, LC_UUID
`C6C274C5-7086-38B8-A496-AD6F0F7A64DF`) comes from `Daiuno/azahar`, branch `manic-alpha3`, commit
`37b58e2` (Azahar 2127.0 Alpha 3 + Manic's libretro extensions, `libretro_azahar.h`: its
`libretro.osx.def` matches the core's 32 exports exactly), plus changes that were never published.
Its symbols aren't stripped (about 57,000 named functions), which is what made the work below
checkable.

## It can't be rebuilt as shipped (checked Dec 10 2026)
- Its version strings say it was built with Xcode's iOS 27.1 SDK (Oct 30) from a local branch
  `manic-decryption` at 37b58e2 with uncommitted changes (`37b58e2db-dirty`). From the binary,
  those changes add decryption of encrypted games: a `FileSys::CtrIOFile` class (reads through
  AES-CTR), a key helper in `NCCHContainer::Load` ("{} KeyX missing") and `aes_keys.txt` loading
  in `key.cpp` ("aes_keys.txt was not found, encrypted ROMs cannot be decrypted"). Clean 37b58e2
  refuses encrypted games (`ErrorEncrypted`), so a core built without them would stop encrypted
  .3ds/.cci games from loading (the app imports `aes_keys.txt` for them: `ThreeDS.hasAesKeys`).
  The fork's own decryption commit (3fd6d9d7, April 2026) is older and different.
- 37b58e2's submodules point at commits that were never published: `externals/dynarmic`
  `a1ab1f3e` and `externals/oaknut` `ff54b248` (not on Daiuno's, azahar-emu's, PabloMK7's or
  lioncash's GitHub; Daiuno/dynarmic master is `c761419e`, Daiuno/oaknut main `d0a96302`). A CI
  build of 37b58e2 stopped at the checkout ("not our ref"). dynarmic is the CPU JIT, so swapping
  in another revision isn't a safe guess.
- 3DS save states only load in a core built from the same revision (`src/core/savestate.cpp`
  compares the git hash), so moving to a newer revision that does build would break every 3DS
  save state.

**Checked again Dec 27 2026:** `Daiuno/dynarmic` master is now `a1ab1f3e`, so that part is public.
Still missing: oaknut `ff54b248` (also `2eba6f31`, which the newer `manic` branch uses; not on Daiuno's,
azahar-emu's or merryhime's GitHub) and the decryption changes (no `CtrIOFile` or `aes_keys.txt` in
`src/core` of `manic`, `4583bbb2`). 37b58e2 is in the history of `manic`. The owner has a message to send
to the developer asking for both.

So the 3DS core stays as shipped. (Branch `claude/3ds-game-rate` first had a rebuild workflow and
a patch exporting the frame count, commits 866f3dab and 747ea782; they were reverted after the
CI checkout failed.) Async shader compilation, which needs a core change, is blocked the same way.

## The 3DS game rate without a rebuild
Azahar counts the frames the game shows for its own "Game FPS" (`PerfStats::game_frames`), but the
libretro core doesn't export it. `manic_azahar_game_frames` in
`Dependencies/Libretro/ui/drivers/ui_cocoatouch.m` reads it from the core's memory, only for this
exact binary (its LC_UUID), through `vm_read_overwrite` (a bad address fails instead of
crashing). What it relies on, from the binary (unslid addresses; `__TEXT` starts at 0):
- `Core::System::s_instance` (0x955d768) is the System object; its first field is
  `perf_stats`, a `std::unique_ptr<PerfStats>` (null until a game loads).
- `System::Load` (0x9cf5c) allocates a new PerfStats (0x1a5f38 bytes), stores it at System + 0,
  and `PerfStats::GetAndResetStats` (0x42ed68, called only there) zeroes the counters. So the
  count starts at 0 with every game load.
- `VideoCore::GPU::SetBufferSwap` (0x4978d0), for screen 0 (the top screen), takes the PerfStats
  mutex and adds 1 to the u32 at PerfStats + 0x1a5e6c: `game_frames`, written nowhere else. The
  layout (Apple's `std::mutex` is 64 bytes): title_id 0x40, current_index 0x48, perf_history
  0x50 (216000 doubles), reset_point 0x1a5e50, reset_point_system_us 0x1a5e58,
  accumulated_frametime 0x1a5e60, system_frames 0x1a5e68, game_frames 0x1a5e6c.
- The core runs on the main thread (RetroArch's run loop), like the FPS counter's timer.

`CoreSource/tests/fps/run.sh` reads the UUID, `s_instance`, the counter's offset and the
PerfStats size from the binary again (llvm-nm, llvm-objdump) and fails if they don't match the
constants in `ui_cocoatouch.m`. A different Azahar binary is simply not recognised (no game
number on 3DS, everything else unchanged).
