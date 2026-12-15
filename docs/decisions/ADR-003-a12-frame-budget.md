# Frame cost and movement on the A12

## Measuring a change

Use the same physical iPad mini 5, orientation, lighting, companions, display scale and power conditions for both runs. Build Release with the Swift compilation condition `LG_PROFILE` added to the inherited conditions. Launch with `LG_BENCHMARK=1`. Neither ordinary Release builds nor launches without this environment variable trigger walks for profiling.

The benchmark leaves the first five seconds for loading. It measures normal behavior from seconds 5 to 30. From second 30 it requests the next destination whenever the hall is still. It excludes the first second of that transition and reports sample counts and p50, p95 and p99 milliseconds at second 56 after a one-second drain. Read the separate footprint and thermal sample after one minute. Relaunch normally after a test. A natural event can interrupt either window. Verify actual visual state alongside timing.

- The display callback measurement includes work and waits for drawable availability. It cannot measure CPU utilization or energy.
- GPU duration comes from completed Metal command buffers. Callback intervals use consecutive display callbacks within each window. Presentation intervals use sorted positive Metal presented times grouped by submission window. Compare submitted and displayed counts. A late gap exceeds the intended period by half a refresh at 60 Hz.
- At 30 FPS a frame has 33.33 ms. Idle operation uses a lower cadence to save power. Long-term framed thermal acceptance needs an uninterrupted run outside the benchmark.

## Choices

The hall keeps linear color and its final grain in one fullscreen pass. A 16 × 16 index holds two 32-bit masks per tile for up to 56 candle sources. The index covers the portrait halo width and flame lean. Each fragment visits its tile's candidates in the original order. Dog shading includes the reflected silhouette, soft contact and projected cast shadow. The moisture field skips dispatch while dry and expires after 120 simulated seconds without a stamp. Evaporation is at least 0.0136 units per second before rounding. New stamps after expiry start with a cleared field.

World mutations invalidate display snapshots. Power, thermal level, visible movement and preview time participate in reuse. Sky projection also keys on location, time, cloud cover and candlelight. Frame-dependent breathing, lighting flicker, moisture and display adaptation keep updating.

A stride follows horizontal travel along the curved path. Each quarter cycle uses a planted drawing with a ground offset projected through the room camera. Body lift stays above the contact region. Chaise jumps use a crouch, a flight under gravity and a damped landing. The projected shadow follows the supporting surface. These approximations use the available poses. A continuous articulated model with individually skinned paws still needs separate artwork and visual testing.

The resting finish reuses the existing paper texture to vary stroke direction, edge softness and pigment. The brush pattern remains still in screen space. Both room compositors apply it without another full-size render target.

## Visual regression

Only a Debug build can write canvas captures. Use `LG_INSPECT_FRAME=1` with `LG_INSPECT_SERIES=1` to inspect quiet, painted, departure, flight, landing and walking frames. The series requests a walk at second 27. Review the seven private cache files in both orientations. Check halos, furniture edges, paws, changing shadows, flicker and readable faces. Keep captures private. Still frames do not establish smooth motion.

## Full-resolution workload changes

When all light groups are available the hall can omit three fallback plates. On a wired mini 5 the first pass at d580972 also indexed stars and bounded local effects. Peak footprint moved from 105.5 to 96.2 MiB versus 5c09295. Quiet and moving GPU p95 went from 37.109 and 33.612 ms to 33.478 and 31.222 ms. Moving median went from 22.815 to 23.853 ms. These are short samples with variable scene conditions.

The next pass specializes the hall shader for one visible companion while retaining a general pipeline for guests and fallback. Both reuse the same bounds for depth and dog shading. Each candle gets a single oscillation and lean calculation per frame. The floor mask remains lossless. Package loading shares identical sprite bytes within one transaction. Different art still requires distinct textures. Starting a walk discards elapsed time from the previous idle frame.

See Apple's [function specialization](https://developer.apple.com/documentation/metal/using-function-specialization-to-build-pipeline-variants) and [drawable presentation timing](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime).

## Surface contact and firelight

The narrow shadow samples each drawing near its sole line, with the same facing and planted offset as the visible paws. The wider shadow follows the projected support point in both axes during jumps. Reflection coordinates follow the planted pose. A critically damped cushion takes load at contact and releases it on departure. Its depth and velocity survive orientation changes. Only the painted dent and the seated sprite placement change. The furniture geometry stays fixed.

The hall glow, coat rim and catchlights now share the interpolated luminance of the fire animation. The built-in resting pose has calibrated head and ear landmarks. Imported artwork retains its own silhouette without those assumptions. Test the resting face, both blink extremes, the transition off the seat, and the reflected feet on uncovered wood. The three walk drawings still limit limb articulation.

The first physical review found a gap under the landscape belly and bright pinpoint eyes. The refinement uses two nearby silhouette samples to darken fabric directly below the fur. Grazing light on the upper silhouette follows warm and cool probes. The eye reflection spreads over a wider area at lower peak brightness. Check dark-room captures for halos and clipped highlights.

## Walking in the hall

The prior distance clock selected three complete drawings and translated all four feet together. The built-in walk now places each paw separately, solves the elbow or stifle toward an ankle target, and shades tapered limb volumes against the original coat. It uses one reusable 768-square sRGB attachment. The room compositor sees the same result for reflections, silhouette and shadow. Jumps, imported sets without calibrated joint positions and unavailable pipelines retain their supplied poses.

