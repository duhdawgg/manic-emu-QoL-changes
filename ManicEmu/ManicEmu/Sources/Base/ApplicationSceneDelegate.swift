//
//  ApplicationSceneDelegate.swift
//  testScene
//
//  Created by Aoshuang Lee on 2024/12/26.
//

import UIKit
import GameController
import OAuthSwift
import UniformTypeIdentifiers
import ProHUD

class ApplicationSceneDelegate: UIResponder, UIWindowSceneDelegate {
    static weak var applicationScene: UIWindowScene?
    static weak var applicationWindow: UIWindow?
    var window: UIWindow?
    static var launchGameID: String? = nil
    private var hingeChangeNotification: Any? = nil
    
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let windowScene = scene as? UIWindowScene {
            ApplicationSceneDelegate.applicationScene = windowScene
            window = UIWindow(windowScene: windowScene)
            ApplicationSceneDelegate.applicationWindow = window
            window?.tintColor = R.Color.Main
            installGamepadEventInteraction(on: window)
            //setup ProHUD
            AppContext.supportedInterfaceOrientations = {
                OrientationLockPin.resolvedMask(for: nil)
            }
            if #available(iOS 26.0, *) {
                AppContext.prefersInterfaceOrientationLocked = {
                    if #available(iOS 27.1, *), DuoTabletopKit.isTabletopActive {
                        return DuoTabletopKit.isTabletopOrientationLocked
                    }
                    return OrientationLockPin.prefersLocked
                }
            }
            OrientationLockPin.onForcedLandscapeGeometry = {
                AppContext.alignOverlayWindowsWithScene()
            }
            AppContext.prefersStatusBarHidden = { [weak self] presentedViewController in
                guard let self else { return nil }
                return UIViewController.shouldStatusBarHidden(window: self.window,
                                                              presentedViewController: presentedViewController)
            }
            let loadThenPresentHome = {
                ResourcesKit.loadResources { isSuccess in
                    Database.setup {
                        ThemeManager.shared.setup()
                        self.window?.rootViewController = HomeViewController()
                        self.window?.makeKeyAndVisible()
                        BackgroundMusicKit.shared.startMonitoring()
                        FocusSoundEffects.shared.startMonitoring()
                        if Settings.defalut.iCloudSyncEnable {
                            SyncManager.shared.startSync()
                        }
                        
                        if !isSuccess {
                            UIView.makeAlert(title: R.string.localizable.fatalErrorTitle(), detail: R.string.localizable.fatalErrorDesc(), cancelTitle: R.string.localizable.confirmTitle())
                        }
                        if connectionOptions.urlContexts.count > 0 {
                            self.scene(scene, openURLContexts: connectionOptions.urlContexts)
                        }
                        //QoL build: the app was started from one of its icon's quick actions
                        if let shortcutItem = connectionOptions.shortcutItem {
                            _ = self.handleQuickAction(shortcutItem)
                        }
                        
                        CheevosBridge.setup(with: R.Config.AppVersion, requireCredentials: {
                            if let user = AchievementsUser.getUser() {
                                let cheevosUser = CheevosUser()
                                cheevosUser.userName = user.username
                                cheevosUser.password = user.password
                                cheevosUser.token = user.token
                                return cheevosUser
                            }
                            return nil
                        }, updateCredentials: { cheevosUser in
                            if let u = cheevosUser?.userName,
                               let p = cheevosUser?.password,
                               let t = cheevosUser?.token {
                                AchievementsUser.updateUser(username: u, password: p, token: t)
                                
                            }
                        })
                        
#if SIDE_LOAD
                        StikJITHostCoordinator.shared.enableOnLaunchIfNeeded()
#endif
                    }
                }
            }
            
            // QoL build: nothing starts until the phone has been unlocked since it booted (owner, Dec 23:
            // a launch before that couldn't read the settings, so the built-in files were deleted and
            // couldn't be unpacked again (no button layouts: RES/FF crashed, default skins gone), and the
            // library was deleted). The first unlock (protectedDataDidBecomeAvailable) starts it.
            let startLaunch = {
                // Same unzip conditions as ResourcesKit; keep this read-only so the original extract path is unchanged.
                if Self.needsResourceExtract() {
                    self.window?.rootViewController = LaunchPlaceholderViewController()
                    self.window?.makeKeyAndVisible()
                    // Return from scene-create first; unzip still runs on main on the next turn.
                    DispatchQueue.main.async(execute: loadThenPresentHome)
                } else {
                    loadThenPresentHome()
                }
            }
            if UIApplication.shared.isProtectedDataAvailable {
                startLaunch()
            } else {
                QoLDatabaseSafety.log("Started before the phone was unlocked: waiting for the unlock")
                window?.rootViewController = LaunchPlaceholderViewController()
                window?.makeKeyAndVisible()
                var token: NSObjectProtocol? = nil
                token = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                                                               object: nil, queue: .main) { _ in
                    if let token { NotificationCenter.default.removeObserver(token) }
                    token = nil
                    startLaunch()
                }
            }
            
            let dropInteraction = UIDropInteraction(delegate: self)
            window?.addInteraction(dropInteraction)
            
            if #available(iOS 27.1, *), UIDevice.isPhoneDuo {
                //Monitor changes to the hinge
                #if IOS27_SDK
                window?.addInteraction(UIHingeInteraction(updateHandler: { interaction, update in
                    DuoHingeKit.didHingeUpdate(interaction: interaction, update: update)
                    DispatchQueue.once {
                        /// try enter iPhone Duo Tabletop Mode
                        if !PlayViewController.isGaming,
                           UIDevice.isPhoneDuoInner,
                           let hinge = DuoHingeKit.currentStatusHinge,
                           hinge.status == .partiallyOpen {
                            if UIDevice.isLandscape && !DuoTabletopKit.isTabletopMode {
                                UIView.makeToast(message: R.string.localizable.tabletopModeDetected())
                            } else {
                                DuoTabletopKit.startTabletopMode()
                            }
                        }
                    }
                }))
                #endif
                hingeChangeNotification = NotificationCenter.default.addObserver(forName: R.NotificationName.DuoHingeChange, object: nil, queue: .main) { notification in
                    guard !PlayViewController.isGaming else { return }
                    if let transition = DuoHingeKit.transition(from: notification) {
                        if transition.to.status == .partiallyOpen {
                            if UIDevice.isLandscape && !DuoTabletopKit.isTabletopMode {
                                UIView.makeToast(message: R.string.localizable.tabletopModeDetected())
                                return
                            } else {
                                DuoTabletopKit.startTabletopMode()
                            }
                        } else if DuoTabletopKit.isTabletopMode {
                            DuoTabletopKit.stopTabletopMode()
                        }
                    }
                }
            }
        }
    }
    
    func sceneDidDisconnect(_ scene: UIScene) {
        if let hingeChangeNotification {
            NotificationCenter.default.removeObserver(hingeChangeNotification)
        }
    }
    
    /// Route gamepad HID through Game Controller instead of UIKit (iPad system focus hitch).
    /// iOS 18+; older versions fall back to swallowing gamepad UIPress in ManicApplication.
    private func installGamepadEventInteraction(on window: UIWindow?) {
        guard let window else { return }
        if #available(iOS 18.0, *) {
            let interaction = GCEventInteraction()
            interaction.handledEventTypes = .gamepad
            if #available(iOS 26.0, *) {
                interaction.receivesEventsInView = false
            }
            window.addInteraction(interaction)
        }
    }
    
    /// Mirrors ResourcesKit's unzip gate without performing any file work.
    private static func needsResourceExtract() -> Bool {
        if let systemCoreVersion = UserDefaults.standard.string(forKey: R.DefaultKey.SystemCoreVersion) {
            let appVersionNumber = UInt64(R.Config.AppVersion.replacingOccurrences(ofPattern: "\\.", withTemplate: ""))!
            let systemCoreVersionNumber = UInt64(systemCoreVersion.replacingOccurrences(ofPattern: "\\.", withTemplate: ""))!
            if systemCoreVersionNumber < appVersionNumber {
                return true
            }
            let systemCoreBuildVersion = UserDefaults.standard.integer(forKey: R.DefaultKey.SystemCoreBuildVersion)
            let appBuildVersion = Int(R.Config.AppBuildVersion)!
            if appBuildVersion > systemCoreBuildVersion {
                return true
            }
        } else {
            return true
        }
        //QoL build: Extras.db is no longer bundled (it is locked with Manic's private key)
        //QoL build: an unpack that didn't finish (no completion marker) is done again
        return !FileManager.default.fileExists(atPath: R.Path.Resource) || !ResourcesKit.unpackIsComplete
    }
    
    func sceneWillResignActive(_ scene: UIScene) {
        OrientationLockPin.handleSceneWillResignActive()
    }
    
    func sceneDidBecomeActive(_ scene: UIScene) {
        FilesSyncManager.shared.handleDidBecomeActive()
        if #available(iOS 27.1, *) {
            DuoTabletopKit.resumeTabletopOnBecomeActiveIfNeeded()
        }
        //QoL build: widgets' data (renamed, deleted or new covers since the last time)
        QoLWidgetWriter.refresh(after: 3)
        //QoL build: a Dynamic Island left from a game that's no longer open
        QoLLiveActivity.endLeftovers()
        //QoL build: Siri's game names (Play Game) follow the library
        QoLShortcuts.refreshGameNames()
    }
    
    /// QoL build: a game link (widget, "Copy game link"), an icon quick action or Siri / Shortcuts.
    static func openGameLink(gameID: String) {
        if PlayViewController.isGaming {
            //a game is running: close it properly first (starting the other one over it
            //would dismiss it without closing it); the same game is left as it is
            PlayViewController.switchToGame(id: gameID)
            return
        }
        launchGameID = gameID
        //starts it once the app can show it
        launchPendingGameWhenReady()
    }
    
    /// QoL build: long-press the app icon > one of the last games (`QoLWidgetWriter.updateQuickActions`).
    private func handleQuickAction(_ shortcutItem: UIApplicationShortcutItem) -> Bool {
        guard shortcutItem.type == QoLWidgetWriter.quickActionType,
              let gameID = shortcutItem.userInfo?["id"] as? String else { return false }
        Self.openGameLink(gameID: gameID)
        return true
    }
    
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(handleQuickAction(shortcutItem))
    }
    
    func sceneDidEnterBackground(_ scene: UIScene) {
        //QoL build: widgets' data, before the app is suspended
        QoLWidgetWriter.refresh(after: 0)
        //QoL build: a fresh copy of the library to fall back on (at most every 10 minutes)
        QoLDatabaseSafety.backUp(realm: Database.realm, minimumInterval: 600)
        //QoL build: no game open, so nothing should keep the app running (QoLKeepAlive)
        if !PlayViewController.isGaming {
            QoLKeepAlive.appEnteredBackgroundWithoutGame()
        }
    }
    
    /// QoL build: a game link (widget tap, "Copy game link", Shortcuts) starts its game only once
    /// the app is in front with its home screen showing. Started earlier (a cold start, right after
    /// the root view is set, or while the app is still coming back from the background) the game
    /// screen can't be presented and nothing happens: widget taps only opened the app (owner, Dec 19).
    /// Checks every 0.25 s for up to 30 s (first launch after an update unpacks resources); the first caller that finds it ready starts the game.
    static func launchPendingGameWhenReady(attempt: Int = 0) {
        guard let gameID = launchGameID else { return }
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.delegate as? ApplicationSceneDelegate }
            .first?.window
        let ready = UIApplication.shared.applicationState == .active
            && window?.rootViewController is HomeViewController
            && window?.rootViewController?.viewIfLoaded?.window != nil
            && !PlayViewController.isGaming
        guard ready else {
            if attempt < 120 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    launchPendingGameWhenReady(attempt: attempt + 1)
                }
            } else {
                Log.debug("Game link dropped, the app wasn't ready in 30 s: \(gameID)")
                launchGameID = nil
            }
            return
        }
        launchGameID = nil
        if let game = Database.realm.object(ofType: Game.self, forPrimaryKey: gameID), !game.isDeleted {
            //a game link goes on from where the game was left, without the Continue? question
            PlayViewController.continueWithoutAskingOnce = true
            game.handleTapAction(forceQuick: true, in: window?.windowScene)
            //if the tap didn't reach startGame, a later library tap must still ask
            PlayViewController.continueWithoutAskingOnce = false
        } else {
            UIView.makeToast(message: "That game isn't in your library any more.")
        }
    }
    
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for URLContext in URLContexts {
            let url = URLContext.url
            Log.debug("openURLContexts 回调URL:\(url)")
            if let scheme = url.scheme {
                if scheme == R.Strings.OAuthGoogleDriveCallbackHost ||
                    scheme == R.Strings.OAuthCallbackHost ||
                    scheme == R.Strings.OAuthOneDriveCallbackHost {
                    Log.debug("OAuth鉴权回调")
                    OAuthSwift.handle(url: url)
                } else if scheme == R.Strings.ManicScheme {
                    if let host = url.host, host == R.Strings.MeloNXScheme {
                        EmulatorInteractionKit.processGames(type: .meloNX, callbackUrl: url)
                    } else if let host = url.host, host == R.Strings.XeniOSScheme {
                        EmulatorInteractionKit.processGames(type: .xeniOS, callbackUrl: url)
                    } else if let host = url.host, host == R.Strings.DukeXScheme {
                        EmulatorInteractionKit.processGames(type: .dukeX, callbackUrl: url)
                    } else if let host = url.host, host == R.Strings.ARMSX2Scheme {
                        EmulatorInteractionKit.processGames(type: .armsx2, callbackUrl: url)
                    } else if let host = url.host, host == R.Strings.MeloCafeScheme {
                        EmulatorInteractionKit.processGames(type: .melocafe, callbackUrl: url)
                    } else if url.host == "widget" {
                        //QoL build: a widget with no game to show only opens the app
                    } else {
                        Self.openGameLink(gameID: url.lastPathComponent)
                    }
                }
            }
        }
        
        DispatchQueue.global().async {
            let allSupportExtentions = FileType.allSupportFileExtension()
            let fileUrls = URLContexts.map({ $0.url }).filter { $0.scheme == "file" && allSupportExtentions.contains($0.pathExtension.lowercased()) }
            if fileUrls.count > 0 {
                //先复制到本地 确保后续操作有足够权限
                var newFileUrls = [URL]()
                for fileUrl in fileUrls {
                    if #available(iOS 17.0, *) {
                        guard fileUrl.startAccessingSecurityScopedResource() else {
                            DispatchQueue.main.async {
                                UIView.makeToast(message: R.string.localizable.openFilePermissionsLimit(fileUrl.lastPathComponent))
                            }
                            continue
                        }
                    } else {
                        let _ = fileUrl.startAccessingSecurityScopedResource()
                    }
                    let newFileUrl = URL(fileURLWithPath: R.Path.Temp.appendingPathComponent(fileUrl.lastPathComponent))
                    do {
                        try FileManager.safeCopyItem(at: fileUrl, to: newFileUrl, shouldReplace: true)
                        newFileUrls.append(newFileUrl)
                    } catch {
                        DispatchQueue.main.async {
                            UIView.makeToast(message: R.string.localizable.openFilePermissionsLimit(fileUrl.lastPathComponent))
                        }
                    }
                }
                DispatchQueue.main.asyncAfter(delay: 1.5) {
                    if newFileUrls.count > 0 {
                        FilesImporter.importFiles(urls: newFileUrls, in: nil)
                    }
                }
            }
        }
    }
    
    func windowScene(_ windowScene: UIWindowScene, didUpdate previousCoordinateSpace: any UICoordinateSpace, interfaceOrientation previousInterfaceOrientation: UIInterfaceOrientation, traitCollection previousTraitCollection: UITraitCollection) {
        if #available(iOS 26.0, tvOS 26.0, *) {
            return
        }
        //Use this method to handle the following geometry changes in iOS26 and below.
    }
    
    @available(iOS 26.0, tvOS 26.0, *)
    func windowScene(_ windowScene: UIWindowScene, didUpdateEffectiveGeometry previousEffectiveGeometry: UIWindowScene.Geometry) {
        if #available(iOS 27.1, *),
            UIDevice.isPhoneDuoInnerFullScreen,
            UIDevice.isPortrait,
           let hinge = DuoHingeKit.currentStatusHinge,
           hinge.status == .partiallyOpen,
           !DuoTabletopKit.isTabletopMode,
            let window = windowScene.keyWindow,
            windowScene.screen.bounds.equalTo(window.bounds) {
            DuoTabletopKit.startTabletopMode()
        } else if #available(iOS 27.1, *),
                  DuoTabletopKit.isTabletopMode,
                  let hinge = DuoHingeKit.currentStatusHinge,
                  hinge.status == .closed {
            DuoTabletopKit.stopTabletopMode()
        }
        
        guard #available(iOS 27.1, *), DuoTabletopKit.isTabletopActive else { return }
        if windowScene.effectiveGeometry.interfaceOrientation == DuoTabletopKit.tabletopPendingOrientation {
            DuoTabletopKit.finishTabletopOrientationFlip()
        }
        DuoTabletopKit.relayoutTabletopPanesIfNeeded()
    }
    
    @available(iOS 27.0, tvOS 27.0, *)
    func supportedInterfaceOrientations(for windowScene: UIWindowScene) -> UIInterfaceOrientationMask {
        return OrientationLockPin.resolvedMask(for: window)
    }
    
    @available(iOS 26.0, tvOS 26.0, *)
    func preferredWindowingControlStyle(for windowScene: UIWindowScene) -> UIWindowScene.WindowingControlStyle {
        return .minimal
    }
}

