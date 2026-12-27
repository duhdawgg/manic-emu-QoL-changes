# Bug hunt: code review checklist

Owner, Dec 26-27 2026: "Keep checking until you've reviewed all of the code." Clear bugs get fixed on
`claude/any-mac`, one commit per change (no build tag). Everything is from reading: Swift/ObjC is only
syntax-checked, nothing compiled for iOS or tried on the phone yet. The first two rounds' fixes are in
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

## Partly read
`ControllerMappingView` (to 620),
`ASListPageView` (783-1634), `GameOption.swift` (440-1760), `SteamGridDBKit` (to 325)

## Left
Nothing: the whole list has been read once (Dec 27 2026), incl. DeltaCore's button views, our ProHUD change, our melonDS DS
changes and both workflows. None of the fixes since build-299 has been compiled for iOS or tried on a phone.

Skipped on purpose (can't be reached in this build): removed systems' code, iCloud sync, removed import services, PSP/J2ME/Symbian.

## Known, not fixed
- Files opened from another app never release their access (`stopAccessingSecurityScopedResource`); drop and
  paste imports add to arrays from background threads. Minor.
- `WebServer`: starting right after stopping can be ignored. Minor.
- Covers and icons are saved as JPEG, so see-through icons lose their transparency.
- Left as is: resume spot on leaving at most every 30 s; sessions under 2 minutes count no play time;
  settings of deleted games stay stored.
- Second pass (Dec 27): the whole unbuilt patch reread, no new bug. A second quit while a game closes does no harm; save import isn't in the in-game menu.
