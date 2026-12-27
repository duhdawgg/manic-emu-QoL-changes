//
//  ShareManager.swift
//  LandArt
//
//  Created by Aoshuang Lee on 2023/5/17.
//  Copyright © 2023 Aoshuang Lee. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit
import LinkPresentation
import ZIPFoundation
import RealmSwift
import UniformTypeIdentifiers

enum ShareFileType {
    case rom, save
}

class ShareManager: NSObject {
    private static let shared = ShareManager()
    private lazy var metadata: LPLinkMetadata = {
        //构建一个分享App的data
        let data = LPLinkMetadata()
        data.url = R.URLs.AppStoreUrl
        //标题
        data.title = R.Config.AppName
        //副标题
        data.originalURL = URL(fileURLWithPath: R.string.localizable.shareAppSubtitle())
        //展示的图标
        data.iconProvider = NSItemProvider(object: R.image.appicon()!)
        return data
    }()
}

extension ShareManager: UIActivityItemSource {
    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        return metadata.url!
    }

    func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        return metadata.url
    }
    
    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        return metadata
    }
    
    static func shareApp(senderForIpad: UIView? = nil, in scene: UIWindowScene?) {
        let activityViewController = UIActivityViewController(activityItems: [ShareManager.shared], applicationActivities: nil)
        //分享App的链接
        activityViewController.excludedActivityTypes = [.saveToCameraRoll, .airDrop, .copyToPasteboard, .print]
        DispatchQueue.main.async {
            if let topVc = topViewController(in: scene) {
                if let ppvc = activityViewController.popoverPresentationController {
                    ppvc.sourceView = senderForIpad
                }
                topVc.present(activityViewController, animated: true)
            }
        }
    }
}

extension ShareManager {
    static func shareFiles(games: [Game], shareFileType: ShareFileType, in scene: UIWindowScene?) {
        guard games.count > 0 else {
            UIView.makeToast(message: {
                switch shareFileType {
                case .rom:
                    R.string.localizable.shareRomFilesFailed()
                case .save:
                    R.string.localizable.shareSaveFilesFailed()
                }
            }())
            return
        }
        
        if games.count == 1 {
            //单个文件分享
            let game = games.first!
            var url: URL
            switch shareFileType {
            case .rom:
                if !game.isRomExtsts {
                    UIView.makeToast(message: R.string.localizable.shareRomFilesFailed())
                    return
                }
                url = game.romUrl
            case .save:
                if !game.isSaveExtsts {
                    UIView.makeToast(message: R.string.localizable.shareSaveFilesFailed())
                    return
                }
                if game.gameType == ._3ds {
                    guard let newUrl = create3DSGameSave(urls: [game.name: game.gameSaveUrl]) else {
                        UIView.makeToast(message: R.string.localizable.shareSaveFilesFailed())
                        return
                    }
                    url = newUrl
                } else if game.gameType == .psp {
                    guard let newUrl = createPSPGameSave([game]) else {
                        UIView.makeToast(message: R.string.localizable.shareSaveFilesFailed())
                        return
                    }
                    url = newUrl
                } else {
                    url = game.gameSaveUrl
                }
            }
            
            if let topVc = topViewController(in: scene) {
                let activityViewController = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                if let ppvc = activityViewController.popoverPresentationController {
                    ppvc.sourceView = topVc.view
                }
                topVc.present(activityViewController, animated: true)
            }
            
        } else {
            //分享多个文件
            var urls: [URL] = []
            
            switch shareFileType {
            case .rom:
                urls.append(contentsOf: games.compactMap { $0.isRomExtsts ? $0.romUrl : nil })
                
            case .save:
                var threeDSGameSaveUrls = [String: URL]()
                var pspGames = [Game]()
                for game in games {
                    if game.isSaveExtsts {
                        if game.gameType == ._3ds {
                            threeDSGameSaveUrls[game.name] = game.gameSaveUrl
                        } else if game.gameType == .psp {
                            pspGames.append(game)
                        } else {
                            urls.append(game.gameSaveUrl)
                        }
                    }
                }
                if threeDSGameSaveUrls.count > 0, let threeDSGameSaveUrl = create3DSGameSave(urls: threeDSGameSaveUrls) {
                    urls.append(threeDSGameSaveUrl)
                }
                if pspGames.count > 0, let pspSaveUrl = createPSPGameSave(pspGames) {
                    urls.append(pspSaveUrl)
                }
            }
            
            if urls.count == 0 {
                UIView.makeToast(message: {
                    switch shareFileType {
                    case .rom:
                        R.string.localizable.shareRomFilesFailed()
                    case .save:
                        R.string.localizable.shareSaveFilesFailed()
                    }
                }())
                return
            }
            
            if let topVc = topViewController(in: scene) {
                let activityViewController = UIActivityViewController(activityItems: urls, applicationActivities: nil)
                if let ppvc = activityViewController.popoverPresentationController {
                    ppvc.sourceView = topVc.view
                }
                topVc.present(activityViewController, animated: true)
            }
        }
    }
    
