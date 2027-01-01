import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok  " : "BAD ", what)
    if !ok { failed += 1 }
}

let files = FileManager.default
func read(_ url: URL) -> String { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } ?? "-" }
func write(_ text: String, _ path: String) {
    try! files.createDirectory(atPath: path.deletingLastPathComponent, withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
}
func exists(_ path: String) -> Bool { files.fileExists(atPath: path) }

/// A ROM with the code (or the Game Boy title) where the real ones have it, and its own content behind it.
func rom(_ type: GameType, code: String, _ content: String) -> Data {
    var bytes = Data(count: 0x200)
    let at = type == .gb || type == .gbc ? 0x134 : type == .gba ? 0xAC : 0x0C
    bytes.replaceSubrange(at..<at + code.utf8.count, with: Data(code.utf8))
    return bytes + Data(content.utf8)
}

var count = 0
/// What FilesImporter.importGame does with a new game, in the same order.
@discardableResult func add(_ name: String, _ ext: String, _ type: GameType, to realm: Realm, rom: Data, title: UInt64 = 0) -> Game {
    let game = Game()
    count += 1
    game.id = "id\(count)"; game.name = name; game.fileExtension = ext; game.gameType = type; game.identifierFor3DS = title
    let older = QoLGameFiles.giveOwnName(to: game) { name in Array(realm.objects(Game.self).where({ $0.name == name && !$0.isDeleted })) }
    let picked = URL(fileURLWithPath: R.Path.root + "/picked.\(ext)")
    try! files.createDirectory(atPath: R.Path.root, withIntermediateDirectories: true)
    try! rom.write(to: picked)
    try! FileManager.safeCopyItem(at: picked, to: game.romUrl, shouldReplace: true)
    QoLGameFiles.copySave(to: game, from: older)
    realm.games.append(game)
    return game
}
/// A game as an older build left it in the library: with the name and the files of another one.
func legacyTwin(of game: Game, in realm: Realm) -> Game {
    let twin = Game()
    count += 1
    twin.id = "id\(count)"; twin.name = game.name; twin.fileExtension = game.fileExtension
    twin.gameType = game.gameType; twin.identifierFor3DS = game.identifierFor3DS
    realm.games.append(twin)
    return twin
}
func date(_ game: Game, _ seconds: Double) {
    try! files.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: game.gameSaveUrl.path)
}
func fresh() -> Realm { try? files.removeItem(atPath: R.Path.root); return Realm() }

@main enum Test {
    static func main() {
        importing()
        deleting()
        threeDS()
        failedInstalls()
        incoming()
        try? files.removeItem(atPath: R.Path.root)
        print(failed == 0 ? "OK: no game loses a file to another one" : "FAILED: \(failed)")
        exit(failed == 0 ? 0 : 1)
    }

