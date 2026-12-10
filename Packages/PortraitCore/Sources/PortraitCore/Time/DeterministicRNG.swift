/// Pure, platform-independent deterministic pseudorandom primitives.
/// Never uses `Swift.Hasher`, which is randomly seeded per process.
public struct SplitMix64: Sendable, Codable, Equatable {
    public private(set) var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform value in `[0.0, 1.0)` derived from the top 53 bits.
    public mutating func nextUnitDouble() -> Double {
        let bits = nextUInt64() >> 11
        return Double(bits) * (1.0 / Double(UInt64(1) << 53))
    }

    /// Uniform integer in `0..<upperBound`.
    public mutating func nextInt(upperBound: Int) -> Int {
        precondition(upperBound > 0, "upperBound must be positive")
        return Int(nextUInt64() % UInt64(upperBound))
    }

    /// Uniform integer in inclusive range `lower...upper`.
    public mutating func nextInt(in range: ClosedRange<Int>) -> Int {
        let span = range.upperBound - range.lowerBound + 1
        return range.lowerBound + nextInt(upperBound: span)
    }
}

/// Stateless counter-based hashing for almanac phenomena (weather, sky, rare windows).
/// Identical across Linux x86_64 and Apple ARM64.
public enum AlmanacHash {
    public static func mix(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public static func hash(seed: UInt64, domain: UInt64, counter: Int64) -> UInt64 {
        let h1 = mix(seed ^ (domain &* 0xD6E8_FEB8_6659_FD93))
        let h2 = mix(h1 ^ UInt64(bitPattern: counter))
        return mix(h2 ^ (domain &+ 0xA076_1D64_78BD_642F))
    }

    public static func unitDouble(seed: UInt64, domain: UInt64, counter: Int64) -> Double {
        let bits = hash(seed: seed, domain: domain, counter: counter) >> 11
        return Double(bits) * (1.0 / Double(UInt64(1) << 53))
    }
}