[Canine Locomotion](https://www.pawsiteam.fi/wp-content/uploads/2024/07/2.-Amanat2020_ReferenceWorkEntry_CanineLocomotion-1.pdf) describes hind then same-side fore contact. [Walkway data](https://pubmed.ncbi.nlm.nih.gov/20807137/) show longer forelimb stance than hindlimb stance in a Labrador sample. The 62% front and 58% rear support durations and 62 cm stride are animation choices for this dog. The quintic swing eases to zero world speed on flat straight paths. The projected route tangent approximates curved paths. This is a side-view rig. It cannot supply a full rear or frontal view.

Debug builds with LG_INSPECT_FRAME=1 and LG_INSPECT_GAIT=1 save up to 36 successive cropped walking frames in private caches. Check for duplicate feet, holes, sliding, abrupt pivots and phase wrap. Use an independent Release run for frame timing.

The first 72-frame review found drift during turns and abrupt ankle contours. Each paw now stores its projected touchdown on the stationary camera view, compensates for scale and path curvature, and eases out the correction during swing. A discontinuity beyond the safe correction range resets that paw. The solver tests cover both facings and changing depth. Limb shading samples across the segment and rounds the joins. Additional motion follows shoulder and hip movement through the spine and tail.

The next review showed that folded legs could read as one mass. The walk projects a 12.5 cm cross-body span through the current room camera to estimate the vertical difference between near and far paws. The estimate is capped at 2.2% of sprite height. The shoulder follows the stride, the wrist flexes during swing and an intermediate hock segment rounds the ankle. The figure remains a side view during turns.

An overlap in projected side view is most obvious as the near paw crosses the far paw. During swing the near paw now clears part of the perspective height difference with a smooth extra lift concentrated at mid-swing. The timing log also reports the largest actual display interval and its start time across the first 55 seconds, including warm-up and transition frames. A separate whole-session completion gap may include other events.

### Reviewing the complete route

The fixed camera on the mini 5 showed a reversal in 34 ms and a one-frame change to lying down. The moving paw crop had concealed both. Capture the route from the chaise to the hearth in Debug with LG_INSPECT_FRAME and LG_INSPECT_ROUTE set to 1. The timestamps are milliseconds from launch. Keep captures private. Use Release separately for pacing.

The bundled solo dog now turns in room coordinates. The camera projects a procedural mesh with a memoryless depth attachment into the existing dog composite. The renderer retains room occlusion, the private coat texture, floor reflection, the painted chaise at rest and the imported sprite fallback. Heading error slows travel. The chest and hips rise and lower at different times. The flight arc drives foreleg reach, rear tuck and spine pitch. A remaining discontinuity between painted rest and the moving model needs visual assessment. Neither unit tests nor a clean presentation histogram can establish likeness or movement quality.

The first mesh pass exposed a reversed starting posture, tucked forelegs at impact and a detour through the rug. The next pass turns from a room-facing posture, takes steps on the cushion before launch, delays rear contact by up to 145 ms and holds stance points in floor coordinates within a bounded reach. A direct aisle connection is available where the chair bounds leave clearance. Both directions of the bed transition and turning contact have regression tests.

### Cushion jump contact

Fixed-camera inspection of 8a3db92 exposed a stop on the cushion followed by an instantaneous change to approximately 3.3 m/s in flight. The hind legs held an angular pose and the front paws came back under the chest before contact.

The new route lands nearer the chaise. The dog covers more ground on the cushion and accelerates during the rear push. Flight preserves horizontal velocity, with a lower apex descending than ascending. On contact the body continues forward while the forepaws keep their landing positions and the rear paws swing through. The ankle and knee follow separate trajectories. Regression tests check velocity at both boundaries, push and braking contacts, and rear clearance. For two-way Debug inspection set LG_INSPECT_FRAME, LG_INSPECT_ROUTE and LG_INSPECT_JUMP to 1. The route requests the rug at three seconds and the daybed at ten. Keep the captures outside Git.

Reviewing both directions at 5b5b4af showed the last step too close to the edge, stiff extension, a fixed gaze and a pillow covering the face during the portrait return. The follow-up moves the last step inward, rotates the head toward the destination ahead of the push and opens the tail through flight. The limbs retain more joint flexion and lift with a slight left-right difference. The cushion keeps the moving dog in front of its pillow through settling. Painted rest remains a separate asset.

### Painted companion in the hall

A photographic resting cutout and a separately colored coat made Thunder look detached from the firelit room. The optional private artwork set consists of thunder_oil_rest, thunder_oil_blink and thunder_oil_coat in the existing Dogs/thunder folder. Each source is a square 1254-pixel sRGB PNG with transparency. The staging script can pack those as ASTC 4×4. Keep the source artwork outside Git.

The renderer selects the three textures together when the bundled dog is available. Both camera layouts then use the same resting portrait and skip the older chair patches. The blink is confined to two small regions to avoid changes in fur elsewhere. The walk uses the new coat mapped to the existing articulated body. Shared color correction moderates the warm highlights before room lighting and the final canvas pass. Imported companions retain their own textures. When the new set is incomplete the renderer falls back to the earlier assets.
