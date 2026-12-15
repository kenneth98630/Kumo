import Foundation
import CryptoKit

struct KumoSyncPayload: Codable {
    let d: [SavedDestination]   // destinations
    let p: [PinnedRoute]        // pinned routes (including transfer legs)
    let t: AppThemePreference   // theme
    let r: Double               // walkRadiusMeters
    let s: SortStrategy         // sortStrategy
    let b: [String]             // blockedRoutes
    let a: UUID?                // activeDestinationID
    let w: WalkingPace?         // walkingPace (Optional for v0.5.0 KUMO1 backward compatibility)
    let asw: Bool?              // autoSwitchByTime (Optional for v0.5.0/v0.6.0 backward compatibility)
    let sh: Int?                // homeSwitchHour (Optional for v0.5.0/v0.6.0 backward compatibility)
    let m: RouteSortMode?       // sortMode (Optional for v0.5.0/v0.6.x backward compatibility)
}

enum WidgetSyncCode {
    static let prefix = "KUMO1:"

    static func encode(
        destinations: [SavedDestination],
        pinnedRoutes: [PinnedRoute],
        preferences: UserPreferences
    ) -> String? {
        let payload = KumoSyncPayload(
            d: destinations,
            p: pinnedRoutes,
            t: preferences.theme,
            r: preferences.walkRadiusMeters,
            s: preferences.sortStrategy,
            b: preferences.blockedRoutes,
            a: preferences.activeDestinationID,
            w: preferences.walkingPace,
            asw: preferences.autoSwitchByTime,
            sh: preferences.homeSwitchHour,
            m: preferences.sortMode
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let jsonData = try? encoder.encode(payload),
              let compressed = try? (jsonData as NSData).compressed(using: .lzfse) as Data else {
            return nil
        }
        return prefix + base64URLEncode(compressed)
    }

    static func decode(_ raw: String) -> KumoSyncPayload? {
        let cleaned = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard cleaned.hasPrefix(prefix) else { return nil }
        let body = String(cleaned.dropFirst(prefix.count))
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
