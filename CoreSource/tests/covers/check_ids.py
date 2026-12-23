# ROM-based cover checks: game codes / CRCs / GB titles -> the box QoLHackCover would pick.
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from match import candidates
root = sys.argv[1]; B = os.path.join(root, "System.core/BoxArts")
def load(repo):
    boxes = [l for l in open(f"{B}/{repo}.txt", encoding="utf-8").read().split("\n") if l]
    ids = [l.split("\t") for l in open(f"{B}/{repo}.ids.txt", encoding="utf-8").read().split("\n") if l]
    assert all(len(r) == 3 for r in ids)
    return boxes, ids
def rank(n):
    l = n.lower()
    if any(x in l for x in ("(demo", "(kiosk", "(beta", "(proto")): return 9
    return 0 if "usa" in l else 1 if "world" in l else 2 if "europe" in l else 3
def box_for_names(names, boxes):
    for n in sorted(names, key=rank):   # Python's sort is stable, like Swift's sorted(by:) here in practice
        r = candidates(n, boxes)
        if r: return r[0][0]
    return None
R = {"gba": "Nintendo_-_Game_Boy_Advance", "ds": "Nintendo_-_Nintendo_DS", "3ds": "Nintendo_-_Nintendo_3DS",
     "gbc": "Nintendo_-_Game_Boy_Color", "gb": "Nintendo_-_Game_Boy"}
D = {k: load(v) for k, v in R.items()}
fails = 0
def check(label, got, want):
    global fails
    ok = got == want
    if not ok: fails += 1
    print(("ok  " if ok else "FAIL"), label, "->", got, "" if ok else f"(want {want})")
for s, code, want in [("gba", "BPRE", "Pokemon - FireRed Version (USA, Europe).png"), ("gba", "BPEE", "Pokemon - Emerald Version (USA, Europe).png"),
                      ("gba", "BPGE", "Pokemon - LeafGreen Version (USA, Europe).png"), ("ds", "CPUE", "Pokemon - Platinum Version (USA).png"),
                      ("ds", "IPKE", "Pokemon - HeartGold Version (USA).png"), ("ds", "IREO", "Pokemon - Black Version 2 (USA, Europe) (NDSi Enhanced).png"), ("ds", "IRBO", "Pokemon - Black Version (USA, Europe) (NDSi Enhanced).png"),
                      ("3ds", "EKJE", "Pokemon X (USA).png"), ("3ds", "ECRE", "Pokemon Omega Ruby (USA).png"), ("3ds", "ECLE", "Pokemon Alpha Sapphire (USA).png")]:
    boxes, ids = D[s]
    check(f"{s} code {code}", box_for_names([r[2] for r in ids if r[0] == code], boxes), want)
for s, crc, want in [("gba", "DD88761C", "Pokemon - FireRed Version (USA, Europe).png"), ("gbc", "6BDE3C3E", "Pokemon - Gold Version (USA, Europe) (SGB Enhanced) (GB Compatible).png")]:
    boxes, ids = D[s]
    check(f"{s} crc {crc}", box_for_names([r[2] for r in ids if r[1] == crc], boxes), want)
for s, title, want in [("gb", "POKEMON RED", "Pokemon - Red Version (USA, Europe) (SGB Enhanced).png"), ("gb", "POKEMON BLUE", "Pokemon - Blue Version (USA, Europe) (SGB Enhanced).png"),
                       ("gbc", "POKEMON YELLOW", None), ("gb", "POKEMON YELLOW", None)]:
    boxes, _ = D[s]
    r = candidates(title, boxes); check(f"{s} title {title}", r[0][0] if r else None, want)
print("ROM ID checks:", "all passed" if not fails else f"{fails} failed")
sys.exit(1 if fails else 0)
