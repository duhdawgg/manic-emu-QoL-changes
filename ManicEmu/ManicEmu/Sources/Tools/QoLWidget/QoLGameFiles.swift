//
//  QoLGameFiles.swift
//  ManicEmu
//
//  QoL build: files that two games in the library would share. A game's ROM and in-game save are stored under
//  its file name, a 3DS game's save, update and DLC under its title ID. So with two games of one name (a new
//  version of a ROM hack, "game.nds" from two archives) the second import replaced the first game's ROM, both
//  wrote the same save, and deleting one deleted the ROM and the save of the other.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

enum QoLGameFiles {
    /// These keep the in-game save in one file named after the game.
    private static let namedSaves: Set<GameType> = [.ds, .gba, .gbc, .gb]
    
    // MARK: Importing
    
    /// Where to copy a file that was opened, pasted or dropped. Two files of one name (from two folders) overwrote
    /// each other, so one game was lost: the second gets a folder of its own.
    static func place(for fileName: String, in folder: String, taken: inout Set<String>) -> URL {
        let folder = URL(fileURLWithPath: folder)
        let isFirst = taken.insert(fileName).inserted
        return (isFirst ? folder : folder.appendingPathComponent(UUID().uuidString)).appendingPathComponent(fileName)
    }
    
    /// Gives a game that's being imported (not in the library yet) a name of its own: "Name", or "Name (2)",
    /// "Name (3)"... when that's taken. In brackets, because "Pokemon Black 2" is another game.
    /// Returns the games that have the names before it.
    static func giveOwnName(to game: Game, gamesNamed: (String) -> [Game]) -> [Game] {
        let name = game.name
        var older = [Game]()
        for number in 1...999 {
            game.name = number == 1 ? name : "\(name) (\(number))"
            let same = gamesNamed(game.name).filter {
                //A 3DS save doesn't go by name
                $0.id != game.id && ($0.fileExtension == game.fileExtension || ($0.gameType == game.gameType && game.gameType != ._3ds))
            }
            older += same
            //Nothing may be left under a new name either: that's some other game's ROM or save
            let leftover = number > 1 && (game.isRomExtsts || (namedSaves.contains(game.gameType) && game.isSaveExtsts))
            if same.isEmpty, !leftover { break }
        }
        return older
    }
    
    /// The names that games imported as "Name" have in the library.
    static func names(for name: String) -> [String] {
        [name] + (2...9).map { "\(name) (\($0))" }
    }
    
    /// A new version of a game starts with a copy of the newest save of the older ones, which keep theirs. Not when
    /// the ROM's header says that it's another game.
    static func copySave(to game: Game, from older: [Game]) {
        guard namedSaves.contains(game.gameType), !game.isSaveExtsts else { return }
        let code = headerCode(of: game.romUrl, gameType: game.gameType)
        let saves = older.filter {
            guard $0.gameType == game.gameType, $0.isSaveExtsts else { return false }
            guard let code, let other = headerCode(of: $0.romUrl, gameType: $0.gameType) else { return true }
            return code == other
        }
        guard let newest = saves.max(by: { ($0.saveFileDate ?? .distantPast) < ($1.saveFileDate ?? .distantPast) }) else { return }
        do {
            try FileManager.safeCopyItem(at: newest.gameSaveUrl, to: game.gameSaveUrl)
        } catch {
            Log.debug("[QoL] couldn't copy the save of \(newest.name) to \(game.name): \(error)")
        }
    }
    
    /// What the ROM's header calls the game, the same in all of its versions. nil when it has no such name.
    private static func headerCode(of url: URL, gameType: GameType) -> [UInt8]? {
        let isGameBoy = gameType == .gb || gameType == .gbc
        //The game code without its last letter (the region); for the Game Boy, the title
        let place = isGameBoy ? 0x134..<0x143 : gameType == .gba ? 0xAC..<0xAF : 0x0C..<0x0F
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: UInt64(place.lowerBound))) != nil,
              let data = try? file.read(upToCount: place.count), data.count == place.count else { return nil }
        let code = [UInt8](data)
        if isGameBoy { return code.allSatisfy({ $0 == 0 }) ? nil : code }
        return code.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }) ? code : nil
    }
    
    // MARK: Deleting
    
    /// Whether another game uses this one's ROM or save. Those files stay when this game is deleted.
    /// others: at least the games with the same name, for a 3DS game also those with the same title ID.
    static func shared(_ game: Game, with others: [Game]) -> (rom: Bool, save: Bool) {
        let others = others.filter { $0.id != game.id }
        let rom = game.romUrl, save = game.gameSaveUrl.path
        return (others.contains { $0.romUrl == rom }, others.contains { $0.gameSaveUrl.path == save })
    }
    
    /// Undoes a CIA install that failed, but only what it added. The title's folder can also hold the save of a game
    /// that was there before (from a CIA or a .3ds file) and that game itself.
    static func removeFailedInstall(titleFolder: URL, startedAt start: Date) {
        let manager = FileManager.default
        let content = titleFolder.appendingPathComponent("content")
        let items = [content.path] + ((try? manager.contentsOfDirectory(atPath: content.path)) ?? []).map { content.appendingPathComponent($0).path }
        let wasInstalled = items.contains { path in
            guard let created = (try? manager.attributesOfItem(atPath: path))?[.creationDate] as? Date else { return false }
            return created < start
        }
        if wasInstalled { return }
        try? FileManager.safeRemoveItem(at: content)
        if (try? manager.contentsOfDirectory(atPath: titleFolder.path))?.isEmpty == true {
            try? FileManager.safeRemoveItem(at: titleFolder)
        }
    }
}
