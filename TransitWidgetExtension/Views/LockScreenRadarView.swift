import SwiftUI
import WidgetKit

/// Lock Screen Accessory Rectangular widget.
/// Strictly adapts to Vibrant / Accented monochrome rendering without relying on colored fills.
struct LockScreenRadarView: View {
    let entry: RadarWidgetEntry

    var body: some View {
        if let top = entry.snapshot.candidates.first {
            let split = top.splitArrivals(at: entry.date)
            let primary = split.catchable.first
            let secondary = split.catchable.dropFirst().first

            VStack(alignment: .leading, spacing: 3) {
                // Line 1 (Bold): Route (or Leg1->Leg2) · Stop Name
                Text("\(routeTitle(for: top)) · \(top.boardingStopName)")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                // Line 2 (Monospaced): ETA1 / ETA2 · Walk
                Text(etaLine(primary: primary, secondary: secondary, walkMins: top.walkToStopMinutes))
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Kumo")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                Text(entry.snapshot.statusMessage ?? "暫無直達班次")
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

    private func etaLine(primary: BusArrival?, secondary: BusArrival?, walkMins: Int) -> String {
        if let primary {
            let pText = primary.minutesFrom(entry.date) == 0 ? "即將" : "\(primary.minutesFrom(entry.date))分"
            if let secondary {
                return "\(pText) / \(secondary.minutesFrom(entry.date))分 · 步行\(walkMins)分"
            }
            return "\(pText) · 步行\(walkMins)分"
        }
        return "暫無班次 · 步行\(walkMins)分"
    }
}