    static func shareFile(fileUrl: URL, in scene: UIWindowScene?) {
        guard FileManager.default.fileExists(atPath: fileUrl.path) else {
            UIView.makeToast(message: R.string.localizable.shareFileFailedMissing())
            return
        }
        
        shareFiles(fileUrls: [fileUrl], in: scene)
    }
    
    static func shareFiles(fileUrls: [URL], in scene: UIWindowScene?) {
        if let topVc = topViewController(in: scene) {
            let activityViewController = UIActivityViewController(activityItems: fileUrls, applicationActivities: nil)
            if let ppvc = activityViewController.popoverPresentationController {
                ppvc.sourceView = topVc.view
            }
            topVc.present(activityViewController, animated: true)
        }
    }
    
    static func shareImage(image: UIImage, in scene: UIWindowScene?) {
        // 1. 保存图片到临时目录
        guard let data = image.pngData() else { return }
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("shared.png")
        if FileManager.default.fileExists(atPath: tempURL.path) {
            try? FileManager.default.removeItem(at: tempURL)
        }
        do {
            try data.writeWithCompletePath(to: tempURL)
        } catch {
            return
        }
        shareFile(fileUrl: tempURL, in: scene)
    }
    
    /// What goes into a backup. Back Up Saves takes everything; Auto Backup only the newest manual
    /// and the newest auto state of each game (states are big: about 19 MB for a DS game), compressed.
    struct BackupOptions {
        var newestStatesOnly = false
        var compress = false
    }

    /// Settings > Library > Back Up Saves: every game's save file (3DS: its save folder) and its
    /// save states, in one zip: Saves/<system>/<game>/..., States/<system>/<game>/<state>.state
    /// (+ .jpg thumbnail), and manifest.json (QoLBackupManifest: which game each folder is and each
    /// state's name, kind, date and core, for Restore Backup). Built in the temporary folder, then
    /// handed to the share sheet.
    static func backupSavesAndStates(in scene: UIWindowScene?) {
        let root = URL(fileURLWithPath: R.Path.ShareWorkSpace).appendingPathComponent("Backup")
        try? FileManager.default.removeItem(at: root)
        let stamp = Date.now.string(withFormat: "yyyy-MM-dd HH.mm")
        let started = writeBackup(into: root, name: "Manic EMU Backup \(stamp)", options: BackupOptions(),
                                  qos: .userInitiated) { zipUrl in
            UIView.hideLoading()
            if let zipUrl {
                QoLBackupFolder.copy(zipUrl) //the copy outside the app, if a folder is chosen
                shareFiles(fileUrls: [zipUrl], in: scene)
            } else {
                UIView.makeToast(message: "The backup couldn't be made.")
            }
        }
        if started {
            UIView.makeLoading()
        } else {
            UIView.makeToast(message: "No saves or save states to back up yet.")
        }
    }

