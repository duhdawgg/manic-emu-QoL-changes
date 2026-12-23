#!/usr/bin/env python3
"""Built-in cheat list checks: game names match the right cheat file (the cover matcher's Python
twin, match.py), and the .cht parser (a twin of QoLCheatList.parse) reads real files."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "covers"))
from match import candidates
ROOT = os.path.join(HERE, "..", "..", "..", "System.core", "Cheats")
def names(repo):
    return [l for l in open(os.path.join(ROOT, repo + ".txt"), encoding="utf-8").read().split("\n") if l]
cases = [
    ("Nintendo_-_Nintendo_DS", "Pokemon Mystery Dungeon - Blue Rescue Team (Europe) (En,Fr,De,Es,It)", "Pokemon Mystery Dungeon - Blue Rescue Team (Europe)"),
    ("Nintendo_-_Nintendo_DS", "Pokemon Platinum", "Pokemon - Platinum Version (USA)"),
    ("Nintendo_-_Nintendo_DS", "Pokemon - Platinum Version (USA)", "Pokemon - Platinum Version (USA)"),
    ("Nintendo_-_Game_Boy_Advance", "Pokemon FireRed", None),
    ("Nintendo_-_Game_Boy", "Pokemon Red", None),
]
fail = 0
for repo, query, want in cases:
    got = (candidates(query, names(repo)) or [None])[0]
    got = got[0] if isinstance(got, tuple) else got
    ok = (got == want) if want else got is not None
    print(("ok  " if ok else "FAIL"), repo, "|", query, "->", got)
    fail |= not ok
def parse(text):
    descs, codes = {}, {}
    for line in text.splitlines():
        if "=" not in line: continue
        k, v = line.split("=", 1); k = k.strip(); v = v.strip()
        if len(v) >= 2 and v[0] == '"' and v[-1] == '"': v = v[1:-1]
        if not k.startswith("cheat") or "_" not in k: continue
        idx, field = k[5:].split("_", 1)
        if not idx.isdigit(): continue
        (descs if field == "desc" else codes if field == "code" else {})[int(idx)] = v
    return [(descs.get(i) or f"Cheat {i+1}", codes[i].strip()) for i in sorted(codes) if codes[i].strip()]
db = sys.argv[1] if len(sys.argv) > 1 else None
if db:
    p = os.path.join(db, "cht", "Nintendo - Nintendo DS", "Pokemon Mystery Dungeon - Blue Rescue Team (Europe).cht")
    cheats = parse(open(p, encoding="utf-8").read())
    print(f"parsed {len(cheats)} cheats, e.g. {cheats[1]}")
    fail |= len(cheats) < 5
sys.exit(1 if fail else 0)
