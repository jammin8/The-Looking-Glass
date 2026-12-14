public struct RestingCanvas: Sendable {
    private var lastSample: Double?
    private var quietSince: Double?
    private var blend = 0.0

    public init() {}

    public mutating func update(at now: Double, active: Bool, enabled: Bool, reduceMotion: Bool) -> Float {
        guard enabled, now.isFinite else {
            self = Self()
            return 0
        }
        let delta = now - (lastSample ?? now)
        lastSample = now
        if active || delta < 0 || delta > 1 || quietSince == nil {
            quietSince = now
        }
        let resting = now - (quietSince ?? now) >= 15
        let step = min(0.25, max(0, delta))
        if reduceMotion {
            blend = resting ? 1 : 0
        } else if resting {
            blend = min(1, blend + step / 6)
        } else {
            blend = max(0, blend - step / 0.45)
        }
        return Float(blend * blend * (3 - 2 * blend))
    }
}
