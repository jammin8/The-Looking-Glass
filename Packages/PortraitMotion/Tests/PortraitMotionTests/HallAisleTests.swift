import Testing
import PortraitMotion

@Test
func diningPathsKeepTheDogBetweenTableAndChair() {
    for end in [SIMD3<Float>(-0.94,-1.78,0), HallAisle.turn] {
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
    for other in ["persian_rug","south_of_chair","window_seat"] {
        #expect(!HallAisle.allows("dining_aisle", other))
        #expect(!HallAisle.allows(other, "dining_aisle"))
    }
    for other in ["chaise_aisle","north_of_chair"] {
        #expect(HallAisle.allows("dining_aisle", other))
        #expect(HallAisle.allows(other, "dining_aisle"))
    }
}

@Test
func windowVisitStaysInFrontOfFurnitureAndSettlesUpright() {
    let seat = HallAisle.window
    let start = SIMD3<Float>(-0.94,-1.78,0)
    let control = HallAisle.control(start,seat)
    #expect(control == HallAisle.control(seat,start))
    for p in [start,control,seat] {
        #expect(p.y + 0.52 < -0.75)
        #expect(p.x + 0.52 < -0.35)
    }
    let motion = CanineMotion()
    let seated = CaninePose(motion: motion, flight: 0, compression: 0, seconds: 0, sitting: true)
    #expect(seated.sit == 1)
    #expect(seated.shoulder - seated.hip > 0.2)
    #expect(seated.head > seated.shoulder)
    #expect(HallAisle.windowHeading > Float.pi/2 && HallAisle.windowHeading < Float.pi)
}
