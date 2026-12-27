//
//  QoLShortcuts.swift
//  ManicEmu
//
//  QoL build: Siri and the Shortcuts app. "Play Game" (pick a game from the library) and
//  "Continue Playing" (the last game played) open Manic EMU and start the game through the same
//  path as a widget tap (ApplicationSceneDelegate.launchPendingGameWhenReady). For JIT, a shortcut
//  can run the Shortcuts app's own "Set VPN" (LocalDevVPN on) first, then one of these.
//  App Intents: no entitlement needed. iOS 17+ (App Shortcuts' titles and icons).
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppIntents
import RealmSwift

@available(iOS 17.0, *)
struct QoLGameEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Game"
    static var defaultQuery = QoLGameQuery()

    var id: String
    var name: String
    var system: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(system)")
    }

    /// Main thread (Realm). Games of the systems this build ships, most recently played first.
    @MainActor
    static func library() -> [QoLGameEntity] {
        //Before the phone's first unlock the library can't be read: no games, and nothing else is touched
        guard QoLDatabaseSafety.databaseFileReadable else { return [] }
        let shipped = Set(System.allCases.map { $0.gameType })
        let games = Database.realm.objects(Game.self)
            .filter("isDeleted == false")
            .sorted(byKeyPath: "latestPlayDate", ascending: false)
        return games.filter { shipped.contains($0.gameType) }
            .map { QoLGameEntity(id: $0.id, name: $0.displayName, system: $0.gameType.localizedShortName) }
    }
}

@available(iOS 17.0, *)
struct QoLGameQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [QoLGameEntity] {
        let wanted = Set(identifiers)
        return await MainActor.run { QoLGameEntity.library().filter { wanted.contains($0.id) } }
    }

    func entities(matching string: String) async throws -> [QoLGameEntity] {
        let needle = string.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return await MainActor.run {
            QoLGameEntity.library().filter {
                $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(needle)
            }
        }
    }

    func suggestedEntities() async throws -> [QoLGameEntity] {
        await MainActor.run { Array(QoLGameEntity.library().prefix(50)) }
    }
}

@available(iOS 17.0, *)
struct QoLPlayGameIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Game"
    static var description = IntentDescription("Opens Manic EMU and starts a game.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Game")
    var game: QoLGameEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$game)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        ApplicationSceneDelegate.openGameLink(gameID: game.id) //also when another game is open
        return .result()
    }
}

@available(iOS 17.0, *)
struct QoLContinuePlayingIntent: AppIntent {
    static var title: LocalizedStringResource = "Continue Playing"
    static var description = IntentDescription("Opens Manic EMU and starts the game you played last.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        //A game is open: that's the last one played
        guard !PlayViewController.isGaming else { return .result() }
        //Before the phone's first unlock the library can't be read, and nothing else is touched
        guard QoLDatabaseSafety.databaseFileReadable else { return .result() }
        let shipped = Set(System.allCases.map { $0.gameType })
        if let last = Database.realm.objects(Game.self)
            .filter("isDeleted == false AND latestPlayDate != nil")
            .sorted(byKeyPath: "latestPlayDate", ascending: false)
            .first(where: { shipped.contains($0.gameType) }) {
            ApplicationSceneDelegate.openGameLink(gameID: last.id)
        }
        return .result()
    }
}

@available(iOS 17.0, *)
struct QoLAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: QoLContinuePlayingIntent(),
                    phrases: ["Continue playing in \(.applicationName)",
                              "Resume my game in \(.applicationName)"],
                    shortTitle: "Continue Playing",
                    systemImageName: "play.fill")
        AppShortcut(intent: QoLPlayGameIntent(),
                    phrases: ["Play \(\.$game) in \(.applicationName)",
                              "Open \(\.$game) in \(.applicationName)"],
                    shortTitle: "Play Game",
                    systemImageName: "gamecontroller.fill")
    }
}

enum QoLShortcuts {
    /// Main thread, when the app becomes active: Siri's game names follow the library.
    static func refreshGameNames() {
        if #available(iOS 17.0, *) {
            QoLAppShortcuts.updateAppShortcutParameters()
        }
    }
}
