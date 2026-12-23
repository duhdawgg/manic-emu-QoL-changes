//
//  QoLWidgetShared.swift
//  ManicEmu
//
//  QoL build: what the app hands its Home and Lock Screen widgets, and where.
//  Compiled into the app and into the ManicWidget extension. The app writes
//  QoLWidget/games.json and small cover pictures into the App Group's shared folder
//  (QoLWidgetWriter); the widget only reads them.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// One recently played game, as the widgets show it.
struct QoLWidgetGame: Codable, Hashable {
    var id: String
    var name: String
    /// The system's short name ("3DS", "NDS", "GBA"...).
    var system: String
    var lastPlayed: Date
    /// File name of the cover picture in `QoLWidgetStore.directory` (nil: no cover).
    var cover: String?
}

struct QoLWidgetSnapshot: Codable, Equatable {
    /// Newest first, at most `QoLWidgetStore.maxGames`.
    var games: [QoLWidgetGame]
}

enum QoLWidgetStore {
    /// The App Group in the app's and the widget's entitlements. Signers rename it:
    /// SideStore registers "group.aoshuang.manicemu.<TEAM ID>" and signs both with that.
    static let baseGroup = "group.aoshuang.manicemu"
    static let continueKind = "QoLContinuePlaying"
    static let recentKind = "QoLRecentGames"
    static let maxGames = 8

    /// The App Group this copy was signed with, or nil if it has none (then there are no widgets'
    /// data: the app writes nothing and the widgets show their empty state).
    static let groupIdentifier: String? = {
        let candidates = provisionedGroups().filter { $0.lowercased().hasPrefix(baseGroup) }
            + [baseGroup, "group.aoshuang.ManicEmu"]
        return candidates.first {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil
        }
    }()

    /// The App Groups in this bundle's provisioning profile (the app and the widget each have one).
    private static func provisionedGroups() -> [String] {
        let url = Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")
        guard let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound),
                                                                      format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return []
        }
        return groups
    }

    static var directory: URL? {
        guard let groupIdentifier,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier) else {
            return nil
        }
        return container.appendingPathComponent("QoLWidget", isDirectory: true)
    }

    static let snapshotFileName = "games.json"

    static func fileURL(_ name: String) -> URL? {
        directory?.appendingPathComponent(name)
    }

    static func encode(_ snapshot: QoLWidgetSnapshot) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(snapshot)
    }

    static func load() -> QoLWidgetSnapshot? {
        guard let url = fileURL(snapshotFileName), let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(QoLWidgetSnapshot.self, from: data)
    }

    /// The game link the app already handles ("Copy game link" makes the same): starts the game.
    static func launchURL(gameID: String) -> URL {
        var components = URLComponents()
        components.scheme = "manicemu"
        components.host = "launch"
        components.path = "/" + gameID
        return components.url ?? openAppURL
    }

    /// Only opens the app (a widget with no game to show).
    static let openAppURL = URL(string: "manicemu://widget")!
}

// MARK: - Dynamic Island (Live Activity)

#if canImport(ActivityKit)
import ActivityKit

/// The game being played, shown in the Dynamic Island and on the Lock Screen while Manic is in the
/// background (QoLLiveActivity in the app starts, updates and ends it; ManicWidget draws it).
@available(iOS 16.2, *)
struct QoLGameActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Seconds played this session, up to `since` (or up to now, if paused).
        var played: TimeInterval
        /// While the game runs: when `played` was measured, so the time can count up on its own.
        /// nil: paused (Manic pauses its games in the background).
        var since: Date?
    }

    var gameID: String
    var name: String
    /// The system's short name ("3DS", "NDS", "GBA"...).
    var system: String
    /// File name of a small cover picture in `QoLWidgetStore.directory` (nil: none).
    var cover: String?
}
#endif
