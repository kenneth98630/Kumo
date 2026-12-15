import XCTest
import Foundation

final class KumoCoreTests: XCTestCase {

    // MARK: - 1. WidgetSyncCode Round-Trip & v0.5.0 Backward Compatibility
    func testWidgetSyncCodeRoundTrip() {
        let home = SavedDestination(
            name: "家",
            icon: "house.fill",
            coordinate: GeoPoint(latitude: 22.4445, longitude: 114.0222),
            isHome: true
        )
        let school = SavedDestination(
            name: "學校",
            icon: "graduationcap.fill",
            coordinate: GeoPoint(latitude: 22.3370, longitude: 114.1725),
            isHome: false
        )
        let leg2 = PinnedTransferLeg(
            routeKey: "60X-1-O",
            routeNo: "60X",
            operators: [.kmb],
            boundKMB: "O",
            boundCTB: nil,
            serviceType: "1",
            boardingStopID: "STOP_T2",
            kmbBoardingStopID: "STOP_T2",
            ctbBoardingStopID: nil,
            boardingStopName: "屯門公路轉車站",
            boardingLat: 22.362,
            boardingLng: 114.016,
            alightingStopID: "STOP_END",
            alightingStopName: "屯門市中心",
            alightingLat: 22.391,
            alightingLng: 113.976
        )
        let pinned = PinnedRoute(
            destinationID: home.id,
            routeKey: "968-1-O",
            routeNo: "968",
            operators: [.kmb],
            boundKMB: "O",
            boundCTB: nil,
            serviceType: "1",
            boardingStopID: "STOP_1",
            kmbBoardingStopID: "STOP_1",
            ctbBoardingStopID: nil,
            boardingStopName: "銅鑼灣崇光",
            boardingLat: 22.280,
            boardingLng: 114.184,
            boardingStopSeq: 3,
            alightingStopID: "STOP_T1",
            alightingStopName: "屯門公路轉車站",
            alightingStopSeq: 12,
            alightingLat: 22.362,
            alightingLng: 114.016,
            transferLeg: leg2,
            alwaysPin: true
        )

        var prefs = UserPreferences()
        prefs.theme = .dark
        prefs.walkRadiusMeters = 550
        prefs.walkingPace = .fast
        prefs.activeDestinationID = school.id
        prefs.autoSwitchByTime = true
        prefs.homeSwitchHour = 18

        let encoded = WidgetSyncCode.encode(
            destinations: [home, school],
            pinnedRoutes: [pinned],
            preferences: prefs
        )
        XCTAssertNotNil(encoded)
        XCTAssertTrue(encoded!.hasPrefix("KUMO1:"))

        // Whitespace and newlines around pasted code must be tolerated
        let decoded = WidgetSyncCode.decode("  \(encoded!) \n ")
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.d.count, 2)
        XCTAssertEqual(decoded?.p.count, 1)
        XCTAssertEqual(decoded?.p.first?.transferLeg?.routeNo, "60X")
        XCTAssertEqual(decoded?.t, .dark)
        XCTAssertEqual(decoded?.r, 550)
        XCTAssertEqual(decoded?.w, .fast)
        XCTAssertEqual(decoded?.a, school.id)
        XCTAssertEqual(decoded?.asw, true)
        XCTAssertEqual(decoded?.sh, 18)

