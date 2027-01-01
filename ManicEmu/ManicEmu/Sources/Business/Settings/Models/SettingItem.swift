//
//  SettingItem.swift
//  ManicEmu
//
//  Created by Daiuno on 2025/2/28.
//  Copyright © 2025 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

struct SettingItem {
    
    enum ItemType: String {
        case appearance,
             theme,
             quickGame,
             autoSaveState,
             skin,
             airPlay,
             iCloud,
             fullScreenWhenConnectController,
             bios,
             respectSilentMode,
             onlinePlay,
             rumble,
             skinSound,
             retro,
             jit,
             shaders,
             globalCoreSwitch,
             about,
             clearCache,
             language,
             userAgreement,
             privacyPolicy,
             coverScraping,
             resetTips,
             fpsCounter,
             highRefreshRate,
             whatsNew,
             resumeGames,
             backupSaves,
             hdr,
             hdrBrightness,
             sharperMotion,
             dynamicIsland,
             autoCoolDown,
             restoreBackup,
             autoBackup,
             oledBlack,
             quickSaveButton,
             keepGameOpen,
             tacoMode
    }

    /// HDR Brightness choices: how bright normal white is, in nits (RetroArch's paper white).
    static let hdrBrightnessLevels: [(name: String, nits: Int)] = [("Dim", 120), ("Normal", 200), ("Bright", 300)]
    static var hdrBrightnessNits: Int { QoLHDR.nits(for: nil) }
    /// The screen can show HDR (EDR headroom above 1; iPhone OLED screens).
    static var screenSupportsHDR: Bool {
        if #available(iOS 16.0, *) {
            return UIScreen.main.potentialEDRHeadroom > 1.0
        }
        return false
    }
    
    var type: ItemType
    
    var cellData: ASListPage.Cell {
        var styles = [ASListPage.Cell.Style]()
        var enablePressEffect = false
        //icon
        styles.append(.icon(icon,
                            iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))))
        //title
        styles.append(.title(.largeText(title)))
        //detail
        if let detail {
            styles.append(.detail(.extraSmallText(detail,
                                                  color: R.Color.LabelSecondary,
                                                  numberOfLines: 0)))
        }
        //switch
        if let switchStyle {
            styles.append(switchStyle)
        }
        //chevron
        if let chevronStyle {
            enablePressEffect = true
            styles.append(chevronStyle)
        }
        //segment
        if type == .appearance {
            let icons: [ASIcon] = [
                .symbolImage(R.image.dark_iconSymbols()),
                .symbolImage(R.image.light_iconSymbols()),
                .symbolImage(R.image.auto_iconSymbols())
            ]
            styles.append(.segment(.iconSegment(icons: icons, index: Settings.appearance.rawValue)))
        }
        return ASListPage.Cell.normal(styles, enablePressEffect: enablePressEffect)
    }
    
    var switchStyle: ASListPage.Cell.Style? {
        switch type {
        case .quickGame:
            return .switch(.init(state: Settings.defalut.quickGame ? .on : .off))
        case .autoSaveState:
            return .switch(.init(state: Settings.defalut.autoSaveState ? .on : .off))
        case .airPlay:
            let state: ASSwitch.State = PurchaseManager.isMember ? (Settings.defalut.airPlay ? .on : .off) : .disabled
            return .switch(.init(state: state))
        case .fullScreenWhenConnectController:
            return .switch(.init(state: Settings.defalut.fullScreenWhenConnectController ? .on : .off))
        case .respectSilentMode:
            return .switch(.init(state: Settings.defalut.respectSilentMode ? .on : .off))
        case .rumble:
            return .switch(.init(state: (Settings.defalut.getExtraBool(key: ExtraKey.rumble.rawValue) ?? false) ? .on : .off))
        case .skinSound:
            return .switch(.init(state: (Settings.defalut.getExtraBool(key: ExtraKey.skinSoundEffects.rawValue) ?? true) ? .on : .off))
        case .fpsCounter:
            return .switch(.init(state: (Settings.defalut.getExtraBool(key: ExtraKey.fpsCounter.rawValue) ?? false) ? .on : .off))
        case .highRefreshRate:
            return .switch(.init(state: (Settings.defalut.getExtraBool(key: ExtraKey.highRefreshRate.rawValue) ?? false) ? .on : .off))
        case .sharperMotion:
            return .switch(.init(state: (Settings.defalut.getExtraBool(key: ExtraKey.sharperMotion.rawValue) ?? false) ? .on : .off))
        case .hdr:
            return .switch(.init(state: QoLHDR.isOn(for: nil) ? .on : .off))
        case .dynamicIsland:
            return .switch(.init(state: QoLLiveActivity.isEnabled ? .on : .off))
        case .autoCoolDown:
            return .switch(.init(state: QoLCoolDown.isEnabled ? .on : .off))
        case .autoBackup:
            return .switch(.init(state: QoLAutoBackup.isEnabled ? .on : .off))
        case .oledBlack:
            return .switch(.init(state: QoLAppearance.oledBlack ? .on : .off))
        case .quickSaveButton:
            return .switch(.init(state: PlayViewController.quickSaveButtonEnabled ? .on : .off))
        case .tacoMode:
            return .switch(.init(state: PlayViewController.tacoModeEnabled ? .on : .off))
        case .keepGameOpen:
            return .switch(.init(state: QoLKeepAlive.isEnabled ? .on : .off))
        case .resumeGames:
            return .switch(.init(state: PlayViewController.resumeGamesEnabled ? .on : .off))
        default:
            return nil
        }
    }
    
    var chevronStyle: ASListPage.Cell.Style? {
        switch type {
        case .quickGame,
                .autoSaveState,
                .airPlay,
                .fullScreenWhenConnectController,
                .respectSilentMode,
                .rumble,
                .skinSound,
                .fpsCounter,
                .highRefreshRate,
                .sharperMotion,
                .dynamicIsland,
                .autoCoolDown,
                .autoBackup,
                .oledBlack,
                .quickSaveButton,
                .keepGameOpen,
                .tacoMode,
                .resumeGames,
                .hdr,
                .appearance:
            return nil
            
        case .clearCache:
            return .chevron(ASChevron(title: CacheManager.totleSize))
            
        case .language:
            return .chevron(ASChevron(title: Locale.getSystemLanguageDisplayName(preferredLanguage: Settings.defalut.language)))
            
        case .whatsNew:
            return .chevron(ASChevron(title: QoLChangelog.currentBuild.map({ "Build \($0)" })))
            
        case .hdrBrightness:
            return .chevron(ASChevron(title: Self.hdrBrightnessLevels.first(where: { $0.nits == Self.hdrBrightnessNits })?.name))
            
        default:
            return .chevron(ASChevron())
        }
    }
    
    var iconColors: [UIColor] {
        switch type {
        case .appearance, .respectSilentMode, .globalCoreSwitch, .privacyPolicy, .oledBlack:
            [R.Color.Purple]
        case .theme, .onlinePlay, .whatsNew:
            [R.Color.Orange]
        case .autoSaveState, .rumble, .resetTips, .resumeGames, .quickSaveButton, .keepGameOpen:
            [R.Color.Green]
        case .skin, .skinSound, .about:
            [R.Color.Pink]
        case .airPlay, .coverScraping:
            [R.Color.Indigo]
        case .quickGame, .iCloud, .clearCache, .backupSaves, .restoreBackup, .autoBackup:
            [R.Color.Yellow]
        case .fullScreenWhenConnectController, .tacoMode, .jit, .language, .fpsCounter, .highRefreshRate, .sharperMotion, .dynamicIsland, .autoCoolDown:
            [R.Color.Cyan]
        case .hdr, .hdrBrightness:
            [R.Color.Yellow]
        case .bios, .shaders, .userAgreement:
            [R.Color.Magenta]
        case .retro:
            [R.Color.Indigo, R.Color.Yellow]
        }
    }
    
    var icon: ASIcon {
        switch type {
        case .theme:
            ASIcon.symbolImage(R.image.themeRegular_iconSymbols(), colors: iconColors)
        case .quickGame:
            ASIcon.symbolImage(R.image.games_iconSymbols(), colors: iconColors)
        case .airPlay:
            ASIcon.symbolImage(R.image.airplay_iconSymbols(), colors: iconColors)
        case .iCloud:
            ASIcon.symbolImage(R.image.icloudsync_iconSymbols(), colors: iconColors)
        case .fullScreenWhenConnectController:
            ASIcon.symbolImage(R.image.fullscreen_iconSymbols(), colors: iconColors)
        case .clearCache:
            ASIcon.symbolImage(R.image.clean_iconSymbols(), colors: iconColors)
        case .language:
            ASIcon.symbolImage(R.image.language_iconSymbols(), colors: iconColors)
        case .userAgreement:
            ASIcon.symbolImage(R.image.termsofservice_iconSymbols(), colors: iconColors)
        case .privacyPolicy:
            ASIcon.symbolImage(R.image.privacypolicy_iconSymbols(), colors: iconColors)
        case .autoSaveState:
            ASIcon.symbolImage(R.image.autosavestates_iconSymbols(), colors: iconColors)
        case .bios:
            ASIcon.symbolImage(R.image.bios_iconSymbols(), colors: iconColors)
        case .respectSilentMode:
            ASIcon.symbolImage(R.image.bell_iconSymbols(), colors: iconColors)
        case .onlinePlay:
            ASIcon.symbolImage(R.image.online_iconSymbols(), colors: iconColors)
        case .about:
            ASIcon.symbolImage(R.image.aboutus_iconSymbols(), colors: iconColors)
        case .retro:
            ASIcon.symbolImage(R.image.retroachievements_iconSymbols(), colors: iconColors)
        case .rumble:
            ASIcon.symbolImage(R.image.rumble_iconSymbols(), colors: iconColors)
        case .appearance:
            ASIcon.symbolImage(R.image.appearance_iconSymbols(), colors: iconColors)
        case .skin:
            ASIcon.symbolImage(R.image.skin_iconSymbols(), colors: iconColors)
        case .jit:
            ASIcon.symbolImage(R.image.jit_iconSymbols(), colors: iconColors)
        case .shaders:
            ASIcon.symbolImage(R.image.shaders_iconSymbols(), colors: iconColors)
        case .skinSound:
            ASIcon.symbolImage(R.image.skin_iconSymbols(), colors: iconColors)
        case .globalCoreSwitch:
            ASIcon.symbolImage(R.image.core_iconSymbols(), colors: iconColors)
        case .coverScraping:
            ASIcon.symbolImage(R.image.cover_iconSymbols(), colors: iconColors)
        case .resetTips:
            ASIcon.symbol(.textBubble, colors: iconColors)
        case .fpsCounter:
            ASIcon.symbolImage(R.image.show_iconSymbols(), colors: iconColors)
        case .highRefreshRate:
            ASIcon.symbol(.speedometer, colors: iconColors)
        case .sharperMotion:
            ASIcon.symbol(.eye, colors: iconColors)
        case .whatsNew:
            ASIcon.symbol(.sparkles, colors: iconColors)
        case .resumeGames:
            ASIcon.symbol(.playFill, colors: iconColors)
        case .backupSaves:
            ASIcon.symbol(.archiveboxFill, colors: iconColors)
        case .hdr:
            ASIcon.symbol(.sunMaxFill, colors: iconColors)
        case .hdrBrightness:
            ASIcon.symbol(.sunMin, colors: iconColors)
        case .dynamicIsland:
            ASIcon.symbol(.capsuleFill, colors: iconColors)
        case .autoCoolDown:
            ASIcon.symbol(.thermometer, colors: iconColors)
        case .restoreBackup:
            ASIcon.symbol(.arrowUturnBackwardCircleFill, colors: iconColors)
        case .autoBackup:
            ASIcon.symbol(.clockArrowCirclepath, colors: iconColors)
        case .oledBlack:
            ASIcon.symbol(.moonFill, colors: iconColors)
        case .quickSaveButton:
            ASIcon.symbol(.bookmarkFill, colors: iconColors)
        case .tacoMode:
            ASIcon.symbol(.gamecontrollerFill, colors: iconColors)
        case .keepGameOpen:
            ASIcon.symbol(.pauseCircleFill, colors: iconColors)
        }
    }
    
    var title: String {
        switch type {
        case .theme:
            R.string.localizable.themeSettingTitle()
        case .quickGame:
            R.string.localizable.quickGameTitle()
        case .airPlay:
            R.string.localizable.airPlayTitle()
        case .iCloud:
            R.string.localizable.iCloudTitle()
        case .clearCache:
            R.string.localizable.clearCacheTitle()
        case .language:
            R.string.localizable.languageTitle()
        case .userAgreement:
            R.string.localizable.userAgreementTitle()
        case .privacyPolicy:
            R.string.localizable.privacyPolicyTitle()
        case .fullScreenWhenConnectController:
            R.string.localizable.fullScreenWhenConnectControllerTitle()
        case .autoSaveState:
            R.string.localizable.autoSaveStateTitle()
        case .bios:
            "BIOS"
        case .respectSilentMode:
            R.string.localizable.respectSilentMode()
        case .onlinePlay:
            R.string.localizable.onlinePlaySetting()
        case .about:
            "About Us"
        case .retro:
            "RetroAchievements"
        case .rumble:
            "Rumble"
        case .appearance:
            R.string.localizable.appearance()
        case .skin:
            R.string.localizable.gamesSpecifySkin()
        case .jit:
            "JIT"
        case .shaders:
            R.string.localizable.shaders()
        case .skinSound:
            R.string.localizable.skinSoundEffects()
        case .globalCoreSwitch:
            R.string.localizable.globalCoreSwitch()
        case .coverScraping:
            R.string.localizable.coverScraping()
        case .resetTips:
            R.string.localizable.resetTips()
        case .fpsCounter:
            "FPS Counter"
        case .highRefreshRate:
            "120 Hz"
        case .sharperMotion:
            "Sharper Motion"
        case .whatsNew:
            "What's New"
        case .resumeGames:
            "Resume Games"
        case .backupSaves:
            "Back Up Saves"
        case .hdr:
            "HDR"
        case .hdrBrightness:
            "HDR Brightness"
        case .dynamicIsland:
            "Dynamic Island"
        case .autoCoolDown:
            "Auto Cool-Down"
        case .restoreBackup:
            "Restore Backup"
        case .autoBackup:
            "Auto Backup"
        case .oledBlack:
            "OLED Black"
        case .quickSaveButton:
            "Quick Save Button"
        case .tacoMode:
            "Taco Mode"
        case .keepGameOpen:
            "Keep Game Open"
        }
    }
    
    var detail: String? {
        if type == .quickGame {
            return R.string.localizable.quickGameDetail()
        } else if type == .airPlay {
            return R.string.localizable.airPlayDetail()
        } else if type == .fullScreenWhenConnectController {
            return R.string.localizable.fullScreenWhenConnectControllerDetail()
        } else if type == .theme {
            return R.string.localizable.themeSettingDetail()
        } else if type == .bios {
            return R.string.localizable.biosDesc()
        } else if type == .respectSilentMode {
            return R.string.localizable.respectSilentModeDesc()
        } else if type == .rumble {
            return R.string.localizable.rumbleDetail()
        } else if type == .appearance {
            return Settings.appearance.desc
        } else if type == .iCloud {
#if SIDE_LOAD
            return R.string.localizable.iCloudNotEnable()
#else
            if !Settings.defalut.iCloudSyncEnable {
                return R.string.localizable.iCloudNotEnable()
            }
            let progress = FilesSyncManager.shared.progress
            switch progress.phase {
            case .idle:
                return R.string.localizable.iCloudSynced()
            case .paused:
                return R.string.localizable.iCloudSyncPaused()
            case .unavailable:
                return R.string.localizable.iCloudNotEnable()
            case .scanning, .syncing:
                if progress.totalCount > 0 {
                    return R.string.localizable.iCloudSyncing() + " " + R.string.localizable.iCloudSyncProgressFormat(progress.completedCount, progress.totalCount)
                }
                return R.string.localizable.iCloudSyncing()
            }
#endif
        } else if type == .resetTips {
            return R.string.localizable.resetTipsDesc()
        } else if type == .fpsCounter {
            return "Shows how many frames per second the game runs at, in the top corner while playing."
        } else if type == .backupSaves {
            return "Puts every game's save file and save states into one zip, to keep in Files or elsewhere."
        } else if type == .restoreBackup {
            return "Puts saves and save states from a Back Up Saves zip back into your games. Saves it replaces are kept in Files > Manic EMU > Before Restore."
        } else if type == .oledBlack {
            return "True black backgrounds in dark mode: crisper on this screen and a little easier on the battery. Takes effect the next time you open the app."
        } else if type == .autoBackup {
            return "When you close a game, every save and each game's newest save states are backed up to Files > Manic EMU > Backups (at most every 30 minutes, the last 5 kept). Restore Backup reads them."
        } else if type == .dynamicIsland {
            return "While you're away from Manic, the game's cover and play time show in the Dynamic Island and on the Lock Screen. Tap it to go back."
        } else if type == .autoCoolDown {
            return "When the phone gets hot, DS and 3DS games drop to 1x and 120 Hz turns off until it cools down, then your settings come back. Nothing is saved."
        } else if type == .tacoMode {
            return "When a controller connects, the game switches to your Taco Mode skin, and back to your regular skin when it's gone. Pick the skin per system: Skins > ··· > Taco Mode Skin."
        } else if type == .keepGameOpen {
            return "While you use other apps, the game stays open and paused for up to an hour, so going back (or tapping the widget) is instant. Your music keeps playing. Uses a little battery. If iOS still closes Manic, your spot is saved."
        } else if type == .quickSaveButton {
            return "A small Save button at the top of the game screen. Tap it to save a state, hold it to load your newest one. Your skin isn't changed."
        } else if type == .resumeGames {
            return "When you close a game, its spot is saved. The next time you open it, you can continue from there or start fresh."
        } else if type == .hdr {
            return "Shows every system in HDR on this screen: brighter highlights, with true blacks. One system can differ: change it in the game menu, under Visual. Uses more battery."
        } else if type == .hdrBrightness {
            return "How bright normal white is in HDR, for every system. Tap to change: Dim, Normal or Bright."
        } else if type == .sharperMotion {
            return "Less blur when things move, like an old CRT: at 120 Hz each frame is shown once, then a black refresh. The picture looks darker (HDR makes up for it) and some people see flicker. Turns on 120 Hz for games; off in fast-forward and Low Power Mode."
        } else if type == .highRefreshRate {
            return "Lets the game screen refresh at 120 Hz: smoother fast-forward and a little less input lag. Games keep their normal speed. Uses more battery; Low Power Mode keeps it at 60."
        }
        return nil
    }
}

