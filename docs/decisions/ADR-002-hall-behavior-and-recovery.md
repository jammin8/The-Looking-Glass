# Hall behavior and recovery

The built-in winter hall features Thunder. A private package can supply a lead dog and up to two visitors. The three-dog world simulation still owns the other rooms' snapshot data. Its sleep flags and short room tour timer previously competed with the hall's poses. A seeded scheduler now supplies the hall's rest, eyelids, breathing, and departures. Each walk starts at most one route, including across rotation. A tap takes precedence and wakes the dog. Live local time controls sleep even during lighting previews.

The portrait patch uses bounded offsets around the chest, head, and ears for the current composition. Contact points stay fixed. A different chair composition requires new landmarks. The loaf's matching closed-eye image supports blinking away from the chair. The window sit lacks that image. The scheduler can emit more gestures than the supplied art supports. It does not synthesize missing poses.

## Changes from the audit

- Camera selection no longer starts microphone capture. The settings panel reflects the saved selection. Backgrounding stops capture and suspends optional playback.
- Live brightness responds to fresh camera observations when enabled. Leaving the app or disabling dimming restores the previous brightness.
- Preview events leave the natural schedule intact. Recovery rebuilds reservations for occupied spots and atomically replaces each checkpoint.
- Each GPU command receives its own transient input data. Moisture starts dry and uses half precision to retain small evaporation steps. Seasonal lighting and patch tint follow the room.
- Private asset sync stages and checks both orientations before replacement. The package picker now activates verified companion artwork.

## Imported artwork and recovery

The store stages each archive in a fresh directory and validates the manifest, paths, ZIP checksums and PNGs. The library builds textures on its own queue and returns them through the validation callback. Only a successful preflight allows the store to atomically publish the new index. This keeps the current portrait available during a failed import and avoids sharing mutable Metal resources across actors. The previous installation remains available if the selected installation fails integrity checks on reopening.

The hall draws at most two dogs simultaneously. Only one takes a route at a time. Each avoids the other’s reserved destination. The visitor starts on the rug because the dining table occluded the window anchor in device captures. A third companion enters through the far corridor when the visitor leaves. Imported sets use their own poses on the chaise to avoid substituting the built-in likeness.

Completed frame callbacks drive the continuity counter. A restart, background transition or gap over five seconds ends a run. The app retains aggregate statistics for the current and longest previous run. Simulation and duration markers alone cannot demonstrate thermal stability.

## Acceptance limits

Simulation checks timing and reservations. It cannot establish likeness, visual continuity, safe framed temperatures, or unattended recovery. Physical review still requires both orientations, day and night lighting, capture and audio interruptions, and at least 72 hours of sustained operation. A development install still requires separate distribution signing and supervised restart testing.
