//
//  OnlineCoverManager.swift
//  ManicEmu
//
//  Created by Daiuno on 2025/5/8.
//  Copyright © 2025 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later


import Foundation
import UIKit
import Fuse
import SwiftSoup
import CryptoKit
import IceCream

class OnlineCoverManager {
    struct CoverMatch {
        var gameType: GameType
        var gameID: String
        var gameName: String
        var fileExtension: String
        var isNaomi: Bool = false
        var isAtomiswave: Bool = false
        
        init(game: Game) {
            self.gameType = game.effectiveGameType
            self.gameID = game.id
            self.gameName = game.translatedName ?? game.displayName
            self.fileExtension = game.fileExtension
            self.isNaomi = game.isNaomiGame
            self.isAtomiswave = game.isAtomiswaveGame
        }
        
        init(gameType: GameType, gameID: String, gameName: String, fileExtension: String) {
            self.gameType = gameType
            self.gameID = gameID
            self.gameName = gameName
            self.fileExtension = fileExtension
        }
    }
    
    class MatchOperation: Operation, @unchecked Sendable {
        private let coverMatch: CoverMatch
        
        init(coverMatch: CoverMatch) {
            self.coverMatch = coverMatch
        }
        
        override func main() {
            guard !isCancelled else { return }
            let semaphore = DispatchSemaphore(value: 0)
            // QoL build: set when no box art matched the name, so the ROM itself is checked below,
            // on this operation's thread (the callback may run on URLSession's queue, which must not wait).
            var checkRom = false

            MatchOperation.searchCovers(coverMatch: coverMatch, fetchOne: true) { [weak self] urls, needMatchNextTime in
                guard let self = self else {
                    semaphore.signal()
                    return
                }
                guard !needMatchNextTime else {
                    semaphore.signal()
                    return
                }
                let realm = Database.realm
                if let game = realm.object(ofType: Game.self, forPrimaryKey: self.coverMatch.gameID) {
                    try? realm.write {
                        game.hasCoverMatch = true
                        if let onlineCoverUrl = urls.first {
                            game.onlineCoverUrl = onlineCoverUrl.absoluteString
                        }
                    }
                }
                checkRom = urls.isEmpty && QoLBoxArts.repo(for: self.coverMatch.gameType) != nil
                semaphore.signal()
            }
            semaphore.wait() // 保证同步等待当前请求完成
            if checkRom, !isCancelled {
                QoLHackCover.coverFromRom(gameID: coverMatch.gameID, gameType: coverMatch.gameType)
            }
        }
        