extension ApplicationSceneDelegate: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: any UIDropSession) {
        window?.showDropView()
    }
    
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        if let _ = session.localDragSession {
            return false
        }
        return true
    }
    
    // 处理拖放操作
    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        let allowedTypes = UTType.allTypes
        if session.hasItemsConforming(toTypeIdentifiers: allowedTypes.map({ $0.identifier })) {
            UIView.makeLoading()
            let dispatchGroup = DispatchGroup()
            var urls: [URL] = []
            var errors: [ImportError] = []
            let supportIdentifiers = allowedTypes.reduce("") { $0 + " " + $1.identifier }
            for item in session.items {
                let itemProvider = item.itemProvider
                var supportIdentifier: String? = nil
                //找出item支持的UTType的identifier
                for itemProviderIdentifier in itemProvider.registeredTypeIdentifiers {
                    if supportIdentifiers.contains(itemProviderIdentifier, caseSensitive: false) {
                        supportIdentifier = itemProviderIdentifier
                        break
                    }
                }
                
                if let supportIdentifier = supportIdentifier {
                    //找到了支持的类型
                    if let utType = UTType(supportIdentifier),
                       let extens = utType.tags[.filenameExtension]?.first,
                       let suggestedName = itemProvider.suggestedName {
                        //获取到文件名
                        let fileName = suggestedName + "." + extens
                        //将内容先复制到缓存目录中
                        let dstUrl = URL(fileURLWithPath: R.Path.DropWorkSpace.appendingPathComponent(fileName))
                        dispatchGroup.enter()
                        itemProvider.loadFileRepresentation(forTypeIdentifier: supportIdentifier) { url, error in
                            //QoL: called on a background thread, for several files at once: the lists are filled on the main one
                            let copied = url.map({ (try? FileManager.safeCopyItem(at: $0, to: dstUrl, shouldReplace: true)) != nil }) ?? false
                            DispatchQueue.main.async {
                                if copied {
                                    urls.append(dstUrl)
                                } else {
                                    errors.append(.badCopy(fileName: fileName))
                                }
                                dispatchGroup.leave()
                            }
                        }
                    }
                }
            }
            
            // 所有操作完成后刷新UI
            dispatchGroup.notify(queue: .main) {
                if urls.count > 0 {
                    FilesImporter.importFiles(urls: urls, preErrors: errors, in: nil)
                } else {
                    UIView.hideLoading()
                    UIView.makeToast(message: R.string.localizable.dropErrorLoadFailed())
                }
            }
        } else {
            UIView.makeToast(message: R.string.localizable.dropErrorNotSupportFile())
        }
    }
    
    // 设置拖放操作类型为复制
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        return UIDropProposal(operation: .copy)
    }
    
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: any UIDropSession) {
        window?.hideDropView()
    }
}

