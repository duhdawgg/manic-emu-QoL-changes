# Manic EMU QoL — security review

Reviewer notes for a hand-off to the security team. This is a read-through of the app's
untrusted-input surfaces plus fixes for what was clearly exploitable. Scope is the QoL fork
(`ManicEmu/ManicEmu/Sources`, our RetroArch/`melonds-ds` parts, and the archive libraries it
links). Dates: Dec 27 2026. Everything below is from reading the code; Swift/ObjC here is only
syntax-checked, the fixes are not yet built into an IPA.

## Threat model

The attacker's input is a **file the user opens in Manic**: a ROM / ROM hack, a save, a save
state, a skin, a cheat file, a patch, or an archive (`.zip` / `.7z` / `.rar`) holding any of those.
Secondary inputs: a custom URL scheme (`manicemu://…`, cross-app hand-off), the opt-in LAN upload
and RomPatcher/J2ME web servers, and cloud-drive / RomM responses. iOS keeps the app sandboxed, so
the realistic goals are: (a) write a file outside the folder an import is meant to touch (corrupt
saves / library / settings, or plant a file a core later reads), (b) read data at rest if the
device is lost or jailbroken, (c) crash. Native memory-safety inside the emulator cores is the one
class a code read can't clear.

## Findings

| # | Finding | Severity | Status |
|---|---------|----------|--------|
| 1 | Zip-slip in archive import (6 sinks): a crafted `.zip`/`.7z`/`.rar` entry named `../…` wrote outside the work folder | Medium | **Fixed** |
| 2 | Library DB (incl. cloud OAuth tokens + SMB/WebDAV passwords) stored unencrypted at rest | Medium | Open (recommendation) |
| 3 | DS games have internet on by default; a hijacked ROM can use it | Low–Medium | Open (recommendation) |
| 4 | Native core deserializers (DS/3DS/GBA) trust state/ROM bytes | Medium | Can't fix by reading — fuzz + harden |
| 5 | Opt-in LAN upload server (port 6969) reachable by any host on the Wi-Fi while on | Low | Reviewed, acceptable |
| 6 | ATS cleartext exception for `baidu.com` / `baidupcs.com` | Low | Reviewed, vendor-scoped |

Reviewed and found **not** exploitable: cheat parsing (hex/length-validated before the core, no
format strings); our save-state RZIP reader (`QoLStateVersion`, bounds every read); skin import
(entries read in memory, no disk path from entry names — and still works); RomPatcher `WKWebView`
(loads only `127.0.0.1`/`localhost`, other links go to Safari); the local web server's `/file/`
handler (id all-list, not a path); restore-from-backup (`ZIPFoundation.unzipItem`, which blocks
traversal itself); cross-app `processGames` hand-off (creates library rows only, the id is a Realm
key, not a path). Secrets are logged only in `#if DEBUG` builds (release has no log destination).

## Finding 1 — Zip-slip (fixed)

**What.** Archive imports unpacked each entry to a path built straight from the entry's own name
and extracted there, with no `..` check:

