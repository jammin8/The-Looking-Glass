import Testing
import PortraitMotion

@Test
func diningPathsKeepTheDogBetweenTableAndChair() {
    for end in [SIMD3<Float>(-0.94,-1.78,0), HallAisle.window, HallAisle.turn] {
        let start = HallAisle.dining
        let control = HallAisle.control(start, end)
        #expect(control == HallAisle.control(end, start))
        for i in 0...100 {
            let t = Float(i) / 100
            let p = start * ((1-t)*(1-t)) + control * (2*t*(1-t)) + end * (t*t)
            #expect(p.x - 0.52 > -1.62)
            #expect(p.x + 0.52 < 0.05)
        }
    }
    for other in ["persian_rug","south_of_chair"] {
        #expect(!HallAisle.allows("dining_aisle", other))
        #expect(!HallAisle.allows(other, "dining_aisle"))
    }
    for other in ["chaise_aisle","window_seat","north_of_chair"] {
        #expect(HallAisle.allows("dining_aisle", other))
        #expect(HallAisle.allows(other, "dining_aisle"))
    }
}
