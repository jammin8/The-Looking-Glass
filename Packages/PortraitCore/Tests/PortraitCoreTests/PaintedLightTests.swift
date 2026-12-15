import Testing
import PortraitCore

private func light(_ room: RoomStyleID, _ portrait: Bool, _ hour: Int, _ kind: WeatherKind, fire: Float = 0) -> PaintedLight {
    let date = CivilDate(year: 2026, month: 3, day: 22, hour: hour)
    let stamp = date.toTimestamp(utcOffsetSeconds: 0)
    let weather = Almanac(worldSeed: 34).weather(at: stamp, liveOverride: .manual(kind))
    let sun = SiderealSky.evaluateSundial(timestamp: stamp, location: .fictionalStorybookDefault,
                                            candlelight: 0.5, cloudCover: weather.cloudCover)
    let window: Float = switch room {
    case .enchantedStoneHearth: portrait ? 0.837 : 0.873
    case .botanicalConservatory: portrait ? 0.536 : 0.567
    case .sunlitStorybookCottage: portrait ? 0.240 : 0.174
    case .candlelitWinterHall: portrait ? 0.161 : 0.269
    }
    return PaintedLight(room: room, portrait: portrait, windowX: window,
                        sundial: sun, weather: weather, candle: 0.5, fire: fire)
}

@Test(arguments: RoomStyleID.allCases, [false, true])
func paintedWindowsFollowTheSameSky(room: RoomStyleID, portrait: Bool) {
    let morning = light(room, portrait, 8, .clear)
    let afternoon = light(room, portrait, 16, .clear)
    let noon = light(room, portrait, 12, .clear)
    let night = light(room, portrait, 0, .clear)
    #expect(morning.sky.x > 0 && afternoon.sky.x < 0)
    #expect(noon.sky.y > morning.sky.y)
    #expect(night.sky.z == 0 && noon.sky.w == 0)
    for weather in [WeatherKind.overcast, .mist, .drizzle, .rain, .snow] {
        #expect(light(room, portrait, 12, weather).sky.z < noon.sky.z * 0.2)
    }
    let floor = noon.incident(at: 0.72, width: 0.3, height: 0.4, cushion: false)
    let chair = noon.incident(at: 0.72, width: 0.3, height: 0.4, cushion: true)
    #expect(abs(chair.cast.x) < abs(floor.cast.x))
    #expect(floor.cast.y < 0 && floor.strength > 0)
    #expect(room == .enchantedStoneHearth ? floor.cast.x < 0 : floor.cast.x > 0)
}

@Test
func roomSourcesOnlyIlluminateTheirOwnFurniture() {
    let hearth = light(.enchantedStoneHearth, false, 0, .rain, fire: 0.95)
    let cottage = light(.sunlitStorybookCottage, false, 0, .rain, fire: 0.95)
    let lamp = light(.botanicalConservatory, false, 0, .rain, fire: 0.95)
    #expect(cottage.lamp.z == 0)
    #expect(lamp.lamp.x > 0.8 && lamp.lamp.z > 0.5)
    let fire = hearth.incident(at: 0.6, width: 0.3, height: 0.4, cushion: false)
    #expect(fire.left.x > fire.right.x && fire.cast.x > 0)
}

@Test
func windowLightTravelsSlowlyAndPausesWithoutJumping() {
    var drift = WindowLightDrift()
    var last = drift.advance(seconds: 0, wind: 0, reduced: false)
    var peak: Float = -1
    var trough: Float = 1
    for _ in 0..<960 {
        let next = drift.advance(seconds: 1.0 / 12, wind: 1, reduced: false)
        peak = max(peak, next.y)
        trough = min(trough, next.y)
        for i in 0..<4 {
            #expect(abs(next[i]) <= 1)
            #expect(abs(next[i] - last[i]) < 0.018)
        }
        last = next
    }
    #expect(peak > 0.7 && trough < -0.7)
    #expect(drift.advance(seconds: 10, wind: 1, reduced: true) == .zero)
    #expect(drift.advance(seconds: 0, wind: 0, reduced: false) == last)
    var slow = WindowLightDrift()
    var fast = slow
    for _ in 0..<12 { _ = slow.advance(seconds: 1.0 / 12, wind: 0.4, reduced: false) }
    for _ in 0..<30 { _ = fast.advance(seconds: 1.0 / 30, wind: 0.4, reduced: false) }
    #expect(slow.advance(seconds: 0, wind: 0, reduced: false) == fast.advance(seconds: 0, wind: 0, reduced: false))
}

@Test
func passingShadeChangesSunlitFurAndCastStrengthButLeavesFireAlone() {
    let cottage = light(.sunlitStorybookCottage, false, 12, .clear)
    let hearth = light(.enchantedStoneHearth, false, 0, .rain, fire: 0.9)
    let window = SIMD4<Float>(0.174, 0.714, 0.142, 0.222)
    let drift = SIMD4<Float>(-1,0,1,0)
    let shade = cottage.passage(at: SIMD2(0.032,0.714), window: window, drift: drift)
    let beam = cottage.passage(at: SIMD2(0.316,0.714), window: window, drift: drift)
    #expect(shade < -0.99 && beam > 0.99)
    func probe(_ room: PaintedLight, _ passage: Float) -> (SIMD3<Float>, SIMD2<Float>, Float) {
        let sample = room.incident(at: 0.5, width: 0.2, height: 0.4, cushion: false, passage: passage)
        return (sample.left + sample.right, sample.cast, sample.strength)
    }
    let dim = probe(cottage, shade)
    let bright = probe(cottage, beam)
    #expect(dim.0.x < bright.0.x && dim.2 < bright.2)
    #expect(abs(dim.1.x - bright.1.x) < 0.00001)
    #expect(probe(hearth, shade) == probe(hearth, beam))
}

@Test
func shaderPolynomialMatchesLightAtTheDog() {
    let room = light(.candlelitWinterHall, true, 16, .clear)
    let window = SIMD4<Float>(0.161,0.551,0.081,0.165)
    var pattern = WindowLightDrift()
    for _ in 0..<80 {
        let drift = pattern.advance(seconds: 0.25, wind: 0.7, reduced: false)
        let c = WindowLightDrift.coefficients(drift)
        for offset: Float in [-0.15,-0.06,0,0.04,0.14] {
            let point = SIMD2(window.x + offset, window.y)
            let t = min(1, max(0, 0.5 + offset / (2 * window.z) + 0.08 * c.w))
            let value = (c.z * t + c.y) * t + c.x
            #expect(abs(room.passage(at: point, window: window, drift: drift) - value) < 0.00001)
        }
    }
}
