# Cover matching checks: real ROM-style names against the bundled lists in System.core/BoxArts.
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from match import candidates
root = sys.argv[1]
L = {}
for sysname, repo in [("3ds","Nintendo_-_Nintendo_3DS"),("ds","Nintendo_-_Nintendo_DS"),("gba","Nintendo_-_Game_Boy_Advance"),("gbc","Nintendo_-_Game_Boy_Color"),("gb","Nintendo_-_Game_Boy")]:
    with open(os.path.join(root, "System.core/BoxArts", repo + ".txt"), encoding="utf-8") as f:
        L[sysname] = [l for l in f.read().split("\n") if l]
counts = {k: len(v) for k, v in L.items()}
assert counts == {"3ds": 2148, "ds": 7336, "gba": 5961, "gbc": 1524, "gb": 1647}, counts
expect = [
 ("3ds","Pokemon X (USA) (En,Ja,Fr,De,Es,It,Ko)","Pokemon X (USA) (En,Ja,Fr,De,Es,It,Ko).png"),
 ("3ds","Pokemon X","Pokemon X (USA).png"),
 ("3ds","Pokémon X","Pokemon X (USA).png"),
 ("3ds","0001 - Pokemon X (USA)","Pokemon X (USA).png"),
 ("3ds","Pokemon - Ultra Sun","Pokemon Ultra Sun (USA) (En,Ja,Fr,De,Es,It,Zh,Ko).png"),
 ("3ds","Zelda Ocarina of Time 3D","Legend of Zelda, The - Ocarina of Time 3D (USA) (En,Fr,Es).png"),
 ("3ds","Mario Kart 7","Mario Kart 7 (USA).png"),
 ("ds","Pokemon Platinum","Pokemon - Platinum Version (USA).png"),
 ("ds","Pokemon Mystery Dungeon Blue Rescue Team","Pokemon Mystery Dungeon - Blue Rescue Team (USA).png"),
 ("ds","PokemonHeartGold","Pokemon - HeartGold Version (USA).png"),
 ("ds","4787 - Pokemon - SoulSilver Version (USA)","Pokemon - SoulSilver Version (USA).png"),
 ("ds","Pokemon Black 2","Pokemon - Black Version 2 (USA, Europe) (NDSi Enhanced).png"),
 ("ds","Mario Kart DS","Mario Kart DS (USA) (En,Fr,De,Es,It).png"),
 ("ds","New Super Mario Bros","New Super Mario Bros. (USA).png"),
 ("gba","Pokemon Emerald","Pokemon - Emerald Version (USA, Europe).png"),
 ("gba","Pokemon - Fire Red Version","Pokemon - FireRed Version (USA).png"),
 ("gba","PokemonFireRed","Pokemon - FireRed Version (USA).png"),
 ("gba","Mario Kart Super Circuit","Mario Kart - Super Circuit (USA).png"),
 ("gbc","Pokemon Gold","Pokemon - Gold Version (USA, Europe) (SGB Enhanced) (GB Compatible).png"),
 ("gbc","Tetris DX","Tetris DX (World) (SGB Enhanced) (GB Compatible).png"),
 ("gbc","1942","1942 (USA, Europe).png"),
 ("gb","Pokemon Blue","Pokemon - Blue Version (USA, Europe) (SGB Enhanced).png"),
 ("gb","0001 - Tetris","Tetris (World) (Rev 1).png"),
 ("gb","Super Mario Land","Super Mario Land (World).png"),
]
none = [("gba","Pokemon Unbound"),("ds","Pokemon Renegade Platinum"),("3ds","Some Homebrew Game"),("gba","My Cool Hack (USA)")]
fails = 0
for s, q, want in expect:
    r = candidates(q, L[s]); got = r[0][0] if r else None
    if got != want: fails += 1; print(f"FAIL {s} {q!r}: got {got!r}, want {want!r}")
for s, q in none:
    r = candidates(q, L[s])
    if r: fails += 1; print(f"FAIL {s} {q!r}: should match nothing, got {r[0]!r}")
print(f"{len(expect)+len(none)-fails}/{len(expect)+len(none)} cover matches as expected")
sys.exit(1 if fails else 0)
