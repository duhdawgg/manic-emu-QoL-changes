//
//  QoLRestoreBackup.swift
//  ManicEmu
//
//  QoL build: Settings > Library > Restore Backup. Reads a zip made by Back Up Saves
//  (ShareManager.backupSavesAndStates: Saves/<system>/<game>/<save file or 3DS save folder>,
//  States/<system>/<game>/<state>.state + .jpg, manifest.json) and puts it back into the games in
//  the library:
//  - Saves replace the game's save. The save they replace (if different) is first moved to
//    Documents/Before Restore/<time>/<system>/<game>/ (Files > On My iPhone > Manic EMU).
//  - Save states are added; a state the game already has (same name) is skipped.
//  Games are found by the manifest's game ID (the ROM's hash), else by system and name (backups
//  made before the manifest). Games not in the library are skipped and counted.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit
import ZIPFoundation
import RealmSwift
import IceCream
import UniformTypeIdentifiers

/// manifest.json in a Back Up Saves zip.
struct QoLBackupManifest: Codable {
    static let fileName = "manifest.json"

    struct State: Codable {
        /// The file in the game's States folder.
        var file: String
        /// GameSaveState.name (its primary key).
        var name: String
        /// GameSaveStateType raw value (0 auto, 1 manual).
        var type: Int
        var date: TimeInterval
        /// The game's core index the state was made with (ExtraKey.saveStateCore).
        var core: Int?
    }

    struct Game: Codable {
        /// "<system>/<game>", the same under Saves and States.
        var folder: String
        var gameID: String
        var name: String
        var system: String
        var states: [State]
    }

    var version: Int
    var games: [Game]
}

enum QoLRestoreBackup {
    /// The game list (a copy of the library database) in backups from the safety build on.
    static let libraryFileName = "library.realm"
    
    /// What was found in the zip, before anything is changed.
    private struct Found {
        var root: URL
        var manifest: QoLBackupManifest?
        var library: URL? {
            let url = root.appendingPathComponent(QoLRestoreBackup.libraryFileName)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        /// "<system>/<game>" folders under Saves and States.
        var saveFolders: [String]
        var stateFolders: [String]
    }

    private static var workSpace: URL {
        URL(fileURLWithPath: R.Path.Temp).appendingPathComponent("RestoreWorkSpace")
    }

    // MARK: Start

    static func pickAndRestore(in scene: UIWindowScene?) {
        guard !PlayViewController.isGaming else {
            UIView.makeToast(message: "Close the game first, then restore.")
            return
        }
        FilesImporter.shared.presentImportController(supportedTypes: [UTType.zip],
                                                     allowsMultipleSelection: false,
                                                     manualHandle: { urls in
            guard let url = urls.first else { return }
            open(zip: url)
        }, in: scene)
    }

    /// A zip already on the phone (the Saves tab's backups): works on a copy, since `open` removes its input.
    static func restore(zipAt url: URL) {
        guard !PlayViewController.isGaming else {
            UIView.makeToast(message: "Close the game first, then restore.")
            return
        }
        let copy = URL(fileURLWithPath: R.Path.Temp).appendingPathComponent("restore-\(UUID().uuidString).zip")
        do {
            try FileManager.default.copyItem(at: url, to: copy)
        } catch {
            UIView.makeToast(message: "Couldn't read that backup.")
            return
        }
        open(zip: copy)
    }

    private static func open(zip url: URL) {
        UIView.makeLoading()
        DispatchQueue.global(qos: .userInitiated).async {
            let found = unpack(zip: url)
            try? FileManager.default.removeItem(at: url) //the picker's copy
            DispatchQueue.main.async {
                UIView.hideLoading()
                guard let found else {
                    UIView.makeToast(message: "That isn't a Back Up Saves zip.")
                    cleanUp()
                    return
                }
                confirm(found)
            }
        }
    }

