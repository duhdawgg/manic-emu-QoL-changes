# Python twin of QoLHackCover.bannerTitle / titleLines (the name on a ROM hack's framed cover).
import re, sys, unicodedata
FRANCHISE = {"POKEMON", "ZELDA", "MARIO", "KIRBY", "METROID"}
def banner_title(name):
    t = name.replace("_", " ")
    t = re.sub(r"\([^)]*\)|\[[^\]]*\]", " ", t)
    t = re.sub(r"^\s*\d{3,5}\s*-\s*", "", t)
    t = re.sub(r"\s+v\d+(\.\d+)*[a-z]?\s*$", "", t, flags=re.I)
    t = re.sub(r"\s+", " ", t).strip()
    return t or name
def lines(title):
    w = title.upper().split()
    if len(w) <= 1: return (None, w[0] if w else title.upper(), False)
    f = "".join(c for c in unicodedata.normalize("NFKD", w[0]) if not unicodedata.combining(c))
    if f in FRANCHISE: return (w[0], " ".join(w[1:]), True)
    h = (len(w) + 1) // 2
    return (" ".join(w[:h]), " ".join(w[h:]), False)
cases = [("Pokemon Unbound (v2.1.1)", ("POKEMON", "UNBOUND", True)),
         ("0123 - Pokemon Gaia v3.2", ("POKEMON", "GAIA", True)),
         ("Pokemon_Radical_Red", ("POKEMON", "RADICAL RED", True)),
         ("Pokémon Clover [Hack]", ("POKÉMON", "CLOVER", True)),
         ("Renegade Platinum", ("RENEGADE", "PLATINUM", False)),
         ("Blaze Black 2 Redux", ("BLAZE BLACK", "2 REDUX", False)),
         ("Kaizo", (None, "KAIZO", False))]
fails = 0
for name, want in cases:
    got = lines(banner_title(name))
    if got != want: fails += 1; print("FAIL", name, got, want)
print(f"banner titles: {len(cases)-fails}/{len(cases)} as expected"); sys.exit(1 if fails else 0)
