import Foundation

public enum Cue: String, Sendable, Codable, Hashable {
    case mildSound
    case suddenLight
    case warmFamiliar
}

public enum DogBehaviorState: String, Sendable, Codable, Hashable {
    case quietAwake
    case drowsy
    case nrem
    case rem
    case briefWake
    case rise
    case move
    case settle

    public var isAsleep: Bool { self == .nrem || self == .rem }

    var isLyingAwake: Bool { self == .quietAwake || self == .briefWake }
    var allowsAwakeGestures: Bool { isLyingAwake || self == .drowsy }
    var isResting: Bool { allowsAwakeGestures || isAsleep }
}

public enum DogRestSurface: String, Sendable, Codable, Equatable {
    case floor
    case softBed
}

public enum DogMovement: String, Sendable, Codable, Equatable {
    case walk
    case investigate
}

public enum DogSettleVariant: String, Sendable, Codable, Equatable {
    case directLieDown
    case turnAndCurl
    case sideFlop
}

public enum DogSide: String, Sendable, Codable, Equatable {
    case left
    case right
}

public enum DogReposition: String, Sendable, Codable, Equatable {
    case adjust
    case roll
}

public enum DogTwitchTarget: String, Sendable, Codable, Equatable, CaseIterable {
    case paw
    case lip
    case eye
}

public enum DogPostRiseAction: Sendable, Codable, Equatable {
    case forequarterStretch
    case hindStretch
    case shakeOff(oscillations: Int, frequency: Double)
}

public enum DogBehaviorEvent: Sendable, Codable, Equatable {
    case blink
    case earFlick(DogSide)
    case lipLick
    case yawn
    case reposition(DogReposition)
    case remTwitch(DogTwitchTarget, pulses: Int)
    case tailThump(taps: Int)
    case earAttention(DogSide)
    case headLift(DogSide)
    case lightGlance
    case sleepLid
}

public struct DogBehaviorFrame: Sendable, Codable, Equatable {
    public let state: DogBehaviorState
    public let stateStartedAt: TimeInterval
    public let stateProgress: Double
    public let wantsToMove: Bool
    public let movement: DogMovement?
    public let movementProgress: Double
    public let settleVariant: DogSettleVariant?
    public let postRiseAction: DogPostRiseAction?
    public let postRiseProgress: Double
    public let postRiseAmount: Double
    public let breathPhase: Double
    public let breathAmount: Double
    public let breathAmplitude: Double
    public let eyelidClosure: Double
    public let event: DogBehaviorEvent?
    public let eventStartedAt: TimeInterval?
    public let eventAmount: Double
    public let headLift: Double
    public let earAttention: Double

    public var earSide: DogSide? {
        switch event {
        case .earFlick(let side), .earAttention(let side), .headLift(let side): side
        default: nil
        }
    }

    public var earFlick: Double {
        if case .earFlick = event { return eventAmount }
        return 0
    }

    public var lipLick: Double { event == .lipLick ? eventAmount : 0 }
    public var yawn: Double { event == .yawn ? eventAmount : 0 }

    public var reposition: Double {
        if case .reposition = event { return eventAmount }
        return 0
    }

    public var remTwitch: Double {
        if case .remTwitch = event { return eventAmount }
        return 0
    }

    public var tailThump: Double {
        if case .tailThump = event { return eventAmount }
        return 0
    }
}
