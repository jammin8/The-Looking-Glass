# Editable rooms for the remaining paintings

The four built-in room identifiers correspond to Winter Hall, Stone Hearth, Botanical Conservatory and Sunlit Cottage. Winter Hall retains its existing palace model. The other three original paintings already include a dog on the seat. An empty, independently lit room is needed to let a dog leave the seat without leaving an image behind.

## Build and check

Use Blender 5.0.1 in background mode. The generator uses bundled Python modules and procedural materials. Use a private output folder outside the repository. The two commands below create three editable models, render six small review frames, reopen the files and write per-camera metadata.

```sh
blender -b -t 3 --python-exit-code 1 -P tools/art/build_nook_models.py -- --out "$OUTPUT" --percent 25 --samples 10
blender -b -t 3 --python-exit-code 1 -P tools/art/check_nook_models.py -- "$OUTPUT"
```

The equivalent standalone Python environment uses the bpy 5.0.1 wheel. Pass arguments directly to the scripts. The generator resets Blender between rooms. Use --percent 0 to skip review frames or --style with one room identifier to rebuild that room. Rebuilding replaces its generated file. Keep hand-authored revisions elsewhere.

Each file has separate Landscape and Portrait scenes sharing geometry. Cameras use 2048 × 1536 and 1536 × 2048 at full scale. The seat, aisle and rug have physical anchors. The window is a gaze target. The checker casts downward rays at the three anchors, verifies seat support, checks projection and writes column-major transforms in each orientation's base_scene.json. A short route links the chair, landing and rug. The scene enables depth, normal and object index passes. Rug, floor and seat use indices 1, 2 and 3 respectively.

The files are source art. Keep the current app paintings until the new scenes have full-size lighting variants, linear depth, masks and room-specific routes that pass device review. Never pair these transforms with the old painted backgrounds. The existing hall's aisle adjustment and fireplace calibration are specific to its geometry.

## Painted gallery and location-aware lighting

The four rooms use optional private oil grounds in portrait and landscape. The renderer keeps the hall’s perspective depth, probes and local light masks. Its painted surface receives light modulation. Three close views use orthographic cameras with bespoke seat heights, jump edges and rug limits. Only the lead dog fits these views. The moving mesh and resting eyes share a coordinated set of three painted assets. A missing set falls back as a unit. Private assets stay outside source control.

Place search is explicit. The selected city's civil zone and rounded coordinates determine solar timing. The display’s night schedule remains local. A source change invalidates outstanding requests. The scene keeps running with the almanac when live readings expire. Settings and diagnostic previews share a sheet, with previews reset on exit.