- `ZipWorkSpace.appendingPathComponent(entry.decodedPath)` — inner `.zip` game import
- `staging.appendingPathComponent(entry.path)` + final `ThreeDS.appendingPathComponent(entry.path)` — 3DS save import
- `PSPSave.appendingPathComponent(realPath)` — PSP save import
- `ZipWorkSpace.appendingPathComponent(item.path)` — inner `.7z` game import (PLzma extracts at the item's own path)
- N-Gage `.7z` (`decoder.extract(to:itemsFullPath:true)`) and `.rar` (`dest.appendingPathComponent(entry.fileName)`)

**Impact.** A crafted archive with an entry like `../../../Documents/<id>.sav` writes **outside** the
import folder — overwriting a save, the library, or settings, or planting a file a core later reads.
An entry only needed a recognized extension (e.g. `.sav`) to pass the type filter. The 3DS path's
`hasPrefix("sdmc")` check did **not** help: `sdmc/../../x` passes it.

**Fix.** One guard, `FileManager.safeUnpackURL(base:entryPath:)`, resolves `base + entry` and returns
`nil` if the result escapes `base`; callers skip (or, for the all-at-once 7z, refuse the archive).
Applied to all six sinks. The `.zip` N-Gage path already goes through `SSZipArchive`, which sanitizes
`..` itself. The in-memory skin path and `ZIPFoundation.unzipItem` have their own guards.
Commits: `709dce79` (zip/3DS/PSP), `3db53a8e` (7z/rar). Linux path test: `CoreSource/tests/zipslip`
(8 cases incl. the `sdmc/..` bypass and a sibling-prefix trick), all pass.

## Finding 2 — Data at rest is unencrypted (recommendation)

`Database.swift` uses `Realm.Configuration.defaultConfiguration` with **no `encryptionKey`**. The
library file therefore stores, in plaintext: the game library, and in `ImportService` the cloud
`token` / `refreshToken` and the SMB/WebDAV `user` / `password`. Anyone with file access (a lost or
jailbroken device, an unencrypted backup, or another file-access bug) can read the cloud logins.

**Recommendation.** Encrypt the Realm with a 64-byte key kept in the iOS **Keychain**
(`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). This needs a careful one-time migration of the
existing unencrypted DB (`writeCopy(toFile:encryptionKey:)` then swap), so it should be its own build
with a verified backup path first — do **not** ship it without testing that an existing library
survives. As a smaller interim step, move just the cloud/LAN credentials out of Realm into the
Keychain and load them on demand.

## Finding 3 — DS internet on by default (recommendation)

`melonds_network_mode` defaults to `indirect` (on). A hijacked DS ROM can reach the network. Suggest
defaulting DS networking **off**, with a per-game switch, and tying it to a "don't trust this game"
flag (also disables JIT) that's on by default for patched ROMs. 3DS networking can't be covered until
the core can be rebuilt (see the Azahar source note in `CoreSource/azahar/README.md`).

## Finding 4 — Native core deserializers (needs fuzzing)

Loading a save state or ROM hands attacker bytes to the native core (melonDS / Azahar / mGBA). A
memory-corruption bug there is the real "ROM hack breaks out" risk and can't be ruled out by reading,
especially 3DS (not rebuildable). **Recommendation:** fuzz the DS core (which we can build) under
ASan/UBSan with malformed ROMs, saves and states, and fix what crashes; rebuild it with full
hardening (stack protector, `_FORTIFY_SOURCE`) once the cost is measured.

## Findings 5–6 — Low

- **Upload server (6969):** opt-in, user-started, serves only the wiped `UploadWorkSpace`, filtered to
  known extensions. While on, any host on the Wi-Fi can list/push there. Acceptable; could add a random
  path token or an "it's open" indicator.
- **ATS:** cleartext is allowed only for `baidu.com` / `baidupcs.com` (Baidu Pan import). Vendor-scoped;
  leave unless Baidu import is dropped.

## Not reachable to fix here

The shipped 3DS (Azahar) core can't be rebuilt from published source (missing `oaknut` revision and
the decryption changes — see `CoreSource/azahar/README.md`), so holes inside it can't be patched; keep
JIT and (where possible) networking off for 3DS hacks until the source is available.

## Second review, merged Dec 27 2026 (not built yet)

One commit per finding; tests: `CoreSource/tests/security/run.sh` (run it after touching any of this).
It corrects three points above: the upload server (finding 5) and `processGames` did need fixing, and
the ATS exception (finding 6) is gone because Baidu import was already removed.

- **In-game web requests** (`net_socket_ssl_mbed.c`): certificates are now required (any was accepted, so
  the RetroAchievements token could be taken on a hostile Wi-Fi); current CA list; Mbed TLS 2.28.10.
- **Wi-Fi import** (`WebServer`): name `manic` + a new 8-digit code each start, own `/upload` handler with
  cleaned file names (the library's one allowed `../` and deleted before checking).
- **Backups** (`QoLDatabaseSafety.writeCopyWithoutSignIns`): no sign-ins in `library.realm`. A new setting
  that holds a secret must be added there. Backups made before this still contain the password.
- **Links**: `manicemu://` game lists from other emulators are ignored; `CreamAsset` refuses IDs with `/`;
  deleting another emulator's game deletes no file. **Restore Backup** checks state names.
- **Workflows**: actions and R.swift pinned to commits. **Cheat site**: whole host name compared.

Check on the phone after the next build: achievements connect in a game, Wi-Fi import from a computer
with the code, Back Up Saves then Restore Backup.
