# Pokémon hack fallback (QoLHackCover.pokemonBaseBox): reads the version table from the Swift, checks every
# box file is in the bundled lists, and runs a Python twin of the matching on real hack names.
import re, sys, unicodedata, os
root = sys.argv[1]
swift = open(os.path.join(root, "ManicEmu/ManicEmu/Sources/Tools/Others/OnlineCoverManager.swift")).read()
block = swift[swift.index("pokemonVersions: [GameType"):swift.index("static func pokemonBaseBox")]
repos = {"gb": "Nintendo_-_Game_Boy", "gbc": "Nintendo_-_Game_Boy_Color", "gba": "Nintendo_-_Game_Boy_Advance",
         "ds": "Nintendo_-_Nintendo_DS", "_3ds": "Nintendo_-_Nintendo_3DS"}
table = {}
for sysname, body in re.findall(r"\.(\w+): \[(.*?)\]", block, re.S):
    table[sysname] = re.findall(r'\("([^"]+)", (true|false), "([^"]+)"\)', body)
assert set(table) == set(repos), table.keys()
for s, rows in table.items():
    names = set(open(os.path.join(root, "System.core/BoxArts", repos[s] + ".txt")).read().split("\n"))
    for key, whole, f in rows:
        assert f in names, (s, f)

def fold(t): return unicodedata.normalize("NFKD", t).encode("ascii", "ignore").decode()
def spaced(t):
    out, prev = "", None
    for ch in fold(t):
        if prev and ((prev.islower() and ch.isupper()) or (prev.isalpha() and ch.isdigit()) or (prev.isdigit() and ch.isalpha())): out += " "
        out += ch.lower() if ch.isascii() and ch.isalnum() else " "
        prev = ch
    return " " + " ".join(out.split()) + " "
def base(texts, title, s):
    s = "gb" if s == "chm" else s
    compact = ["".join(c for c in fold(t).lower() if c.isascii() and c.isalnum()) for t in texts]
    sp = [spaced(t) for t in texts]
    if not (any("poke" in c or "pkmn" in c for c in compact) or (title and title[:2] in ("PK", "PM"))): return None
    for key, whole, f in table[s]:
        if (any(f" {key} " in x for x in sp) if whole == "true" else any(key in c for c in compact)): return f
    return None

cases = [  # (names (+ the header title, as the Swift adds it), header title, system, expected box or None)
    (["polishedcrystal-3.2.3", "polishedcrystal-3.2.3", "PKPCRYSTAL"], "PKPCRYSTAL", "gbc", "Pokemon - Crystal Version (USA).png"),
    (["Pokemon Prism", "PM CRYSTAL"], "PM CRYSTAL", "gbc", "Pokemon - Crystal Version (USA).png"),
    (["Crystalis Redux"], "CRYSTALIS", "gbc", None),
    (["Pokémon Radical Red"], None, "gba", None),  # header code BPRE covers it (step 2),
    (["Pokemon Unbound (FireRed)"], None, "gba", "Pokemon - FireRed Version (USA).png"),
    (["PokemonBlack2Redux"], None, "ds", "Pokemon - Black Version 2 (USA, Europe) (NDSi Enhanced).png"),
    (["Pokemon Blaze Black 2"], None, "ds", "Pokemon - Black Version 2 (USA, Europe) (NDSi Enhanced).png"),
    (["Pokemon Following Platinum"], None, "ds", "Pokemon - Platinum Version (USA).png"),
    (["Pokemon Mystery Dungeon Explorers"], None, "ds", None),
    (["Pokemon Shredded"], None, "gb", None),
    (["Pokemon Red++"], None, "gb", "Pokemon - Red Version (USA, Europe) (SGB Enhanced).png"),
    (["Pokemon Rising Ruby"], None, "_3ds", None),
    (["Pokemon Rising Omega Ruby"], None, "_3ds", "Pokemon Omega Ruby (USA).png"),
    (["Pokemon Ultra Sun Hack"], None, "_3ds", "Pokemon Ultra Sun (USA) (En,Ja,Fr,De,Es,It,Zh,Ko).png"),
    (["Super Mario Red"], None, "gb", None),
]
bad = 0
for texts, title, s, want in cases:
    got = base(texts, title, s)
    if got != want: bad += 1; print("FAIL", texts, s, got, "want", want)
print(f"Pokemon hack fallback: {len(cases) - bad}/{len(cases)} cases, {sum(map(len, table.values()))} boxes in the lists")
sys.exit(1 if bad else 0)
