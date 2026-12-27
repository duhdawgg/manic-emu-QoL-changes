//
//  QoLDatabaseSafety.swift
//  ManicEmu
//
//  QoL build: the library database (Library/Realm/default.realm: every game, its save states, settings)
//  is never deleted. Upstream deleted it whenever it couldn't be opened; right after a restart iOS keeps
//  an app's files locked until the phone is first unlocked, and Siri asking for the game list then (the
//  Shortcuts feature) emptied the owner's library (Dec 23).
//  - databaseFileReadable: whether the file can be read at all (a locked file can't be opened).
//  - backUp(realm:): a copy at Library/Realm/Backup/library.realm (the one before it: library-previous.realm),
//    after each good launch and when the app goes to the background (at most every 10 minutes). An empty
//    library never replaces a copy that has games.
//  - setAsideAndRestoreBackup: for a file that is readable but broken: it's moved to Documents/Library Problems
//    (kept), and the newest copy that opens takes its place.
//  - log: Documents/Logs/library-log.txt (Files > Manic EMU > Logs).
//

import Foundation
import RealmSwift

enum QoLDatabaseSafety {
    private static var folder: URL { URL(fileURLWithPath: R.Path.Realm).appendingPathComponent("Backup") }
    private static var copyURL: URL { folder.appendingPathComponent("library.realm") }
    private static var previousCopyURL: URL { folder.appendingPathComponent("library-previous.realm") }
    private static let lock = NSLock()
    private static var lastBackUp: Date? = nil

