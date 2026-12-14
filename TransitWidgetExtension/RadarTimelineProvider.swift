import Foundation
import WidgetKit
import SwiftUI

struct RadarWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: RadarSnapshot
    let themePreference: AppThemePreference
    let diagnosticTag: String
}

struct RadarTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> RadarWidgetEntry {
        RadarWidgetEntry(
            date: Date(),
            snapshot: Self.sampleSnapshot(now: Date()),
            themePreference: AppGroupStore.shared.loadPreferences().theme,
            diagnosticTag: AppGroupStore.shared.widgetDiagnosticTag
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (RadarWidgetEntry) -> Void) {
        let now = Date()
        let prefs = AppGroupStore.shared.loadPreferences()
        let cached = AppGroupStore.shared.loadSnapshot() ?? Self.sampleSnapshot(now: now)
        completion(RadarWidgetEntry(
            date: now,
            snapshot: cached,
            themePreference: prefs.theme,
            diagnosticTag: AppGroupStore.shared.widgetDiagnosticTag
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RadarWidgetEntry>) -> Void) {
        Task {
            let now = Date()
            let prefs = AppGroupStore.shared.loadPreferences()
            let diagTag = AppGroupStore.shared.widgetDiagnosticTag

            // Strictly never download or parse hk-bus-crawling JSON inside Widget Extension (30MB RAM limit).
            guard BusIndexStore.shared.hasLocalIndex else {
                // If Main App already saved a cached snapshot with candidates in the shared container, display it!
                if let cached = AppGroupStore.shared.loadSnapshot(), !cached.candidates.isEmpty {
                    let entry = RadarWidgetEntry(date: now, snapshot: cached, themePreference: prefs.theme, diagnosticTag: diagTag)
                    let nextReload = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
                    completion(Timeline(entries: [entry], policy: .after(nextReload)))
                    return
                }

                let resolvedDest = AppGroupStore.shared.resolveActiveDestination(at: now)
                let promptSnapshot = RadarSnapshot(
                    updatedAt: now,
                    userLocation: AppGroupStore.shared.loadLastLocation(),
                    usedCachedLocation: false,
                    destination: resolvedDest.destination,
                    isAutoSelectedDestination: resolvedDest.isAuto,
                    candidates: [],
                    statusMessage: resolvedDest.destination == nil
                        ? "請先開啟主 App 標記目的地"
                        : "請先開啟主 App 下載巴士站點索引",
                    indexVersion: nil
                )
                let entry = RadarWidgetEntry(date: now, snapshot: promptSnapshot, themePreference: prefs.theme, diagnosticTag: diagTag)
                let nextReload = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(1800)
                completion(Timeline(entries: [entry], policy: .after(nextReload)))
                return
            }

            let fresh = await RadarEngine.shared.refreshSnapshot(source: "Widget")
            let tickBase = Date()
            let freshDiagTag = AppGroupStore.shared.widgetDiagnosticTag

            // Emit 1-minute countdown ticks for the next 15 minutes using the fetched ETAs
            var entries: [RadarWidgetEntry] = []
            for minuteOffset in 0..<15 {
                let tickDate = Calendar.current.date(byAdding: .minute, value: minuteOffset, to: tickBase) ?? tickBase
                entries.append(
                    RadarWidgetEntry(
                        date: tickDate,
                        snapshot: fresh,
                        themePreference: prefs.theme,
                        diagnosticTag: freshDiagTag
                    )
                )
            }

            let nextReload = Calendar.current.date(byAdding: .minute, value: 15, to: tickBase) ?? tickBase.addingTimeInterval(900)
            completion(Timeline(entries: entries, policy: .after(nextReload)))
        }
    }

    private static func sampleSnapshot(now: Date) -> RadarSnapshot {
        let sampleHome = SavedDestination(
            name: "家",
            icon: "house.fill",
            coordinate: GeoPoint(latitude: 22.4445, longitude: 114.0222),
            isHome: true
        )
        let c1 = RadarCandidate(
            routeKey: "sample-968",
            routeNo: "968",
            operatorKind: .kmb,
            destinationName: "元朗（西）",
            boardingStopID: "SAMPLE1",
            boardingStopName: "銅鑼灣崇光百貨",
            alightingStopID: "SAMPLE2",
            alightingStopName: "形點 I",
            walkToStopMeters: 210,
            walkFromStopMeters: 180,
            stopsBetween: 8,
            estimatedRideMinutes: 35,
            arrivals: [
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(4 * 60), remark: ""),
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(14 * 60), remark: "")
            ]
        )
        let c2 = RadarCandidate(
            routeKey: "sample-101",
            routeNo: "101",
            operatorKind: .joint,
            destinationName: "觀塘（裕民坊）",
            boardingStopID: "SAMPLE3",
            boardingStopName: "灣仔消防局",
            alightingStopID: "SAMPLE4",
            alightingStopName: "牛頭角下邨",
            walkToStopMeters: 300,
            walkFromStopMeters: 220,
            stopsBetween: 12,
            estimatedRideMinutes: 28,
            arrivals: [
                BusArrival(busOperator: .ctb, etaDate: now.addingTimeInterval(6 * 60), remark: ""),
                BusArrival(busOperator: .kmb, etaDate: now.addingTimeInterval(15 * 60), remark: "")
            ]
        )
        return RadarSnapshot(
            updatedAt: now,
            userLocation: GeoPoint(latitude: 22.2800, longitude: 114.1845),
            usedCachedLocation: false,
            destination: sampleHome,
            isAutoSelectedDestination: true,
            candidates: [c1, c2],
            statusMessage: nil,
            indexVersion: "v2026.12"
        )
    }
}
