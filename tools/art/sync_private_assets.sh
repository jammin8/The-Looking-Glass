#!/usr/bin/env bash
set -euo pipefail
PRIV="$(cd "${1:?path to private checkout}" && pwd -P)"
DOG="${2:-thunder}"
[[ "$DOG" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]] || { echo "Invalid dog directory"; exit 1; }
ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
RES="$ROOT/App/Resources"
ROOMS="$PRIV/rooms-packaged"
SPRITES="$PRIV/dogs-packaged/$DOG"
for d in "$ROOT/App" "$RES" "$RES/Rooms" "$RES/Dogs" "$RES/Dogs/$DOG" "$PRIV/dogs-packaged" "$ROOMS" "$SPRITES"; do
  [[ ! -L "$d" ]] || { echo "Refusing symbolic link"; exit 1; }
done
for d in "$RES/Rooms" "$RES/Dogs"; do
  git -C "$ROOT" check-ignore -q "$d/" || { echo "Destination must be ignored"; exit 1; }
done
[[ -d "$ROOMS/winter-hall" && -d "$SPRITES" && -z "$(find "$ROOMS" "$SPRITES" -type l -print -quit)" ]]
[[ -n "$(find "$SPRITES" -type f -name '*.png' -print -quit)" ]]
if [[ "$DOG" == thunder ]]; then
  for pose in rest_loaf rest_loaf_blink walk_right_01 walk_right_02 walk_right_03 sit_window; do
    [[ -s "$SPRITES/thunder_$pose.png" ]] || { echo "Missing pose $pose"; exit 1; }
  done
fi
mkdir -p "$RES/Dogs"
stage="$(mktemp -d "$RES/Dogs/.sync.XXXXXXXX")"
cleanup() {
  if [[ -d "$stage/oldRooms" && ! -e "$RES/Rooms" ]]; then mv "$stage/oldRooms" "$RES/Rooms"; fi
  if [[ -d "$stage/oldDog" && ! -e "$RES/Dogs/$DOG" ]]; then mv "$stage/oldDog" "$RES/Dogs/$DOG"; fi
  rm -rf "$stage"
}
trap cleanup EXIT
mkdir "$stage/Rooms" "$stage/Dog"
rsync -a "$ROOMS/" "$stage/Rooms/"
rsync -a "$SPRITES/" "$stage/Dog/"
if [[ "${SKIP_ASTC:-0}" != 1 ]]; then
  packdirs=("$stage/Dog" "$stage/Rooms")
  for room in "$stage"/Rooms/*/; do
    for o in portrait landscape; do if [[ -d "$room$o" ]]; then packdirs+=("$room$o"); fi; done
  done
  "$ROOT/tools/art/pack_astc.sh" "${packdirs[@]}"
  find "$stage/Rooms" -name '*.ktx' | while read -r k; do rm -f "${k%.ktx}.png"; done
fi
python3 "$ROOT/tools/art/validate_room_pack.py" "$stage/Rooms/winter-hall"
if [[ -d "$RES/Rooms" ]]; then mv "$RES/Rooms" "$stage/oldRooms"; fi
if [[ -d "$RES/Dogs/$DOG" ]]; then mv "$RES/Dogs/$DOG" "$stage/oldDog"; fi
mv "$stage/Rooms" "$RES/Rooms"
mv "$stage/Dog" "$RES/Dogs/$DOG"
git -C "$ROOT" status --short -- App/Resources