    /// False when the database file exists but can't be read (locked before the first unlock, or no permission).
    static var databaseFileReadable: Bool {
        let path = R.Path.RealmFilePath
        guard FileManager.default.fileExists(atPath: path) else { return true }
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 16)) != nil
    }

    static func backUp(realm: Realm, minimumInterval: TimeInterval = 0) {
        guard realm.configuration.fileURL != nil else { return } //the throwaway list
        lock.lock()
        defer { lock.unlock() }
        if minimumInterval > 0, let lastBackUp, Date().timeIntervalSince(lastBackUp) < minimumInterval { return }
        let games = realm.objects(Game.self).count
        let fm = FileManager.default
        if games == 0, fm.fileExists(atPath: copyURL.path) {
            return //keep a copy that has games
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let temp = folder.appendingPathComponent("library-new.realm")
            try? fm.removeItem(at: temp)
            try realm.writeCopy(toFile: temp)
            if fm.fileExists(atPath: copyURL.path) {
                try? fm.removeItem(at: previousCopyURL)
                try fm.moveItem(at: copyURL, to: previousCopyURL)
            }
            try fm.moveItem(at: temp, to: copyURL)
            lastBackUp = Date()
        } catch {
            log("Copy of the library failed: \(error.localizedDescription)")
        }
    }

    /// The file is readable but Realm can't open it: keep it aside and put the newest working copy in its place.
    static func setAsideAndRestoreBackup(config: Realm.Configuration) -> Bool {
        guard let fileURL = config.fileURL else { return false }
        //A full phone also keeps Realm from opening a good library, and a copy couldn't be put in its place
        if let free = (try? fileURL.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity, free < 50_000_000 {
            log("The phone is full (\(free / 1_000_000) MB free): the library is left alone")
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = URL(fileURLWithPath: R.Path.Document).appendingPathComponent("Library Problems/\(stamp)")
        do {
            try fm.createDirectory(at: aside, withIntermediateDirectories: true)
            //the library itself first; Realm makes the others again, so they mustn't stop a restore halfway
            if fm.fileExists(atPath: fileURL.path) {
                try fm.moveItem(at: fileURL, to: aside.appendingPathComponent(fileURL.lastPathComponent))
            }
            for suffix in [".lock", ".note", ".management"] {
                let url = URL(fileURLWithPath: fileURL.path + suffix)
                if fm.fileExists(atPath: url.path) {
                    try? fm.moveItem(at: url, to: aside.appendingPathComponent(url.lastPathComponent))
                }
            }
        } catch {
            log("Couldn't move the broken library aside (\(error.localizedDescription)); left it in place")
            return false
        }
        log("The library file couldn't be opened; kept it in Documents/Library Problems/\(stamp)")
        for copy in [copyURL, previousCopyURL] where fm.fileExists(atPath: copy.path) {
            guard (try? fm.copyItem(at: copy, to: fileURL)) != nil else { continue }
            if (try? Realm(configuration: config)) != nil {
                log("Restored the library from its copy \(copy.lastPathComponent)")
                return true
            }
            try? fm.removeItem(at: fileURL) //that copy doesn't open either
        }
        log("No working copy of the library; starting a new one")
        return true
    }

    // MARK: Library copy for a backup zip
    
    /// Backups get shared and copied to other folders, and the library holds sign-ins in plain text
    /// (RetroAchievements name, password and token; the SteamGridDB key; old cloud and network services).
    /// This copy has none of them. The second `writeCopy` matters: Realm keeps deleted values in the
    /// file's free space, and a copy leaves that out. False (and no file) when any step fails.
    static func writeCopyWithoutSignIns(of realm: Realm, to target: URL) -> Bool {
        let work = target.appendingPathExtension("work")
        defer {
            for suffix in ["", ".lock", ".note", ".management"] {
                try? FileManager.default.removeItem(atPath: work.path + suffix)
            }
        }
        do {
            try realm.writeCopy(toFile: work)
            try autoreleasepool {
                var config = realm.configuration
                config.fileURL = work
                let copy = try Realm(configuration: config)
                try copy.write {
                    for settings in copy.objects(Settings.self) {
                        guard let extras = settings.extras else { continue }
                        settings.extras = QoLSignIns.removing([ExtraKey.achievementsUser.rawValue,
                                                               ExtraKey.steamGridDBAPIKey.rawValue], from: extras)
                    }
                    for service in copy.objects(ImportService.self) {
                        service.token = nil
                        service.refreshToken = nil
                        service.password = nil
                    }
                }
                try copy.writeCopy(toFile: target)
            }
            return true
        } catch {
            log("Library copy for the backup failed: \(error.localizedDescription)")
            try? FileManager.default.removeItem(at: target)
            return false
        }
    }
    
    // MARK: Game list from a backup (Restore Backup, with an empty library)
    
    private static var pendingRestoreURL: URL { folder.appendingPathComponent("restore-pending.realm") }
    
    /// Keeps the backup's game list to be put in place at the next start (the open database can't be swapped while running).
    static func stagePendingRestore(from library: URL) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? fm.removeItem(at: pendingRestoreURL)
            try fm.copyItem(at: library, to: pendingRestoreURL)
            log("A game list from a backup is ready; it goes in at the next start")
            return true
        } catch {
            log("Couldn't keep the backup's game list: \(error.localizedDescription)")
            return false
        }
    }
    
    /// First thing at launch, before anything opens the database. The list it replaces is kept in Documents/Library Problems.
    static func applyPendingRestoreIfAny() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pendingRestoreURL.path), databaseFileReadable else { return }
        let live = URL(fileURLWithPath: R.Path.RealmFilePath)
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = URL(fileURLWithPath: R.Path.Document).appendingPathComponent("Library Problems/\(stamp) before restore")
        let keptOld = aside.appendingPathComponent(live.lastPathComponent)
        var movedOld = false
        do {
            try fm.createDirectory(at: live.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: live.path) {
                try fm.createDirectory(at: aside, withIntermediateDirectories: true)
                try fm.moveItem(at: live, to: keptOld)
                movedOld = true
                //the old list's helper files belong to it, not to the restored one
                for suffix in [".lock", ".note", ".management"] {
                    let url = URL(fileURLWithPath: live.path + suffix)
                    if fm.fileExists(atPath: url.path) {
                        try? fm.moveItem(at: url, to: aside.appendingPathComponent(url.lastPathComponent))
                    }
                }
            }
            try fm.moveItem(at: pendingRestoreURL, to: live)
            log("Put the game list from a backup in place (the one it replaced is in Library Problems/\(stamp) before restore)")
        } catch {
            //put the old list back rather than start with none
            if movedOld, !fm.fileExists(atPath: live.path) {
                try? fm.moveItem(at: keptOld, to: live)
            }
            log("Couldn't put the backup's game list in place: \(error.localizedDescription)")
        }
    }
    
    static func log(_ text: String) {
        Log.error("[Library] \(text)")
        let folder = URL(fileURLWithPath: R.Path.Document).appendingPathComponent("Logs")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("library-log.txt")
        let line = "\(Date()) \(text)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
