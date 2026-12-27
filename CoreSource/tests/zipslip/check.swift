import Foundation
func safeUnpackURL(base: String, entryPath: String) -> URL? {
    let baseURL = URL(fileURLWithPath: base).standardizedFileURL
    let candidate = baseURL.appendingPathComponent(entryPath).standardizedFileURL
    var basePath = baseURL.path
    if !basePath.hasSuffix("/") { basePath += "/" }
    guard candidate.path == baseURL.path || candidate.path.hasPrefix(basePath) else { return nil }
    return candidate
}
let base = "/var/app/Documents/ZipWork"
let cases: [(String,Bool)] = [
  ("game.gba", true),                      // normal
  ("sub/folder/game.sav", true),           // nested normal
  ("sdmc/title/00040000/data.sav", true),  // 3DS normal
  ("../../../Documents/evil.sav", false),  // classic zip-slip
  ("sdmc/../../../../Library/Preferences/x.plist", false), // sdmc-prefix bypass
  ("/etc/passwd", true),                   // absolute entry is neutralized -> stays inside base (safe)
  ("a/../b.gba", true),                    // harmless interior ..
  ("../ZipWorkEvil/x.gba", false),         // sibling prefix trick
]
var fail = 0
for (p, wantInside) in cases {
    let got = safeUnpackURL(base: base, entryPath: p)
    let inside = (got != nil)
    let ok = inside == wantInside
    if !ok { fail += 1 }
    print("\(ok ? "PASS":"FAIL") inside=\(inside) want=\(wantInside)  \(p) -> \(got?.path ?? "REJECTED")")
}
print(fail == 0 ? "ALL PASS" : "\(fail) FAILED")
exit(fail == 0 ? 0 : 1)
