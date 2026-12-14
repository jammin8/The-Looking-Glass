# Hall behavior and recovery

The winter hall uses one visible dog. The three-dog world simulation still owns the other rooms' snapshot data. Its sleep flags and short room tour timer previously competed with the hall's poses. A seeded scheduler now supplies the hall's rest, eyelids, breathing, and departures. Each walk starts at most one route, including across rotation. A tap takes precedence and wakes the dog. Live local time controls sleep even during lighting previews.

The portrait patch uses bounded offsets around the chest, head, and ears for the current composition. Contact points stay fixed. A different chair composition requires new landmarks. The loaf's matching closed-eye image supports blinking away from the chair. The window sit lacks that image. The scheduler can emit more gestures than the supplied art supports. It does not synthesize missing poses.

## Changes from the audit

- Camera selection no longer starts microphone capture. The settings panel reflects the saved selection. Backgrounding stops capture and suspends optional playback.
- Live brightness responds to fresh camera observations when enabled. Leaving the app or disabling dimming restores the previous brightness.
- Preview events leave the natural schedule intact. Recovery rebuilds reservations for occupied spots and atomically replaces each checkpoint.
- Each GPU command receives its own transient input data. Moisture starts dry and uses half precision to retain small evaporation steps. Seasonal lighting and patch tint follow the room.
- Private asset sync stages and checks both orientations before replacement. The package picker checks the file list and manifest without activating external content.

## Acceptance limits

Simulation checks timing and reservations. It cannot establish likeness, visual continuity, safe framed temperatures, or unattended recovery. Physical review still requires both orientations, day and night lighting, capture and audio interruptions, and at least 72 hours of sustained operation. Distribution signing and package activation remain separate work.
