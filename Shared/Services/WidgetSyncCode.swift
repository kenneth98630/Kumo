import Foundation
import CryptoKit

// MARK: - Legacy v1 Payload (`KUMO1:...`, LZFSE)
struct KumoSyncPayload: Codable {
    let d: [SavedDestination]   // destinations
    let p: [PinnedRoute]        // pinned routes (including transfer legs)
    let t: AppThemePreference   // theme
    let r: Double               // walkRadiusMeters
    let s: SortStrategy         // sortStrategy
    let b: [String]             // blockedRoutes
    let a: UUID?                // activeDestinationID
    let w: WalkingPace?         // walkingPace (Optional for v0.5.0 backward compatibility)
    let asw: Bool?              // autoSwitchByTime
    let sh: Int?                // homeSwitchHour
    let m: RouteSortMode?       // sortMode
}

// MARK: - Ultra-Compact v2 Payload (`KUMO2:<Base64URL>#`, ZLIB)
struct KumoSyncV2Dest: Codable {
    let i: UUID
    let n: String
    let c: String
    let la: Double
    let ln: Double
    let h: Bool
}

struct KumoSyncV2Transfer: Codable {
    let k: String   // routeKey
    let b: String   // boardingStopID
    let a: String?  // alightingStopID
}

struct KumoSyncV2Pin: Codable {
    let i: UUID
    let d: UUID?                // destinationID
    let k: String               // routeKey
    let b: String               // boardingStopID
    let a: String?              // alightingStopID
    let p: Bool                 // alwaysPin
    let x: KumoSyncV2Transfer?  // optional Leg 2 transfer
}

struct KumoSyncV2Payload: Codable {
    let t: Int                  // Unix timestamp (seconds) — newest block wins!
    let d: [KumoSyncV2Dest]     // compact destinations (5-decimal coords)
    let p: [KumoSyncV2Pin]      // slim pinned routes (hydrated from local SQLite)
    let th: AppThemePreference  // theme
    let r: Int                  // walkRadiusMeters
    let s: SortStrategy         // sortStrategy
    let m: RouteSortMode        // sortMode
    let w: WalkingPace          // walkingPace
    let b: [String]             // blockedRoutes
    let a: UUID?                // activeDestinationID
    let e: Bool                 // autoSwitchByTime
    let h: Int                  // homeSwitchHour
}

struct DecodedSyncResult {
    let canonicalCode: String
    let payload: KumoSyncPayload
    let timestamp: Int
}

enum WidgetSyncCode {
    static let v1Prefix = "KUMO1:"
    static let v2Prefix = "KUMO2:"
    static let v2Suffix = "#"
    // Keep legacy alias for existing callers/tests
    static let prefix = v1Prefix

    /// Encodes into ultra-compact self-delimiting `KUMO2:<Base64URL>#` using Foundation `.zlib` compression.
    static func encode(
        destinations: [SavedDestination],
        pinnedRoutes: [PinnedRoute],
        preferences: UserPreferences,
        timestamp: Int = Int(Date().timeIntervalSince1970)
    ) -> String? {
        let compactDests = destinations.map { dest in
            KumoSyncV2Dest(
                i: dest.id,
                n: dest.name,
                c: dest.icon,
                la: (dest.coordinate.latitude * 100_000).rounded() / 100_000,
                ln: (dest.coordinate.longitude * 100_000).rounded() / 100_000,
                h: dest.isHome
            )
        }
        let compactPins = pinnedRoutes.map { pin in
            KumoSyncV2Pin(
                i: pin.id,
                d: pin.destinationID,
                k: pin.routeKey,
                b: pin.boardingStopID,
                a: pin.alightingStopID,
                p: pin.alwaysPin,
                x: pin.transferLeg.map {
                    KumoSyncV2Transfer(k: $0.routeKey, b: $0.boardingStopID, a: $0.alightingStopID)
                }
            )
        }
        let v2 = KumoSyncV2Payload(
            t: timestamp,
            d: compactDests,
            p: compactPins,
            th: preferences.theme,
            r: Int(preferences.walkRadiusMeters.rounded()),
            s: preferences.sortStrategy,
            m: preferences.sortMode,
            w: preferences.walkingPace,
            b: preferences.blockedRoutes,
            a: preferences.activeDestinationID,
            e: preferences.autoSwitchByTime,
            h: preferences.homeSwitchHour
        )
        let encoder = JSONEncoder()
        guard let jsonData = try? encoder.encode(v2),
              let compressed = try? (jsonData as NSData).compressed(using: .zlib) as Data else {
            return nil
        }
        return v2Prefix + base64URLEncode(compressed) + v2Suffix
    }

