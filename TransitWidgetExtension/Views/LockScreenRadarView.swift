import SwiftUI
import WidgetKit

/// Lock Screen Accessory Rectangular widget.
/// Strictly adapts to Vibrant / Accented monochrome rendering and automatically follows activeDestinationID.
struct LockScreenRadarView: View {
    let entry: RadarWidgetEntry

    var body: some View {
        let prefix = entry.snapshot.destination?.lockScreenEmoji ?? "📍"

        if let top = entry.snapshot.candidates.first(where: { !$0.arrivals.isEmpty && !($0.transfer?.secondLegNoETA ?? false) }) {
            let disp = top.displayArrivals(at: entry.date)
            let primary = disp.primary
            let secondary = disp.secondary.first
            let missedFirst = disp.missedFirst

            VStack(alignment: .leading, spacing: 2) {
                // Line 1 (Bold): Destination Icon (+ ★ if pinned) + Route (+ compact fare when space allows) · Stop Name
                let farePart = (missedFirst == nil && top.transfer == nil) ? (top.formattedFare.map { " \($0)" } ?? "") : ""
                Text("\(prefix)\(top.isPinned ? " ★" : "") \(routeTitle(for: top))\(farePart) · \(top.boardingStopName)")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                // Line 2 (Monospaced): ETA / Missed alert · Walk or Distance
                Text(etaLine(for: top, primary: primary, secondary: secondary, missedFirst: missedFirst, allMissed: disp.allMissed))
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dynamicTypeSize(.xSmall ... .medium)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(prefix) \(entry.snapshot.destination?.name ?? "Kumo")")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(entry.snapshot.statusMessage ?? "暫無班次")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dynamicTypeSize(.xSmall ... .medium)
        }
    }

    private func routeTitle(for candidate: RadarCandidate) -> String {
        if let t = candidate.transfer {
            return "\(candidate.routeNo)→\(t.secondRouteNo)"
        }
        return candidate.routeNo
    }

    private func etaLine(
        for candidate: RadarCandidate,
        primary: BusArrival?,
        secondary: BusArrival?,
        missedFirst: BusArrival?,
        allMissed: Bool
    ) -> String {
        let distPart: String
        if candidate.isTransferRelay {
            distPart = "轉乘續程"
        } else if candidate.isFarPinned {
            distPart = String(format: "距%.1fkm", candidate.walkToStopMeters / 1000.0)
        } else {
            distPart = "步\(candidate.walkToStopMinutes)分"
        }

        if let missed = missedFirst {
            let missedStr = BusArrival.missedText(minutes: missed.minutesFrom(entry.date), compact: true)
            if allMissed {
                return "\(missedStr) · \(distPart)"
            }
            if let primary {
                let pText = primary.minutesFrom(entry.date) == 0 ? "即將" : "\(primary.minutesFrom(entry.date))分"
                return "\(pText) \(missedStr) · \(distPart)"
            }
        }

        if let primary {
            let pText = primary.minutesFrom(entry.date) == 0 ? "即將" : "\(primary.minutesFrom(entry.date))分"
            if let secondary {
                return "\(pText) / \(secondary.minutesFrom(entry.date))分 · \(distPart)"
            }
            return "\(pText) · \(distPart)"
        }
        return "暫無班次 · \(distPart)"
    }
}
