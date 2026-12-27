// Tests the app's QoLUnpacker.swift. Built and run by run.sh.
import Foundation
import PLzmaSDK
import ZIPFoundation
setbuf(stdout, nil)
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let fm = FileManager.default
var bad = 0
func check(_ ok: Bool, _ n: String) { print(ok ? "ok   \(n)" : "FAIL \(n)"); if !ok { bad += 1 } }
func un(_ a: [URL], _ p: ((Double) -> Void)? = nil) -> [QoLUnpacker.Outcome] {
    QoLUnpacker.unpack(a, to: dir.appendingPathComponent("out"), wanted: { ["gba","nds","sav","md"].contains(($0.lowercased() as NSString).pathExtension) },
                       target: { FileManager.safeUnpackURL(base: $0, entryPath: $1) }, progress: p)
}
func same(_ a: URL, _ b: URL) -> Bool { fm.contentsEqual(atPath: a.path, andPath: b.path) }
let ext = ["7z", "zip"]
for i in 1...3 {
    let u = dir.appendingPathComponent("game\(i).7z"); try? fm.removeItem(at: u)
    let enc = try Encoder(stream: OutStream(path: Path(u.path)), fileType: .sevenZ, method: .LZMA2)
    try enc.setCompressionLevel(5); try enc.add(path: Path(dir.appendingPathComponent("game\(i).gba").path)); _ = try enc.open(); _ = try enc.compress()
}
for e in ext {
    for n in [1, 3] {
        let list = (1...n).map { dir.appendingPathComponent("game\($0).\(e)") }
        let s = Date(); var last = 0.0, steps = 0; let l = NSLock()
        let r = un(list) { v in l.lock(); last = max(last, v); steps += 1; l.unlock() }
        print(String(format: "%6.2fs  %d .%@ (16 MB each), %d progress steps", Date().timeIntervalSince(s), n, e, steps))
        check(r.count == n && r.allSatisfy { $0.error == nil && $0.files.count == 1 }, "\(n) .\(e): every game unpacked")
        check((1...n).allSatisfy { r[$0-1].files.first.map { f in same(f, dir.appendingPathComponent(f.lastPathComponent)) } ?? false }, "\(n) .\(e): bytes identical")
        check(last > 0.999, "\(n) .\(e): progress reaches 100%")
        try? fm.removeItem(at: dir.appendingPathComponent("out"))
    }
}
// small archives: txt, same names, broken, traversal, many
let w = dir.appendingPathComponent("small"); try? fm.removeItem(at: w); try fm.createDirectory(at: w, withIntermediateDirectories: true)
func make7z(_ n: String, _ files: [(String, Data)]) throws -> URL {
    let u = w.appendingPathComponent(n); let enc = try Encoder(stream: OutStream(path: Path(u.path)), fileType: .sevenZ, method: .LZMA2)
    try enc.setCompressionLevel(1); try enc.setShouldCreateSolidArchive(true)
    for (i, f) in files.enumerated() { let t = w.appendingPathComponent("src-\(n)-\(i)"); try f.1.write(to: t); try enc.add(path: Path(t.path), mode: .followSymlinks, archivePath: Path(f.0)) }
    _ = try enc.open(); _ = try enc.compress(); return u
}
func makeZip(_ n: String, _ files: [(String, Data)]) throws -> URL {
    let u = w.appendingPathComponent(n); let a = try Archive(url: u, accessMode: .create, pathEncoding: nil)
    for f in files { try a.addEntry(with: f.0, type: .file, uncompressedSize: Int64(f.1.count), compressionMethod: .deflate) { p, s in f.1.subdata(in: Int(p)..<Int(p)+s) } }
    return u
}
let rom = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }), rom2 = Data(rom.reversed())
for (e, make) in [("7z", make7z), ("zip", makeZip)] {
    let mixed = try make("mixed.\(e)", [("Zelda/readme.txt", Data("hi".utf8)), ("Zelda/game.gba", rom), ("Zelda/README.md", Data("x".utf8)), ("Zelda/game.sav", rom2), ("Zelda/box.png", rom)])
    let r = un([mixed])
    check(r[0].error == nil && r[0].files.map(\.lastPathComponent) == ["game.gba", "game.sav"], ".\(e): txt, readme and pictures ignored, game and save kept")
    check((try? Data(contentsOf: r[0].files[1])) == rom2, ".\(e): second file in one pass is right")
    let a = try make("a.\(e)", [("rom.gba", rom)]), b = try make("b.\(e)", [("rom.gba", rom2)])
    let two = un([a, b])
    check((try? Data(contentsOf: two[0].files[0])) == rom && (try? Data(contentsOf: two[1].files[0])) == rom2, ".\(e): same name in two archives, both kept")
    let broken = w.appendingPathComponent("broken.\(e)"); try Data((0..<9000).map { UInt8(truncatingIfNeeded: $0) }).write(to: broken)
    var hurt = try Data(contentsOf: a); let mid = hurt.count / 3; for i in 0..<40 { hurt[mid + i] ^= 0x5A }
    let damaged = w.appendingPathComponent("damaged.\(e)"); try hurt.write(to: damaged)
    let m = un([a, broken, damaged, b])
    check(m.map { $0.error == nil } == [true, false, false, true] && m[1].files.isEmpty && m[2].files.isEmpty, ".\(e): broken archives reported, the others still unpacked")
    let only = un([try make("only.\(e)", [("notes.txt", rom)])]); check(only[0].files.isEmpty && only[0].error == nil, ".\(e): only a txt: nothing to import, no error")
    let evil = un([try make("evil.\(e)", [("../../evil.gba", rom), ("good.gba", rom)])])
    check(!evil[0].files.contains { $0.lastPathComponent == "evil.gba" } && !fm.fileExists(atPath: dir.appendingPathComponent("evil.gba").path) && !fm.fileExists(atPath: dir.appendingPathComponent("out/evil.gba").path), ".\(e): ../ name can't get out")
    let many = try (0..<60).map { try make("m\($0).\(e)", [("g\($0).gba", rom), ("t.txt", rom2)]) }
    let mr = un(many); check(mr.count == 60 && mr.enumerated().allSatisfy { $0.element.files.first?.lastPathComponent == "g\($0.offset).gba" }, ".\(e): 60 archives at once, all there, in order")
}
check(un([]).isEmpty, "no archives: nothing")
let old = dir.appendingPathComponent("out/\(UUID().uuidString)"); try fm.createDirectory(at: old, withIntermediateDirectories: true)
try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: old.path)
let n0 = try fm.contentsOfDirectory(atPath: dir.appendingPathComponent("out").path).count
QoLUnpacker.removeOldFolders(in: dir.appendingPathComponent("out"))
let n1 = try fm.contentsOfDirectory(atPath: dir.appendingPathComponent("out").path).count
check(!fm.fileExists(atPath: old.path) && n1 == n0 - 1, "old folders removed, new ones kept")
try? fm.removeItem(at: dir.appendingPathComponent("out")); try? fm.removeItem(at: w)
print(bad == 0 ? "OK: unpack tests passed" : "FAILED: \(bad)"); exit(bad == 0 ? 0 : 1)
