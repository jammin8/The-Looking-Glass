# Frame cost and movement on the A12

## Measuring a change

Use the same physical iPad mini 5, orientation, lighting, companions, display scale and power conditions for both runs. Build Release with the Swift compilation condition `LG_PROFILE` added to the inherited conditions. Launch with `LG_BENCHMARK=1`. Neither ordinary Release builds nor launches without this environment variable trigger walks for profiling.

The benchmark leaves the first five seconds for loading. It measures normal behavior from seconds 5 to 30. From second 30 it requests the next destination whenever the hall is still. It excludes the first second of that transition and reports sample counts and p50, p95 and p99 milliseconds at second 55. Read the separate footprint and thermal sample after one minute. Relaunch normally after a test. A natural event can interrupt either window. Verify actual visual state alongside timing.

- The display callback measurement includes work and waits for drawable availability. It cannot measure CPU utilization or energy.
- GPU duration comes from completed Metal command buffers. Frame intervals use consecutive display callbacks within each window.
- At 30 FPS a frame has 33.33 ms. Idle operation uses a lower cadence to save power. Long-term framed thermal acceptance needs an uninterrupted run outside the benchmark.

## Choices

The hall keeps linear color and its final grain in one fullscreen pass. A 16 × 16 index holds two 32-bit masks per tile for up to 56 candle sources. The index covers the portrait halo width and flame lean. Each fragment visits its tile's candidates in the original order. Dog shading includes the reflected silhouette, soft contact and projected cast shadow. The moisture field skips dispatch while dry and expires after 120 simulated seconds without a stamp. Evaporation is at least 0.0136 units per second before rounding. New stamps after expiry start with a cleared field.

World mutations invalidate display snapshots. Power, thermal level, visible movement and preview time participate in reuse. Sky projection also keys on location, time, cloud cover and candlelight. Frame-dependent breathing, lighting flicker, moisture and display adaptation keep updating.

A stride follows horizontal travel along the curved path. Each quarter cycle uses a planted drawing with a ground offset projected through the room camera. Body lift stays above the contact region. Chaise jumps use a crouch, a flight under gravity and a damped landing. The projected shadow follows the supporting surface. These approximations use the available poses. A continuous articulated model with individually skinned paws still needs separate artwork and visual testing.

The resting finish reuses the existing paper texture to vary stroke direction, edge softness and pigment. The brush pattern remains still in screen space. Both room compositors apply it without another full-size render target.

## Visual regression

Only a Debug build can write canvas captures. Use `LG_INSPECT_FRAME=1` with `LG_INSPECT_SERIES=1` to inspect quiet, painted, departure, flight, landing and walking frames. The series requests a walk at second 27. Review the seven private cache files in both orientations. Check halos, furniture edges, paws, changing shadows, flicker and readable faces. Keep captures private. Still frames do not establish smooth motion.
