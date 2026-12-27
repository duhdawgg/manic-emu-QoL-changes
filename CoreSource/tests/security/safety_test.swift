// Tests QoLSafety.swift and FileManager.safeUnpackURL (the app's own code) on Linux. Built and run by run.sh.
import Foundation

var failed = false
func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok  " : "FAIL", what)
    if !ok { failed = true }
}

@main struct Tests {
    static func main() throws {
        // archives
        let folder = "/app/tmp/ZipWorkSpace"
        for good in ["Pokemon.gba", "Games/DS/Mario Kart.nds", "./a.gba", "a//b.gba", "Kirby & the Amazing..Mirror.gba", "ポケモン.gba", "/a.gba"] {
            check(FileManager.safeUnpackURL(base: folder, entryPath: good)?.standardizedFileURL.path.hasPrefix(folder + "/") == true, "archive entry kept inside: \(good)")
        }
        for bad in ["../x.gba", "../../Library/Realm/default.realm", "a/../../x.gba", "sdmc/../../../Library/Realm/default.realm",
                    "/../x.gba", "..", ".", "", "/", "a/.."] {
            check(FileManager.safeUnpackURL(base: folder, entryPath: bad) == nil, "archive entry refused: \(bad)")
        }
        // save state names from a backup, IDs from outside
        check(QoLSafePath.isPlainName("2025-03-03_12-00-00-000_abc"), "normal state name")
        for bad in ["./other", "../other", "a/b", "..", "", "."] { check(!QoLSafePath.isPlainName(bad), "state name refused: \(bad)") }
        // uploads
        let types = ["gba", "sav", "zip"]
        check(QoLUpload.fileName("Pokemon.gba", allowed: types) == "Pokemon.gba", "upload name")
        check(QoLUpload.fileName("SAVE.SAV", allowed: types) == "SAVE.SAV", "upload type in capitals")
        check(QoLUpload.fileName("../../../Documents/Datas/Pokemon.gba", allowed: types) == "Pokemon.gba", "folders dropped from an upload's name")
        check(QoLUpload.fileName("C:\\Games\\Pokemon.gba", allowed: types) == "Pokemon.gba", "Windows folders dropped")
        for bad in ["evil.realm", "..", "../", ".hidden.gba", "", "gba"] { check(QoLUpload.fileName(bad, allowed: types) == nil, "upload refused: \(bad)") }
        check(!QoLUpload.isFromAnotherSite(origin: "http://192.168.1.5:6969", host: "192.168.1.5:6969"), "Manic's own page may upload")
        check(!QoLUpload.isFromAnotherSite(origin: nil, host: "192.168.1.5:6969"), "tools without Origin may (they still need the code)")
        for other in ["https://evil.example", "null", "http://192.168.1.5", "http://192.168.1.5:6969.evil.example"] {
            check(QoLUpload.isFromAnotherSite(origin: other, host: "192.168.1.5:6969"), "another site refused: \(other)")
        }
        let codes = Set((0..<50).map { _ in QoLUpload.newCode() })
        check(codes.count > 45 && codes.allSatisfy { $0.count == 8 && $0.allSatisfy(\.isNumber) }, "8-digit codes that differ")
        // backups
        let extras = try JSONSerialization.data(withJSONObject: ["achievementsUser": "{\"password\":\"hunter2\",\"token\":\"tok123\"}",
                                                                 "steamGridDBAPIKey": "key456", "nickname": "Dave", "rumble": true])
        let clean = QoLSignIns.removing(["achievementsUser", "steamGridDBAPIKey"], from: extras)!
        let text = String(decoding: clean, as: UTF8.self)
        check(!text.contains("hunter2") && !text.contains("tok123") && !text.contains("key456"), "sign-ins removed from backup settings")
        check(text.contains("Dave") && text.contains("rumble"), "other settings kept")
        check(QoLSignIns.removing(["a"], from: Data("not json".utf8)) == nil, "unreadable settings are left out")
        // cheat site
        for good in ["https://gamehacking.org/game/123", "https://www.gamehacking.org/game/1"] {
            check(QoLSite.isPage(URL(string: good), of: "gamehacking.org"), "cheat site: \(good)")
        }
        for bad in ["https://gamehacking.org.evil.example/game/1", "https://notgamehacking.org/game/1", "http://gamehacking.org/game/1"] {
            check(!QoLSite.isPage(URL(string: bad), of: "gamehacking.org"), "not the cheat site: \(bad)")
        }
        exit(failed ? 1 : 0)
    }
}