    static func importing() {
        print("Importing: a ROM hack's new versions")
        var realm = fresh()
        let v1 = add("Hack", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "v1"))
        check(v1.name == "Hack", "the first keeps its name")
        write("save 1", v1.gameSaveUrl.path); date(v1, 1000)
        let v2 = add("Hack", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "v2"))
        check(v2.name == "Hack (2)", "the second is \(v2.name)")
        check(read(v1.romUrl).hasSuffix("v1") && read(v2.romUrl).hasSuffix("v2"), "each has its own ROM")
        check(read(v2.gameSaveUrl) == "save 1", "the new version starts with the save")
        write("save 2", v2.gameSaveUrl.path); date(v2, 2000)
        check(read(v1.gameSaveUrl) == "save 1", "playing the new one leaves the old one's save alone")
        let v3 = add("Hack", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "v3"))
        check(v3.name == "Hack (3)" && read(v3.gameSaveUrl) == "save 2", "the third gets the newest save: \(v3.name), \(read(v3.gameSaveUrl))")
        date(v1, Date().timeIntervalSince1970 + 3600)
        let v4 = add("Hack", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "v4"))
        check(read(v4.gameSaveUrl) == "save 1", "newest by date, not by number")

        print("Importing: other games with the same name")
        realm = fresh()
        for (type, ext, one, other) in [(GameType.ds, "nds", "APHE", "ABCE"), (.gba, "gba", "BPRE", "AXVE"), (.gb, "gb", "TETRIS", "ZELDA"), (.gbc, "gbc", "POKEMON", "WARIO")] {
            let first = add("game", ext, type, to: realm, rom: rom(type, code: one, "one"))
            write("its save", first.gameSaveUrl.path)
            let second = add("game", ext, type, to: realm, rom: rom(type, code: other, "two"))
            check(first.name == "game" && second.name == "game (2)" && read(first.romUrl).hasSuffix("one"), "\(ext): both stay")
            check(!second.isSaveExtsts && read(first.gameSaveUrl) == "its save", "\(ext): the other game's save isn't used")
        }
        realm = fresh()
        let europe = add("game", "nds", .ds, to: realm, rom: rom(.ds, code: "APHP", "eu"))
        write("its save", europe.gameSaveUrl.path)
        check(add("game", "nds", .ds, to: realm, rom: rom(.ds, code: "APHE", "us")).isSaveExtsts, "another region counts as the same game")
        let brew = add("brew", "nds", .ds, to: realm, rom: rom(.ds, code: "####", "1"))
        write("its save", brew.gameSaveUrl.path)
        check(add("brew", "nds", .ds, to: realm, rom: rom(.ds, code: "####", "2")).isSaveExtsts, "no code in the header: the save comes along, as before")
        check(add("game", "ds", .ds, to: realm, rom: rom(.ds, code: "APHE", "x")).name == "game (3)", "game.ds would share game.nds's save")
        check(add("game", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "x")).name == "game", "a GBA game doesn't clash with a DS game")
        write("someone else's", R.Path.Data + "/left (2).gba")
        add("left", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "1"))
        let third = add("left", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "2"))
        check(third.name == "left (3)" && read(URL(fileURLWithPath: R.Path.Data + "/left (2).gba")) == "someone else's", "a leftover file isn't overwritten")
        write("old save", R.Path.saves + "/gba/late (2).sav")
        add("late", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "1"))
        check(add("late", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "2")).name == "late (3)", "a leftover save isn't picked up")
        check(QoLGameFiles.names(for: "a").prefix(3) == ["a", "a (2)", "a (3)"] , "a save called a.sav is looked up under these names")
    }

    static func deleting() {
        print("Deleting")
        let realm = fresh()
        let game = add("Hack", "nds", .ds, to: realm, rom: rom(.ds, code: "APHE", "rom"))
        write("save", game.gameSaveUrl.path)
        let twin = legacyTwin(of: game, in: realm)
        let other = add("Hack", "gba", .gba, to: realm, rom: rom(.gba, code: "BPRE", "rom"))
        write("gba save", other.gameSaveUrl.path)
        try! deleteFiles(of: [game], realm: realm)
        check(twin.isRomExtsts && twin.isSaveExtsts, "the game that's left keeps its ROM and its save")
        try! deleteFiles(of: [twin], realm: realm)
        check(!twin.isRomExtsts && !twin.isSaveExtsts, "deleting the last one removes them")
        check(other.isRomExtsts && other.isSaveExtsts, "the GBA game of that name keeps everything")
        let one = add("Both", "gbc", .gbc, to: realm, rom: rom(.gbc, code: "X", "rom"))
        write("save", one.gameSaveUrl.path)
        try! deleteFiles(of: [one, legacyTwin(of: one, in: realm)], realm: realm)
        check(!one.isRomExtsts && !one.isSaveExtsts, "deleting both at once removes the files")
        let single = add("Single", "gb", .gb, to: realm, rom: rom(.gb, code: "X", "rom"))
        write("save", single.gameSaveUrl.path)
        try! deleteFiles(of: [single], realm: realm)
        check(!single.isRomExtsts && !single.isSaveExtsts, "a game alone: ROM and save removed")
    }

    static func threeDS() {
        print("3DS")
        let realm = fresh()
        func install(_ title: UInt64) -> Game {
            let game = Game()
            count += 1
            game.id = "id\(count)"; game.name = "cia"; game.fileExtension = "app"; game.gameType = ._3ds; game.identifierFor3DS = title
            write("rom", game.romUrl.path); write("save", game.titleFolder + "/data/00000001/main")
            write("update", game.titleFolder.replacingOccurrences(of: "00040000", with: "0004000e") + "/content/1.app")
            write("dlc", game.titleFolder.replacingOccurrences(of: "00040000", with: "0004008c") + "/content/1.app")
            realm.games.append(game)
            return game
        }
        func extras(_ game: Game) -> Bool {
            exists(game.titleFolder + "/data/00000001/main")
                && exists(game.titleFolder.replacingOccurrences(of: "00040000", with: "0004000e") + "/content/1.app")
                && exists(game.titleFolder.replacingOccurrences(of: "00040000", with: "0004008c") + "/content/1.app")
        }
        let installed = install(0x55D00)
        let dump = add("X", "3ds", ._3ds, to: realm, rom: Data("dump".utf8), title: 0x55D00)
        let second = add("X", "3ds", ._3ds, to: realm, rom: Data("other dump".utf8), title: 0x55D00)
        check(dump.name == "X" && second.name == "X (2)" && read(dump.romUrl) == "dump", "two .3ds files of one name both stay")
        check(add("cia", "3ds", ._3ds, to: realm, rom: Data("d".utf8), title: 0x11).name == "cia", "an installed CIA's name doesn't clash")
        try! deleteFiles(of: [second], realm: realm)
        check(!second.isRomExtsts && extras(installed) && dump.isRomExtsts, "deleting one of three keeps the save, update and DLC")
        try! deleteFiles(of: [installed], realm: realm)
        check(!installed.isRomExtsts && extras(installed) && dump.isRomExtsts, "deleting the installed CIA: only its ROM goes")
        try! deleteFiles(of: [dump], realm: realm)
        check(!dump.isRomExtsts && !dump.isSaveExtsts, "deleting the last one removes the save")
        let a = install(0x22), b = legacyTwin(of: a, in: realm)
        try! deleteFiles(of: [a], realm: realm)
        check(b.isRomExtsts && extras(b), "two entries of one installed CIA: nothing is removed yet")
        try! deleteFiles(of: [b], realm: realm)
        check(!exists(b.titleFolder) && !extras(b), "the last one removes everything, as before")
    }

    static func failedInstalls() {
        print("A CIA that couldn't be installed")
        _ = fresh()
        let folder = R.Path.titles + "/00040000/00000033"
        func wait() { Thread.sleep(forTimeInterval: 0.05) }
        var start = Date(); wait()
        write("half", folder + "/content/0.app")
        QoLGameFiles.removeFailedInstall(titleFolder: URL(fileURLWithPath: folder + "/"), startedAt: start)
        check(!exists(folder), "a new title: all of it goes")
        write("save", folder + "/data/00000001/main")
        wait(); start = Date(); wait()
        write("half", folder + "/content/0.app")
        QoLGameFiles.removeFailedInstall(titleFolder: URL(fileURLWithPath: folder + "/"), startedAt: start)
        check(!exists(folder + "/content") && exists(folder + "/data/00000001/main"), "a game with a save: the save stays")
        write("rom", folder + "/content/0.app")
        wait(); start = Date(); wait()
        write("half", folder + "/content/1.app")
        QoLGameFiles.removeFailedInstall(titleFolder: URL(fileURLWithPath: folder + "/"), startedAt: start)
        check(exists(folder + "/content/0.app") && exists(folder + "/data/00000001/main"), "a game that was installed before stays")
        QoLGameFiles.removeFailedInstall(titleFolder: URL(fileURLWithPath: folder + "-none"), startedAt: start)
    }

    static func incoming() {
        print("Files opened, pasted or dropped together")
        var taken = Set<String>()
        let urls = ["a.gba", "b.gba", "a.gba", "a.gba"].map { QoLGameFiles.place(for: $0, in: "/tmp/in", taken: &taken) }
        check(Set(urls).count == 4 && urls.map(\.lastPathComponent) == ["a.gba", "b.gba", "a.gba", "a.gba"], "each has its own place and keeps its name")
        check(urls[0].path == "/tmp/in/a.gba", "the first is where it always was")
    }
}
