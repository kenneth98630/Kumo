import Foundation

final class BusETAClient {
    static let shared = BusETAClient()

    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6.0
        config.timeoutIntervalForResource = 10.0
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    /// Batch-fetches ALL KMB/LWB route ETAs for a single stop in 1 HTTP call.
    /// Returns a dictionary keyed by `"\(route)|\(dir)|\(serviceType)"`.
    func fetchKMBStopETABatch(stopID: String) async -> [String: [BusArrival]] {
        guard let url = URL(string: "\(AppConstants.kmbStopETABaseURL)/\(stopID)") else {
            return [:]
        }

        let start = Date()
        do {
            let (data, response) = try await session.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let latency = Int(Date().timeIntervalSince(start) * 1000)

            await DebugLogger.shared.recordAPICall(
                APICallLogEntry(
                    busOperator: "KMB-STOP",
                    routeNo: "BATCH",
                    stopID: stopID,
                    statusCode: code,
                    latencyMs: latency,
                    errorMessage: code == 200 ? nil : "HTTP \(code)"
                )
            )
            guard code == 200 else { return [:] }

            let decoded = try JSONDecoder().decode(KMBStopETABatchResponse.self, from: data)
            let now = Date()
            var grouped: [String: [BusArrival]] = [:]
            for item in decoded.data {
                guard let route = item.route, !route.isEmpty,
                      let etaString = item.eta, !etaString.isEmpty,
                      let etaDate = Self.parseISO8601(etaString),
                      etaDate.timeIntervalSince(now) > -60 else {
                    continue
                }
                let dir = item.dir ?? ""
                let st = item.service_type.map { String($0) } ?? "1"
                let key = "\(route.uppercased())|\(dir)|\(st)"
                grouped[key, default: []].append(
                    BusArrival(
                        busOperator: .kmb,
                        etaDate: etaDate,
                        remark: item.rmk_tc ?? ""
                    )
                )
            }
            for (k, list) in grouped {
                grouped[k] = mergeAndDeduplicate(list)
            }
            return grouped
        } catch {
            let latency = Int(Date().timeIntervalSince(start) * 1000)
            await DebugLogger.shared.recordAPICall(
                APICallLogEntry(
                    busOperator: "KMB-STOP",
                    routeNo: "BATCH",
                    stopID: stopID,
                    statusCode: -1,
                    latencyMs: latency,
                    errorMessage: error.localizedDescription
                )
            )
            return [:]
        }
    }

    func fetchCTBArrivals(stopID: String, routeNo: String, expectedBound: String?) async -> [BusArrival] {
        await fetchCTB(stopID: stopID, routeNo: routeNo, expectedBound: expectedBound)
    }

    func mergeArrivals(_ arrivals: [BusArrival]) -> [BusArrival] {
        mergeAndDeduplicate(arrivals)
    }

    func fetchArrivals(for leg: PinnedTransferLeg) async -> [BusArrival] {
        var results: [BusArrival] = []

        async let kmbTask: [BusArrival] = {
            if let stopID = leg.kmbBoardingStopID ?? (leg.operators.contains(.kmb) ? leg.boardingStopID : nil) {
                return await self.fetchKMB(
                    stopID: stopID,
                    routeNo: leg.routeNo,
                    serviceType: leg.serviceType,
                    expectedBound: leg.boundKMB
                )
            }
            return []
        }()

        async let ctbTask: [BusArrival] = {
            if let stopID = leg.ctbBoardingStopID ?? (leg.operators.contains(.ctb) && !leg.operators.contains(.kmb) ? leg.boardingStopID : nil) {
                return await self.fetchCTB(
                    stopID: stopID,
                    routeNo: leg.routeNo,
                    expectedBound: leg.boundCTB
                )
            }
            return []
        }()

        let kmbArrivals = await kmbTask
        let ctbArrivals = await ctbTask
        results.append(contentsOf: kmbArrivals)
        results.append(contentsOf: ctbArrivals)

        return mergeAndDeduplicate(results)
    }

    func fetchArrivals(for pinned: PinnedRoute) async -> [BusArrival] {
        var results: [BusArrival] = []

        async let kmbTask: [BusArrival] = {
            if let stopID = pinned.kmbBoardingStopID ?? (pinned.operators.contains(.kmb) ? pinned.boardingStopID : nil) {
                return await self.fetchKMB(
                    stopID: stopID,
                    routeNo: pinned.routeNo,
                    serviceType: pinned.serviceType,
                    expectedBound: pinned.boundKMB
                )
            }
            return []
        }()

        async let ctbTask: [BusArrival] = {
            if let stopID = pinned.ctbBoardingStopID ?? (pinned.operators.contains(.ctb) && !pinned.operators.contains(.kmb) ? pinned.boardingStopID : nil) {
                return await self.fetchCTB(
                    stopID: stopID,
                    routeNo: pinned.routeNo,
                    expectedBound: pinned.boundCTB
                )
            }
            return []
        }()

        let kmbArrivals = await kmbTask
        let ctbArrivals = await ctbTask
        results.append(contentsOf: kmbArrivals)
        results.append(contentsOf: ctbArrivals)

        return mergeAndDeduplicate(results)
    }

    func fetchArrivals(for match: DirectRouteMatch) async -> [BusArrival] {
        var results: [BusArrival] = []

        async let kmbTask: [BusArrival] = {
            if let stopID = match.kmbBoardingStopID {
                return await self.fetchKMB(
                    stopID: stopID,
                    routeNo: match.route.routeNo,
                    serviceType: match.route.serviceType,
                    expectedBound: match.route.boundKMB
                )
            }
            return []
        }()

        async let ctbTask: [BusArrival] = {
            if let stopID = match.ctbBoardingStopID {
                return await self.fetchCTB(
                    stopID: stopID,
                    routeNo: match.route.routeNo,
                    expectedBound: match.route.boundCTB
                )
            }
            return []
        }()

        let kmbArrivals = await kmbTask
        let ctbArrivals = await ctbTask
        results.append(contentsOf: kmbArrivals)
        results.append(contentsOf: ctbArrivals)

        return mergeAndDeduplicate(results)
    }

