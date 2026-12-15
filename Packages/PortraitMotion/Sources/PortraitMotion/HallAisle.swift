public enum HallAisle {
    public static let dining = SIMD3<Float>(-0.76, 0.42, 0)
    public static let window = SIMD3<Float>(-1.04, 2.62, 0)
    public static let turn = SIMD3<Float>(-0.72, 1.96, 0)

    public static func allows(_ a: String, _ b: String) -> Bool {
        if a == "dining_aisle" || b == "dining_aisle" {
            let other = a == "dining_aisle" ? b : a
            return other == "chaise_aisle" || other == "window_seat" || other == "north_of_chair"
        }
        return true
    }

    public static func control(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        let middle = (a + b) * 0.5
        return SIMD3(max(-0.85, middle.x), middle.y, middle.z)
    }
}
