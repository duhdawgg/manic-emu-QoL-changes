//
//  SettingsListView.swift
//  ManicEmu
//
//  Created by Daiuno on 2025/2/28.
//  Copyright © 2025 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit
import RealmSwift

class SettingsListView: BaseView {
    // QoL build: settings grouped by what they're for, each group folded into one row that
    // opens when tapped (one group open at a time), so the page is short to scroll.
    enum SectionIndex: Int, CaseIterable {
        case top, gameplay, display, appearance, controls, saves, system, app, bottom
        var title: String {
            switch self {
            case .top, .bottom: ""
            case .gameplay: "Gameplay"
            case .display: "Display & Performance"
            case .appearance: "Appearance"
            case .controls: "Controls & Sound"
            case .saves: "Saves & Library"
            case .system: "System"
            case .app: "App"
            }
        }
        var icon: ASIcon {
            switch self {
            case .top, .bottom, .gameplay: .symbol(.gamecontrollerFill, colors: [R.Color.Green])
            case .display: .symbol(.tvFill, colors: [R.Color.Cyan])
            case .appearance: .symbol(.paintbrushFill, colors: [R.Color.Purple])
            case .controls: .symbol(.speakerWave2Fill, colors: [R.Color.Pink])
            case .saves: .symbol(.trayFullFill, colors: [R.Color.Yellow])
            case .system: .symbol(.gearshapeFill, colors: [R.Color.Indigo])
            case .app: .symbol(.infoCircleFill, colors: [R.Color.Orange])
            }
        }
    }
    
    ///The group whose settings are shown; nil = all folded (how the page opens).
    private var expandedSection: SectionIndex? = nil
    
    private var listPageView: ASListPageView? = nil
    private let topView = SettingsTopView()
    private let bottomView = SettingsBottomView()
    
    private var membershipNotification: Any? = nil
    private var iCloudDriveSyncChangeNotification: Any? = nil
    private var iCloudEnableChangeNotification: Any? = nil
    private var fpsCounterChangeNotification: Any? = nil
    
    var didTapDetailView: ((UIView)->Void)? = nil
    
    private var settingsUpdateToken: NotificationToken? = nil
    private lazy var items: [SectionIndex: [SettingItem]] = {
        var datas = [SectionIndex: [SettingItem]]()
        //Settings that update outside of the settings page will be monitored.
        settingsUpdateToken = Settings.defalut.observe(keyPaths: [\Settings.airPlay]) { [weak self] change in
            guard let self = self else { return }
            switch change {
            case .change(let object, let properties):
                for property in properties {
                    if let itemType = SettingItem.ItemType(rawValue: property.name) {
                        self.reloadCell(for: .init(type: itemType))
                    }
                }
            default:
                break
            }
        }
        
        for section in SectionIndex.allCases {
            switch section {
            case .top, .bottom:
                datas[section] = []
            case .gameplay:
                datas[section] = [.init(type: .quickGame),
                                  .init(type: .resumeGames),
                                  .init(type: .autoSaveState),
                                  .init(type: .quickSaveButton),
                                  .init(type: .keepGameOpen)]
            case .display:
                datas[section] = [.init(type: .fpsCounter)]
                //120 Hz: only on screens that can (ProMotion)
                if UIScreen.main.maximumFramesPerSecond > 60 {
                    datas[section]?.append(.init(type: .highRefreshRate))
                    datas[section]?.append(.init(type: .sharperMotion))
                }
                datas[section]?.append(.init(type: .shaders))
                //HDR: only on screens that can show it
                if SettingItem.screenSupportsHDR {
                    datas[section]?.append(.init(type: .hdr))
                    datas[section]?.append(.init(type: .hdrBrightness))
                }
                datas[section]?.append(.init(type: .autoCoolDown))
            case .appearance:
                datas[section] = [.init(type: .appearance),
                                  .init(type: .oledBlack),
                                  .init(type: .theme)]
                //Dynamic Island: iOS 16.2+ (Live Activities)
                if QoLLiveActivity.isSupported {
                    datas[section]?.append(.init(type: .dynamicIsland))
                }
            case .controls:
                datas[section] = [.init(type: .skin),
                                  .init(type: .fullScreenWhenConnectController),
                                  .init(type: .rumble),
                                  .init(type: .skinSound),
                                  .init(type: .respectSilentMode)]
            case .saves:
#if SIDE_LOAD
                datas[section] = [.init(type: .backupSaves),
                                  .init(type: .autoBackup),
                                  .init(type: .restoreBackup),
                                  .init(type: .coverScraping),
                                  .init(type: .clearCache)]
#else
                datas[section] = [.init(type: .iCloud),
                                  .init(type: .coverScraping),
                                  .init(type: .clearCache)]
#endif
            case .system:
                datas[section] = [.init(type: .bios),
                                  .init(type: .jit),
                                  .init(type: .globalCoreSwitch),
                                  .init(type: .onlinePlay),
                                  .init(type: .airPlay),
                                  .init(type: .retro)]
            case .app:
                // QoL build: About / Terms of Use / Privacy Policy (upstream Manic's web pages) removed;
                // What's New lists this fork's own changes.
                datas[section] = [.init(type: .whatsNew),
                                  .init(type: .language),
                                  .init(type: .resetTips)]
            }
        }
        return datas
    }()
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        topView.membershipView.addTapGesture { [weak self] gesture in
            self?.showMemberShip()
        }
        
