//
//  QoLLiveActivity.swift
//  ManicEmu
//
//  QoL build: the game being played in the Dynamic Island and on the Lock Screen (a Live
//  Activity, drawn by the ManicWidget extension: GameActivityWidget). It starts when a game
//  starts, shows "Paused" with the time frozen while Manic is in the background (Manic pauses
//  its games then) and ends when the game closes. Settings > Play > Dynamic Island (on by
//  default). Live Activities need no entitlement, only NSSupportsLiveActivities in Info.plist.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit
import ImageIO
import CryptoKit
import ActivityKit
import Kingfisher

enum QoLLiveActivity {
    /// Live Activities with ActivityContent: iOS 16.2.
    static var isSupported: Bool {
        if #available(iOS 16.2, *) { return true }
        return false
    }

    static var isEnabled: Bool {
        Settings.defalut.getExtraBool(key: ExtraKey.dynamicIsland.rawValue) ?? true
    }

    /// Longest side of the cover picture: the expanded island shows it at 52 pt (3x).
    private static let coverPixels = 160

    private struct Session {
        var gameID: String
        var name: String
        var system: String
        var played: TimeInterval = 0
        /// nil while paused (Manic is in the background).
        var runningSince: Date? = Date()

        var playedNow: TimeInterval {
            played + (runningSince.map { Date().timeIntervalSince($0) } ?? 0)
        }
    }

    // Main thread only.
    private static var session: Session?
    /// The Activity (iOS 16.2+), kept untyped so this file builds for iOS 15.
    private static var activity: AnyObject?
    /// Bumped by every start and end, so a cover that arrives late doesn't start an old game's activity.
    private static var generation = 0
    private static var observers = [NSObjectProtocol]()

    // MARK: Game

    static func gameStarted(_ game: Game) {
        endActivity()
        generation += 1
        session = Session(gameID: game.id, name: game.displayName, system: game.gameType.localizedShortName)
        installObservers()
        if isEnabled {
            request(game: game)
        }
    }

    static func gameEnded() {
        generation += 1
        session = nil
        removeObservers()
        endActivity()
    }

    /// Settings > Play > Dynamic Island switched (maybe while a game is open).
    static func settingChanged() {
        if !isEnabled {
            generation += 1
            endActivity()
        } else if activity == nil, session != nil, let game = PlayViewController.currentGame {
            generation += 1
            request(game: game)
        }
    }

    /// No game open (the app became active): ends any activity still shown, e.g. after the app was
    /// closed from the app switcher while a game was open.
    static func endLeftovers() {
        guard session == nil, isSupported else { return }
        if #available(iOS 16.2, *) {
            for leftover in Activity<QoLGameActivityAttributes>.activities {
                Task { await leftover.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }

    // MARK: Pause and resume

    private static func installObservers() {
        removeObservers()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { notification in
            guard isPhoneScreen(notification), var current = session, let since = current.runningSince else { return }
            current.played += Date().timeIntervalSince(since)
            current.runningSince = nil
            session = current
            update()
        })
        observers.append(center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { notification in
            guard isPhoneScreen(notification), var current = session, current.runningSince == nil else { return }
            current.runningSince = Date()
            session = current
            update()
        })
    }

    /// The app's own window, not an AirPlay screen's.
    private static func isPhoneScreen(_ notification: Notification) -> Bool {
        (notification.object as? UIScene)?.session.role == .windowApplication
    }

    private static func removeObservers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    // MARK: Activity

    private static func request(game: Game) {
        guard isSupported else { return }
        let token = generation
        // Realm is read here (main thread); the picture is made on a background queue.
        let coverFile = (game.gameCover ?? game.icon)?.filePath
        let onlineCover = coverFile == nil ? game.onlineCoverUrl.flatMap { URL(string: $0) } : nil
        let start: (String?) -> Void = { cover in
            DispatchQueue.main.async {
                guard token == generation, let current = session else { return }
                if #available(iOS 16.2, *) {
                    startActivity(session: current, cover: cover)
                }
            }
        }
        if let coverFile {
            DispatchQueue.global(qos: .utility).async {
                start((try? Data(contentsOf: coverFile)).flatMap { writeCover($0) })
            }
        } else if let onlineCover {
            KingfisherManager.shared.retrieveImage(with: onlineCover) { result in
                let data: Data?
                if case .success(let value) = result { data = value.image.pngData() } else { data = nil }
                DispatchQueue.global(qos: .utility).async {
                    start(data.flatMap { writeCover($0) })
                }
            }
        } else {
            start(nil)
        }
    }