/// LaunchScreen layout plus a spinner, used only while System.core is extracted on first launch or upgrade.
private final class LaunchPlaceholderViewController: UIViewController {
    override var prefersStatusBarHidden: Bool { true }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let backgroundImageView = UIImageView(image: R.image.launch_bg())
        backgroundImageView.contentMode = .scaleAspectFill
        backgroundImageView.clipsToBounds = true
        
        let iconImageView = UIImageView(image: R.image.icon_corner())
        iconImageView.contentMode = .scaleAspectFill
        iconImageView.clipsToBounds = true
        iconImageView.layerCornerRadius = 20
        
        let titleImageView = UIImageView(image: R.image.app_title_light())
        titleImageView.contentMode = .scaleToFill
        
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.color = .white
        indicator.hidesWhenStopped = false
        indicator.startAnimating()
        
        view.addSubview(backgroundImageView)
        view.addSubview(iconImageView)
        view.addSubview(titleImageView)
        view.addSubview(indicator)
        
        backgroundImageView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        iconImageView.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.centerY.equalToSuperview().offset(-80)
            make.size.equalTo(80)
        }
        titleImageView.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.centerY.equalToSuperview()
        }
        indicator.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.top.equalTo(titleImageView.snp.bottom).offset(R.Size.ContentSpaceHuge)
        }
    }
}
