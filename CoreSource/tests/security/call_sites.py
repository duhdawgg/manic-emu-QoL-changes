#!/usr/bin/env python3
"""Checks that the app's code uses the guards in QoLSafety.swift everywhere names or paths from outside
reach a file operation, and that settings stay safe. Reads the source; ROOT=<folder> checks another copy."""
import glob, os, plistlib, re, sys
ROOT = os.environ.get("ROOT") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../..")
SRC = os.path.join(ROOT, "ManicEmu/ManicEmu/Sources")
fail = 0
def read(path):
    try: return open(os.path.join(ROOT, path), encoding="utf-8").read()
    except FileNotFoundError: return ""
def code(path):  # without // comments
    return re.sub(r"(?m)(^|\s)//.*$", "", read(path))
def check(ok, what):
    global fail
    print("ok  " if ok else "FAIL", what); fail |= not ok
def function(text, start):  # from `start` to the next declaration at the same or a lower indent
    i = text.find(start)
    if i < 0: return ""
    indent = len(text[text.rfind("\n", 0, i) + 1:i])
    m = re.compile(r"\n {0,%d}\}" % indent).search(text, i)
    return text[i:m.end()] if m else text[i:]
S = "ManicEmu/ManicEmu/Sources/"

print("1. Archives")
t = code(S + "Tools/Others/FilesImporter.swift")
#zip and 7z game imports share one call now (QoLUnpacker's target)
check(t.count("FileManager.safeUnpackURL(") >= 6, "zip, 7z, rar, 3DS save and PSP save imports use safeUnpackURL (run.sh tries the function itself)")
check("target: { FileManager.safeUnpackURL(base: $0, entryPath: $1) }" in t, "QoLUnpacker gets safeUnpackURL from the import")
u = code(S + "Tools/QoLWidget/QoLUnpacker.swift")
check(u.count("let url = target(folder.path, ") == 2 and u.count(".extract(") == 2, "QoLUnpacker: both the 7z and the zip path check every name")
check(not re.search(r"extract\(entry, to: URL\(fileURLWithPath", t), "no entry unpacked to a path that wasn't checked")

print("2. In-game web requests")
t = read("Dependencies/Libretro/libretro-common/net/net_socket_ssl_mbed.c")
check("MBEDTLS_SSL_VERIFY_REQUIRED" in t and "MBEDTLS_SSL_VERIFY_OPTIONAL)" not in t, "certificates are required (tls_check.py tries it)")

print("3. Wi-Fi import")
t = code(S + "Tools/Others/WebServer.swift")
check("GCDWebServerOption_AuthenticationMethod" in t and "GCDWebServerOption_AuthenticationAccounts" in t, "the server asks for a name and code")
check("start(withPort" not in t, "no start without sign-in")
check('path: "/upload"' in t and t.find('path: "/upload"') > t.find("GCDWebUploader(uploadDirectory"), "our /upload handler is added after the library's (last added wins)")
u = function(t, "private func receiveUpload")
check("QoLUpload.isFromAnotherSite(" in u and "QoLUpload.fileName(" in u and u.find("QoLUpload.fileName(") < u.find("removeItem"), "site and name are checked before any file is touched")
check(code(S + "Business/Import/Views/ImportServiceListView.swift").count("showSignIn()") >= 2, "the code is shown when it's turned on and on a tap")

print("4. Backups")
t = code(S + "Tools/Others/ShareManager.swift")
check("writeCopyWithoutSignIns(" in t and "writeCopy(toFile" not in t, "the backup's library copy has no sign-ins")
f = function(code(S + "Tools/QoLWidget/QoLDatabaseSafety.swift"), "static func writeCopyWithoutSignIns")
check(all(x in f for x in ("achievementsUser", "steamGridDBAPIKey", "service.token = nil", "service.refreshToken = nil", "service.password = nil")), "every stored sign-in is cleared")
check(f.count("writeCopy(toFile") == 2, "written twice, so deleted values aren't left in the file")
keys = [k for k in re.findall(r"case (\w+)", code(S + "Business/Common/Models/ExtraKey.swift")) if re.search(r"(?i)token|password|secret|apikey|achievementsUser$", k)]
check(keys and all(k in f for k in keys), f"no secret-looking setting missed ({', '.join(keys)})")

print("5. Links from other apps and web pages")
t = code(S + "Base/ApplicationSceneDelegate.swift")
check("processGames(" not in t, "a link can't add games to the library")
t = code(S + "Business/Games/Models/GameOptionPerform.swift")
check(re.search(r"else if game\.gameType\.externalType \{\s*\} else if !game\.isUrlGame, game\.isRomExtsts", t), "deleting another emulator's game never deletes a file")
t = code("Dependencies/IceCream/IceCream/Classes/CreamAsset.swift")
check(t.count("guard isSafeID(objectID) else { return nil }") == 2, "asset files can't be written outside their folder")

print("6. Restore Backup")
f = function(code(S + "Tools/QoLWidget/QoLRestoreBackup.swift"), "private static func addState")
check("QoLSafePath.isPlainName(name)" in f and f.find("isPlainName") < f.find("CreamAsset.create"), "state names from the zip are checked before use")

print("8. Build workflows")
for path in sorted(glob.glob(os.path.join(ROOT, ".github/workflows/*.yml"))):
    t = open(path).read(); n = os.path.basename(path)
    uses = re.findall(r"uses:\s*(\S+)", t)
    check(uses and all(re.search(r"@[0-9a-f]{40}$", u) for u in uses), f"{n}: every action pinned to a commit")
    check(not re.search(r"git clone[^\n]*--branch", t), f"{n}: nothing downloaded by a movable tag")
    check(re.search(r"\n  check:\n    permissions: \{\}\n", t), f"{n}: the check job has no write access")

print("9. Cheat site")
t = code(S + "Business/CheatCode/Views/GamehackingView.swift")
check("QoLSite.isPage(" in t and '.contains("gamehacking.org")' not in t, "the whole host name is compared")

print("10. Permissions")
info = plistlib.load(open(os.path.join(ROOT, "ManicEmu/ManicEmu/Resources/Info.plist"), "rb"))
check("NSAppTransportSecurity" not in info, "no sites allowed without encryption")
check("fetch" not in info["UIBackgroundModes"], "no unused background fetch")
sys.exit(fail)