        static func searchCovers(coverMatch: CoverMatch, fetchOne: Bool = false, persistentedTranslation: Bool = true, isCallBackMain: Bool = false, completion: (([URL], Bool)->Void)? = nil) {
            // QoL build: the systems this build ships match against bundled name lists (see QoLBoxArts).
            if let repo = QoLBoxArts.repo(for: coverMatch.gameType) {
                func deliver(_ urls: [URL], _ retry: Bool) {
                    if isCallBackMain {
                        DispatchQueue.main.async { completion?(urls, retry) }
                    } else {
                        completion?(urls, retry)
                    }
                }
                let matchList = QoLBoxArts.fileNames(repo: repo)
                guard !matchList.isEmpty else {
                    // The list couldn't be read: try again next time instead of marking the game as matched.
                    deliver([], true)
                    return
                }
                translateGameName(coverMatch.gameName, gameID: persistentedTranslation ? coverMatch.gameID : nil) { gameName in
                    let ranked = CoverNameMatch.candidates(query: gameName, fileNames: matchList)
                    var urls = ranked.compactMap { QoLBoxArts.imageURL(repo: repo, fileName: $0.fileName) }
                    if fetchOne {
                        urls = Array(urls.prefix(1))
                    }
                    deliver(urls, false)
                }
                return
            }
            //请求封面列表
            let host = URL(string: "https://thumbnails.libretro.com")!
            var boxArtUrl: URL? = nil
            switch coverMatch.gameType {
            case ._3ds:
                boxArtUrl = host.appendingPathComponent("Nintendo - Nintendo 3DS/Named_Boxarts")
            case .ds:
                boxArtUrl = host.appendingPathComponent("Nintendo - Nintendo DS/Named_Boxarts")
            case .gba:
                boxArtUrl = host.appendingPathComponent("Nintendo - Game Boy Advance/Named_Boxarts")
            case .gbc:
                boxArtUrl = host.appendingPathComponent("Nintendo - Game Boy Color/Named_Boxarts")
            case .gb, .chm:
                boxArtUrl = host.appendingPathComponent("Nintendo - Game Boy/Named_Boxarts")
            case .nes:
                boxArtUrl = host.appendingPathComponent("Nintendo - Nintendo Entertainment System/Named_Boxarts")
            case .fds:
                boxArtUrl = host.appendingPathComponent("Nintendo - Family Computer Disk System/Named_Boxarts")
            case .snes:
                boxArtUrl = host.appendingPathComponent("Nintendo - Super Nintendo Entertainment System/Named_Boxarts")
            case .psp:
                boxArtUrl = host.appendingPathComponent("Sony - PlayStation Portable/Named_Boxarts")
            case .md:
                boxArtUrl = host.appendingPathComponent("Sega - Mega Drive - Genesis/Named_Boxarts")
            case .mcd:
                boxArtUrl = host.appendingPathComponent("Sega - Mega-CD - Sega CD/Named_Boxarts")
            case ._32x:
                boxArtUrl = host.appendingPathComponent("Sega - 32X/Named_Boxarts")
            case .gg:
                boxArtUrl = host.appendingPathComponent("Sega - Game Gear/Named_Boxarts")
            case .ms:
                boxArtUrl = host.appendingPathComponent("Sega - Master System - Mark III/Named_Boxarts")
            case .sg1000:
                boxArtUrl = host.appendingPathComponent("Sega - SG-1000/Named_Boxarts")
            case .ss:
                boxArtUrl = host.appendingPathComponent("Sega - Saturn/Named_Boxarts")
            case .n64:
                boxArtUrl = host.appendingPathComponent("Nintendo - Nintendo 64/Named_Boxarts")
            case .vb:
                boxArtUrl = host.appendingPathComponent("Nintendo - Virtual Boy/Named_Boxarts")
            case .pm:
                boxArtUrl = host.appendingPathComponent("Nintendo - Pokemon Mini/Named_Boxarts")
            case .ps1:
                boxArtUrl = host.appendingPathComponent("Sony - PlayStation/Named_Boxarts")
            case .dc:
                boxArtUrl = host.appendingPathComponent("Sega - Dreamcast/Named_Boxarts")
            case .arcade:
                if coverMatch.isNaomi {
                    boxArtUrl = host.appendingPathComponent("Sega - Naomi/Named_Boxarts")
                } else if coverMatch.isAtomiswave {
                    boxArtUrl = host.appendingPathComponent("Atomiswave/Named_Boxarts")
                } else {
                    boxArtUrl = host.appendingPathComponent("MAME/Named_Boxarts")
                }
            case .a2600:
                boxArtUrl = host.appendingPathComponent("Atari - 2600/Named_Boxarts")
            case .a5200:
                boxArtUrl = host.appendingPathComponent("Atari - 5200/Named_Boxarts")
            case .a7800:
                boxArtUrl = host.appendingPathComponent("Atari - 7800/Named_Boxarts")
            case .jaguar:
                boxArtUrl = host.appendingPathComponent("Atari - Jaguar/Named_Boxarts")
            case .lynx:
                boxArtUrl = host.appendingPathComponent("Atari - Lynx/Named_Boxarts")
            case .xbox360:
                boxArtUrl = host.appendingPathComponent("Microsoft - Xbox 360/Named_Boxarts")
            case .flash:
                if storeCoverFromSWF(gameID: coverMatch.gameID) {
                    completion?([], false)
                    return
                }
                searchCoversFromMoby(coverMatch: coverMatch,
                                     persistentedTranslation: persistentedTranslation,
                                     isCallBackMain: isCallBackMain,
                                     completion: completion)
                return
            case .ns, .j2me, .symbian:
                searchCoversFromMoby(coverMatch: coverMatch,
                                     persistentedTranslation: persistentedTranslation,
                                     isCallBackMain: isCallBackMain,
                                     completion: completion)
                return
            case .doom:
                boxArtUrl = host.appendingPathComponent("DOOM/Named_Boxarts")
            case .dos, .win95, .win98:
                boxArtUrl = host.appendingPathComponent("DOS/Named_Boxarts")
            case .xbox:
                boxArtUrl = host.appendingPathComponent("Microsoft - Xbox/Named_Boxarts")
            case .ps2:
                boxArtUrl = host.appendingPathComponent("Sony - PlayStation 2/Named_Boxarts")
            case .ngc:
                boxArtUrl = host.appendingPathComponent("Nintendo - GameCube/Named_Boxarts")
            case .wii:
                boxArtUrl = host.appendingPathComponent("Nintendo - Wii/Named_Boxarts")
            case .pce, .turbografx_16:
                boxArtUrl = host.appendingPathComponent("NEC - PC Engine - TurboGrafx 16/Named_Boxarts")
            case .turbografx_cd:
                boxArtUrl = host.appendingPathComponent("NEC - PC Engine CD - TurboGrafx-CD/Named_Boxarts")
            case .supergrafx:
                boxArtUrl = host.appendingPathComponent("NEC - PC Engine SuperGrafx/Named_Boxarts")
            case .ngp:
                boxArtUrl = host.appendingPathComponent("SNK - Neo Geo Pocket/Named_Boxarts")
            case .ngpc:
                boxArtUrl = host.appendingPathComponent("SNK - Neo Geo Pocket Color/Named_Boxarts")
            case .wsc:
                boxArtUrl = host.appendingPathComponent("Bandai - WonderSwan Color/Named_Boxarts")
            case .ws:
                boxArtUrl = host.appendingPathComponent("Bandai - WonderSwan/Named_Boxarts")
            case .c64:
                boxArtUrl = host.appendingPathComponent("Commodore - 64/Named_Boxarts")
            case .amiga:
                boxArtUrl = host.appendingPathComponent("Commodore - Amiga/Named_Boxarts")
            case .wiiu:
                boxArtUrl = host.appendingPathComponent("Nintendo - Wii U/Named_Boxarts")
            default:
                boxArtUrl = nil
            }
            guard let boxArtUrl else {
                completion?([], false)
                return
            }
            
            getMatchList(url: boxArtUrl) { matchList in
                translateGameName(coverMatch.gameName, gameID: persistentedTranslation ? coverMatch.gameID : nil) { gameName in
                    var onlineCoverUrls = [URL]()
                    let fuse = Fuse()
                    let pattern = fuse.createPattern(from: gameName)
                    if fetchOne {
                        //只获取一个
                        if let result = matchList.min(by: {
                            if let result0 = fuse.search(pattern, in: $0) {
                                if let result1 = fuse.search(pattern, in: $1) {
                                    return result0.score < result1.score
                                } else {
                                    return true
                                }
                            } else if let _ = fuse.search(pattern, in: $1) {
                                return false
                            } else {
                                return true
                            }
                        }) {
                            if let score = fuse.search(pattern, in: result)?.score, score < 0.35 {
                                //匹配结果OK
                                onlineCoverUrls.append(boxArtUrl.appendingPathComponent(result))
                            }
                        }
                    } else {
                        //获取多个
                        let result = matchList.filter({
                            if let result = fuse.search(pattern, in: $0), result.score < 0.35 {
                                Log.debug("搜索参数:\(gameName) 结果:\($0) 分数:\(result.score)")
                                return true
                            } else {
                                return false
                            }
                        }).sorted(by: {
                            if let result0 = fuse.search(pattern, in: $0) {
                                if let result1 = fuse.search(pattern, in: $1) {
                                    return result0.score < result1.score
                                } else {
                                    return true
                                }
                            } else if let _ = fuse.search(pattern, in: $1) {
                                return false
                            } else {
                                return true
                            }
                        }).compactMap({  boxArtUrl.appendingPathComponent($0) })
                        onlineCoverUrls.append(contentsOf: result)
                    }
                    if isCallBackMain {
                        DispatchQueue.main.async {
                            completion?(onlineCoverUrls, matchList.count == 0)
                        }
                    } else {
                        completion?(onlineCoverUrls, matchList.count == 0)
                    }
                }
            }
        }

        /// Use an embedded SWF bitmap when Libretro/Moby have no Flash box art.
        static func storeCoverFromSWF(gameID: String) -> Bool {
            let realm = Database.realm
            guard let game = realm.object(ofType: Game.self, forPrimaryKey: gameID),
                  !game.isDeleted else { return false }
            if game.gameCover != nil { return true }
            guard FileManager.default.fileExists(atPath: game.romUrl.path),
                  let coverData = FLASHCover.extractJPEGData(from: game.romUrl) else { return false }
            do {
                try realm.write {
                    game.gameCover = CreamAsset.create(objectID: game.id, propName: "gameCover", data: coverData)
                }
                return true
            } catch {
                Log.debug("[FLASHCover] Failed to store SWF cover: \(error)")
                return false
            }
        }
        