    @available(iOS 16.2, *)
    private static func startActivity(session current: Session, cover: String?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            Log.debug("QoL Live Activity: turned off for Manic in iOS Settings")
            return
        }
        // One at a time: anything left from before goes.
        for leftover in Activity<QoLGameActivityAttributes>.activities {
            Task { await leftover.end(nil, dismissalPolicy: .immediate) }
        }
        let attributes = QoLGameActivityAttributes(gameID: current.gameID, name: current.name,
                                                   system: current.system, cover: cover)
        do {
            activity = try Activity.request(attributes: attributes,
                                            content: ActivityContent(state: state(current), staleDate: nil),
                                            pushType: nil)
        } catch {
            Log.debug("QoL Live Activity: couldn't start: \(error)")
        }
    }

    @available(iOS 16.2, *)
    private static func state(_ current: Session) -> QoLGameActivityAttributes.ContentState {
        QoLGameActivityAttributes.ContentState(played: current.playedNow, since: current.runningSince == nil ? nil : Date())
    }

    private static func update() {
        guard let current = session, activity != nil else { return }
        if #available(iOS 16.2, *), let activity = activity as? Activity<QoLGameActivityAttributes> {
            // Going to the background: a moment of background time so the "Paused" update gets out.
            let background = BackgroundTask()
            let content = ActivityContent(state: state(current), staleDate: nil)
            Task {
                await activity.update(content)
                DispatchQueue.main.async { background.end() }
            }
        }
    }

    private static func endActivity() {
        guard let current = activity else { return }
        activity = nil
        if #available(iOS 16.2, *), let current = current as? Activity<QoLGameActivityAttributes> {
            Task { await current.end(nil, dismissalPolicy: .immediate) }
        }
    }

    // MARK: Cover

    /// A small JPEG of the cover in the App Group's widget folder ("island-<hash>.jpg"; the widget
    /// writer leaves these alone). Returns its file name, or nil (no App Group or no picture).
    private static func writeCover(_ data: Data) -> String? {
        guard let directory = QoLWidgetStore.directory,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: coverPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.85) else {
            return nil
        }
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let digest = SHA256.hash(data: jpeg).prefix(8).map { String(format: "%02x", $0) }.joined()
        let name = "\(islandPrefix)\(digest).jpg"
        // Only the newest one is kept.
        for old in (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        where old.hasPrefix(islandPrefix) && old != name {
            try? fileManager.removeItem(at: directory.appendingPathComponent(old))
        }
        let url = directory.appendingPathComponent(name)
        if !fileManager.fileExists(atPath: url.path) {
            guard (try? jpeg.write(to: url, options: .atomic)) != nil else { return nil }
        }
        return name
    }

    static let islandPrefix = "island-"

    /// Main thread. Ended by `end()` or when iOS's time runs out, whichever comes first.
    private final class BackgroundTask {
        private var identifier = UIBackgroundTaskIdentifier.invalid

        init() {
            identifier = UIApplication.shared.beginBackgroundTask(withName: "QoLLiveActivity") { [weak self] in
                self?.end()
            }
        }

        func end() {
            guard identifier != .invalid else { return }
            UIApplication.shared.endBackgroundTask(identifier)
            identifier = .invalid
        }
    }
}
