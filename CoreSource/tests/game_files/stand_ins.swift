// What the app's code needs around it: a library in memory, files on disk in a temporary folder.
import Foundation

struct GameType: Hashable {
    let id: String
    var externalType: Bool { false }
    static let ds = GameType(id: "nds"), gba = GameType(id: "gba"), gbc = GameType(id: "gbc"), gb = GameType(id: "gb")
    static let _3ds = GameType(id: "3ds"), psp = GameType(id: "psp"), ps1 = GameType(id: "ps1")
    static let symbian = GameType(id: "symbian"), j2me = GameType(id: "j2me"), dos = GameType(id: "dos")
}

enum R {
    enum Path {
        static let root = NSTemporaryDirectory() + "game-files-\(ProcessInfo.processInfo.processIdentifier)"
        static let Data = root + "/Data", PSPSave = root + "/PSP", saves = root + "/saves", titles = root + "/title"
    }
}

extension String {
    func appendingPathComponent(_ part: String) -> String { (self as NSString).appendingPathComponent(part) }
    var deletingLastPathComponent: String { (self as NSString).deletingLastPathComponent }
}

final class Game {
    var id = "", name = "", fileExtension = "", gameType = GameType.ds
    var isDeleted = false, isUrlGame = false, isMultiFileGame = false
    var identifierFor3DS: UInt64 = 0
    var ngageRelativeFiles = [String]()
    var gameCodeForPSP: String?
    var fileName: String { "\(name).\(fileExtension)" }
    var titleFolder: String { R.Path.titles + "/00040000/" + String(format: "%08x", identifierFor3DS) }
    // The same rules as in the app's Game.swift
    var romUrl: URL {
        if gameType == ._3ds, fileExtension == "app" { return URL(fileURLWithPath: titleFolder + "/content/00000000.app") }
        return URL(fileURLWithPath: R.Path.Data.appendingPathComponent(fileName))
    }
    var gameSaveUrl: URL {
        if gameType == ._3ds { return URL(fileURLWithPath: titleFolder + "/data/00000001/") }
        return URL(fileURLWithPath: R.Path.saves + "/\(gameType.id)/\(name).sav")
    }
    var isRomExtsts: Bool { FileManager.default.fileExists(atPath: romUrl.path) }
    var isSaveExtsts: Bool { FileManager.default.fileExists(atPath: gameSaveUrl.path) }
    var saveFileDate: Date? { (try? FileManager.default.attributesOfItem(atPath: gameSaveUrl.path))?[.modificationDate] as? Date }
    func uninstallFromSymbianStorage() {}
    func deleteJ2meSaves() {}
    func deleteDosFiles() {}
}

final class Realm {
    var games = [Game]()
    func objects(_ type: Game.Type) -> Results { Results(games: games) }
    func delete(_ game: Game) { games.removeAll { $0 === game } }
}
struct Results: Sequence {
    var games: [Game]
    func `where`(_ isIncluded: (Game) -> Bool) -> Results { Results(games: games.filter(isIncluded)) }
    func makeIterator() -> IndexingIterator<[Game]> { games.makeIterator() }
}

enum Log { static func debug(_ text: String) { print("   log:", text) } }
enum SyncManager { static func delete(localFilePath: String) {}; static func deletePath(localPath: String) {} }
final class FilesSyncManager { static let shared = FilesSyncManager(); func noteGameROMRemoval(for game: Game) {} }