        static func searchCoversFromMoby(coverMatch: CoverMatch, persistentedTranslation: Bool = true, isCallBackMain: Bool = false, completion: (([URL], Bool)->Void)? = nil) {
            translateGameName(coverMatch.gameName,
                              gameID: persistentedTranslation ? coverMatch.gameID : nil) { translatedName in
                MobyGamesKit.getGameInfoUrl(gameType: coverMatch.gameType, name: translatedName) { url in
                    func callback(urls: [URL], needMatchNextTime: Bool) {
                        if isCallBackMain {
                            DispatchQueue.main.async {
                                completion?(urls, needMatchNextTime)
                            }
                        } else {
                            completion?(urls, needMatchNextTime)
                        }
                    }
                    
                    if url == R.URLs.MobyGames {
                        callback(urls: [], needMatchNextTime: false)
                    } else {
                        //获取到结果
                        URLSession.shared.dataTask(with: url) { data, response, error in
                            if let data = data,
                                let html = String(data: data, encoding: .utf8),
                                let document = try? SwiftSoup.parse(html) {
                                let links = try? document.select("img.img-box").filter({ element in
                                    if element.hasAttr("src"), let alt = try? element.attr("alt"), alt == "box cover" {
                                        return true
                                    }
                                    return false
                                }).compactMap({
                                    if let src = try? $0.attr("src") {
                                        return URL(string: src.removingPercentEncoding)
                                    }
                                    return nil
                                })
                                if let links {
                                    callback(urls: links, needMatchNextTime: false)
                                } else {
                                    callback(urls: [], needMatchNextTime: false)
                                }
                                
                            } else {
                                callback(urls: [], needMatchNextTime: true)
                            }
                        }.resume()
                        
                    }
                }
            }
        }
        
        private static func getMatchList(url: URL, completion: @escaping ([String])->Void) {
            let matchListPath = R.Path.BoxArtsCache.appendingPathComponent("\(Insecure.MD5.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined())")
            try? FileManager.default.createDirectory(atPath: R.Path.BoxArtsCache, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: matchListPath) {
                //已经有搜索列表缓存
                if let content = try? String(contentsOf: URL(fileURLWithPath: matchListPath), encoding: .utf8) {
                    let result = content.components(separatedBy: .newlines).filter { !$0.isEmpty }
                    DispatchQueue.global().async {
                        if let attributes = try? FileManager.default.attributesOfItem(atPath: matchListPath), let creationDate = attributes[.creationDate] as? Date {
                            if creationDate.daysSince(Date.now.tomorrow) < -7 {
                               //需要更新缓存
                                self.updateCache(url: url, cachePath: matchListPath)
                            }
                            
                        } else {
                            //无法获取创建时间 去更新缓存
                            self.updateCache(url: url, cachePath: matchListPath)
                        }
                    }
                    completion(result)
                }
            } else {
                self.updateCache(url: url, cachePath: matchListPath, completion: completion)
            }
        }
        
        private static func updateCache(url: URL, cachePath: String, completion: (([String])->Void)? = nil) {
            //没有搜索列表的缓存 尝试查找请求网络
            URLSession.shared.dataTask(with: url) { data, response, error in
                if let data = data, let html = String(data: data, encoding: .utf8), let document = try? SwiftSoup.parse(html) {
                    let links = try? document.select("a").filter({ $0.hasAttr("href") }).compactMap({
                        if let href = try? $0.attr("href"), href.hasSuffix(".png") {
                            return href.removingPercentEncoding
                        }
                        return nil
                    })
                        
                    if let links {
                        //进行缓存
                        DispatchQueue.global().async {
                            try? links.joined(separator: "\n").writeWithCompletePath(to: URL(fileURLWithPath: cachePath))
                        }
                        completion?(links)
                    } else {
                        completion?([])
                    }
                } else {
                    completion?([])
                }
            }.resume()
        }
        
        static func translateGameName(_ name: String, gameID: String? = nil, completion:((String)->Void)? = nil) {
            if name.isEnglishLanguage() {
                Log.debug("英文语言无需翻译!")
                completion?(name)
            } else {
                if let gameID {
                    let realm = Database.realm
                    if let game = realm.object(ofType: Game.self, forPrimaryKey: gameID), let translatedName = game.translatedName {
                        Log.debug("已经处理过翻译!直接返回")
                        completion?(translatedName)
                        return
                    }
                }
                
                
                var request = URLRequest(url: R.URLs.CoverTranslate)
                request.timeoutInterval = 10
                request.httpMethod = "POST"
                request.addValue(R.Cipher.CoverTranslate, forHTTPHeaderField: "X-Cover-Token")
                request.addValue("application/json", forHTTPHeaderField: "Content-Type")
                request.addValue("application/json", forHTTPHeaderField: "Accept")
                request.httpBody = ["name": name].jsonData()
                let task = URLSession.shared.dataTask(with: request) { data, response, error in
                    if let _ = error {
                        completion?(name)
                        return
                    }
                    if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode != 200 {
                        completion?(name)
                        return
                    }
                    if let response = try? data?.jsonObject() as? [String: Any],
                       let translatedName = response["name"] as? String,
                       !translatedName.isEmpty {
                        Log.debug("获取翻译结果:\(translatedName)")
                        completion?(translatedName)
                        if let gameID {
                            let realm = Database.realm
                            if let game = realm.object(ofType: Game.self, forPrimaryKey: gameID) {
                                var extras = (try? game.extras?.jsonObject() as? [String: Any]) ?? [String: Any]()
                                extras["translatedName"] = translatedName
                                if let extrasData = extras.jsonData() {
                                    try? realm.write {
                                        game.extras = extrasData
                                    }
                                }
                            }
                        }
                    } else {
                        Log.debug("解析封面翻译失败")
                        completion?(name)
                    }
                }
                task.resume()
            }
        }
    }
    
    static func translateGameName(_ name: String, gameID: String? = nil, completion: ((String) -> Void)? = nil) {
        MatchOperation.translateGameName(name, gameID: gameID, completion: completion)
    }
    
    static let shared = OnlineCoverManager()
    private let queue: OperationQueue
    
    init() {
        queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
    }
    
    func addCoverMatch(_ coverMatch: CoverMatch) {
        guard coverMatch.gameType != .unknown && coverMatch.gameType != .notSupport else { return }
        let operation = MatchOperation(coverMatch: coverMatch)
        queue.addOperation(operation)
    }
    
    
}

// MARK: - QoL build: cover names and images for the systems this build ships

