//
//  QoLCoolDown.swift
//  ManicEmu
//
//  QoL build: Settings > Play > Auto Cool-Down (on by default). When iOS says the phone is hot
//  (thermal state serious or critical) while a game runs, DS and 3DS games drop to 1x and 120 Hz /
//  Sharper Motion turn off; once it has been back to normal or fair for 2 minutes, they come back.
//  Nothing is saved: the game's own resolution and the 120 Hz settings stay as they were, and a
//  resolution the player picks meanwhile stays (cool-down then doesn't put its own back).
//  Changes wait while the game menu is open or the app isn't in front (a DS change of renderer
//  reloads the game, keeping its state).
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit

enum QoLCoolDown {
    static var isEnabled: Bool {
        Settings.defalut.getExtraBool(key: ExtraKey.autoCoolDown.rawValue) ?? true
    }

    /// While true, PlayViewController keeps 120 Hz and Sharper Motion off.
    private(set) static var isCooling = false

    /// How long it must stay cool before things come back.
    private static let coolFor: TimeInterval = 120
    private static let checkEvery: TimeInterval = 5

    // Main thread only.
    private static var gameID: String?
    /// The resolution to put back (nil: none was lowered).
    private static var savedResolution: GameOption.Resolution?
    /// Since when it has been cool enough (normal or fair) while cooling.
    private static var coolSince: Date?
    private static var timer: Timer?
    private static var observer: NSObjectProtocol?

    // MARK: Game

    static func gameStarted(_ game: Game) {
        reset()
        guard game.isLibretroType else { return }
        gameID = game.id
        timer = Timer.scheduledTimer(withTimeInterval: checkEvery, repeats: true) { _ in check() }
        observer = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                                                          object: nil, queue: .main) { _ in check() }
    }

    static func gameEnded() {
        reset()
    }

    private static func reset() {
        timer?.invalidate()
        timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        gameID = nil
        isCooling = false
        savedResolution = nil
        coolSince = nil
    }

    /// Settings > Play > Auto Cool-Down switched: off puts back at once what it changed.
    static func settingChanged() {
        if !isEnabled, isCooling {
            warmUp(reason: "turned off")
        } else {
            check()
        }
    }

    /// The player chose a resolution meanwhile: theirs stays.
    static func resolutionChangedByPlayer() {
        savedResolution = nil
    }

    // MARK: Checks

    private static func check() {
        guard gameID != nil, let game = PlayViewController.currentGame, game.id == gameID else { return }
        let state = ProcessInfo.processInfo.thermalState
        let hot = state == .serious || state == .critical
        if !isCooling {
            guard isEnabled, hot, canChangeNow else { return }
            coolDown(game: game, state: state)
        } else if !hot && state != .critical {
            let since = coolSince ?? Date()
            coolSince = since
            if Date().timeIntervalSince(since) >= coolFor, canChangeNow {
                warmUp(reason: "cooled down")
            }
        } else {
            coolSince = nil
        }
    }

    /// Not while the game menu (or another sheet) is open or the app is in the background.
    private static var canChangeNow: Bool {
        UIApplication.shared.applicationState == .active && !GameOptionsView.hasShownInstance
    }

    private static func hasResolution(_ game: Game) -> Bool {
        game.gameType == .ds || game.isAzahar3DS
    }

    private static func coolDown(game: Game, state: ProcessInfo.ThermalState) {
        let lowerResolution = hasResolution(game) && GameOption.isHighRes(game)
        let lowerRefresh = PlayViewController.highRefreshRateWanted
        guard lowerResolution || lowerRefresh else { return } //nothing to lower: 1x, 60 Hz already
        isCooling = true
        coolSince = nil
        var changes = [String]()
        if lowerResolution {
            savedResolution = GameOption.effectiveResolution(game)
            PlayViewController.applyCoolDownResolution(.one)
            changes.append("1x")
        }
        if lowerRefresh {
            NotificationCenter.default.post(name: R.NotificationName.HighRefreshRateChange, object: nil)
            changes.append("60 Hz")
        }
        let text = changes.joined(separator: " and ")
        LibretroCore.sharedInstance().logGameNote("Auto cool-down: phone heat \(state == .critical ? "critical" : "serious"), \(text) until it cools down")
        UIView.makeToast(message: "Phone is hot: \(text) until it cools down", identifier: "qolCoolDown")
    }

    private static func warmUp(reason: String) {
        guard isCooling else { return }
        isCooling = false
        coolSince = nil
        var changes = [String]()
        if let saved = savedResolution {
            savedResolution = nil
            PlayViewController.applyCoolDownResolution(nil, restore: saved)
            changes.append(saved.title)
        } else {
            PlayViewController.applyCoolDownResolution(nil)
        }
        if PlayViewController.highRefreshRateWanted {
            NotificationCenter.default.post(name: R.NotificationName.HighRefreshRateChange, object: nil)
            changes.append("120 Hz")
        }
        LibretroCore.sharedInstance().logGameNote("Auto cool-down: \(reason), back to \(changes.isEmpty ? "the game's settings" : changes.joined(separator: " and "))")
        if !changes.isEmpty {
            UIView.makeToast(message: "Cooled down: back to \(changes.joined(separator: " and "))", identifier: "qolCoolDown")
        }
    }
}
