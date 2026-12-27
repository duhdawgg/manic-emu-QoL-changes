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

    /// Keeps the newest `keep` auto backups (names sort by their time) and the biggest one: after the
    /// library was lost, new backups are small, and five of them must not push out the last full one.
    /// Manual ones are left alone. Also used for the folder outside the app (QoLBackupFolder).
    static func pruneOld(in folder: URL = directory) {
        let fileManager = FileManager.default
        let names = ((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix(filePrefix) && $0.hasSuffix(".zip") }
            .sorted(by: >)
        guard names.count > keep else { return }
        func size(_ name: String) -> Int {
            (try? folder.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }
        let biggest = names.max(by: { size($0) < size($1) })
        for old in names.dropFirst(keep) where old != biggest {
            try? fileManager.removeItem(at: folder.appendingPathComponent(old))
        }
    }
}

/// QoL build: which auto save states go when a game has too many. Upstream dropped the oldest, so with one
/// every 2 minutes everything older than about 100 minutes of play was gone. Now the newest `recent` always
/// stay, and among the older ones the one whose neighbours are closest together for its age goes: spots are
/// minutes apart for today, further apart the longer ago they were. The very oldest stays.
/// (Python twin and checks: CoreSource/tests/autostates/check.py; keep them the same.)
enum QoLAutoStates {
    static let recent = 15

    /// `dates` oldest first. Returns the indices to delete so that `keep` are left.
    static func indicesToDelete(dates: [Date], keep: Int, now: Date) -> [Int] {
        var left = Array(dates.indices)
        var deleted = [Int]()
        while left.count > max(keep, 0) {
            var position = 0
            var smallest = Double.infinity
            //positions with a neighbour on both sides, not among the newest
            let end = left.count - recent
            if end > 1 {
                for i in 1..<end {
                    let gap = dates[left[i + 1]].timeIntervalSince(dates[left[i - 1]])
                    let age = max(now.timeIntervalSince(dates[left[i]]), 1)
                    if gap / age < smallest {
                        smallest = gap / age
                        position = i
                    }
                }
            }
            deleted.append(left.remove(at: position))
        }
        return deleted
    }
}
