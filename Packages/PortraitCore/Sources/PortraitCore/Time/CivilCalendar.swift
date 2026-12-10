/// Integer-second UTC timestamp to avoid floating-point drift and `Foundation.Date` platform quirks.
public struct PortraitTimestamp: Sendable, Codable, Equatable, Comparable, Hashable {
    public let unixSeconds: Int64

    public init(unixSeconds: Int64) {
        self.unixSeconds = unixSeconds
    }

    public static func < (lhs: PortraitTimestamp, rhs: PortraitTimestamp) -> Bool {
        lhs.unixSeconds < rhs.unixSeconds
    }

    public func adding(seconds: Int64) -> PortraitTimestamp {
        PortraitTimestamp(unixSeconds: unixSeconds + seconds)
    }
}

/// Astronomical/meteorological seasons used to drive exterior foliage and weather priors.
public enum Season: String, Sendable, Codable, Equatable, CaseIterable {
    case spring
    case summer
    case autumn
    case winter
}

/// Pure integer civil calendar using Howard Hinnant's exact proleptic Gregorian algorithms.
/// Guaranteed bit-identical across Linux and Darwin without `Foundation.Calendar`.
public struct CivilDate: Sendable, Codable, Equatable, Hashable {
    public let year: Int
    public let month: Int   // 1...12
    public let day: Int     // 1...31
    public let hour: Int    // 0...23
    public let minute: Int  // 0...59
    public let second: Int  // 0...59
    public let daysSinceEpoch: Int64

    public init(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) {
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
        self.second = second
        self.daysSinceEpoch = CivilDate.daysFromCivil(year: year, month: month, day: day)
    }

    public init(timestamp: PortraitTimestamp, utcOffsetSeconds: Int64 = 0) {
        let localSec = timestamp.unixSeconds + utcOffsetSeconds
        let dayCount = CivilDate.floorDiv(localSec, 86_400)
        let secOfDay = Int(localSec - dayCount * 86_400)
        let (y, m, d) = CivilDate.civilFromDays(dayCount)
        self.year = y
        self.month = m
        self.day = d
        self.hour = secOfDay / 3600
        self.minute = (secOfDay % 3600) / 60
        self.second = secOfDay % 60
        self.daysSinceEpoch = dayCount
    }

    public var secondsOfDay: Int {
        hour * 3600 + minute * 60 + second
    }

    public var dayOfYear: Int {
        let jan1 = CivilDate.daysFromCivil(year: year, month: 1, day: 1)
        return Int(daysSinceEpoch - jan1) + 1
    }

    /// 0 = Sunday, 1 = Monday, ..., 6 = Saturday.
    public var dayOfWeek: Int {
        Int(((daysSinceEpoch + 4) % 7 + 7) % 7)
    }

    public var isLeapYear: Bool {
        (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
    }

    public var daysInYear: Int {
        isLeapYear ? 366 : 365
    }

    public func season(northernHemisphere: Bool = true) -> Season {
        let m = month
        let north: Season
        switch m {
        case 3, 4, 5: north = .spring
        case 6, 7, 8: north = .summer
        case 9, 10, 11: north = .autumn
        default: north = .winter
        }
        if northernHemisphere { return north }
        switch north {
        case .spring: return .autumn
        case .summer: return .winter
        case .autumn: return .spring
        case .winter: return .summer
        }
    }

    public func toTimestamp(utcOffsetSeconds: Int64 = 0) -> PortraitTimestamp {
        PortraitTimestamp(unixSeconds: daysSinceEpoch * 86_400 + Int64(secondsOfDay) - utcOffsetSeconds)
    }

    public static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        let r = a % b
        return (r != 0 && ((r < 0) != (b < 0))) ? q - 1 : q
    }

    /// Days since 1970-01-01 (Howard Hinnant's algorithm).
    public static func daysFromCivil(year yInput: Int, month mInput: Int, day d: Int) -> Int64 {
        let y = Int64(mInput <= 2 ? yInput - 1 : yInput)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = UInt64(y - era * 400)
        let m = UInt64(mInput)
        let doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + UInt64(d) - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + Int64(doe) - 719_468
    }

    /// Proleptic Gregorian (year, month, day) from days since 1970-01-01.
    public static func civilFromDays(_ zInput: Int64) -> (year: Int, month: Int, day: Int) {
        let z = zInput + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = UInt64(z - era * 146_097)
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let y = Int64(yoe) + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let year = Int(y + (m <= 2 ? 1 : 0))
        return (year, Int(m), Int(d))
    }
}

/// Guards against dead-battery 1970/2001 clock resets or backward wall-clock jumps.
/// If the wall clock regresses past `maxBackwardToleranceSeconds`, falls back to
/// `lastTrustedCheckpoint + monotonicDelta` and marks `clockTrusted = false`.
public struct ClockSanityGuard: Sendable, Codable, Equatable {
    public private(set) var lastTrustedCheckpoint: PortraitTimestamp
    public private(set) var lastMonotonicSeconds: Int64
    public private(set) var isClockTrusted: Bool
    public let maxBackwardToleranceSeconds: Int64

    /// Minimum sane epoch (2025-01-01T00:00:00Z). Anything earlier indicates an uninitialized RTC.
    public static let minimumSaneUnixSeconds: Int64 = 1_735_689_600

    public init(
        initialCheckpoint: PortraitTimestamp,
        initialMonotonicSeconds: Int64 = 0,
        maxBackwardToleranceSeconds: Int64 = 3600
    ) {
        let clamped = max(initialCheckpoint.unixSeconds, ClockSanityGuard.minimumSaneUnixSeconds)
        self.lastTrustedCheckpoint = PortraitTimestamp(unixSeconds: clamped)
        self.lastMonotonicSeconds = initialMonotonicSeconds
        self.isClockTrusted = initialCheckpoint.unixSeconds >= ClockSanityGuard.minimumSaneUnixSeconds
        self.maxBackwardToleranceSeconds = maxBackwardToleranceSeconds
    }

    public mutating func resolve(
        wallClock: PortraitTimestamp,
        monotonicSeconds: Int64
    ) -> (effectiveTime: PortraitTimestamp, clockTrusted: Bool) {
        let monoDelta = max(0, monotonicSeconds - lastMonotonicSeconds)

        if wallClock.unixSeconds < ClockSanityGuard.minimumSaneUnixSeconds {
            isClockTrusted = false
            let synthesized = lastTrustedCheckpoint.adding(seconds: monoDelta)
            lastTrustedCheckpoint = synthesized
            lastMonotonicSeconds = monotonicSeconds
            return (synthesized, false)
        }

        if wallClock.unixSeconds + maxBackwardToleranceSeconds < lastTrustedCheckpoint.unixSeconds {
            isClockTrusted = false
            let synthesized = lastTrustedCheckpoint.adding(seconds: monoDelta)
            lastTrustedCheckpoint = synthesized
            lastMonotonicSeconds = monotonicSeconds
            return (synthesized, false)
        }

        // Wall clock is sane (forward, or within small NTP/DST tolerance)
        isClockTrusted = true
        let effective = max(wallClock, lastTrustedCheckpoint)
        lastTrustedCheckpoint = effective
        lastMonotonicSeconds = monotonicSeconds
        return (effective, true)
    }
}
