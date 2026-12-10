# Azahar (3DS core) rebuild

The shipped 3DS core (`Cores/azahar.libretro.framework`) comes from `Daiuno/azahar`, branch
`manic-alpha3`, commit `37b58e2` (Azahar 2127.0 Alpha 3 + Manic's libretro extensions,
`libretro_azahar.h`). Its version strings say it was built with Xcode's iOS 27.1 SDK from a local
branch named `manic-decryption` with uncommitted changes (`37b58e2db-dirty`); those changes
aren't published. The shader cache version in it matches the clean source, so they didn't touch
the shader files that version is made from.

`.github/workflows/build-azahar.yml` (`[azahar]` in a commit's first line, or by hand) rebuilds
that commit for iOS with the patches in this folder, checks the result against the shipped core
and commits it to `Cores/azahar.libretro.framework`. With `[build]` in the same first line, the
IPA build starts after the new core is committed.

Patches:
- `0001-game-frame-count.patch`: exports `retro_manic_game_frame_count`, the frames the game
  itself finished (top-screen buffer swaps, which `PerfStats::EndGameFrame` already counts for
  Azahar's own "Game FPS"), for the FPS counter's game rate. A static atomic counter, never reset.

Rules:
- Apply the patches, don't commit them: 3DS save states only load in a core built from the same
  revision (`src/core/savestate.cpp` compares the git hash), so HEAD must stay `37b58e2`.
- Don't change the files hashed into the shader cache version
  (`CMakeModules/GenerateSCMRev.cmake`), or every game's shader cache is thrown away.
- The workflow fails unless the new core has the shipped core's 32 exports plus the new one, the
  same linked libraries, minimum iOS 15.0, the revision `37b58e2db1d62738e8de2c9b0973fbcee2376e47`,
  the shader cache version `8cda7aae85f681cb8cd93147b55c1aae` and the same `citra_*` option keys.
  Other text differences go to the `ci-logs` branch (`azahar/strings-only-*.txt`) for review.