    /// Unzips into the work space and finds the folder with Saves / States in it.
    private static func unpack(zip url: URL) -> Found? {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: workSpace)
        do {
            try fileManager.createDirectory(at: workSpace, withIntermediateDirectories: true)
            try fileManager.unzipItem(at: url, to: workSpace)
        } catch {
            return nil
        }
        // The zip holds "Manic EMU Backup <time>/..."; also accept Saves/States at its top.
        var candidates = [workSpace]
        candidates += ((try? fileManager.contentsOfDirectory(at: workSpace, includingPropertiesForKeys: nil)) ?? [])
            .filter { isDirectory($0) && !$0.lastPathComponent.hasPrefix("__MACOSX") }
        for root in candidates {
            let saves = subfolders(root.appendingPathComponent("Saves"), depth: 2)
            let states = subfolders(root.appendingPathComponent("States"), depth: 2)
            //a backup of games without any save yet still has the game list
            let hasLibrary = fileManager.fileExists(atPath: root.appendingPathComponent(libraryFileName).path)
            guard !saves.isEmpty || !states.isEmpty || hasLibrary else { continue }
            let manifest = (try? Data(contentsOf: root.appendingPathComponent(QoLBackupManifest.fileName)))
                .flatMap { try? JSONDecoder().decode(QoLBackupManifest.self, from: $0) }
            return Found(root: root, manifest: manifest, saveFolders: saves, stateFolders: states)
        }
        return nil
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// "<system>/<game>" folders `depth` levels down (2: system, then game).
    private static func subfolders(_ base: URL, depth: Int) -> [String] {
        var paths = [""]
        for _ in 0..<depth {
            paths = paths.flatMap { path -> [String] in
                let url = path.isEmpty ? base : base.appendingPathComponent(path)
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [])
                    .filter { !$0.hasPrefix(".") && isDirectory(url.appendingPathComponent($0)) }
                return names.map { path.isEmpty ? $0 : "\(path)/\($0)" }
            }
        }
        return paths.filter { !$0.isEmpty }.sorted()
    }

    private static func cleanUp() {
        try? FileManager.default.removeItem(at: workSpace)
    }

    // MARK: Matching