    /// Tear-proof, newest-wins extractor:
    /// 1. Scans the entire input via regex `KUMO2:([A-Za-z0-9\-_]+)#` to find ALL intact `KUMO2:` blocks
    ///    (even when pasted before, after, or right inside the middle of an old code!).
    /// 2. Decodes all intact blocks and picks the one with the largest timestamp `t`.
    /// 3. Only falls back to legacy `KUMO1:` when zero valid `KUMO2:` blocks exist.
    static func extractLatest(from raw: String) -> DecodedSyncResult? {
        let pattern = #"KUMO2:([A-Za-z0-9\-_]+)#"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
            let ns = raw as NSString
            let matches = regex.matches(in: raw, options: [], range: NSRange(location: 0, length: ns.length))
            var best: DecodedSyncResult? = nil
            for match in matches {
                guard match.numberOfRanges >= 2 else { continue }
                let fullToken = ns.substring(with: match.range(at: 0))
                let body = ns.substring(with: match.range(at: 1))
                if let v2 = decodeV2Body(body) {
                    let converted = convertV2ToPayload(v2)
                    let candidate = DecodedSyncResult(canonicalCode: fullToken, payload: converted, timestamp: v2.t)
                    if let cur = best {
                        if candidate.timestamp >= cur.timestamp {
                            best = candidate
                        }
                    } else {
                        best = candidate
                    }
                }
            }
            if let best {
                return best
            }
        }

        // Legacy fallback: KUMO1:...
        let cleaned = raw.components(separatedBy: .whitespacesAndNewlines).joined()
        if let v1 = decodeV1(cleaned) {
            return DecodedSyncResult(canonicalCode: cleaned, payload: v1, timestamp: 0)
        }
        return nil
    }

    /// Convenience decode returning the winning `KumoSyncPayload` (supports both KUMO2 and legacy KUMO1).
    static func decode(_ raw: String) -> KumoSyncPayload? {
        extractLatest(from: raw)?.payload
    }

    private static func decodeV2Body(_ body: String) -> KumoSyncV2Payload? {
        guard let compressed = base64URLDecode(body),
              let jsonData = try? (compressed as NSData).decompressed(using: .zlib) as Data else {
            return nil
        }
        return try? JSONDecoder().decode(KumoSyncV2Payload.self, from: jsonData)
    }

    private static func convertV2ToPayload(_ v2: KumoSyncV2Payload) -> KumoSyncPayload {
        let dests = v2.d.map { d in
            SavedDestination(
                id: d.i,
                name: d.n,
                icon: d.c,
                coordinate: GeoPoint(latitude: d.la, longitude: d.ln),
                addressNote: "",
                isHome: d.h
            )
        }
        let pins: [PinnedRoute] = v2.p.map { p in
            if let hydrated = BusIndexStore.shared.hydratePinnedRoute(
                id: p.i,
                destinationID: p.d,
                routeKey: p.k,
                boardingStopID: p.b,
                alightingStopID: p.a,
                alwaysPin: p.p,
                leg2RouteKey: p.x?.k,
                leg2BoardingStopID: p.x?.b,
                leg2AlightingStopID: p.x?.a
            ) {
                return hydrated
            }
            // Safe fallback when SQLite isn't present yet (e.g. unit test sandbox or missing DB)
            let fallbackRouteNo = p.k.split(separator: "+").first.map(String.init)
                ?? p.k.split(separator: "-").first.map(String.init)
                ?? p.k
            let fallbackLeg2: PinnedTransferLeg? = p.x.map { x in
                let r2No = x.k.split(separator: "+").first.map(String.init)
                    ?? x.k.split(separator: "-").first.map(String.init)
                    ?? x.k
                return PinnedTransferLeg(
                    routeKey: x.k,
                    routeNo: r2No,
                    operators: [.kmb],
                    boundKMB: "O",
                    boundCTB: nil,
                    serviceType: "1",
                    boardingStopID: x.b,
                    boardingStopName: x.b,
                    boardingLat: 0,
                    boardingLng: 0,
                    alightingStopID: x.a
                )
            }
            return PinnedRoute(
                id: p.i,
                destinationID: p.d,
                routeKey: p.k,
                routeNo: fallbackRouteNo,
                operators: [.kmb],
                boundKMB: "O",
                boundCTB: nil,
                serviceType: "1",
                boardingStopID: p.b,
                boardingStopName: p.b,
                boardingLat: 0,
                boardingLng: 0,
                alightingStopID: p.a,
                transferLeg: fallbackLeg2,
                alwaysPin: p.p
            )
        }
        return KumoSyncPayload(
            d: dests,
            p: pins,
            t: v2.th,
            r: Double(v2.r),
            s: v2.s,
            b: v2.b,
            a: v2.a,
            w: v2.w,
            asw: v2.e,
            sh: v2.h,
            m: v2.m
        )
    }

    private static func decodeV1(_ cleaned: String) -> KumoSyncPayload? {
        guard cleaned.hasPrefix(v1Prefix) else { return nil }
        let body = String(cleaned.dropFirst(v1Prefix.count))
        guard let compressed = base64URLDecode(body),
              let jsonData = try? (compressed as NSData).decompressed(using: .lzfse) as Data else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(KumoSyncPayload.self, from: jsonData)
    }

    static func sha256Hex(_ raw: String) -> String {
        let cleaned = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        let digest = SHA256.hash(data: Data(cleaned.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64URLDecode(_ str: String) -> Data? {
        var b64 = str
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = b64.count % 4
        if remainder > 0 {
            b64.append(String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: b64)
    }
}