/// thumbnails.libretro.com's folders are empty since Dec 2026 (every system's Named_Boxarts list is a 404),
/// so no cover could be matched. The names now come from lists bundled in System.core/BoxArts (the
/// libretro-thumbnails repos' Named_Boxarts file names, taken from upstream Manic's boxarts.db) and the
/// images from GitHub's file server, where libretro-thumbnails lives. jsDelivr (upstream's choice) refuses
/// files of repos over 50 MB that it hasn't cached, and the DS repo is one of them.
enum QoLBoxArts {
    static let imageRoot = "https://raw.githubusercontent.com/libretro-thumbnails"

    static func repo(for gameType: GameType) -> String? {
        switch gameType {
        case ._3ds: return "Nintendo_-_Nintendo_3DS"
        case .ds: return "Nintendo_-_Nintendo_DS"
        case .gba: return "Nintendo_-_Game_Boy_Advance"
        case .gbc: return "Nintendo_-_Game_Boy_Color"
        case .gb, .chm: return "Nintendo_-_Game_Boy"
        default: return nil
        }
    }

    private static var cache = [String: [String]]()
    private static let lock = NSLock()

    /// One file name per line (`Pokemon X (USA).png`). An unreadable list isn't cached, so it's read again next time.
    static func fileNames(repo: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        if let names = cache[repo] {
            return names
        }
        let path = R.Path.Resource.appendingPathComponent("BoxArts/\(repo).txt")
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return []
        }
        let names = text.components(separatedBy: "\n").filter { !$0.isEmpty }
        if !names.isEmpty {
            cache[repo] = names
        }
        return names
    }

    /// The commit of each repo whose Named_Boxarts folder is exactly the bundled list. The newest version
    /// ("master") keeps renaming files: by Dec 27 2026 almost 500 of our names were a 404 there, FireRed's
    /// included. Change a list and its commit together (CoreSource/tests/covers/run.sh checks samples).
    private static let revisions = [
        "Nintendo_-_Game_Boy": "f033af49af2d9761d6821aff479bb0ba5feea5e3",
        "Nintendo_-_Game_Boy_Advance": "23b8665408e767fd3220bfb83fd5ad8dfe1a9aa1",
        "Nintendo_-_Game_Boy_Color": "2bd66c50dc849f73d8f1e2e6fb90030b417c5c13",
        "Nintendo_-_Nintendo_3DS": "a1e242aca9d194ba7c168e38e14c637ff206189f",
        "Nintendo_-_Nintendo_DS": "a119dcab8fa04c9974b9c229eda824318d923322",
    ]

    /// 94 names are only links to another file, and GitHub serves a link as text, not as the picture:
    /// `<repo><TAB><name><TAB><the real file>`, keyed "<repo>/<name>". Nil when it can't be read.
    private static var linkCache: [String: String]?
    private static func links() -> [String: String]? {
        lock.lock()
        defer { lock.unlock() }
        if let linkCache { return linkCache }
        guard let text = try? String(contentsOfFile: R.Path.Resource.appendingPathComponent("BoxArts/links.txt"), encoding: .utf8) else { return nil }
        var result = [String: String]()
        for line in text.components(separatedBy: "\n") {
            let parts = line.components(separatedBy: "\t")
            if parts.count == 3 { result["\(parts[0])/\(parts[1])"] = parts[2] }
        }
        linkCache = result
        return result
    }

    static func imageURL(repo: String, fileName: String) -> URL? {
        let file = links()?["\(repo)/\(fileName)"] ?? fileName
        return URL(string: "\(imageRoot)/\(repo)/\(revisions[repo] ?? "master")/Named_Boxarts")?.appendingPathComponent(file)
    }

    /// `https://thumbnails.libretro.com/<Folder>/Named_Boxarts/<file>` -> the same file on GitHub
    /// (the repo is the folder name with `_` for spaces); a GitHub link to "master" -> the pinned commit.
    /// Nil for any other link, or while the bundled files aren't unpacked (tried again at the next launch).
    static func migratedURL(_ string: String) -> String? {
        guard let url = URL(string: string), links() != nil else { return nil }
        var parts = url.pathComponents.filter { $0 != "/" }
        if url.host?.lowercased() == "raw.githubusercontent.com" {
            guard parts.count >= 5, parts[0] == "libretro-thumbnails", parts[2] == "master", revisions[parts[1]] != nil else { return nil }
            parts = [parts[1]] + parts[3...]
        } else if url.host?.lowercased() != "thumbnails.libretro.com" {
            return nil
        }
        guard parts.count >= 3, parts[1] == "Named_Boxarts" else { return nil }
        let repo = parts[0].replacingOccurrences(of: " ", with: "_")
        return imageURL(repo: repo, fileName: parts[2...].joined(separator: "/"))?.absoluteString
    }

    /// Covers matched before the move point at thumbnails.libretro.com, which serves nothing now, and those
    /// matched up to build-299 at GitHub's "master", where files get renamed.
    /// Run at launch (`Database.setup`); does nothing once no game has such a link.
    static func migrateStoredCoverURLs() {
        let realm = Database.realm
        let games = Array(realm.objects(Game.self).filter("onlineCoverUrl CONTAINS[c] %@ OR onlineCoverUrl CONTAINS[c] %@", "thumbnails.libretro.com", "/master/Named_Boxarts/"))
            .compactMap { game -> (game: Game, url: String)? in
                guard let old = game.onlineCoverUrl, let new = migratedURL(old) else { return nil }
                return (game, new)
            }
        guard !games.isEmpty else { return }
        try? realm.write {
            for item in games {
                item.game.onlineCoverUrl = item.url
            }
        }
        Log.debug("[OnlineCover] moved \(games.count) cover links to the pinned GitHub files")
    }
}

/// Scores a game's name against cover file names, 0...100; above 70 counts. From upstream Manic
/// (OnlineCoverManager.swift, Dec 2026), with four QoL changes:
/// accents are ignored ("Pokémon" = "Pokemon"); titles that differ only in spacing match
/// ("Fire Red" = "FireRed", leaving out "the" and "version"); a one-word box title no longer matches a
/// longer name ("Pokemon (USA)" isn't "Pokemon Unbound"), with scene numbers ("0001 - ") left out of
/// the name first; and among equal scores, demos/prototypes go last and USA, then World, then Europe first.
/// Mirrored in Python by `CoreSource/tests/covers/match.py` (tests: `CoreSource/tests/covers/run.sh`).
enum CoverNameMatch {
    static let minimumScore = 70.0
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp"]
    private static let fillerWords: Set<String> = ["the", "version"]
    private static let unwantedQualifiers: Set<String> = ["demo", "kiosk", "beta", "proto", "sample", "debug"]
    private static let preferredRegions = ["usa", "world", "europe"]

    struct Candidate {
        var fileName: String
        var score: Double
        var qualifierOverlap: Int = 0
        var unwanted: Int = 0
        var regionRank: Int = 3
    }