    /// Writes "<name>.zip" into `directory` (made if needed). Main thread: the library is read here,
    /// the files are linked (or copied) and zipped on a background queue, then `completion` runs on
    /// the main thread with the zip (nil if it couldn't be made). Returns false, without calling
    /// `completion`, when there's nothing to back up.
    @discardableResult
    static func writeBackup(into directory: URL, name: String, options: BackupOptions,
                            qos: DispatchQoS.QoSClass, completion: @escaping (URL?) -> Void) -> Bool {
        struct Entry {
            let folder: String
            let save: URL?
            let states: [(name: String, data: URL, cover: URL?)]
            let manifest: QoLBackupManifest.Game
        }
        func safeName(_ name: String) -> String {
            let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "_")
                .trimmingCharacters(in: .whitespaces)
            return cleaned.isEmpty ? "Untitled" : cleaned
        }
        //Read the library on the main thread (Realm objects stay here)
        var entries = [Entry]()
        var usedFolders = Set<String>()
        for game in Database.realm.objects(Game.self).where({ !$0.isDeleted }) {
            let save: URL? = game.isSaveExtsts ? game.gameSaveUrl : nil
            var picked = Array(game.gameSaveStates.where({ !$0.isDeleted }).sorted(by: \GameSaveState.date, ascending: false))
            if options.newestStatesOnly {
                picked = [picked.first(where: { $0.type == .manualSaveState }),
                          picked.first(where: { $0.type == .autoSaveState })].compactMap { $0 }
            }
            var stateInfos = [QoLBackupManifest.State]()
            let states = picked.compactMap { state -> (name: String, data: URL, cover: URL?)? in
                guard let data = state.stateData?.filePath, FileManager.default.fileExists(atPath: data.path) else { return nil }
                let cover = state.stateCover?.filePath
                stateInfos.append(QoLBackupManifest.State(file: safeName(state.name) + ".state",
                                                          name: state.name,
                                                          type: state.type.rawValue,
                                                          date: state.date.timeIntervalSince1970,
                                                          core: state.getExtraInt(key: ExtraKey.saveStateCore.rawValue)))
                return (safeName(state.name), data, cover.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil })
            }
            guard save != nil || !states.isEmpty else { continue }
            //Two games with the same name and system get their own folders
            var folder = "\(safeName(game.gameType.localizedShortName))/\(safeName(game.name))"
            var index = 2
            while usedFolders.contains(folder) {
                folder = "\(safeName(game.gameType.localizedShortName))/\(safeName(game.name)) (\(index))"
                index += 1
            }
            usedFolders.insert(folder)
            entries.append(Entry(folder: folder, save: save, states: states,
                                 manifest: QoLBackupManifest.Game(folder: folder, gameID: game.id, name: game.name,
                                                                  system: game.gameType.localizedShortName,
                                                                  states: stateInfos)))
        }
        guard !entries.isEmpty else { return false }
        //QoL: the game list itself too (library.realm), so Restore Backup can bring the whole library back
        let libraryCopy = URL(fileURLWithPath: R.Path.Temp).appendingPathComponent("QoLBackupLibrary-\(UUID().uuidString).realm")
        let realm = Database.realm
        let hasLibraryCopy = realm.configuration.fileURL != nil && QoLDatabaseSafety.writeCopyWithoutSignIns(of: realm, to: libraryCopy)
        DispatchQueue.global(qos: qos).async {
            defer { try? FileManager.default.removeItem(at: libraryCopy) }
            let fileManager = FileManager.default
            // Hard links where possible (same volume: no extra space, instant), else copies
            func place(_ source: URL, at target: URL) -> Bool {
                if (try? fileManager.linkItem(at: source, to: target)) != nil { return true }
                return (try? fileManager.copyItem(at: source, to: target)) != nil
            }
            let staging = directory.appendingPathComponent(".staging-\(UUID().uuidString)").appendingPathComponent(name)
            let zipUrl = directory.appendingPathComponent(name + ".zip")
            var copied = 0
            do {
                try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
                for entry in entries {
                    if let save = entry.save {
                        let folder = staging.appendingPathComponent("Saves").appendingPathComponent(entry.folder)
                        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                        if place(save, at: folder.appendingPathComponent(save.lastPathComponent)) {
                            copied += 1
                        }
                    }
                    if !entry.states.isEmpty {
                        let folder = staging.appendingPathComponent("States").appendingPathComponent(entry.folder)
                        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                        for state in entry.states {
                            if place(state.data, at: folder.appendingPathComponent(state.name + ".state")) {
                                copied += 1
                            }
                            if let cover = state.cover {
                                _ = place(cover, at: folder.appendingPathComponent(state.name + ".jpg"))
                            }
                        }
                    }
                }
                if copied > 0 {
                    if hasLibraryCopy {
                        try? fileManager.moveItem(at: libraryCopy, to: staging.appendingPathComponent(QoLRestoreBackup.libraryFileName))
                    }
                    let manifest = QoLBackupManifest(version: 1, games: entries.map { $0.manifest })
                    if let data = try? JSONEncoder().encode(manifest) {
                        try? data.write(to: staging.appendingPathComponent(QoLBackupManifest.fileName))
                    }
                    try? fileManager.removeItem(at: zipUrl)
                    try fileManager.zipItem(at: staging, to: zipUrl,
                                            compressionMethod: options.compress ? .deflate : .none)
                }
            } catch {
                copied = 0
            }
            try? fileManager.removeItem(at: staging.deletingLastPathComponent())
            let made = copied > 0 && fileManager.fileExists(atPath: zipUrl.path)
            if !made {
                try? fileManager.removeItem(at: zipUrl)
            }
            DispatchQueue.main.async {
                completion(made ? zipUrl : nil)
            }
        }
        return true
    }
    
    private static func create3DSGameSave(urls: [String: URL]) -> URL? {
        var result = [URL]()
        for (name, url) in urls {
            let originalPath = url.path
            if let originalPathRange = originalPath.range(of: "sdmc") {
                let newPath = R.Path.ShareWorkSpace.appendingPathComponent(name).appendingPathComponent(String(originalPath[originalPathRange.lowerBound...]))
                do {
                    if FileManager.default.fileExists(atPath: newPath) {
                        try FileManager.default.removeItem(atPath: newPath)
                    }
                    try FileManager.default.createDirectory(atPath: newPath.deletingLastPathComponent, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(atPath: originalPath, toPath: newPath)
                    if let newPathRange = newPath.range(of: "sdmc") {
                        let zipUrl = URL(fileURLWithPath: R.Path.ShareWorkSpace.appendingPathComponent(name + ".3ds.sav"))
                        if FileManager.default.fileExists(atPath: zipUrl.path) {
                            try FileManager.default.removeItem(at: zipUrl)
                        }
                        try FileManager.default.zipItem(at: URL(fileURLWithPath: String(newPath[...newPathRange.upperBound])), to: zipUrl)
                        result.append(zipUrl)
                    }
                } catch {
                    continue
                }
                try? FileManager.default.removeItem(atPath: newPath)
            }
        }
        if result.count == 1 {
            return result.first
        } else if result.count > 1 {
            let mergeResultName = "3DS Saves"
            let mergeResultPath = R.Path.ShareWorkSpace.appendingPathComponent(mergeResultName)
            //QoL: a folder left from an earlier share kept its old saves in the new zip
            try? FileManager.safeRemoveItem(at: URL(fileURLWithPath: mergeResultPath))
            try? FileManager.default.createDirectory(atPath: mergeResultPath, withIntermediateDirectories: true)
            for url in result {
                do {
                    try FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: mergeResultPath.appendingPathComponent(url.lastPathComponent)))
                } catch {
                    continue
                }
            }
            let mergeZipUrl = URL(fileURLWithPath: R.Path.ShareWorkSpace.appendingPathComponent(mergeResultName + ".zip"))
            if FileManager.default.fileExists(atPath: mergeZipUrl.path) {
                try? FileManager.default.removeItem(at: mergeZipUrl)
            }
            try? FileManager.default.zipItem(at: URL(fileURLWithPath: mergeResultPath), to: mergeZipUrl)
            if FileManager.default.fileExists(atPath: mergeZipUrl.path) {
                return mergeZipUrl
            }
        }
        return nil
    }
    
    private static func createPSPGameSave(_ games: [Game]) -> URL? {
        let pspSavePath = R.Path.PSPSave
        guard games.count > 0 else { return nil }
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: pspSavePath) else { return nil }
        let zipName = games.count > 1 ? "PSP Saves" : "\(games.first!.name)"
        let zipPath = R.Path.ShareWorkSpace.appendingPathComponent(zipName)
        if FileManager.default.fileExists(atPath: zipPath) {
            try? FileManager.default.removeItem(atPath: zipPath)
        }
        try? FileManager.default.createDirectory(atPath: zipPath, withIntermediateDirectories: true)
        for game in games {
            if game.gameType != .psp {
                continue
            }
            guard let code = game.gameCodeForPSP else { continue }
            contents.filter({ $0.hasPrefix(code) }).forEach { savePath in
                try? FileManager.default.copyItem(atPath: pspSavePath.appendingPathComponent(savePath), toPath: zipPath.appendingPathComponent(savePath.lastPathComponent))
            }
        }
        let zipUrl = URL(fileURLWithPath: zipPath + ".psp.sav")
        try? FileManager.safeRemoveItem(at: zipUrl)
        try? FileManager.default.zipItem(at: URL(fileURLWithPath: zipPath), to: zipUrl)
        try? FileManager.safeRemoveItem(at: URL(fileURLWithPath: zipPath))
        if FileManager.default.fileExists(atPath: zipUrl.path) {
            return zipUrl
        }
        return nil
    }
}
