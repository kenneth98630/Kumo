import SwiftUI
import WidgetKit

/// Lock Screen Accessory Rectangular widget.
/// Strictly adapts to Vibrant / Accented monochrome rendering and automatically follows activeDestinationID.
struct LockScreenRadarView: View {
    let entry: RadarWidgetEntry

    var body: some View {
        let prefix = entry.snapshot.destination?.lockScreenEmoji ?? "📍"

        if let top = entry.snapshot.candidates.first {
            let split = top.splitArrivals(at: entry.date)
            let primary = split.catchable.first
            let secondary = split.catchable.dropFirst().first

            VStack(alignment: .leading, spacing: 3) {
                // Line 1 (Bold): Destination Icon (+ ★ if pinned) + Route (or Leg1->Leg2) · Stop Name
                Text("\(prefix)\(top.isPinned ? " ★" : "") \(routeTitle(for: top)) · \(top.boardingStopName)")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                // Line 2 (Monospaced): ETA1 / ETA2 · Walk or Distance
                Text(etaLine(for: top, primary: primary, secondary: secondary))
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(prefix) \(entry.snapshot.destination?.name ?? "Kumo")")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                Text(entry.snapshot.statusMessage ?? "暫無班次")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func routeTitle(for candidate: RadarCandidate) -> String {
        if let t = candidate.transfer {
            return "\(candidate.routeNo)→\(t.secondRouteNo)"
        }
        return candidate.routeNo
    }

    private func etaLine(for candidate: RadarCandidate, primary: BusArrival?, secondary: BusArrival?) -> String {
        let distPart: String
        if candidate.isTransferRelay {
            distPart = "轉乘續程"
        } else if candidate.isFarPinned {
            distPart = String(format: "距%.1fkm", candidate.walkToStopMeters / 1000.0)
        } else {
            distPart = "步行\(candidate.walkToStopMinutes)分"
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