        let listView = ASListPageView(getListPage())
        listView.didActionOccurred = { [weak self] action in
            self?.handleAction(action)
        }
        addSubview(listView)
        listView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        listPageView = listView
        
        membershipNotification = NotificationCenter.default.addObserver(forName: R.NotificationName.MembershipChange, object: nil, queue: .main) { [weak self] notification in
            self?.reloadData()
        }
        
        iCloudDriveSyncChangeNotification = NotificationCenter.default.addObserver(forName: R.NotificationName.iCloudDriveSyncChange, object: nil, queue: .main) { [weak self] _ in
            self?.reloadCell(for: .init(type: .iCloud))
        }
        
        iCloudEnableChangeNotification = NotificationCenter.default.addObserver(forName: R.NotificationName.iCloudEnableChange, object: nil, queue: .main) { [weak self] _ in
            self?.reloadCell(for: .init(type: .iCloud))
        }
        
        //FPS Counter switched in the game menu: show the new state here too
        fpsCounterChangeNotification = NotificationCenter.default.addObserver(forName: R.NotificationName.FPSCounterChange, object: nil, queue: .main) { [weak self] notification in
            guard let self, (notification.object as? SettingsListView) !== self else { return } //not when switched here
            self.reloadCell(for: .init(type: .fpsCounter))
        }
    }
    
    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        if let membershipNotification {
            NotificationCenter.default.removeObserver(membershipNotification)
        }
        if let iCloudDriveSyncChangeNotification {
            NotificationCenter.default.removeObserver(iCloudDriveSyncChangeNotification)
        }
        if let iCloudEnableChangeNotification {
            NotificationCenter.default.removeObserver(iCloudEnableChangeNotification)
        }
        if let fpsCounterChangeNotification {
            NotificationCenter.default.removeObserver(fpsCounterChangeNotification)
        }
    }
    
    private func getNavigation() -> ASListPage.Navigation? {
        if (UIDevice.isPhone && !UIDevice.isPhoneDuoInnerFullScreen), preferredLayoutStyle == .landscape {
            return nil
        }
        var navigationText = ASText.extraLargeText(R.string.localizable.tabbarTitleSettings())
        navigationText.attributes?.alignment = .center
        let navigation = ASListPage.Navigation(title: navigationText,
                                               enableClose: false)
        return navigation
    }
    
    private func getListPage() -> ASListPage {
        var sections = [ASListPage.Section]()
        for sectionIndex in items.keys.sorted(by: { $0.rawValue < $1.rawValue } ) {
            let settingItems = items[sectionIndex]!
            switch sectionIndex {
            case .top:
                sections.append(ASListPage.Section(cells: [.custom(topView)],
                                                   decoration: .init(enable: false),
                                                   itemLayout: .fixedHeight(((UIDevice.isPhone && !UIDevice.isPhoneDuoInnerFullScreen) && preferredLayoutStyle == .landscape) ? 165 : 301)))
                
            case .gameplay, .display, .appearance, .controls, .saves, .system, .app:
                //row 0 is the group's own row; its settings follow while it's open
                var cells = [groupCell(sectionIndex, items: settingItems)]
                if expandedSection == sectionIndex {
                    cells.append(contentsOf: settingItems.map({ $0.cellData }))
                }
                sections.append(ASListPage.Section(cells: cells))
                
            case .bottom:
                // QoL build: only the app name/version block (donate and rate-us removed).
                let cellHeight = 479.0 - 100 - R.Size.ContentSpaceMedium
                sections.append(ASListPage.Section(cells: [ASListPage.Cell.custom(bottomView)],
                                                   decoration: .init(enable: false),
                                                   itemLayout: .fixedHeight(cellHeight)))
                
            }
        }
        
        let listBottomInset = R.Size.ContentSpaceLarge + R.Size.HomeTabBarSize.height + R.Size.ContentSpaceLarge
        let pageTopInset: CGFloat
        pageTopInset = (UIDevice.isPhone && !UIDevice.isPhoneDuoInnerFullScreen) && preferredLayoutStyle == .landscape ? 0 : R.Size.ContentInsetTop(window: hostingWindow)
        return ASListPage(navigation: getNavigation(),
                          sections: sections,
                          backgroundColor: .clear,
                          listInsets: .insets(bottom: listBottomInset),
                          pageInsets: .insets(top: pageTopInset))
    }
    
    ///A group's row: its name, and while folded what's inside (one line).
    private func groupCell(_ section: SectionIndex, items: [SettingItem]) -> ASListPage.Cell {
        let open = expandedSection == section
        var styles = [ASListPage.Cell.Style]()
        styles.append(.icon(section.icon, iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))))
        styles.append(.title(.largeText(section.title)))
        if !open {
            styles.append(.detail(.extraSmallText(items.map({ $0.title }).joined(separator: ", "),
                                                  color: R.Color.LabelSecondary,
                                                  numberOfLines: 1)))
        }
        styles.append(.chevron(ASChevron(icon: .symbol(open ? .chevronUp : .chevronDown, colors: [R.Color.LabelTertiary]))))
        return .normal(styles, enablePressEffect: true)
    }
    
    private func toggleGroup(_ section: SectionIndex) {
        expandedSection = (expandedSection == section) ? nil : section
        UISelectionFeedbackGenerator().selectionChanged()
        reloadData()
    }
    
    private func showMemberShip(featuresType: FeaturesType = .advance) {
#if !SIDE_LOAD
        topViewController(in: hostingWindowScene)?.present(PurchaseViewController(featuresType: featuresType), animated: true)
#endif
    }
    
    @discardableResult
    private func upateSwitchSettings(extraValue: Any?,
                                     cellData: ASListPage.Cell,
                                     indexPath: IndexPath,
                                     settingsUpdation: ((Bool) -> Void)? = nil) -> Bool? {
        if let value = extraValue as? Bool {
            Settings.change { _ in
                settingsUpdation?(value)
            }
            listPageView?.updateCellData(cellData.updateNormalSwitch(state: value ? .on : .off), indexPath: indexPath, reloadView: false)
            return value
        }
        return nil
    }
    
    private func reloadData() {
        listPageView?.updatePage(getListPage())
    }
    
    private func reloadCell(for item: SettingItem) {
        var section: SectionIndex? = nil
        var row: Int? = nil
        for (sectionIndex, items) in items {
            if let itemIndex = items.firstIndex(where: { $0.type == item.type }) {
                section = sectionIndex
                row = itemIndex
                break
            }
        }
        
        //only an open group shows its settings, one row below the group's own row
        if let section, let row, section == expandedSection {
            listPageView?.updateCellData(item.cellData, indexPath: IndexPath(row: row + 1, section: section.rawValue))
        }
    }
    
    private func handleAction(_ action: ASListPage.Action) {
        switch action {
        case .normalItem(let indexPath, let cellData, let subActions):
            if let sectionIndex = SectionIndex(rawValue: indexPath.section) {
                switch sectionIndex {
                case .top:
                    break
                    
                case .gameplay, .display, .appearance, .controls, .saves, .system, .app:
                    if indexPath.row == 0 {
                        toggleGroup(sectionIndex)
                        return
                    }
                    if let groupItems = items[sectionIndex], indexPath.row - 1 < groupItems.count {
                        let item = groupItems[indexPath.row - 1]
                        guard let _ = hostingWindow else { return }
                        switch item.type {
                        case .retro:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(RetroAchievementsLaunchView(loginedAction: .jumpProfile, showClose: false))
                            } else {
                                RetroAchievementsLaunchView.show(loginedAction: .jumpProfile)
                            }
                            
                        case .onlinePlay:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(OnlinePlaySettingView(showClose: false))
                            } else {
                                OnlinePlaySettingView.show()
                            }
                            
                        case .bios:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(BIOSSelectionView(showClose: false))
                            } else {
                                BIOSSelectionView.show()
                            }
                            
                        case .theme:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(ThemeSettingView(showClose: false))
                            } else {
                                ThemeSettingView.show()
                            }
                            
                        case .clearCache:
                            UIView.makeLoading()
                            CacheManager.clear { [weak self] in
                                self?.listPageView?.updateCellData(cellData.updateNormalChevron(title: nil), indexPath: indexPath)
                                UIView.hideLoading()
                            }
                            
                        case .resetTips:
                            R.DefaultKey.TipsDefaultKeys.forEach({
                                UserDefaults.standard.set(false, forKey: $0)
                            })
                            UIView.makeToast(message: R.string.localizable.resetTipsSuccess())
                            
                        case .language:
                            if let settingsUrl = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(settingsUrl)
                            }
                            
                        case .backupSaves:
                            ShareManager.backupSavesAndStates(in: hostingWindowScene)
                            
                        case .restoreBackup:
                            QoLRestoreBackup.pickAndRestore(in: hostingWindowScene)
                            
                        case .hdrBrightness:
                            //Dim -> Normal -> Bright -> Dim
                            let levels = SettingItem.hdrBrightnessLevels
                            let index = levels.firstIndex(where: { $0.nits == SettingItem.hdrBrightnessNits }) ?? 1
                            Settings.defalut.updateExtra(key: ExtraKey.hdrBrightness.rawValue, value: levels[(index + 1) % levels.count].nits)
                            reloadCell(for: .init(type: .hdrBrightness))
                            NotificationCenter.default.post(name: R.NotificationName.HDRChange, object: self)
                            
                        case .whatsNew:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(WhatsNewView(showClose: false))
                            } else {
                                WhatsNewView.show()
                            }
                            
                        case .userAgreement:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(ASWebView(url: R.URLs.TermsOfUse, showClose: false))
                            } else {
                                ASWebView.show(url: R.URLs.TermsOfUse)
                            }
                            
                        case .privacyPolicy:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(ASWebView(url: R.URLs.PrivacyPolicy, showClose: false))
                            } else {
                                ASWebView.show(url: R.URLs.PrivacyPolicy)
                            }
                            
                        case .about:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(ASWebView(url: R.URLs.AboutUS, showClose: false))
                            } else {
                                ASWebView.show(url: R.URLs.AboutUS)
                            }
                            
                        case .skin:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(SkinSettingsView(showClose: false))
                            } else {
                                SkinSettingsView.show()
                            }
                            
                        case .iCloud:
