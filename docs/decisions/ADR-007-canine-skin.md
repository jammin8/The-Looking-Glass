# Connected canine surface

The captured walk still moved separate tubes at the elbows and shoulders. The new path uses the neutral geometry of the offline study. One connected body with 26,159 vertices includes the ears, paws and tail. The eyelids, irises, lip line and nose take the total to 31,427 vertices. No original pictures, texture projections, scene metadata or local paths are in the mesh. The shader places the saddle, side patch, ticking, blaze and brush tip in undeformed coordinates so they follow the skin. The original section renderer remains a fallback when the resource or pipeline is missing.

The export tool takes the prepared study scene in Blender with the output path after the argument separator. The little-endian SKN1 file has a 16-byte header including bone, vertex and index counts, followed by 40 pairs of float3 bind endpoints. Each 20-byte vertex has three signed positions in units of 1/32768 metre, one signed 16-bit material number, four signed normal bytes, four unsigned joint indices and four unsigned weights summing to 255. The final array holds unsigned 16-bit triangle indices. Run python3 tools/art/test_canine_skin.py whenever the mesh changes. The neutral file is the runtime input. The private authoring scene is not needed for builds.

The pose palette uses the existing support points, inverse kinematics and spring tail. The full skin has a higher vertex cost and the 896-square target adds about 1.5 MiB of color storage. Check actual loading, skin folds, paw contact, coat, timing and memory on the mini 5 before accepting a build. A successful build alone cannot detect the fallback.

## Scene budget

The first 896-square trial missed 50 motion intervals on the mini 5. Reducing the target to 704 improved that count only to 45 with a different pose fit. To recover time elsewhere, the painted Hall combines three indirect light fields into a half-width, half-height sRGB texture. The shader samples it once per pixel. The pass reuses it until gains move by at least 0.001. Changes below 0.08 to key and hearth light can wait 79 ms, while larger changes and candle changes of at least 0.001 refresh immediately. Orientation and room changes discard it. If the pass fails the original three texture reads are still available. The base artwork, flame cores, shadows, window detail, glass, dog and final composite stay independent.

Only the legacy plate compositor reads the sky and tree light images. In the painted Hall the asset inventory still controls tree emitters. Three fallback sprites are now requested only if a sprite pose actually renders. The two firefly centers and their reflections have bounded travel, and the corridor pin fades below a display step outside the tested radius. Keep depth for dogs and oak regardless of these effect bounds. A single short device profile is a comparison, not a thermal soak.

## Hybrid rendering

Keep the articulated skin for interactive poses. A flat walk with 16 headings and 24 phases at 704 square would occupy 726 MiB in RGBA8 or 181.5 MiB in ASTC 4×4 before mipmaps. That example still omits transitions, individual head turns and changes to paw placement. The mesh takes about one megabyte on disk and can still be composited as an image.

Move the broad window wash and lamp field onto a 96 by 96 grid. The draw submits 18,624 vertices instead of evaluating those functions independently at 3,145,728 display pixels. Preserve full resolution for artwork, contact, windows, animated effects and the final color conversion. Use hardware sRGB conversion and scale the linear dither by local brightness. Inspect encoded bytes in the capture path to avoid applying the display curve twice.

Reorder triangles offline without changing winding, connectivity, vertices or weights. A simulated 32-entry LRU cache recorded 39,592 misses instead of 81,313. This measures locality only. Compare presentation intervals on the mini 5 separately for Stone Hearth and Winter Hall because only the latter exercises the indirect lighting pass.