    private func fetchKMB(
        stopID: String,
        routeNo: String,
        serviceType: String,
        expectedBound: String?
    ) async -> [BusArrival] {
        let encodedRoute = routeNo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? routeNo
        guard let url = URL(string: "\(AppConstants.kmbETABaseURL)/\(stopID)/\(encodedRoute)/\(serviceType)") else {
            return []
        }

        let start = Date()
        do {
            let (data, response) = try await session.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let latency = Int(Date().timeIntervalSince(start) * 1000)

            await DebugLogger.shared.recordAPICall(
                APICallLogEntry(
                    busOperator: "KMB",
                    routeNo: routeNo,
                    stopID: stopID,
                    statusCode: code,
                    latencyMs: latency,
                    errorMessage: code == 200 ? nil : "HTTP \(code)"
                )
            )
            guard code == 200 else { return [] }

            let decoded = try JSONDecoder().decode(KMBETAResponse.self, from: data)
            let now = Date()
            return decoded.data.compactMap { item -> BusArrival? in
                if let expectedBound, let dir = item.dir, dir != expectedBound {
                    return nil
                }
                guard let etaString = item.eta, !etaString.isEmpty,
                      let etaDate = Self.parseISO8601(etaString),
                      etaDate.timeIntervalSince(now) > -60 else {
                    return nil
                }
                return BusArrival(
                    busOperator: .kmb,
                    etaDate: etaDate,
                    remark: item.rmk_tc ?? ""
                )
            }
        } catch {
            let latency = Int(Date().timeIntervalSince(start) * 1000)
            await DebugLogger.shared.recordAPICall(
                APICallLogEntry(
                    busOperator: "KMB",
                    routeNo: routeNo,
                    stopID: stopID,
                    statusCode: -1,
                    latencyMs: latency,
                    errorMessage: error.localizedDescription
                )
            )
            return []
        }
    }

    private func fetchCTB(
        stopID: String,
        routeNo: String,
        expectedBound: String?
    ) async -> [BusArrival] {
        let encodedRoute = routeNo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? routeNo
        guard let url = URL(string: "\(AppConstants.ctbETABaseURL)/\(stopID)/\(encodedRoute)") else {
            return []
        }

        let start = Date()
        do {
            let (data, response) = try await session.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let latency = Int(Date().timeIntervalSince(start) * 1000)

            await DebugLogger.shared.recordAPICall(
                APICallLogEntry(
                    busOperator: "CTB",
                    routeNo: routeNo,
                    stopID: stopID,
                    statusCode: code,
                    latencyMs: latency,
                    errorMessage: code == 200 ? nil : "HTTP \(code)"
                )
            )
            guard code == 200 else { return [] }

            let decoded = try JSONDecoder().decode(CTBETAResponse.self, from: data)
            let now = Date()
            return decoded.data.compactMap { item -> BusArrival? in
                if let expectedBound, let dir = item.dir, dir != expectedBound {
                    return nil
                }
                guard let etaString = item.eta, !etaString.isEmpty,
                      let etaDate = Self.parseISO8601(etaString),
                      etaDate.timeIntervalSince(now) > -60 else {
                    return nil
                }
                return BusArrival(
                    busOperator: .ctb,
                    etaDate: etaDate,
                    remark: item.rmk_tc ?? ""
                )
            }
        } catch {
            let latency = Int(Date().timeIntervalSince(start) * 1000)
            await DebugLogger.shared.recordAPICall(
                APICallLogEntry(
                    busOperator: "CTB",
                    routeNo: routeNo,
                    stopID: stopID,
                    statusCode: -1,
                    latencyMs: latency,
                    errorMessage: error.localizedDescription
                )
            )
            return []
        }
    }

    private func mergeAndDeduplicate(_ arrivals: [BusArrival]) -> [BusArrival] {
        let sorted = arrivals.sorted { $0.etaDate < $1.etaDate }
        var deduped: [BusArrival] = []
        for item in sorted {
            let isDuplicate = deduped.contains { existing in
                existing.busOperator == item.busOperator &&
                abs(existing.etaDate.timeIntervalSince(item.etaDate)) < 35
            }
            if isDuplicate {
                continue
            }
            deduped.append(item)
        }
        return Array(deduped.prefix(6))
    }

    private static let isoLock = NSLock()
    private static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func parseISO8601(_ str: String) -> Date? {
        isoLock.lock()
        defer { isoLock.unlock() }
        if let d = isoWithFractional.date(from: str) { return d }
        return isoStandard.date(from: str)
    }
}

private struct KMBStopETABatchResponse: Decodable {
    let data: [KMBStopETABatchItem]
}

private struct KMBStopETABatchItem: Decodable {
    let route: String?
    let dir: String?
    let service_type: Int?
    let eta: String?
    let rmk_tc: String?
}

private struct KMBETAResponse: Decodable {
    let data: [KMBETAItem]
}

private struct KMBETAItem: Decodable {
    let dir: String?
    let eta: String?
    let rmk_tc: String?
}

private struct CTBETAResponse: Decodable {
    let data: [CTBETAItem]
}

private struct CTBETAItem: Decodable {
    let dir: String?
    let eta: String?
    let rmk_tc: String?
}