    private struct NameParts {
        var title: Set<String> = []
        var qualifiers: Set<String> = []
        /// Title words in order without filler words, joined: "pokemonfirered".
        var compact: String = ""
    }

    static func candidates(query: String, fileNames: [String]) -> [Candidate] {
        let first = ranked(query: query, fileNames: fileNames)
        if !first.isEmpty { return first }
        let separated = splittingCamelCase(query)
        guard separated != query else { return [] }
        return ranked(query: separated, fileNames: fileNames)
    }

    private static func ranked(query: String, fileNames: [String]) -> [Candidate] {
        var queryParts = parts(in: query)
        let kept = queryParts.title.filter { !($0.count >= 3 && $0.allSatisfy { $0.isASCII && $0.isNumber }) }
        if !kept.isEmpty {
            queryParts.title = kept
        }
        guard !queryParts.title.isEmpty || !queryParts.qualifiers.isEmpty else { return [] }
        var matches = [Candidate]()
        for fileName in fileNames {
            let fileParts = parts(in: fileName)
            let score = matchScore(query: queryParts, file: fileParts)
            guard score > minimumScore else { continue }
            matches.append(Candidate(fileName: fileName,
                                     score: score,
                                     qualifierOverlap: queryParts.qualifiers.intersection(fileParts.qualifiers).count,
                                     unwanted: fileParts.qualifiers.isDisjoint(with: unwantedQualifiers) ? 0 : 1,
                                     regionRank: preferredRegions.firstIndex(where: { fileParts.qualifiers.contains($0) }) ?? preferredRegions.count))
        }
        matches.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.qualifierOverlap != rhs.qualifierOverlap { return lhs.qualifierOverlap > rhs.qualifierOverlap }
            if lhs.unwanted != rhs.unwanted { return lhs.unwanted < rhs.unwanted }
            if lhs.regionRank != rhs.regionRank { return lhs.regionRank < rhs.regionRank }
            if lhs.fileName.count != rhs.fileName.count { return lhs.fileName.count < rhs.fileName.count }
            return lhs.fileName < rhs.fileName
        }
        return matches
    }

    private static func splittingCamelCase(_ name: String) -> String {
        var result = ""
        let characters = Array(name)
        for index in characters.indices {
            let current = characters[index]
            if index > characters.startIndex {
                let previous = characters[index - 1]
                let next = index + 1
                let nextIsLowercase = next < characters.endIndex && characters[next].isLowercase
                let boundary = (previous.isLowercase && current.isUppercase)
                    || (previous.isLetter && current.isNumber)
                    || (previous.isNumber && current.isLetter)
                    || (previous.isUppercase && current.isUppercase && nextIsLowercase)
                if boundary {
                    result.append(" ")
                }
            }
            result.append(current)
        }
        return result
    }

    /// Title words sit outside parentheses and brackets; words inside are qualifiers (region, revision...).
    private static func parts(in name: String) -> NameParts {
        var result = NameParts()
        var order = [String]()
        var current = ""
        var depth = 0
        func flush() {
            guard !current.isEmpty else { return }
            if depth == 0 {
                result.title.insert(current)
                order.append(current)
            } else {
                result.qualifiers.insert(current)
            }
            current = ""
        }
        let text = strippingImageExtension(name).lowercased().folding(options: .diacriticInsensitive, locale: nil)
        for character in text {
            if character == "(" || character == "[" {
                flush()
                depth += 1
            } else if character == ")" || character == "]" {
                flush()
                depth = max(0, depth - 1)
            } else if character.isLetter || character.isNumber {
                current.append(character)
            } else {
                flush()
            }
        }
        flush()
        result.compact = order.filter { !fillerWords.contains($0) }.joined()
        return result
    }

    private static func strippingImageExtension(_ name: String) -> String {
        let file = name as NSString
        guard imageExtensions.contains(file.pathExtension.lowercased()) else { return name }
        return file.deletingPathExtension
    }

    private static func matchScore(query: NameParts, file: NameParts) -> Double {
        if !query.compact.isEmpty, query.compact == file.compact {
            return 100
        }
        let queryWords = query.title.union(query.qualifiers)
        let fileWords = file.title.union(file.qualifiers)
        guard !queryWords.isDisjoint(with: fileWords) else { return 0 }
        if query.title == file.title, !query.title.isEmpty {
            return 100
        }
        // Every query word is in the box title: one extra word such as "Bros" stays above 70.
        if !query.title.isEmpty, query.title.isSubset(of: file.title) {
            let ratio = Double(query.title.count) / Double(file.title.count)
            return 100 * pow(ratio, 0.35)
        }
        // The box title is inside a longer query (scene tags and such); a one-word box title isn't enough.
        if !file.title.isEmpty, file.title.isSubset(of: query.title) {
            guard file.title.count > 1 else { return 0 }
            let ratio = Double(file.title.count) / Double(query.title.count)
            return 100 * pow(ratio, 0.25)
        }
        guard !file.title.isEmpty else { return 0 }
        let covered = Double(file.title.intersection(query.title).count) / Double(file.title.count)
        return 100 * covered * covered
    }
}

// MARK: - QoL build: covers found from the ROM itself (retail dumps under other names, ROM hacks)

/// When a game's name matches no box, the ROM is checked (`MatchOperation.main`, once per match):
/// 1. its CRC32 is a known retail dump (No-Intro, `System.core/BoxArts/<repo>.ids.txt`): that game's
///    plain box, as a normal online cover (not for 3DS: its files are gigabytes);
/// 2. else the game code in its header is a known game's (GBA 0xAC, DS 0x0C, 3DS the NCCH product code;
///    a ROM hack keeps its base game's): a ROM hack. Its cover is the base game's box with a gold frame
///    and a black banner with the game's name (owner's pick, Dec 18: "Frame with name banner", stacked),
///    saved as the game's own cover image; renaming the game redraws it (`redrawAfterRename`);
/// 3. else, GB/GBC (no game codes in their headers): the header's title as a name, also drawn as a hack.
enum QoLHackCover {
    static let baseURLKey = "qolHackCoverBase"

    private struct IDEntry {
        let code: String
        let crc: String
        let name: String
    }

    private static var idCache = [String: [IDEntry]]()
    private static let idLock = NSLock()

    private static func idEntries(repo: String) -> [IDEntry] {
        idLock.lock()
        defer { idLock.unlock() }
        if let entries = idCache[repo] { return entries }
        let path = R.Path.Resource.appendingPathComponent("BoxArts/\(repo).ids.txt")
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let entries: [IDEntry] = text.components(separatedBy: "\n").compactMap { line in
            let parts = line.components(separatedBy: "\t")
            guard parts.count == 3, !parts[2].isEmpty else { return nil }
            return IDEntry(code: parts[0], crc: parts[1], name: parts[2])
        }
        if !entries.isEmpty { idCache[repo] = entries }
        return entries
    }