    /// The same cleanup Back Up Saves gives folder names.
    private static func safeName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "_")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Untitled" : cleaned
    }

    /// Main thread: the library game for each backup folder.
    private static func match(_ found: Found) -> [String: Game] {
        let games = Array(Database.realm.objects(Game.self).where({ !$0.isDeleted }))
        let byID = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var byFolder = [String: Game]()
        for game in games {
            let folder = "\(safeName(game.gameType.localizedShortName))/\(safeName(game.name))"
            if byFolder[folder] == nil { byFolder[folder] = game }
        }
        let manifestIDs = Dictionary((found.manifest?.games ?? []).map { ($0.folder, $0.gameID) },
                                     uniquingKeysWith: { first, _ in first })
        var result = [String: Game]()
        for folder in Set(found.saveFolders + found.stateFolders) {
            if let id = manifestIDs[folder], let game = byID[id] {
                result[folder] = game
            } else if let game = byFolder[folder] {
                result[folder] = game
            }
        }
        return result
    }

    // MARK: Confirm and restore

    private static func confirm(_ found: Found) {
        //An empty library and a backup with the game list in it: bring the list back first (on the next start)
        if let library = found.library,
           Database.realm.objects(Game.self).where({ !$0.isDeleted }).isEmpty {
            UIView.makeAlert(title: "Restore Your Games",
                             detail: "Your library is empty, and this backup has your game list in it. Restore the list, with every game's save states? Your game files have to still be in Files > Manic EMU > Datas.\n\nManic then has to be closed and opened again.",
                             confirmTitle: "Restore",
                             cancelAction: { cleanUp() },
                             confirmAction: {
                let staged = QoLDatabaseSafety.stagePendingRestore(from: library)
                cleanUp()
                if staged {
                    UIView.makeAlert(title: "Almost Done",
                                     detail: "Close Manic (swipe it away in the app switcher) and open it again. Your games come back when it starts. Then use Restore Backup once more for the newest saves.",
                                     cancelTitle: "OK")
                } else {
                    UIView.makeToast(message: "Couldn't prepare the game list. Nothing was changed.")
                }
            })
            return
        }
        let matched = match(found)
        let saveCount = found.saveFolders.filter { matched[$0] != nil }.count
        let stateCount = found.stateFolders.filter { matched[$0] != nil }.reduce(0) { count, folder in
            count + stateFiles(in: found.root.appendingPathComponent("States").appendingPathComponent(folder)).count
        }
        let missing = Set(found.saveFolders + found.stateFolders).subtracting(matched.keys).count
        guard saveCount + stateCount > 0 else {
            UIView.makeToast(message: missing > 0
                             ? "None of the \(missing) games in this backup are in your library. Import them first."
                             : "This backup has no saves or save states.")
            cleanUp()
            return
        }
        var detail = "Found \(plural(saveCount, "save")) and \(plural(stateCount, "save state")) for your games."
        if missing > 0 {
            detail += " \(plural(missing, "game")) in the backup \(missing == 1 ? "isn't" : "aren't") in your library and will be skipped."
        }
        detail += "\n\nSaves replace the ones on this phone (those are kept in Files > Manic EMU > Before Restore). Save states are added; ones you already have are skipped."
        UIView.makeAlert(title: "Restore Backup",
                         detail: detail,
                         confirmTitle: "Restore",
                         cancelAction: { cleanUp() },
                         confirmAction: {
            guard !PlayViewController.isGaming else {
                UIView.makeToast(message: "Close the game first, then restore.")
                cleanUp()
                return
            }
            restore(found, matched: matched)
        })
    }

    private static func plural(_ count: Int, _ word: String) -> String {
        "\(count) \(word)\(count == 1 ? "" : "s")"
    }

    private static func stateFiles(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "state" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Main thread (Realm). The files are small: a save, or a few MB per state.
    private static func restore(_ found: Found, matched: [String: Game]) {
        UIView.makeLoading()
        let stamp = Date.now.string(withFormat: "yyyy-MM-dd HH.mm.ss")
        let beforeRestore = URL(fileURLWithPath: R.Path.Document).appendingPathComponent("Before Restore").appendingPathComponent(stamp)
        var savesRestored = 0, savesSame = 0, savesFailed = 0
        var statesAdded = 0, statesSkipped = 0
        for folder in found.saveFolders {
            guard let game = matched[folder] else { continue }
            switch restoreSave(from: found.root.appendingPathComponent("Saves").appendingPathComponent(folder),
                               to: game, keepingOldIn: beforeRestore.appendingPathComponent(folder)) {
            case .restored:
                savesRestored += 1
                game.markSaveReplaced() //Resume Games won't put the old save back
            case .same: savesSame += 1
            case .failed: savesFailed += 1
            }
        }
        let manifestStates = Dictionary((found.manifest?.games ?? []).map { ($0.folder, $0.states) },
                                        uniquingKeysWith: { first, _ in first })
        for folder in found.stateFolders {
            guard let game = matched[folder] else { continue }
            let infos = Dictionary((manifestStates[folder] ?? []).map { ($0.file, $0) }, uniquingKeysWith: { first, _ in first })
            for file in stateFiles(in: found.root.appendingPathComponent("States").appendingPathComponent(folder)) {
                if addState(file: file, info: infos[file.lastPathComponent], to: game) {
                    statesAdded += 1
                } else {
                    statesSkipped += 1
                }
            }
        }
        cleanUp()
        UIView.hideLoading()
        var parts = [String]()
        if savesRestored > 0 { parts.append("\(plural(savesRestored, "save")) restored") }
        if savesSame > 0 { parts.append("\(plural(savesSame, "save")) already the same") }
        if statesAdded > 0 { parts.append("\(plural(statesAdded, "save state")) added") }
        if statesSkipped > 0 { parts.append("\(statesSkipped) already there") }
        if savesFailed > 0 { parts.append("\(plural(savesFailed, "save")) couldn't be restored") }
        let message = parts.isEmpty ? "Nothing to restore." : parts.joined(separator: ", ") + "."
        UIView.makeAlert(title: "Restore Backup", detail: message, cancelTitle: "OK")
        NotificationCenter.default.post(name: .QoLBackupsChanged, object: nil)
    }

    private enum SaveResult { case restored, same, failed }

    /// Non-3DS: the folder holds the save file (its name may differ if the game was renamed; the
    /// game's own save name is used). 3DS: the folder holds the save folder ("00000001").
    private static func restoreSave(from folder: URL, to game: Game, keepingOldIn keep: URL) -> SaveResult {
        let fileManager = FileManager.default
        let items = ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") }
        let target = game.gameSaveUrl
        let source: URL?
        if game.gameType == ._3ds {
            // Only when the 3DS title's save path is known (Game.gameSaveUrl: .../data/00000001)
            guard target.path.contains("/data/") else { return .failed }
            source = items.first(where: { isDirectory($0) })
        } else {
            source = items.first(where: { !isDirectory($0) })
        }
        guard let source else { return .failed }
        var keptOld: URL? = nil
        if fileManager.fileExists(atPath: target.path) {
            if sameContents(source, target) { return .same }
            do {
                try fileManager.createDirectory(at: keep, withIntermediateDirectories: true)
                let kept = keep.appendingPathComponent(target.lastPathComponent)
                try? fileManager.removeItem(at: kept)
                try fileManager.moveItem(at: target, to: kept)
                keptOld = kept
            } catch {
                return .failed //the old save stays where it was
            }
        }
        do {
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.copyItem(at: source, to: target)
            return .restored
        } catch {
            //e.g. the phone is full: put the old save back, or the game would have none
            if let keptOld {
                try? fileManager.removeItem(at: target)
                try? fileManager.moveItem(at: keptOld, to: target)
            }
            return .failed
        }
    }

    /// Same file, or same folder (every file the same).
    private static func sameContents(_ a: URL, _ b: URL) -> Bool {
        let fileManager = FileManager.default
        if isDirectory(a) != isDirectory(b) { return false }
        if !isDirectory(a) { return fileManager.contentsEqual(atPath: a.path, andPath: b.path) }
        func files(_ root: URL) -> [String] {
            (fileManager.subpaths(atPath: root.path) ?? []).filter { !isDirectory(root.appendingPathComponent($0)) }.sorted()
        }
        let filesA = files(a)
        guard filesA == files(b) else { return false }
        return filesA.allSatisfy { fileManager.contentsEqual(atPath: a.appendingPathComponent($0).path,
                                                             andPath: b.appendingPathComponent($0).path) }
    }

    /// Adds one state to the game. False: skipped (already there or unreadable).
    private static func addState(file: URL, info: QoLBackupManifest.State?, to game: Game) -> Bool {
        let name = info?.name ?? file.deletingPathExtension().lastPathComponent
        //the name comes from the zip and becomes a file name: "./<another state>" would replace that state's file
        guard QoLSafePath.isPlainName(name), Database.realm.object(ofType: GameSaveState.self, forPrimaryKey: name) == nil else { return false }
        let date: Date
        if let seconds = info?.date {
            date = Date(timeIntervalSince1970: seconds)
        } else if let parsed = stateDate(fromName: name) {
            date = parsed
        } else {
            date = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date) ?? Date()
        }
        let state = GameSaveState()
        state.name = name
        state.type = info.flatMap { GameSaveStateType(rawValue: $0.type) } ?? .manualSaveState
        state.date = date
        guard let data = CreamAsset.create(objectID: state.name, propName: "stateData", url: file) else { return false }
        state.stateData = data
        let cover = file.deletingPathExtension().appendingPathExtension("jpg")
        if FileManager.default.fileExists(atPath: cover.path) {
            state.stateCover = CreamAsset.create(objectID: state.name, propName: "stateCover", url: cover)
        }
        Game.change { _ in
            game.gameSaveStates.append(state)
        }
        state.updateExtra(key: ExtraKey.saveStateCore.rawValue, value: info?.core ?? game.defaultCore)
        return true
    }

    /// State names start with their time ("2025-03-03_12-00-00-000_...").
    private static func stateDate(fromName name: String) -> Date? {
        let format = R.Strings.FileNameTimeFormat
        guard name.count >= format.count else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter.date(from: String(name.prefix(format.count)))
    }
}