/// QoL build: HDR for every system, or one system's own choice (game menu > Visual). A system without
/// its own choice follows Settings; changing it in Settings applies to every system again.
enum QoLHDR {
    private static let systems: [GameType] = [._3ds, .ds, .gba, .gbc, .gb]
    
    private static func key(_ key: ExtraKey, _ system: GameType) -> String { "\(key.rawValue).\(system.rawValue)" }
    
    static func isOn(for system: GameType?) -> Bool {
        if let system, let own = Settings.defalut.getExtraBool(key: key(.hdr, system)) { return own }
        return Settings.defalut.getExtraBool(key: ExtraKey.hdr.rawValue) ?? false
    }
    
    static func nits(for system: GameType?) -> Int {
        var saved: Int? = nil
        if let system { saved = Settings.defalut.getExtraInt(key: key(.hdrBrightness, system)) }
        let nits = saved ?? Settings.defalut.getExtraInt(key: ExtraKey.hdrBrightness.rawValue) ?? 200
        return SettingItem.hdrBrightnessLevels.contains(where: { $0.nits == nits }) ? nits : 200
    }
    
    static func brightnessName(for system: GameType?) -> String {
        let nits = Self.nits(for: system)
        return SettingItem.hdrBrightnessLevels.first(where: { $0.nits == nits })?.name ?? "Normal"
    }
    