    // MARK: Reading the ROM

    private static func readBytes(_ handle: FileHandle, at offset: UInt64, count: Int) -> [UInt8]? {
        do {
            try handle.seek(toOffset: offset)
            guard let data = try handle.read(upToCount: count), data.count == count else { return nil }
            return [UInt8](data)
        } catch {
            return nil
        }
    }

    private static func ascii(_ bytes: [UInt8]) -> String? {
        guard bytes.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) }) else { return nil }
        return String(bytes: bytes, encoding: .ascii)
    }

    /// The 4-character game code (e.g. BPRE = FireRed USA, CPUE = Platinum USA, EKJE = Pokémon X USA).
    private static func headerCode(url: URL, gameType: GameType) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        switch gameType {
        case .gba:
            return readBytes(handle, at: 0xAC, count: 4).flatMap(ascii)
        case .ds:
            return readBytes(handle, at: 0x0C, count: 4).flatMap(ascii)
        case ._3ds:
            // NCSD (.3ds/.cci): partition 0's offset in 0x200-byte units at 0x120; its NCCH header has
            // "NCCH" at +0x100 and the product code ("CTR-P-EKJE") at +0x150. Both are never encrypted.
            guard let magic = readBytes(handle, at: 0x100, count: 4), magic == Array("NCSD".utf8),
                  let table = readBytes(handle, at: 0x120, count: 4) else { return nil }
            let units = UInt64(table[0]) | UInt64(table[1]) << 8 | UInt64(table[2]) << 16 | UInt64(table[3]) << 24
            let ncch = units * 0x200
            guard let ncchMagic = readBytes(handle, at: ncch + 0x100, count: 4), ncchMagic == Array("NCCH".utf8),
                  let product = readBytes(handle, at: ncch + 0x150, count: 10),
                  let text = String(bytes: product, encoding: .ascii), text.hasPrefix("CTR-") else { return nil }
            let parts = text.components(separatedBy: "-")
            guard parts.count >= 3 else { return nil }
            return ascii([UInt8](parts[2].utf8))
        default:
            return nil
        }
    }

    /// GB/GBC title at 0x134-0x143, up to the first byte that isn't printable ("POKEMON RED").
    private static func gameBoyTitle(url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let bytes = readBytes(handle, at: 0x134, count: 16) else { return nil }
        let printable = bytes.prefix { $0 >= 0x20 && $0 < 0x7F }
        let title = (String(bytes: printable, encoding: .ascii) ?? "")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return title.count >= 3 ? title : nil
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    /// CRC32 of the whole file, as No-Intro writes it ("DD88761C"). Nil over 512 MB.
    private static func crc32(url: URL) -> String? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
              size.int64Value > 0, size.int64Value <= 512 * 1024 * 1024,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var crc: UInt32 = 0xFFFFFFFF
        let table = crcTable
        //A pool per chunk: without it every chunk stayed in memory until the end (up to 512 MB for a DS game)
        var failed = false
        while !failed {
            let more = autoreleasepool { () -> Bool in
                let chunk: Data
                do {
                    guard let data = try handle.read(upToCount: 4 * 1024 * 1024), !data.isEmpty else { return false }
                    chunk = data
                } catch {
                    failed = true
                    return false
                }
                chunk.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                    table.withUnsafeBufferPointer { t in
                        for byte in buffer {
                            crc = t[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
                        }
                    }
                }
                return true
            }
            if !more { break }
        }
        guard !failed else { return nil }
        return String(format: "%08X", crc ^ 0xFFFFFFFF)
    }

    // MARK: Finding the box

    /// The best box for a No-Intro name (or any name), as a GitHub URL.
    private static func boxURL(forName name: String, repo: String) -> URL? {
        let names = QoLBoxArts.fileNames(repo: repo)
        guard let best = CoverNameMatch.candidates(query: name, fileNames: names).first else { return nil }
        return QoLBoxArts.imageURL(repo: repo, fileName: best.fileName)
    }

    /// Box for any of these No-Intro names, trying the USA/World/Europe ones first.
    private static func boxURL(forNames names: [String], repo: String) -> URL? {
        func rank(_ name: String) -> Int {
            let lower = name.lowercased()
            if lower.contains("(demo") || lower.contains("(kiosk") || lower.contains("(beta") || lower.contains("(proto") { return 9 }
            if lower.contains("usa") { return 0 }
            if lower.contains("world") { return 1 }
            if lower.contains("europe") { return 2 }
            return 3
        }
        for name in names.sorted(by: { rank($0) < rank($1) }) {
            if let url = boxURL(forName: name, repo: repo) { return url }
        }
        return nil
    }

    /// Pokémon versions per system: (letters only, found anywhere) or (whole words), and the box file.
    /// Longer names first (FireRed before Red, Black 2 before Black, Ultra Sun before Sun).
    private static let pokemonVersions: [GameType: [(key: String, wholeWords: Bool, file: String)]] = [
        .gb: [("yellow", false, "Pokemon - Yellow Version - Special Pikachu Edition (USA, Europe) (CGB+SGB Enhanced).png"),
              ("red", true, "Pokemon - Red Version (USA, Europe) (SGB Enhanced).png"),
              ("blue", true, "Pokemon - Blue Version (USA, Europe) (SGB Enhanced).png")],
        .gbc: [("crystal", false, "Pokemon - Crystal Version (USA).png"),
               ("gold", true, "Pokemon - Gold Version (USA, Europe) (SGB Enhanced) (GB Compatible).png"),
               ("silver", true, "Pokemon - Silver Version (USA, Europe) (SGB Enhanced) (GB Compatible).png")],
        .gba: [("firered", false, "Pokemon - FireRed Version (USA).png"),
               ("leafgreen", false, "Pokemon - LeafGreen Version (USA).png"),
               ("emerald", false, "Pokemon - Emerald Version (USA, Europe).png"),
               ("sapphire", false, "Pokemon - Sapphire Version (USA).png"),
               ("ruby", false, "Pokemon - Ruby Version (USA).png")],
        .ds: [("heartgold", false, "Pokemon - HeartGold Version (USA).png"),
              ("soulsilver", false, "Pokemon - SoulSilver Version (USA).png"),
              ("platinum", false, "Pokemon - Platinum Version (USA).png"),
              ("diamond", false, "Pokemon - Diamond Version (USA) (Rev 5).png"),
              ("pearl", false, "Pokemon - Pearl Version (USA) (Rev 5).png"),
              ("black 2", true, "Pokemon - Black Version 2 (USA, Europe) (NDSi Enhanced).png"),
              ("white 2", true, "Pokemon - White Version 2 (USA, Europe) (NDSi Enhanced).png"),
              ("black", true, "Pokemon - Black Version (USA, Europe) (NDSi Enhanced).png"),
              ("white", true, "Pokemon - White Version (USA, Europe) (NDSi Enhanced).png")],
        ._3ds: [("omegaruby", false, "Pokemon Omega Ruby (USA).png"),
                ("alphasapphire", false, "Pokemon Alpha Sapphire (USA).png"),
                ("ultra sun", true, "Pokemon Ultra Sun (USA) (En,Ja,Fr,De,Es,It,Zh,Ko).png"),
                ("ultra moon", true, "Pokemon Ultra Moon (USA) (En,Ja,Fr,De,Es,It,Zh,Ko).png"),
                ("sun", true, "Pokemon Sun (USA) (En,Ja,Fr,De,Es,It,Zh,Ko).png"),
                ("moon", true, "Pokemon Moon (USA) (En,Ja,Fr,De,Es,It,Zh,Ko).png"),
                ("x", true, "Pokemon X (USA).png"),
                ("y", true, "Pokemon Y (USA).png")],
    ]

    /// The base box of a Pokémon hack from its names, or nil. Only when something says Pokémon: "poke"/"pkmn"
    /// in a name, or a GB header title starting PK/PM (Game Freak's own: "PM_CRYSTAL"; Polished Crystal: "PKPCRYSTAL").
    static func pokemonBaseBox(texts: [String], headerTitle: String?, gameType: GameType) -> String? {
        let system: GameType = gameType == .chm ? .gb : gameType
        guard let versions = pokemonVersions[system] else { return nil }
        let folded = texts.map { $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() }
        let compact = folded.map { String($0.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }) }
        // Words, with CamelCase and letter/digit boundaries split ("PokemonBlack2" -> pokemon black 2).
        let spaced = texts.map { text -> String in
            var out = ""
            var previous: Character?
            for ch in text.folding(options: .diacriticInsensitive, locale: nil) {
                if let p = previous, (p.isLowercase && ch.isUppercase) || (p.isLetter && ch.isNumber) || (p.isNumber && ch.isLetter) { out.append(" ") }
                out.append(ch.isASCII && (ch.isLetter || ch.isNumber) ? Character(ch.lowercased()) : " ")
                previous = ch
            }
            return " " + out.split(separator: " ").joined(separator: " ") + " "
        }
        let saysPokemon = compact.contains { $0.contains("poke") || $0.contains("pkmn") }
            || (headerTitle.map { $0.hasPrefix("PK") || $0.hasPrefix("PM") } ?? false)
        guard saysPokemon else { return nil }
        for version in versions {
            let found = version.wholeWords ? spaced.contains { $0.contains(" \(version.key) ") }
                                           : compact.contains { $0.contains(version.key) }
            if found { return version.file }
        }
        return nil
    }

    /// Runs on `MatchOperation`'s thread when the game's name matched no box. Blocks while it reads
    /// the ROM and downloads the base box.
    static func coverFromRom(gameID: String, gameType: GameType) {
        guard let repo = QoLBoxArts.repo(for: gameType) else { return }
        let realm = Database.realm
        guard let game = realm.object(ofType: Game.self, forPrimaryKey: gameID),
              game.gameCover == nil, game.onlineCoverUrl == nil else { return }
        let url = game.romUrl
        let displayName = game.displayName
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let entries = idEntries(repo: repo)
        guard !entries.isEmpty else { return }

        // 1. A retail dump under another file name: its plain box.
        if gameType != ._3ds, let crc = crc32(url: url) {
            let names = entries.filter { $0.crc == crc }.map(\.name)
            if !names.isEmpty, let box = boxURL(forNames: names, repo: repo) {
                Log.debug("[OnlineCover] \(displayName): retail dump \(crc) -> \(box.lastPathComponent)")
                try? realm.write {
                    //Checked again in the write: the game may be gone, or have a cover, since the check began
                    guard !game.isInvalidated, game.gameCover == nil, game.onlineCoverUrl == nil else { return }
                    game.onlineCoverUrl = box.absoluteString
                }
                return
            }
        }
        // 2. A ROM hack: its base game's box, framed, with its own name.
        var base: URL?
        if let code = headerCode(url: url, gameType: gameType) {
            let names = entries.filter { $0.code == code }.map(\.name)
            base = boxURL(forNames: names, repo: repo)
        }
        // 3. GB/GBC: the header's title.
        if base == nil, gameType == .gb || gameType == .gbc || gameType == .chm, let title = gameBoyTitle(url: url) {
            base = boxURL(forName: title, repo: repo)
        }
        // 4. A Pokémon hack with its own header (Polished Crystal: "PKPCRYSTAL", code PKPC): the version
        //    word in its name, file name or header title.
        if base == nil {
            let title = gameType == .gb || gameType == .gbc || gameType == .chm ? gameBoyTitle(url: url) : nil
            let texts = [displayName, url.deletingPathExtension().lastPathComponent] + (title.map { [$0] } ?? [])
            if let file = pokemonBaseBox(texts: texts, headerTitle: title, gameType: gameType) { base = QoLBoxArts.imageURL(repo: repo, fileName: file) }
        }
        guard let base else { return }
        guard let data = download(base), let image = UIImage(data: data),
              let cover = render(base: image, title: displayName) else { return }
        Log.debug("[OnlineCover] \(displayName): ROM hack of \(base.lastPathComponent)")
        try? realm.write {
            //Checked in the write: the game may be gone, or have a cover, since the check began
            guard !game.isInvalidated, game.gameCover == nil, game.onlineCoverUrl == nil else { return }
            game.gameCover = CreamAsset.create(objectID: game.id, propName: "gameCover", data: cover)
            var extras = (try? game.extras?.jsonObject() as? [String: Any]) ?? [String: Any]()
            extras[baseURLKey] = base.absoluteString
            game.extras = extras.jsonData()
        }
    }

    /// The game gets another cover (picked, scraped) or none: a rename must not draw over it.
    /// Inside a Realm write.
    static func coverReplaced(for game: Game) {
        guard var extras = try? game.extras?.jsonObject() as? [String: Any],
              extras.removeValue(forKey: baseURLKey) != nil else { return }
        game.extras = extras.jsonData()
    }

    /// After a rename: a cover this drew gets the new name. Main thread (the game is the caller's).
    static func redrawAfterRename(game: Game) {
        guard game.gameCover != nil,
              let baseString = game.getExtra(key: baseURLKey) as? String,
              let base = URL(string: QoLBoxArts.migratedURL(baseString) ?? baseString) else { return }
        let gameID = game.id
        let name = game.displayName
        DispatchQueue.global(qos: .userInitiated).async {
            guard let data = download(base), let image = UIImage(data: data),
                  let cover = render(base: image, title: name) else { return }
            DispatchQueue.main.async {
                let realm = Database.realm
                guard let game = realm.object(ofType: Game.self, forPrimaryKey: gameID),
                      game.displayName == name,
                      let old = game.gameCover?.storedData().flatMap({ UIImage(data: $0)?.cgImage }),
                      let new = UIImage(data: cover)?.cgImage,
                      //another size: a cover picked before `coverReplaced` existed, not one drawn here
                      old.width == new.width, old.height == new.height else { return }
                try? realm.write {
                    game.gameCover?.deleteAndClean(realm: realm)
                    game.gameCover = CreamAsset.create(objectID: game.id, propName: "gameCover", data: cover)
                }
            }
        }
    }

    private static func download(_ url: URL) -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                result = data
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 30)
        return result
    }

    // MARK: Drawing

    private static let franchiseWords: Set<String> = ["POKEMON", "ZELDA", "MARIO", "KIRBY", "METROID"]

    /// The name on the banner: without (...) / [...] parts, a leading scene number or a trailing version.
    static func bannerTitle(_ name: String) -> String {
        var text = name.replacingOccurrences(of: "_", with: " ")
        text = text.replacingOccurrences(of: "\\([^)]*\\)|\\[[^\\]]*\\]", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "^\\s*\\d{3,5}\\s*-\\s*", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+v\\d+(\\.\\d+)*[a-z]?\\s*$", with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? name : text
    }

    /// Two lines: a series name ("POKEMON") small on top, or the words split in half at equal size.
    static func titleLines(_ title: String) -> (top: String?, big: String, topIsSmall: Bool) {
        let words = title.uppercased().split(separator: " ").map(String.init)
        guard words.count > 1 else { return (nil, words.first ?? title.uppercased(), false) }
        let folded = words[0].folding(options: .diacriticInsensitive, locale: nil)
        if franchiseWords.contains(folded) {
            return (words[0], words[1...].joined(separator: " "), true)
        }
        let half = (words.count + 1) / 2
        return (words[..<half].joined(separator: " "), words[half...].joined(separator: " "), false)
    }

    private static let gold = UIColor(red: 246 / 255, green: 196 / 255, blue: 48 / 255, alpha: 1)
    private static let bannerColor = UIColor(red: 18 / 255, green: 14 / 255, blue: 6 / 255, alpha: 1)

    private static func font(fitting text: String, width: CGFloat, size: CGFloat) -> UIFont {
        var size = size
        while size > 6 {
            let font = UIFont.systemFont(ofSize: size, weight: .heavy)
            if (text as NSString).size(withAttributes: [.font: font]).width <= width { return font }
            size -= 1
        }
        return UIFont.systemFont(ofSize: 6, weight: .heavy)
    }

    /// The base box with a gold frame and a black banner across the bottom with the stacked name (JPEG).
    static func render(base: UIImage, title: String) -> Data? {
        guard let cg = base.cgImage else { return nil }
        let size = CGSize(width: cg.width, height: cg.height)
        guard size.width >= 64, size.height >= 64 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            let W = size.width, H = size.height, unit = W / 512
            base.draw(in: CGRect(origin: .zero, size: size))
            // Banner with a shadow above it and a gold line on top.
            let bannerHeight = (H * 0.23).rounded()
            let banner = CGRect(x: 0, y: H - bannerHeight, width: W, height: bannerHeight)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -4 * unit), blur: 10 * unit, color: UIColor.black.withAlphaComponent(0.6).cgColor)
            bannerColor.setFill()
            ctx.fill(banner)
            ctx.restoreGState()
            gold.setFill()
            ctx.fill(CGRect(x: 0, y: banner.minY, width: W, height: max(1, 4 * unit)))
            // Stacked name, with a star in front of the top line.
            let lines = titleLines(bannerTitle(title))
            let maxWidth = W * 0.84
            let bigSize = bannerHeight * 0.46
            let topText = lines.top.map { "★ " + $0 }
            let bigText = topText == nil ? "★ " + lines.big : lines.big
            var topFont: UIFont? = topText.map { font(fitting: $0, width: lines.topIsSmall ? maxWidth * 0.75 : maxWidth, size: lines.topIsSmall ? bigSize * 0.55 : bigSize) }
            var bigFont = font(fitting: bigText, width: maxWidth, size: bigSize)
            if let fitted = topFont, !lines.topIsSmall {
                // Two halves of a name stay the same size: the smaller of the two fits both.
                let smaller = fitted.pointSize < bigFont.pointSize ? fitted : bigFont
                topFont = smaller
                bigFont = smaller
            }
            let attributesTop: [NSAttributedString.Key: Any]? = topFont.map { [.font: $0, .foregroundColor: gold] }
            let attributesBig: [NSAttributedString.Key: Any] = [.font: bigFont, .foregroundColor: gold]
            let bigHeight = bigFont.capHeight
            let topHeight = topFont?.capHeight ?? 0
            let gap = topText == nil ? 0 : bigHeight * (lines.topIsSmall ? 0.35 : 0.45)
            let total = topHeight + gap + bigHeight
            var y = banner.midY - total / 2
            if let topText, let topFont, let attributesTop {
                let width = (topText as NSString).size(withAttributes: attributesTop).width
                // Draw so the capital letters sit between y and y + capHeight.
                (topText as NSString).draw(at: CGPoint(x: (W - width) / 2, y: y - (topFont.ascender - topFont.capHeight)), withAttributes: attributesTop)
                y += topHeight + gap
            }
            let width = (bigText as NSString).size(withAttributes: attributesBig).width
            (bigText as NSString).draw(at: CGPoint(x: (W - width) / 2, y: y - (bigFont.ascender - bigFont.capHeight)), withAttributes: attributesBig)
            // Gold frame, darker at the outside.
            let border = max(2, (W * 0.02).rounded())
            for i in 0..<Int(border) {
                let t = CGFloat(i) / border
                UIColor(red: (176 + (246 - 176) * t) / 255, green: (124 + (196 - 124) * t) / 255, blue: (10 + (48 - 10) * t) / 255, alpha: 1).setStroke()
                ctx.setLineWidth(1)
                ctx.stroke(CGRect(x: CGFloat(i) + 0.5, y: CGFloat(i) + 0.5, width: W - 2 * CGFloat(i) - 1, height: H - 2 * CGFloat(i) - 1))
            }
        }
        return image.jpegData(compressionQuality: 0.9)
    }
}
