#!/bin/bash
# Cover art checks (QoL build): bundled name lists, the matcher (Python twin of CoverNameMatch),
# that the Swift code still has the rules the twin has, and (if online) that GitHub serves the covers.
set -e
cd "$(dirname "$0")"
ROOT="$(cd ../../.. && pwd)"
SWIFT="$ROOT/ManicEmu/ManicEmu/Sources/Tools/Others/OnlineCoverManager.swift"
python3 -I check.py "$ROOT"
python3 -I check_ids.py "$ROOT"
python3 -I banner.py
python3 -I pokemon.py "$ROOT"
for needle in 'fillerWords: Set<String> = \["the", "version"\]' \
              'unwantedQualifiers: Set<String> = \["demo", "kiosk", "beta", "proto", "sample", "debug"\]' \
              'preferredRegions = \["usa", "world", "europe"\]' \
              'guard file.title.count > 1 else { return 0 }' \
              '\$0.count >= 3 && \$0.allSatisfy' \
              'folding(options: .diacriticInsensitive' \
              'imageRoot = "https://raw.githubusercontent.com/libretro-thumbnails"' \
              'if let repo = QoLBoxArts.repo(for: coverMatch.gameType)'; do
  grep -q -- "$needle" "$SWIFT" || { echo "FAIL: OnlineCoverManager.swift lacks: $needle"; exit 1; }
done
for needle in 'QoLHackCover.coverFromRom(gameID: coverMatch.gameID' 'franchiseWords: Set<String> = \["POKEMON", "ZELDA", "MARIO", "KIRBY", "METROID"\]' \
              'size.int64Value <= 512 \* 1024 \* 1024' 'readBytes(handle, at: 0xAC, count: 4)' 'readBytes(handle, at: 0x0C, count: 4)' 'ncch + 0x150'; do
  grep -q -- "$needle" "$SWIFT" || { echo "FAIL: OnlineCoverManager.swift lacks: $needle"; exit 1; }
done
grep -q 'QoLHackCover.redrawAfterRename(game: self.game)' "$ROOT/ManicEmu/ManicEmu/Sources/Business/GameInfo/VIews/GameInfoDetailView.swift" || { echo "FAIL: rename redraw missing"; exit 1; }
grep -q 'QoLBoxArts.migrateStoredCoverURLs()' "$ROOT/ManicEmu/ManicEmu/Sources/Tools/Others/Database.swift" || { echo "FAIL: launch migration missing"; exit 1; }
echo "Swift rules present"
if [ "${COVERS_ONLINE:-1}" = 1 ]; then
  ok=0; n=0
  for f in "Nintendo_-_Nintendo_3DS|Pokemon X (USA).png" "Nintendo_-_Nintendo_DS|Pokemon Mystery Dungeon - Blue Rescue Team (USA).png" \
           "Nintendo_-_Nintendo_DS|Call of Atlantis (Europe) (En,Fr,De,Es,It,Nl).png" "Nintendo_-_Game_Boy_Advance|Pokemon - FireRed Version (USA).png" \
           "Nintendo_-_Game_Boy_Color|Legend of Zelda, The - Link's Awakening DX (USA, Europe) (SGB Enhanced) (GB Compatible).png" \
           "Nintendo_-_Game_Boy|Kirby's Dream Land (USA, Europe).png" \
           "Nintendo_-_Nintendo_3DS|$(awk -F'\t' '$1 ~ /3DS/ {print $3; exit}' "$ROOT/System.core/BoxArts/links.txt")"; do
    repo="${f%%|*}"; name="${f#*|}"
    rev=$(sed -n "s/^ *\"$repo\": \"\([0-9a-f]\{40\}\)\",/\1/p" "$SWIFT")
    [ -n "$rev" ] || { echo "FAIL: no pinned commit for $repo"; exit 1; }
    enc=$(python3 -I -c "import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=\"!\$&'()*+,;=:@-._~\"))" "$name")
    code=$(curl -s -o /dev/null -w "%{http_code}" "https://raw.githubusercontent.com/libretro-thumbnails/$repo/$rev/Named_Boxarts/$enc" || true)
    n=$((n+1)); [ "$code" = 200 ] && ok=$((ok+1)) || echo "  $code $repo/$name"
  done
  echo "$ok/$n covers served by GitHub"
  [ "$ok" = "$n" ]
fi
echo "ALL COVER CHECKS PASSED"
