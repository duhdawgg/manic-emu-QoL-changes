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
- Games: `GameListView`, `GameListLandscapeView` (330-1450), `GamesViewController`, `GamesSelectionView`
- Game info: `SaveStateListView`, `GameInfoDetailView`, `GameCoverScrapingView`, `GameCoverModifyView`,
  `LibretroCoreConfigsView`, cheats, looks (`Shader*`), skins (`SkinSettingsView`, `FlexSkinSettingViewController`)
- Data: `Game`, `Database`, `ResourcesKit`, `FilesImporter`, `ShareManager`, `Settings`, `Theme`, `Prefference`, `SpecialCoreOption`
- App: scene/app delegates, `HomeViewController`, `SettingsListView`, `SettingItem`, `ControllersSettingView`, `GlobalCoreSwitchView`
- QoL: widget writer, Live Activity, cool-down, play stats, restore backup, Saves tab, cheat list, Shortcuts, state version, keep-alive
- Tools: web server, paste importer, downloads, cache, music, `ShaderManager`, `StringExtensions`, `OnlineCoverManager` (1-560)
- RetroArch fork: `LibretroCore.m` 1-1500; `ui_cocoatouch.m` 1264-1280, 1599-2610, 2664-3512 (mostly)

## Partly read
`ThreeDS.swift` (1-900), `BIOSSelectionView` (to 417), `ThemeSettingView` (to 215), `ControllerMappingView` (to 620),
`ASListPageView` (783-1634), `GameOption.swift` (440-700), `SteamGridDBKit` (to 325)

## Left
1. `LibretroCore.m` 1500-2328 (netplay); `ui_cocoatouch.m` 400-600, 1069-1160 (120 Hz, draw loop)
2. Our changes in `runloop.c`, `video_driver.c`, `audio_driver.c`, `audio_ff_stretch.h`, `coreaudio3.m`, `vulkan.c`, `save.c`, `task_save.c`
3. `QoLAutoBackup`, `QoLBackupFolder`, `QoLDatabaseSafety`, `QoLWidgetShared`, `ManicWidget.swift` (second read)
4. `GameOption.swift` rest, `GameOptionTypes`, `GamesToolView`, `GameShortCutView`, `GameListLandscapeView` rest
5. Rest of the partly read files; `ASSheetView`; `HomeTabBar`; `JITSettingView`; `Tools/JIT` rest
6. RetroAchievements, online play (WFC), history views, cover search views, `ShaderOrderView`, `ShaderPreviewView`
7. `Tools/Extensions` rest, `ImageFetcher`, `NDSSaveConverter`, `ZipHandlerView`, `EmulatorInteractionKit`, `Constants`
8. DeltaCore `ButtonsDynamicEffectView`, `SwitchView`, `TouchInputView`; ProHUD changes; melonDS DS changes; workflows

Skipped on purpose (can't be reached in this build): removed systems' code, iCloud sync, removed import services, PSP/J2ME/Symbian.

## Known, not fixed
- Files opened from another app never release their access (`stopAccessingSecurityScopedResource`); drop and
  paste imports add to arrays from background threads. Minor.
- `WebServer`: starting right after stopping can be ignored. Minor.
- A second quit in the half second while a game closes: check `isClosing`. Is `importSave` offered in the in-game menu?
- Covers and icons are saved as JPEG, so see-through icons lose their transparency.
- Left as is: resume spot on leaving at most every 30 s; sessions under 2 minutes count no play time;
  settings of deleted games stay stored.
