# 005 · A landscape beyond each painting

## Constraints

The four paintings use fixed views in two orientations. The A12 already draws the room and the moving companion at display resolution. Rendering another full iPad frame would spend most of the work on pixels hidden behind the walls.

## Decision

Keep the active landscape and visitor in one Metal vertex buffer. Draw the scene with perspective and a memoryless 16-bit depth attachment into a 448 × 768 sRGB texture. Its stored color costs 1,376,256 bytes before alignment. The camera uses the visible pane’s aspect ratio. A change of room replaces the geometry. The display pass samples the result inside the painted opening and preserves dark tracery and warm wood from the original. If the pass is unavailable the existing painted weather treatment remains.

The selected place supplies sun position, moon illumination and weather. Architecture, water, plants and the visitor use the same scene clock. Light on the dog combines room-specific fire or lamp energy with directional sky light. Contact shadows use the projected support plane. The close-view interiors still use painted color and estimated contact geometry. Painted highlights and shadows can remain visible as the light changes.

The visit clock interpolates the engine’s whole seconds with elapsed time. A large discrepancy resets it for a location or time preview change. The landscape can reuse the previous frame between updates. Bird flight requests the active frame cadence. The moving dog and resting portrait share a projected foot anchor, and coverage changes with the rise of the chest before forward travel.

## Acceptance

Run the Debug route with LG_INSPECT_FRAME, LG_INSPECT_ROUTE, LG_INSPECT_JUMP, LG_INSPECT_SKY and LG_MINIMUM_BRIGHTNESS set to 1. Confirm delayed brightness readback before continuing. Inspect both orientations of each room at morning, midday, rain, snow and night. Check window boundaries, bird contact, chair edges and rug landings. The temporary sky uses a copy of the engine. Use a separate Release run without capture overhead for performance measurements.

## Painted terrain

The private room pack includes a two-to-one sRGB atlas named `window_landscapes` at the root of Rooms. Its equal vertical panels follow the room order of the renderer. Each fixed view uses a perspective terrain grid with a distant ridge, sloping ground or a level water surface. Shoreline and sky coverage follow the composition of the panel. The bridge, houses and abbey are painted distance details. The foreground plants, fountain jets, rotating mill, sill and visiting birds have independent geometry. Water movement, cloud cover, snow, mist and light follow the existing environment uniforms. A missing or incorrectly proportioned atlas selects the original procedural mesh.

The 1774 × 887 atlas uses about 1.51 MiB in ASTC 4×4 before alignment. The renderer reuses it across rooms. Stage it through the room packaging script and confirm the painted terrain load message on the device. Inspect both orientations for clipped landmarks, visible neighboring panels, leakage through the frame and changes in contrast between weather states.
