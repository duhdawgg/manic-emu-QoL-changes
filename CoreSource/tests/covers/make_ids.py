# Builds System.core/BoxArts/<repo>.ids.txt from libretro-database DAT files:
# one game per line, "<serial>\t<crc32>\t<No-Intro name>" (either code may be empty).
# Used by QoLHackCover to recognise a ROM by its CRC (a retail dump under another file name)
# or by the game code in its header (a ROM hack keeps its base game's code).
# Usage: make_ids.py <dir with the DATs> <repo root>
import re, sys, os
src, root = sys.argv[1], sys.argv[2]
SETS = [("Nintendo_-_Game_Boy_Advance", "Nintendo - Game Boy Advance-no-intro.dat"),
        ("Nintendo_-_Nintendo_DS", "Nintendo - Nintendo DS-no-intro.dat"),
        ("Nintendo_-_Game_Boy_Color", "Nintendo - Game Boy Color-no-intro.dat"),
        ("Nintendo_-_Game_Boy", "Nintendo - Game Boy-no-intro.dat"),
        ("Nintendo_-_Nintendo_3DS", "Nintendo - Nintendo 3DS-Nintendo - Nintendo 3DS.dat.dat")]
for repo, dat in SETS:
    text = open(os.path.join(src, dat), encoding="utf-8", errors="replace").read()
    rows, seen = [], set()
    for block in re.split(r"\ngame \(", text)[1:]:
        m = re.search(r'^\s*name "((?:[^"\\]|\\.)*)"', block, re.M)
        if not m: continue
        name = m.group(1)
        s = re.search(r'\bserial "([^"]*)"', block); serial = (s.group(1).strip() if s else "")
        c = re.search(r'\bcrc ([0-9A-Fa-f]{8})\b', block); crc = (c.group(1).upper() if c else "")
        if repo.endswith("3DS") and serial.startswith("CTR-"): serial = serial.split("-")[2] if serial.count("-") >= 2 else serial
        if not re.fullmatch(r"[A-Z0-9]{4}", serial or "x"): serial = ""
        if not (serial or crc): continue
        key = (serial, crc, name)
        if key in seen: continue
        seen.add(key); rows.append(f"{serial}\t{crc}\t{name}")
    out = os.path.join(root, "System.core/BoxArts", repo + ".ids.txt")
    open(out, "w", encoding="utf-8").write("\n".join(rows) + "\n")
    print(repo, len(rows), "rows,", sum(1 for r in rows if r.split("\t")[0]), "with codes,", sum(1 for r in rows if r.split("\t")[1]), "with crc")
