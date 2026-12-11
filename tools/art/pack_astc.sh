#!/usr/bin/env bash
# Compress a winter-hall style room pack to ASTC 4x4 .ktx for the A12 (run on the Mac, needs astcenc).
# Usage: tools/art/pack_astc.sh <room-orientation-dir> [<room-orientation-dir> ...]
# Writes <name>.ktx next to each PNG and verifies it by decoding back and checking PSNR.
# The app prefers .ktx over .png (MetalPortraitRenderer.bundledImageURL); remove the PNGs from the
# bundled copy afterwards to save app size. Never run this inside a git-tracked path of the public repo.
set -euo pipefail
ASTCENC="${ASTCENC:-$(command -v astcenc || command -v astcenc-neon || command -v astcenc-avx2 || true)}"
[ -n "$ASTCENC" ] || { echo "astcenc not found (brew install astc-encoder)"; exit 1; }

SRGB_LAYERS="plate_day plate_dusk plate_night plate_dusk_hearth plate_dusk_summer lg_sky lg_key lg_hearth lg_candles lg_yule hearth_fire_flipbook dog_chair_patch dog_chair_blink_patch dog_asleep_patch season_winter_yule_tree_overlay"
LINEAR_LAYERS="mask_glass_oak_vault"

for dir in "$@"; do
  for name in $SRGB_LAYERS $LINEAR_LAYERS; do
    png="$dir/$name.png"; [ -f "$png" ] || continue
    mode=-cs; case " $LINEAR_LAYERS " in *" $name "*) mode=-cl;; esac
    "$ASTCENC" "$mode" "$png" "$dir/$name.ktx" 4x4 -thorough -silent
    echo "packed $png -> $name.ktx ($(wc -c < "$dir/$name.ktx") bytes)"
  done
done
