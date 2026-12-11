#!/usr/bin/env bash
set -euo pipefail
PRIV="${1:?path to LookingGlass-Private checkout}"; DOG="${2:-thunder}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; RES="$ROOT/App/Resources"
for d in "$RES/Rooms" "$RES/Dogs"; do
  git -C "$ROOT" check-ignore -q "$d/" || { echo "refusing: $d is not gitignored"; exit 1; }
done
mkdir -p "$RES/Rooms" "$RES/Dogs/$DOG"
rsync -a --delete "$PRIV/rooms-packaged/" "$RES/Rooms/"
rsync -a --delete "$PRIV/dogs-packaged/$DOG/" "$RES/Dogs/$DOG/"
if [ "${SKIP_ASTC:-0}" != 1 ]; then
  packdirs=("$RES/Dogs/$DOG")
  for room in "$RES"/Rooms/*/; do
    for o in portrait landscape; do if [ -d "$room$o" ]; then packdirs+=("$room$o"); fi; done
  done
  "$ROOT/tools/art/pack_astc.sh" "${packdirs[@]}"
  find "$RES/Rooms" -name '*.ktx' | while read -r k; do rm -f "${k%.ktx}.png"; done
fi
git -C "$ROOT" status --short -- App/Resources
echo "synced rooms + Dogs/$DOG into $RES"
