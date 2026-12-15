import Testing
import PortraitCore

@Suite("Resting oil finish")
struct RestingCanvasTests {
    @Test(arguments: [6, 10, 12, 20, 30])
    func restAndWake(rate: Int) {
        var canvas = RestingCanvas()
        var last: Float = 0
        for i in 0...(22 * rate) {
            let time = Double(i) / Double(rate)
            let amount = canvas.update(at: time, active: false, enabled: true, reduceMotion: false)
            #expect(amount >= last && amount <= 1)
            if time < 15 { #expect(amount == 0) }
            if time == 18 { #expect(amount > 0.49 && amount < 0.55) }
            last = amount
        }
        #expect(last == 1)
        for i in 1...rate {
            last = canvas.update(at: 22 + Double(i) / Double(rate), active: i == 1, enabled: true, reduceMotion: false)
        }
        #expect(last == 0)
    }

    @Test func interruptions() {
        var canvas = RestingCanvas()
        for i in 0...18 {
            let amount = canvas.update(at: Double(i), active: false, enabled: true, reduceMotion: true)
            #expect(amount == (i < 15 ? 0 : 1))
        }
        #expect(canvas.update(at: 19, active: false, enabled: false, reduceMotion: true) == 0)
        #expect(canvas.update(at: 80, active: false, enabled: true, reduceMotion: false) == 0)
        #expect(canvas.update(at: 10, active: false, enabled: true, reduceMotion: false) == 0)
    }
}
