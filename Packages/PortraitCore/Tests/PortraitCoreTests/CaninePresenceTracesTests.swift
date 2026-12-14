import Foundation
import Testing
@testable import PortraitCore

@Suite("CaninePresenceTraces & Multi-Dog Coexistence")
struct CaninePresenceTracesTests {

    @Test("Cushion dent rebounds viscoelastically and companion dogs inherit still-warm spots")
    func cushionDentAndWarmSpotInheritance() {
        let m1 = CompanionManifest(id: "canine_01", sizeClass: .medium, preferredAnchorIDs: ["daybed", "hearth_apron"])
        let m2 = CompanionManifest(id: "canine_02", sizeClass: .medium, preferredAnchorIDs: ["window_seat", "persian_rug"])
        let t0 = PortraitTimestamp(unixSeconds: 1_767_268_800)
        var coord = MultiDogPresenceCoordinator(manifests: [m1, m2], initialTimestamp: t0)

        coord.step(at: t0.adding(seconds: 60), dtSeconds: 60)
        let dentOccupied = coord.traces["daybed"]?.cushionDent ?? 0
        #expect(dentOccupied > 0.9)

        #expect(coord.requestMove(dogID: "canine_01", to: "hearth_apron") == true)
        coord.completeMove(dogID: "canine_01")

        coord.step(at: t0.adding(seconds: 120), dtSeconds: 60)
        let dentRebounding = coord.traces["daybed"]?.cushionDent ?? 0
        #expect(dentRebounding < dentOccupied && dentRebounding > 0.5)
        #expect(coord.recommendedNextAnchor(for: "canine_02") == "daybed")
    }

    @Test("Multi-dog invariants enforce max 2 in hall, single active transit, slot lock & depth sort")
    func multiDogCoexistenceInvariants() {
        let trio = [
            CompanionManifest(id: "canine_01"),
            CompanionManifest(id: "canine_02"),
            CompanionManifest(id: "canine_03")
        ]
        var coord = MultiDogPresenceCoordinator(manifests: trio)

        #expect(coord.dogs.filter(\.isInHall).count == 2)
        #expect(coord.dogs[2].isInHall == false)
        #expect(coord.dogs[2].anchorID == "corridor_offstage")

        #expect(coord.requestMove(dogID: "canine_03", to: "window_seat") == false)

        let dog2Spot = coord.dogs[1].anchorID
        #expect(coord.requestMove(dogID: "canine_01", to: dog2Spot) == false)

        #expect(coord.requestMove(dogID: "canine_01", to: "window_seat") == true)
        #expect(coord.requestMove(dogID: "canine_02", to: "persian_rug") == false)

        coord.step(at: PortraitTimestamp(unixSeconds: 10), dtSeconds: 1.0)
        #expect(coord.dogs[1].microCue.earSwivelAzimuth != 0.0)

        coord.completeMove(dogID: "canine_01")
        let sorted = coord.depthSortedHallDogs
        #expect(sorted.count == 2)
        #expect(sorted[0].axialDepthM >= sorted[1].axialDepthM)
    }
}
