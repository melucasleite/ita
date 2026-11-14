#!/bin/sh
# Copy generated sprites from assets/generated into the app's asset catalog.
#   tools/art/import_assets.sh
# Where a job produced several candidates, the chosen one is named here.
set -e
cd "$(dirname "$0")/../.."
CATALOG=App/Resources/Assets.xcassets

add() { # add <source file, in assets/generated unless it has a folder> <asset name>
  case "$1" in */*) source="assets/$1" ;; *) source="assets/generated/$1" ;; esac
  [ -f "$source" ] || { echo "missing: $1"; return; }
  mkdir -p "$CATALOG/$2.imageset"
  cp "$source" "$CATALOG/$2.imageset/$2.png"
  cat > "$CATALOG/$2.imageset/Contents.json" <<JSON
{
  "images": [{ "filename": "$2.png", "idiom": "universal", "scale": "1x" }],
  "info": { "author": "xcode", "version": 1 },
  "properties": { "preserves-vector-representation": false }
}
JSON
}

for outfit in dress_sun overalls dress_harvest dress_festival; do
  for pose in stand happy; do add "mika_${outfit}_${pose}.png" "mika_${outfit}_${pose}"; done
done

# Ita's body and the farm for each evolution after the first (stages 1 to 4).
for stage in 1 2 3 4; do
  for pose in stand happy; do
    add "stages/s${stage}_${pose}_1.png" "mika_s${stage}_${pose}"
    for outfit in dress_sun overalls dress_harvest dress_festival; do
      add "stages/s${stage}_${outfit}_${pose}.png" "mika_s${stage}_${outfit}_${pose}"
    done
  done
  add "farm_stages/farm_s${stage}.png" "farm_background_s${stage}"
done
# The golden happy pose was redrawn from the Harvest Queen so the gown and hair match.
add stages/s4_happy_long_1.png mika_s4_happy

for pet in chicken cat cow puppy; do add "pet_$pet.png" "pet_$pet"; done
for piece in flowerbed veg_patch apple_tree pond windmill; do add "farm_$piece.png" "farm_$piece"; done
echo "Imported into $CATALOG"
