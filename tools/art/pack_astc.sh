#!/usr/bin/env bash
set -euo pipefail
ASTCENC="${ASTCENC:-$(command -v astcenc || command -v astcenc-neon || command -v astcenc-avx2 || true)}"
[ -n "$ASTCENC" ] || { echo "astcenc not found (brew install astc-encoder)"; exit 1; }

SRGB_LAYERS="plate_day plate_dusk plate_night plate_dusk_hearth plate_dusk_summer lg_sky lg_key lg_hearth lg_candles lg_yule hearth_fire_flipbook dog_chair_patch dog_chair_blink_patch dog_asleep_patch season_winter_yule_tree_overlay
thunder_rest_loaf thunder_rest_loaf_blink thunder_walk_right_01 thunder_walk_right_02 thunder_walk_right_03 thunder_sit_window
window_landscapes oil_ground oil_hall thunder_impasto_rest thunder_impasto_blink thunder_impasto_coat
thunder_oil_rest thunder_oil_blink thunder_oil_coat
spotted_loaf_chair_sprite spotted_rest_loaf loaf_chair_sprite
spotted_loaf_chair_blink_sprite spotted_rest_loaf_blink loaf_chair_blink_sprite
spotted_hearth_sphinx_sprite spotted_rest_sphinx hearth_sphinx_sprite
spotted_asleep_sprite spotted_rest_asleep asleep_sprite
spotted_walk_right_01 spotted_walk_right_02 spotted_walk_right_03 spotted_sit_window"
LINEAR_LAYERS="mask_glass_oak_vault"

for dir in "$@"; do
  for name in $SRGB_LAYERS $LINEAR_LAYERS; do
    png="$dir/$name.png"; [ -f "$png" ] || continue
    mode=-cs; case " $LINEAR_LAYERS " in *" $name "*) mode=-cl;; esac
    "$ASTCENC" "$mode" "$png" "$dir/$name.ktx" 4x4 -thorough -j "${ASTC_JOBS:-4}" -silent
    echo "packed $png -> $name.ktx ($(wc -c < "$dir/$name.ktx") bytes)"
  done
done