        // Invalid prefix returns nil
        XCTAssertNil(WidgetSyncCode.decode("INVALID:abc123"))
    }

    func testWidgetSyncCodeV050BackwardCompatibility() throws {
        // Simulate a v0.5.0 JSON payload without `w`, `asw`, `sh`
        let v050JSON = """
        {
          "d": [{
            "id": "11111111-1111-1111-1111-111111111111",
            "name": "家",
            "icon": "house.fill",
            "coordinate": {"latitude": 22.3, "longitude": 114.17},
            "addressNote": "",
            "isHome": true
          }],
          "p": [],
          "t": "light",
          "r": 500,
          "s": "fastestTotal",
          "b": [],
          "a": "11111111-1111-1111-1111-111111111111"
        }
        """
        let rawData = Data(v050JSON.utf8)
        let compressed = try (rawData as NSData).compressed(using: .lzfse) as Data
        let b64 = compressed.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let code = "KUMO1:" + b64

        let decoded = WidgetSyncCode.decode(code)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.d.first?.name, "家")
        XCTAssertNil(decoded?.w)
        XCTAssertNil(decoded?.asw)
        XCTAssertNil(decoded?.sh)
    }

    // MARK: - 2. Display Arrivals (Missed Bus Promotion + All-Missed Fallback + Far Pinned)
    func testDisplayArrivalsPromotesCatchableAndShowsMissedFirst() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        // walkToStopMeters = 240m * 1.25 detour / 75 m/min = 4 min
        let candidate = makeCandidate(
            walkMeters: 240,
            isPinned: false,
            arrivals: [
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(2 * 60), remark: ""),
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(6 * 60), remark: ""),
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(15 * 60), remark: "")
            ]
        )

        let disp = candidate.displayArrivals(at: now)
        XCTAssertFalse(disp.allMissed)
        XCTAssertEqual(disp.primary?.minutesFrom(now), 6)
        XCTAssertEqual(disp.missedFirst?.minutesFrom(now), 2)
        XCTAssertEqual(disp.secondary.map { $0.minutesFrom(now) }, [15])
    }

    func testDisplayArrivalsAllMissedFallbackNeverReturnsEmpty() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        // walkToStopMeters = 480m * 1.25 / 75 = 8 min
        let candidate = makeCandidate(
            walkMeters: 480,
            isPinned: false,
            arrivals: [
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(2 * 60), remark: ""),
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(5 * 60), remark: "")
            ]
        )

        let disp = candidate.displayArrivals(at: now)
        XCTAssertTrue(disp.allMissed)
        XCTAssertEqual(disp.primary?.minutesFrom(now), 2)
        XCTAssertEqual(disp.missedFirst?.minutesFrom(now), 2)
        XCTAssertEqual(disp.secondary.map { $0.minutesFrom(now) }, [5])
    }

    func testDisplayArrivalsFarPinnedNeverMarksMissed() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let candidate = makeCandidate(
            walkMeters: 3500,
            isPinned: true,
            arrivals: [
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(2 * 60), remark: ""),
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(10 * 60), remark: "")
            ]
        )

        XCTAssertTrue(candidate.isFarPinned)
        let disp = candidate.displayArrivals(at: now)
        XCTAssertFalse(disp.allMissed)
        XCTAssertNil(disp.missedFirst)
        XCTAssertEqual(disp.primary?.minutesFrom(now), 2)
    }

    // MARK: - 3. Joint Route Deduplication
    func testMergeArrivalsDeduplicatesSameOperatorOnly() {
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        let list = [
            BusArrival(busOperator: .kmb, etaDate: t.addingTimeInterval(120), remark: ""),
            BusArrival(busOperator: .kmb, etaDate: t.addingTimeInterval(130), remark: ""), // within 35s -> dedup
            BusArrival(busOperator: .ctb, etaDate: t.addingTimeInterval(125), remark: "")  // different operator -> keep
        ]
        let merged = BusETAClient.shared.mergeArrivals(list)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].busOperator, .kmb)
        XCTAssertEqual(merged[1].busOperator, .ctb)
    }

    // MARK: - Helper
    private func makeCandidate(walkMeters: Double, isPinned: Bool, arrivals: [BusArrival]) -> RadarCandidate {
        RadarCandidate(
            routeKey: "968-1-O",
            routeNo: "968",
            operatorKind: .kmb,
            destinationName: "元朗（西）",
            boardingStopID: "S1",
            boardingStopName: "銅鑼灣崇光",
            alightingStopID: "S2",
            alightingStopName: "形點 I",
            walkToStopMeters: walkMeters,
            walkFromStopMeters: 150,
            stopsBetween: 6,
            estimatedRideMinutes: 30,
            arrivals: arrivals,
            isPinned: isPinned,
            walkSpeedMetersPerMinute: 75.0
        )
    }
}
