//
//  QoLAutoBackup.swift
//  ManicEmu
//
//  QoL build: Settings > Library > Auto Backup (on by default). When a game closes, a backup of
//  every game's save and its newest manual and newest auto save state (compressed) goes to
//  Documents/Backups ("Files > On My iPhone > Manic EMU > Backups"), at most once every 30 minutes,
//  keeping the newest 5. Restore Backup reads them like any Back Up Saves zip. Skipped when the
//  phone has under 1 GB free.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit

enum QoLAutoBackup {
    static var isEnabled: Bool {
        Settings.defalut.getExtraBool(key: ExtraKey.autoBackup.rawValue) ?? true
    }

    static let keep = 5
    static let minimumInterval: TimeInterval = 30 * 60
    static let filePrefix = "Auto Backup "
    private static let lastKey = "QoLAutoBackupLast"
    private static var isRunning = false

    static var directory: URL {
        URL(fileURLWithPath: R.Path.Document).appendingPathComponent("Backups", isDirectory: true)
    }

    /// Main thread, when a game screen closes. Waits a few seconds so the core's save is on disk.
    static func gameClosed() {
        guard isEnabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            run()
        }
    }

    private static func run() {
        guard isEnabled, !isRunning, !PlayViewController.isGaming else { return }
        if let last = UserDefaults.standard.object(forKey: lastKey) as? Date,
           Date().timeIntervalSince(last) < minimumInterval {
            return
        }
        if let free = (try? URL(fileURLWithPath: R.Path.Document)
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage,
           free < 1_000_000_000 {
            Log.debug("Auto Backup skipped: under 1 GB free")
            return
        }
        isRunning = true
        // Finish even if the app goes to the background meanwhile
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "QoLAutoBackup") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        let name = filePrefix + Date.now.string(withFormat: "yyyy-MM-dd HH.mm")
        let started = ShareManager.writeBackup(into: directory, name: name,
                                               options: ShareManager.BackupOptions(newestStatesOnly: true, compress: true),
                                               qos: .utility) { zipUrl in
            isRunning = false
            if let zipUrl {
                UserDefaults.standard.set(Date(), forKey: lastKey)
                pruneOld()
                QoLBackupFolder.copy(zipUrl) //the copy outside the app, if a folder is chosen
                NotificationCenter.default.post(name: .QoLBackupsChanged, object: nil)
                Log.debug("Auto Backup written: \(name)")
            }
            if task != .invalid {
                UIApplication.shared.endBackgroundTask(task)
                task = .invalid
            }
        }
        if !started {
            isRunning = false
            if task != .invalid {
                UIApplication.shared.endBackgroundTask(task)
                task = .invalid
            }
        }
    }

    /// Keeps the newest `keep` auto backups (names sort by their time); manual ones are left alone.
    private static func pruneOld() {
        let fileManager = FileManager.default
        let names = ((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasPrefix(filePrefix) && $0.hasSuffix(".zip") }
            .sorted(by: >)
        for old in names.dropFirst(keep) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(old))
        }
    }
}
