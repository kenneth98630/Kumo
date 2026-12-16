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
        prefs.sortMode = .cheapest

        let encoded = WidgetSyncCode.encode(
            destinations: [home, school],
            pinnedRoutes: [pinned],
            preferences: prefs,
            timestamp: 1_700_000_100
        )
        XCTAssertNotNil(encoded)
        XCTAssertTrue(encoded!.hasPrefix("KUMO2:"))
        XCTAssertTrue(encoded!.hasSuffix("#"))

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
        XCTAssertEqual(decoded?.m, .cheapest)

        // Invalid prefix returns nil
        XCTAssertNil(WidgetSyncCode.decode("INVALID:abc123"))
    }

    func testKumo2TearProofPasteModesAndLegacyOverride() throws {
        let homeOld = SavedDestination(
            name: "舊家",
            icon: "house.fill",
            coordinate: GeoPoint(latitude: 22.311111, longitude: 114.111111),
            isHome: true
        )
        let homeNew = SavedDestination(
            name: "新家",
            icon: "house.fill",
            coordinate: GeoPoint(latitude: 22.444512, longitude: 114.022234),
            isHome: true
        )
        var oldPrefs = UserPreferences()
        oldPrefs.theme = .light
        oldPrefs.sortMode = .fastest

        var newPrefs = UserPreferences()
        newPrefs.theme = .dark
        newPrefs.sortMode = .cheapest

        let oldCode = try XCTUnwrap(WidgetSyncCode.encode(destinations: [homeOld], pinnedRoutes: [], preferences: oldPrefs, timestamp: 1_700_000_010))
        let newCode = try XCTUnwrap(WidgetSyncCode.encode(destinations: [homeNew], pinnedRoutes: [], preferences: newPrefs, timestamp: 1_700_000_999))

        // 1. Pasted at tail of old code: KUMO2:old#KUMO2:new#
        let tailRes = try XCTUnwrap(WidgetSyncCode.extractLatest(from: oldCode + newCode))
        XCTAssertEqual(tailRes.payload.d.first?.name, "新家")
        XCTAssertEqual(tailRes.canonicalCode, newCode)

        // 2. Pasted at head of old code: KUMO2:new#KUMO2:old#
        let headRes = try XCTUnwrap(WidgetSyncCode.extractLatest(from: newCode + oldCode))
        XCTAssertEqual(headRes.payload.d.first?.name, "新家")
        XCTAssertEqual(headRes.canonicalCode, newCode)

        // 3. Pasted right into the middle of old code (tearing old code): KUMO2:olKUMO2:new#d#
        let midIdx = oldCode.index(oldCode.startIndex, offsetBy: min(12, oldCode.count - 1))
        let tornInput = String(oldCode[..<midIdx]) + newCode + String(oldCode[midIdx...])
        let tornRes = try XCTUnwrap(WidgetSyncCode.extractLatest(from: tornInput))
        XCTAssertEqual(tornRes.payload.d.first?.name, "新家")
        XCTAssertEqual(tornRes.payload.m, .cheapest)
        XCTAssertEqual(tornRes.canonicalCode, newCode)

        // 4. Pasted beside or inside a legacy KUMO1: code -> KUMO2:new# wins!
        let legacyV1 = "KUMO1:legacyOldGarbagePayload"
        let besideV1 = try XCTUnwrap(WidgetSyncCode.extractLatest(from: legacyV1 + newCode))
        XCTAssertEqual(besideV1.payload.d.first?.name, "新家")
        let insideV1 = try XCTUnwrap(WidgetSyncCode.extractLatest(from: "KUMO1:leg" + newCode + "acy"))
        XCTAssertEqual(insideV1.payload.d.first?.name, "新家")

        // 5. Coordinate 5-decimal rounding & zlib fidelity
        XCTAssertEqual(tailRes.payload.d.first?.coordinate.latitude ?? 0, 22.44451, accuracy: 0.00001)
        XCTAssertEqual(tailRes.payload.d.first?.coordinate.longitude ?? 0, 114.02223, accuracy: 0.00001)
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
          "s": "fastestHome",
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
        XCTAssertNil(decoded?.m)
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

    // MARK: - 4. Section Fare Parsing, Null Guard & Formatting (v0.7.0)
    func testFareParsingNullGuardAndFormatting() {
        XCTAssertNil(BusIndexStore.parsePositiveFare(nil))
        XCTAssertNil(BusIndexStore.parsePositiveFare(""))
        XCTAssertNil(BusIndexStore.parsePositiveFare("0"))
        XCTAssertNil(BusIndexStore.parsePositiveFare("0.0"))
        XCTAssertNil(BusIndexStore.parsePositiveFare("-4.5"))
        XCTAssertNil(BusIndexStore.parsePositiveFare("N/A"))
        XCTAssertEqual(BusIndexStore.parsePositiveFare("6.8"), 6.8)
        XCTAssertEqual(BusIndexStore.parsePositiveFare("27.0"), 27.0)

        XCTAssertEqual(BusFareFormatter.format(27.0), "$27")
        XCTAssertEqual(BusFareFormatter.format(6.8), "$6.8")
        XCTAssertEqual(BusFareFormatter.format(18.5, isEstimated: true), "~$18.5")
        XCTAssertNil(BusFareFormatter.format(0.0))
        XCTAssertNil(BusFareFormatter.format(nil))
    }

    // MARK: - 5. Transfer Fare Estimation (v0.7.0)
    func testTransferFareEstimationRequiresBothLegs() {
        let both = RadarEngine.combineTransferFares(leg1Fare: 6.8, leg2Fare: 11.7)
        XCTAssertEqual(both.fare, 18.5)
        XCTAssertTrue(both.isEstimated)

        let missingSecond = RadarEngine.combineTransferFares(leg1Fare: 6.8, leg2Fare: nil)
        XCTAssertNil(missingSecond.fare)
        XCTAssertFalse(missingSecond.isEstimated)

        let zeroFirst = RadarEngine.combineTransferFares(leg1Fare: 0.0, leg2Fare: 11.7)
        XCTAssertNil(zeroFirst.fare)
        XCTAssertFalse(zeroFirst.isEstimated)
    }

    // MARK: - 6. Cheapest Sort Mode Tiered Anti-Trap Algorithm (v0.7.0)
    func testCheapestSortPrioritizesCatchableWithin25MinAndBreaksCloseTiesBySpeed() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        // Super cheap ($4.5) but 35 min wait -> Tier 2 (must NOT beat Tier 1!)
        let cheapSlowWait = makeCandidate(
            routeNo: "CHEAP_LATE",
            walkMeters: 200,
            rideMinutes: 20,
            fare: 4.5,
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(35 * 60), remark: "")]
        )
        // Pricier ($12.9), 6 min wait -> Tier 1
        let priceyCatchable = makeCandidate(
            routeNo: "PRICEY",
            walkMeters: 200,
            rideMinutes: 15,
            fare: 12.9,
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(6 * 60), remark: "")]
        )
        // Mid-cheap ($6.8), 10 min wait, 30 min ride -> Tier 1
        let cheapSlower = makeCandidate(
            routeNo: "CHEAP_SLOW",
            walkMeters: 200,
            rideMinutes: 30,
            fare: 6.8,
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(10 * 60), remark: "")]
        )
        // Within $0.5 ($7.2 vs $6.8), much faster total time -> must beat $6.8!
        let nearTieFaster = makeCandidate(
            routeNo: "TIE_FAST",
            walkMeters: 200,
            rideMinutes: 12,
            fare: 7.2,
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(5 * 60), remark: "")]
        )
        // Unknown fare (nil), 5 min wait -> Tier 1, ranked after known fares
        let unknownFare = makeCandidate(
            routeNo: "NO_FARE",
            walkMeters: 200,
            rideMinutes: 10,
            fare: nil,
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(5 * 60), remark: "")]
        )

        let sorted = RadarEngine.sortRadarCandidates(
            [cheapSlowWait, priceyCatchable, cheapSlower, nearTieFaster, unknownFare],
            sortMode: .cheapest,
            sortStrategy: .fastestHome,
            at: now
        )

        XCTAssertEqual(
            sorted.map(\.routeNo),
            ["TIE_FAST", "CHEAP_SLOW", "PRICEY", "NO_FARE", "CHEAP_LATE"]
        )
    }

    // MARK: - 7. Post-ETA ServiceType Merge (v0.8.0)
    func testServiceTypePostETAMergeNeverLetsDeadSpecialOverwriteMain() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let mainLine = makeCandidate(
            routeNo: "968",
            walkMeters: 200,
            serviceType: "1",
            boundKey: "O",
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(8 * 60), remark: "")]
        )
        let deadSpecial = makeCandidate(
            routeNo: "968",
            walkMeters: 150,
            serviceType: "2",
            boundKey: "O",
            arrivals: [] // No live ETA -> must be dropped!
        )

        let merged1 = RadarEngine.mergeServiceTypesAfterETA([deadSpecial, mainLine], at: now)
        XCTAssertEqual(merged1.count, 1)
        XCTAssertEqual(merged1.first?.serviceType, "1")
        XCTAssertFalse(merged1.first?.isSpecialService ?? true)

        // When a special departure DOES have an earlier live ETA, prefer it
        let liveEarlierSpecial = makeCandidate(
            routeNo: "968",
            walkMeters: 180,
            serviceType: "2",
            boundKey: "O",
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(4 * 60), remark: "")]
        )
        let merged2 = RadarEngine.mergeServiceTypesAfterETA([mainLine, liveEarlierSpecial], at: now)
        XCTAssertEqual(merged2.count, 1)
        XCTAssertEqual(merged2.first?.serviceType, "2")
        XCTAssertTrue(merged2.first?.isSpecialService ?? false)

        // When ALL serviceTypes have no ETA, keep ONLY main "1" (never dead special)
        let deadMain = makeCandidate(routeNo: "968", walkMeters: 200, serviceType: "1", boundKey: "O", arrivals: [])
        let merged3 = RadarEngine.mergeServiceTypesAfterETA([deadSpecial, deadMain], at: now)
        XCTAssertEqual(merged3.count, 1)
        XCTAssertEqual(merged3.first?.serviceType, "1")
    }

    // MARK: - 8. Non-Commuter Blacklist & Airport A+A $84 Transfer Guard (v0.8.0)
    func testNonCommuterBlacklistAndAirportTransferGuard() {
        XCTAssertTrue(BusRouteFilter.isNonCommuterRoute("H1"))
        XCTAssertTrue(BusRouteFilter.isNonCommuterRoute("H2K"))
        XCTAssertTrue(BusRouteFilter.isNonCommuterRoute("872"))
        XCTAssertTrue(BusRouteFilter.isNonCommuterRoute("888"))
        XCTAssertTrue(BusRouteFilter.isNonCommuterRoute("R8"))
        XCTAssertFalse(BusRouteFilter.isNonCommuterRoute("968"))
        XCTAssertFalse(BusRouteFilter.isNonCommuterRoute("60X"))

        XCTAssertTrue(BusRouteFilter.isAirportRoute("A33X"))
        XCTAssertTrue(BusRouteFilter.isAirportRoute("NA33"))
        XCTAssertFalse(BusRouteFilter.isAirportRoute("E33"))

        // Airport zone check
        XCTAssertTrue(BusRouteFilter.isInAirportZone(GeoPoint(latitude: 22.3080, longitude: 113.9185)))
        XCTAssertFalse(BusRouteFilter.isInAirportZone(GeoPoint(latitude: 22.3910, longitude: 113.9760))) // Tuen Mun

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let normalDirect = makeCandidate(
            routeNo: "961",
            walkMeters: 200,
            rideMinutes: 35,
            stopsBetween: 14,
            fare: 21.8,
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(6 * 60), remark: "")]
        )
        let airportAPlusA = makeCandidate(
            routeNo: "A33X",
            walkMeters: 200,
            rideMinutes: 28,
            stopsBetween: 10,
            fare: 84.0,
            transfer: TransferLegInfo(
                secondRouteNo: "A21",
                secondOperatorKind: .ctb,
                transferStopName: "青嶼幹線轉車站",
                transferWalkMeters: 20,
                secondStopsBetween: 5
            ),
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(5 * 60), remark: "")]
        )
        let sightseeingH = makeCandidate(
            routeNo: "H2",
            walkMeters: 100,
            rideMinutes: 20,
            stopsBetween: 8,
            fare: 41.8,
            arrivals: [BusArrival(busOperator: .ctb, etaDate: now.addingTimeInterval(5 * 60), remark: "")]
        )

        let pruned = RadarEngine.applySanityPruning(
            [normalDirect, airportAPlusA, sightseeingH],
            isAirportTrip: false,
            sortMode: .fastest,
            sortStrategy: .fastestHome,
            at: now
        )
        XCTAssertEqual(pruned.map(\.routeNo), ["961"])
    }

    // MARK: - 9. 37-Stop Detour & Outlier Pruning (v0.8.0)
    func testSanityPruningDrops37StopDetourWhenShortAlternativeExists() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let fastDirect = makeCandidate(
            routeNo: "260X",
            walkMeters: 200,
            rideMinutes: 30,
            stopsBetween: 12,
            fare: 15.9,
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(5 * 60), remark: "")]
        )
        let detour37Stops = makeCandidate(
            routeNo: "52X",
            walkMeters: 180,
            rideMinutes: 75,
            stopsBetween: 37,
            fare: 14.2,
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(4 * 60), remark: "")]
        )

        let pruned = RadarEngine.applySanityPruning(
            [fastDirect, detour37Stops],
            isAirportTrip: false,
            sortMode: .fastest,
            sortStrategy: .fastestHome,
            at: now
        )
        XCTAssertEqual(pruned.map(\.routeNo), ["260X"])
    }

    // MARK: - 10. Tuen Mun -> Chai Wan Midday Scenario (961->788 Live, 60X->118P Hidden) (v0.8.1)
    func testMiddayTuenMunToChaiWanRecommends961To788AndHidesDead118P() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let transfer961To788 = makeCandidate(
            routeNo: "961",
            walkMeters: 180,
            rideMinutes: 55,
            stopsBetween: 16,
            fare: 32.7,
            transfer: TransferLegInfo(
                secondRouteNo: "788",
                secondOperatorKind: .ctb,
                transferStopName: "怡和大廈",
                transferWalkMeters: 30,
                secondStopsBetween: 6,
                secondArrivals: [BusArrival(busOperator: .ctb, etaDate: now.addingTimeInterval(4 * 60), remark: "")],
                secondLegNoETA: false
            ),
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(6 * 60), remark: "")]
        )
        // Midday: 60X has live ETA, but 118P is peak-only (secondLegNoETA == true)
        let transfer60XTo118P = makeCandidate(
            routeNo: "60X",
            walkMeters: 150,
            rideMinutes: 52,
            stopsBetween: 15,
            fare: 28.0,
            transfer: TransferLegInfo(
                secondRouteNo: "118P",
                secondOperatorKind: .ctb,
                transferStopName: "海底隧道轉車站",
                transferWalkMeters: 40,
                secondStopsBetween: 5,
                secondArrivals: [],
                secondLegNoETA: true
            ),
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(5 * 60), remark: "")]
        )
        let dead259S = makeCandidate(routeNo: "259S", walkMeters: 160, rideMinutes: 58, stopsBetween: 14, fare: 26.0, arrivals: [])
        let dead260B = makeCandidate(routeNo: "260B", walkMeters: 160, rideMinutes: 58, stopsBetween: 14, fare: 26.0, arrivals: [])

        let split = RadarEngine.partitionLiveAndNoETACandidates([transfer60XTo118P, transfer961To788, dead259S, dead260B])
        XCTAssertEqual(split.live.map(\.routeNo), ["961"])
        XCTAssertEqual(Set(split.hidden.map(\.routeNo)), Set(["60X", "259S", "260B"]))

        let curated = RadarEngine.applySanityPruning(
            split.live,
            isAirportTrip: false,
            sortMode: .fastest,
            sortStrategy: .fastestHome,
            at: now
        )
        XCTAssertEqual(curated.count, 1)
        XCTAssertEqual(curated.first?.routeNo, "961")
        XCTAssertEqual(curated.first?.transfer?.secondRouteNo, "788")
    }

    // MARK: - 11. Multi-Branch ServiceType Merge & Duplicate Pinned Deduplication (v0.8.1)
    func testMultiBranchServiceTypesMergeIntoSingleCardAndDeduplicatePinned() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let branch1 = makeCandidate(
            routeNo: "961",
            walkMeters: 180,
            serviceType: "1",
            boundKey: "O",
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(10 * 60), remark: "")]
        )
        let branch2 = makeCandidate(
            routeNo: "961",
            walkMeters: 180,
            serviceType: "2",
            boundKey: "O",
            arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(4 * 60), remark: "經銅鑼灣")]
        )

        let merged = RadarEngine.mergeServiceTypesAfterETA([branch1, branch2], at: now)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.arrivals.map { $0.minutesFrom(now) }, [4, 10])

        // Duplicate pinned routes differing only in serviceType must collapse into 1 card
        let leg2 = PinnedTransferLeg(
            routeKey: "788-1-O", routeNo: "788", operators: [.ctb],
            boundKMB: nil, boundCTB: "O", serviceType: "1",
            boardingStopID: "JARDINE", kmbBoardingStopID: nil, ctbBoardingStopID: "JARDINE",
            boardingStopName: "怡和大廈", boardingLat: 22.282, boardingLng: 114.158
        )
        let pinMain = PinnedRoute(
            routeKey: "961-1-O", routeNo: "961", operators: [.kmb],
            boundKMB: "O", boundCTB: nil, serviceType: "1",
            boardingStopID: "ONTING", boardingStopName: "安定邨",
            boardingLat: 22.387, boardingLng: 113.975,
            alightingStopID: "JARDINE", alightingStopName: "怡和大廈",
            transferLeg: leg2, alwaysPin: false
        )
        let pinBranch = PinnedRoute(
            routeKey: "961-2-O", routeNo: "961", operators: [.kmb],
            boundKMB: "O", boundCTB: nil, serviceType: "2",
            boardingStopID: "ONTING", boardingStopName: "安定邨",
            boardingLat: 22.387, boardingLng: 113.975,
            alightingStopID: "JARDINE", alightingStopName: "怡和大廈",
            transferLeg: leg2, alwaysPin: true
        )
        let dedupedPins = AppGroupStore.deduplicatePinnedRoutes([pinBranch, pinMain])
        XCTAssertEqual(dedupedPins.count, 1)
        XCTAssertEqual(dedupedPins.first?.serviceType, "1")
        XCTAssertEqual(dedupedPins.first?.alwaysPin, true)
    }

    // MARK: - 12. Friendly Missed-Bus Text for 0 Minutes (v0.8.1)
    func testMissedZeroMinutesDisplaysFriendlyArrivalText() {
        XCTAssertEqual(BusArrival.missedText(minutes: 0), "剛進站趕不上")
        XCTAssertEqual(BusArrival.missedText(minutes: 0, compact: true), "前班進站")
        XCTAssertEqual(BusArrival.missedText(minutes: 3), "前3分趕不上")
    }

    // MARK: - 13. KUMO2 Coordinate Fidelity (< 0.00002) (v0.8.2)
    func testKumo2LatLngAccuracyUnder000002() {
        let onTingLat = 22.387123
        let onTingLng = 113.975678
        let chaiWanLat = 22.264389
        let chaiWanLng = 114.236912

        let home = SavedDestination(
            name: "家",
            icon: "house.fill",
            coordinate: GeoPoint(latitude: onTingLat, longitude: onTingLng),
            isHome: true
        )
        let school = SavedDestination(
            name: "學校",
            icon: "graduationcap.fill",
            coordinate: GeoPoint(latitude: chaiWanLat, longitude: chaiWanLng),
            isHome: false
        )
        var prefs = UserPreferences()
        prefs.activeDestinationID = school.id

        guard let encoded = WidgetSyncCode.encode(
            destinations: [home, school],
            pinnedRoutes: [],
            preferences: prefs,
            timestamp: 1_700_005_000
        ) else {
            XCTFail("KUMO2 encode failed")
            return
        }

        let decoded = WidgetSyncCode.decode(encoded)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.d.count, 2)

        let decodedHome = decoded?.d.first(where: { $0.id == home.id })
        let decodedSchool = decoded?.d.first(where: { $0.id == school.id })
        XCTAssertNotNil(decodedHome)
        XCTAssertNotNil(decodedSchool)

        // Ensure non-zero, unswapped, and within 0.00002 degrees (~2m)
        XCTAssertGreaterThan(decodedHome!.coordinate.latitude, 22.0)
        XCTAssertGreaterThan(decodedHome!.coordinate.longitude, 113.0)
        XCTAssertLessThan(abs(decodedHome!.coordinate.latitude - onTingLat), 0.00002)
        XCTAssertLessThan(abs(decodedHome!.coordinate.longitude - onTingLng), 0.00002)

        XCTAssertGreaterThan(decodedSchool!.coordinate.latitude, 22.0)
        XCTAssertGreaterThan(decodedSchool!.coordinate.longitude, 114.0)
        XCTAssertLessThan(abs(decodedSchool!.coordinate.latitude - chaiWanLat), 0.00002)
        XCTAssertLessThan(abs(decodedSchool!.coordinate.longitude - chaiWanLng), 0.00002)
    }

    // MARK: - 14. KMB Stop-ETA Batch Pre-Filter Across 18 Candidates Hits 961->788 (v0.8.2)
    func testKMBStopBatchPreFilterHits961To788Among18Candidates() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        // Simulated single KMB `stop-eta` batch response for On Ting Estate:
        // Only 961 (O, serviceType 1) has live midday departures; 12 peak-only routes have none.
        let onTingBatch: [String: [BusArrival]] = [
            "961|O|1": [
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(18 * 60), remark: ""),
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(38 * 60), remark: "")
            ]
        ]

        let deadPeakLeg1Routes = [
            "260B", "259S", "960B", "960C", "960P", "960S",
            "961P", "258S", "259C", "260C", "261P", "267X"
        ]
        var candidates: [RadarCandidate] = []
        var leg2RequestsSimulated = 0

        // 12 dead peak-only transfer candidates: pre-filter yields empty Leg-1 -> zero Leg-2 fetches
        for (idx, deadRoute) in deadPeakLeg1Routes.enumerated() {
            let leg1Arrivals = BusETAClient.shared.extractFromKMBStopBatch(
                onTingBatch,
                routeNo: deadRoute,
                expectedBound: "O",
                serviceTypes: ["1"]
            )
            XCTAssertTrue(leg1Arrivals.isEmpty, "\(deadRoute) should be pre-filtered out")
            if !leg1Arrivals.isEmpty {
                leg2RequestsSimulated += 1
            }
            candidates.append(
                makeCandidate(
                    routeNo: deadRoute,
                    walkMeters: 150 + Double(idx * 5),
                    rideMinutes: 55,
                    stopsBetween: 14,
                    fare: 28.0,
                    transfer: TransferLegInfo(
                        secondRouteNo: "118P",
                        secondOperatorKind: .ctb,
                        transferStopName: "海底隧道轉車站",
                        transferWalkMeters: 40,
                        secondStopsBetween: 5,
                        secondArrivals: [],
                        secondLegNoETA: false
                    ),
                    arrivals: leg1Arrivals
                )
            )
        }

        // 5 additional candidates where Leg 2 is midday-inactive (e.g. 60X -> 118P)
        for idx in 0..<5 {
            candidates.append(
                makeCandidate(
                    routeNo: "60X",
                    walkMeters: 220 + Double(idx * 10),
                    rideMinutes: 56,
                    stopsBetween: 16,
                    fare: 29.0,
                    transfer: TransferLegInfo(
                        secondRouteNo: "118P",
                        secondOperatorKind: .ctb,
                        transferStopName: "紅隧口",
                        transferWalkMeters: 45,
                        secondStopsBetween: 6,
                        secondArrivals: [],
                        secondLegNoETA: true
                    ),
                    boundKey: "O-\(idx)",
                    arrivals: [BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(6 * 60), remark: "")]
                )
            )
        }

        // Candidate #18: live 961 -> 788
        let live961Arrivals = BusETAClient.shared.extractFromKMBStopBatch(
            onTingBatch,
            routeNo: "961",
            expectedBound: "O",
            serviceTypes: ["1", "2"]
        )
        XCTAssertEqual(live961Arrivals.count, 2)
        if !live961Arrivals.isEmpty {
            leg2RequestsSimulated += 1
        }
        candidates.append(
            makeCandidate(
                routeNo: "961",
                walkMeters: 180,
                rideMinutes: 55,
                stopsBetween: 16,
                fare: 32.7,
                transfer: TransferLegInfo(
                    secondRouteNo: "788",
                    secondOperatorKind: .ctb,
                    transferStopName: "怡和大廈",
                    transferWalkMeters: 30,
                    secondStopsBetween: 6,
                    secondArrivals: [
                        BusArrival(busOperator: .ctb, etaDate: now.addingTimeInterval(7 * 60), remark: ""),
                        BusArrival(busOperator: .ctb, etaDate: now.addingTimeInterval(19 * 60), remark: "")
                    ],
                    secondLegNoETA: false
                ),
                arrivals: live961Arrivals
            )
        )

        XCTAssertEqual(candidates.count, 18)
        XCTAssertEqual(leg2RequestsSimulated, 1, "Only 961 should trigger a Leg-2 ETA fetch")

        let split = RadarEngine.partitionLiveAndNoETACandidates(candidates)
        XCTAssertEqual(split.live.map(\.routeNo), ["961"])
        XCTAssertEqual(split.hidden.count, 17)

        let finalResults = RadarEngine.applySanityPruning(
            split.live,
            isAirportTrip: false,
            sortMode: .fastest,
            sortStrategy: .fastestHome,
            at: now
        )
        XCTAssertEqual(finalResults.count, 1)
        XCTAssertEqual(finalResults.first?.routeNo, "961")
        XCTAssertEqual(finalResults.first?.transfer?.secondRouteNo, "788")
    }

    // MARK: - Helper
    private func makeCandidate(
        routeNo: String = "968",
        walkMeters: Double,
        isPinned: Bool = false,
        rideMinutes: Double = 30,
        stopsBetween: Int = 6,
        fare: Double? = nil,
        transfer: TransferLegInfo? = nil,
        serviceType: String = "1",
        boundKey: String = "O",
        arrivals: [BusArrival]
    ) -> RadarCandidate {
        RadarCandidate(
            routeKey: "\(routeNo)-\(serviceType)-\(boundKey)",
            routeNo: routeNo,
            operatorKind: .kmb,
            destinationName: "元朗（西）",
            boardingStopID: "S1",
            boardingStopName: "銅鑼灣崇光",
            alightingStopID: "S2",
            alightingStopName: "形點 I",
            walkToStopMeters: walkMeters,
            walkFromStopMeters: 150,
            stopsBetween: stopsBetween,
            estimatedRideMinutes: rideMinutes,
            arrivals: arrivals,
            transfer: transfer,
            isPinned: isPinned,
            walkSpeedMetersPerMinute: 75.0,
            fare: fare,
            isEstimatedFare: transfer != nil && fare != nil,
            serviceType: serviceType,
            boundKey: boundKey
        )
    }
}
