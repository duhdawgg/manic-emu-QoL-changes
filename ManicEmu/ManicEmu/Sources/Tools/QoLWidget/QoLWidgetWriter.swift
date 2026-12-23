//
//  QoLWidgetWriter.swift
//  ManicEmu
//
//  QoL build: keeps the Home and Lock Screen widgets' data up to date. When a game starts and
//  when the app becomes active or goes to the background, the most recently played games (name,
//  system, last played, a small cover picture) are written to the App Group's shared folder
//  (see QoLWidgetShared.swift) and the widgets are asked to reload, only if something changed.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit
import ImageIO
import CryptoKit
import WidgetKit
import RealmSwift
import Kingfisher

enum QoLWidgetWriter {
    private static var isScheduled = false
    private static let queue = DispatchQueue(label: "com.aoshuang.manicemu.QoLWidgetWriter", qos: .utility)
    /// Longest side of a cover picture (pixels). The biggest spot, the small widget, is about 170 pt.
    private static let coverPixels = 480

    private struct Item {
        var game: QoLWidgetGame
        var coverFile: URL?
        var onlineCover: URL?
    }

    private final class Fetched {
        let lock = NSLock()
        var images = [Int: UIImage]()
    }

    /// Main thread. Requests coming within `delay` of each other are written once.
    static func refresh(after delay: TimeInterval = 1) {
        guard !isScheduled else { return }
        isScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            isScheduled = false
            updateQuickActions()
            if QoLWidgetStore.directory != nil {
                write()
            }
        }
    }

    /// Long-press the app icon: the last games played, newest first (iOS shows 4 at most).
    /// Needs no App Group, so it works even when the widgets can't get their data.
    static let quickActionType = "QoLPlayGame"
    private static let quickActionCount = 4

    private static func updateQuickActions() {
        //before the first unlock the library is a throwaway empty list (QoLDatabaseSafety): keep the old ones
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        let shipped = Set(System.allCases.map { $0.gameType })
        let games = Database.realm.objects(Game.self)
            .filter("isDeleted == false AND latestPlayDate != nil")
            .sorted(byKeyPath: "latestPlayDate", ascending: false)
        var items = [UIApplicationShortcutItem]()
        for game in games {
            guard items.count < quickActionCount else { break }
            guard shipped.contains(game.gameType) else { continue }
            items.append(UIApplicationShortcutItem(type: quickActionType,
                                                   localizedTitle: game.displayName,
                                                   localizedSubtitle: game.gameType.localizedShortName,
                                                   icon: UIApplicationShortcutIcon(systemImageName: "play.fill"),
                                                   userInfo: ["id": game.id as NSString]))
        }
        let current = UIApplication.shared.shortcutItems ?? []
        if current.map({ [$0.type, $0.localizedTitle, $0.localizedSubtitle ?? "", ($0.userInfo?["id"] as? String) ?? ""] })
            != items.map({ [$0.type, $0.localizedTitle, $0.localizedSubtitle ?? "", ($0.userInfo?["id"] as? String) ?? ""] }) {
            UIApplication.shared.shortcutItems = items
        }
    }

    private static func write() {
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "QoLWidget") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        func finish() {
            DispatchQueue.main.async {
                if task != .invalid {
                    UIApplication.shared.endBackgroundTask(task)
                    task = .invalid
                }
            }
        }

        // Realm objects are read here, on the main thread; files are read on the queue.
        let shipped = Set(System.allCases.map { $0.gameType })
        let games = Database.realm.objects(Game.self)
            .filter("isDeleted == false AND latestPlayDate != nil")
            .sorted(byKeyPath: "latestPlayDate", ascending: false)
        var items = [Item]()
        for game in games {
            guard items.count < QoLWidgetStore.maxGames else { break }
            guard shipped.contains(game.gameType), let date = game.latestPlayDate else { continue }
            let coverFile = (game.gameCover ?? game.icon)?.filePath
            let onlineCover = coverFile == nil ? game.onlineCoverUrl.flatMap { URL(string: $0) } : nil
            items.append(Item(game: QoLWidgetGame(id: game.id,
                                                  name: game.displayName,
                                                  system: game.gameType.localizedShortName,
                                                  lastPlayed: date,
                                                  cover: nil),
                              coverFile: coverFile,
                              onlineCover: onlineCover))
        }

        // Covers matched online (Free Covers, import matching) come from Kingfisher's cache, or are
        // downloaded; at most 10 s, then whatever arrived is used.
        let fetched = Fetched()
        let group = DispatchGroup()
        for (index, item) in items.enumerated() {
            guard let url = item.onlineCover else { continue }
            group.enter()
            KingfisherManager.shared.retrieveImage(with: url, completionHandler: { result in
                if case .success(let value) = result {
                    fetched.lock.lock()
                    fetched.images[index] = value.image
                    fetched.lock.unlock()
                }
                group.leave()
            })
        }

        queue.async {
            _ = group.wait(timeout: .now() + 10)
            fetched.lock.lock()
            let images = fetched.images
            fetched.lock.unlock()
            defer { finish() }
            guard let directory = QoLWidgetStore.directory else { return }
            let fileManager = FileManager.default
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

            var snapshot = QoLWidgetSnapshot(games: [])
            var keep: Set<String> = [QoLWidgetStore.snapshotFileName]
            for (index, item) in items.enumerated() {
                var game = item.game
                var picture: (data: Data, ext: String)? = nil
                if let file = item.coverFile, let data = try? Data(contentsOf: file) {
                    picture = thumbnail(data)
                } else if let image = images[index], let data = image.pngData() {
                    picture = thumbnail(data)
                }
                if let picture {
                    // Named after the picture's content, so a new cover changes games.json (and the
                    // widgets reload) and an unchanged one isn't written again.
                    let digest = SHA256.hash(data: picture.data).prefix(8).map { String(format: "%02x", $0) }.joined()
                    let name = "cover-\(digest).\(picture.ext)"
                    if let url = QoLWidgetStore.fileURL(name), !fileManager.fileExists(atPath: url.path) {
                        try? picture.data.write(to: url, options: .atomic)
                    }
                    game.cover = name
                    keep.insert(name)
                }
                snapshot.games.append(game)
            }

            guard let data = QoLWidgetStore.encode(snapshot),
                  let url = QoLWidgetStore.fileURL(QoLWidgetStore.snapshotFileName) else { return }
            let changed = (try? Data(contentsOf: url)) != data
            if changed {
                try? data.write(to: url, options: .atomic)
            }
            // Pictures no longer listed.
            // (The Dynamic Island's cover, island-*, is QoLLiveActivity's.)
            for name in (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
            where !keep.contains(name) && !name.hasPrefix(QoLLiveActivity.islandPrefix) {
                try? fileManager.removeItem(at: directory.appendingPathComponent(name))
            }
            if changed {
                Log.debug("QoL widget: \(snapshot.games.count) recent games written")
                DispatchQueue.main.async {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
        }
    }

    /// A small copy of a cover (decoding only what that needs): JPEG, or PNG if it's see-through.
    private static func thumbnail(_ data: Data) -> (data: Data, ext: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: coverPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cgImage)
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return image.jpegData(compressionQuality: 0.85).map { ($0, "jpg") }
        default:
            return image.pngData().map { ($0, "png") }
        }
    }
}