    /// Dim -> Normal -> Bright -> Dim
    static func nextNits(for system: GameType?) -> Int {
        let levels = SettingItem.hdrBrightnessLevels
        let current = nits(for: system)
        let index = levels.firstIndex(where: { $0.nits == current }) ?? 1
        return levels[(index + 1) % levels.count].nits
    }
    
    static func isVivid(for system: GameType) -> Bool {
        Settings.defalut.getExtraBool(key: key(.hdrVividColors, system)) ?? true
    }
    
    static func setOn(_ on: Bool, for system: GameType?) { set(.hdr, on, for: system) }
    static func setNits(_ nits: Int, for system: GameType?) { set(.hdrBrightness, nits, for: system) }
    static func setVivid(_ vivid: Bool, for system: GameType) { set(.hdrVividColors, vivid, for: system) }
    
    /// nil: Settings, for every system (also the ones that had their own choice).
    private static func set(_ extraKey: ExtraKey, _ value: Any, for system: GameType?) {
        if let system {
            Settings.defalut.updateExtra(key: key(extraKey, system), value: value)
        } else {
            Settings.defalut.updateExtra(key: extraKey.rawValue, value: value)
            systems.forEach { Settings.defalut.updateExtra(key: key(extraKey, $0), value: value) }
        }
        NotificationCenter.default.post(name: R.NotificationName.HDRChange, object: nil)
    }
}
