public extension FrameOrientationMode {
    func canvasQuarterTurns(width: Double, height: Double) -> Int {
        guard width > 0, height > 0 else { return 0 }
        switch self {
        case .portrait3x4 where width > height: return 1
        case .landscape4x3 where height > width: return -1
        default: return 0
        }
    }
}