#if !SIDE_LOAD
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(ICloudSettingView(showClose: false))
                            } else {
                                ICloudSettingView.show()
                            }
#endif
                            
                        case .jit:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(JITSettingView(showClose: false))
                            } else {
                                JITSettingView.show()
                            }
                            
                        case .shaders:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(ShaderListView(initType: .normal, showClose: false))
                            } else {
                                ShaderListView.show(initType: .normal)
                            }
                            
                        case .globalCoreSwitch:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                didTapDetailView?(GlobalCoreSwitchView(showClose: false))
                            } else {
                                GlobalCoreSwitchView.show()
                            }
                            
                        case .quickGame:
                            upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath) {
                                Settings.defalut.quickGame = $0
                            }
                            
                        case .airPlay:
                            if let extraValue = subActions?.extraValue {
                                upateSwitchSettings(extraValue: extraValue, cellData: cellData, indexPath: indexPath) {
                                    Settings.defalut.airPlay = $0
                                }
                            } else {
                                showMemberShip(featuresType: .airplay)
                            }
                            
                        case .fullScreenWhenConnectController:
                            upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath) {
                                Settings.defalut.fullScreenWhenConnectController = $0
                            }
                            
                        case .autoSaveState:
                            upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath) {
                                Settings.defalut.autoSaveState = $0
                            }
                            
                        case .respectSilentMode:
                            upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath) {
                                Settings.defalut.respectSilentMode = $0
                            }
                            
                        case .rumble:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.rumble.rawValue, value: value)
                            
                        case .appearance:
                            if let index = subActions?.extraValue as? Int {
                                Settings.appearance = Settings.Appearance(rawValue: index) ?? .dark
                                listPageView?.updateCellData(cellData.updateNormalSegment(index: index), indexPath: indexPath)
                            }
                            
                        case .skinSound:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.skinSoundEffects.rawValue, value: value)
                            
                        case .fpsCounter:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.fpsCounter.rawValue, value: value)
                            NotificationCenter.default.post(name: R.NotificationName.FPSCounterChange, object: self)
                            
                        case .resumeGames:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.resumeGames.rawValue, value: value)
                            
                        case .keepGameOpen:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.keepGameOpen.rawValue, value: value)
                            
                        case .quickSaveButton:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.quickSaveButton.rawValue, value: value)
                            //an open game shows or hides it at once (PlayViewController listens to this)
                            NotificationCenter.default.post(name: R.NotificationName.FPSCounterChange, object: self)
                            
                        case .dynamicIsland:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.dynamicIsland.rawValue, value: value)
                            QoLLiveActivity.settingChanged()
                            
                        case .autoCoolDown:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.autoCoolDown.rawValue, value: value)
                            QoLCoolDown.settingChanged()
                            
                        case .autoBackup:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.autoBackup.rawValue, value: value)
                            
                        case .oledBlack:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            let on = value ?? QoLAppearance.oledBlack
                            QoLAppearance.oledBlack = on
                            UIView.makeToast(message: "OLED Black \(on ? "on" : "off"): close and reopen the app to see it.")
                            
                        case .highRefreshRate:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.highRefreshRate.rawValue, value: value)
                            NotificationCenter.default.post(name: R.NotificationName.HighRefreshRateChange, object: self)
                            
                        case .sharperMotion:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.sharperMotion.rawValue, value: value)
                            NotificationCenter.default.post(name: R.NotificationName.HighRefreshRateChange, object: self)
                            
                        case .hdr:
                            let value = upateSwitchSettings(extraValue: subActions?.extraValue, cellData: cellData, indexPath: indexPath)
                            Settings.defalut.updateExtra(key: ExtraKey.hdr.rawValue, value: value)
                            NotificationCenter.default.post(name: R.NotificationName.HDRChange, object: self)
                            
                        case .coverScraping:
                            if isWindowHasEnoughSpaceforIpadMultiColumnLayout {
                                let realm = Database.realm
                                let games = realm.objects(Game.self).where({ !$0.isDeleted })
                                if games.count > 0 {
                                    didTapDetailView?(GameCoverScrapingView(games: Array(games),
                                                                            showClose: false))
                                } else {
                                    UIView.makeToast(message: R.string.localizable.transferPakNoGames())
                                }
                            } else {
                                GameCoverScrapingView.show()
                            }
                            
                        default:
                            break
                        }
                    }
                    
                case .bottom:
                    break
                }
            }
        default:
            break
        }
    }
}

extension SettingsListView: ViewTransition {
    func viewAlongsideTransition() {
        if UIDevice.isPhone {
            topView.removeFromSuperview()
            topView.updateViewsConstraints()
            reloadData()
        }
    }
}

