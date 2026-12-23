#!/usr/bin/env python3
"""Writes System.core/Cheats/<repo>.txt: the cheat files of libretro-database (cht/<system>/),
one name per line without ".cht", for the app's built-in cheat list (QoLCheatList.swift).
Usage: make_lists.py <libretro-database checkout> <System.core folder>"""
import os, sys
db, out = sys.argv[1], sys.argv[2]
systems = {
    "Nintendo_-_Nintendo_DS": "Nintendo - Nintendo DS",
    "Nintendo_-_Game_Boy_Advance": "Nintendo - Game Boy Advance",
    "Nintendo_-_Game_Boy_Color": "Nintendo - Game Boy Color",
    "Nintendo_-_Game_Boy": "Nintendo - Game Boy",
}
os.makedirs(os.path.join(out, "Cheats"), exist_ok=True)
for repo, folder in systems.items():
    names = sorted(f[:-4] for f in os.listdir(os.path.join(db, "cht", folder)) if f.endswith(".cht") and "\n" not in f)
    with open(os.path.join(out, "Cheats", repo + ".txt"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(names) + "\n")
    print(repo, len(names))
