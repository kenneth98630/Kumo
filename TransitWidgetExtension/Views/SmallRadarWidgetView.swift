import SwiftUI
import WidgetKit
import AppIntents

struct SmallRadarWidgetView: View {
    let entry: RadarWidgetEntry
    let tokens: ThemeTokens

    var body: some View {
        GeometryReader { proxy in
            let wm = AdaptiveWidgetMetrics(size: proxy.size)
            contentView(wm: wm)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .dynamicTypeSize(.xSmall ... .large)
        }
    }

    @ViewBuilder
    private func contentView(wm: AdaptiveWidgetMetrics) -> some View {
        if let top = entry.snapshot.candidates.first(where: { !$0.arrivals.isEmpty && !($0.transfer?.secondLegNoETA ?? false) }) {
            let disp = top.displayArrivals(at: entry.date)
            let primary = disp.primary
            let secondary = disp.secondary.first
            let missedFirst = disp.missedFirst

            VStack(alignment: .leading, spacing: wm.smallRowSpacing) {
                // Top Row: Tappable Destination Switcher Pill | Instant Refresh Button
                HStack(spacing: 4) {
                    destinationCyclePill(wm: wm)

                    Spacer(minLength: 2)

                    Button(intent: RefreshRadarIntent()) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: wm.isCompactSmall ? 10 : 11, weight: .bold))
                            .foregroundStyle(tokens.textSecondary)
                            .frame(width: wm.smallOrbSize, height: wm.smallOrbSize)
                            .background(Circle().fill(tokens.controlSurface))
                            .overlay(Circle().strokeBorder(tokens.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }

                // Route Pill Row (+ transfer or pinned star) with ViewThatFits fallback for 141pt SE widgets
                ViewThatFits(in: .horizontal) {
                    routePillRow(top: top, compactLabel: false)
                    routePillRow(top: top, compactLabel: true)
                }

                // Stop Name + Walk / Fare / Missed Alert
                VStack(alignment: .leading, spacing: 1) {
                    Text(top.boardingStopName)
                        .font(.system(wm.isCompactSmall ? .caption2 : .caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    ViewThatFits(in: .horizontal) {
                        Text(subtitleText(for: top, missedFirst: missedFirst, includeFare: true))
                            .font(.system(size: wm.isCompactSmall ? 9.5 : 10, weight: missedFirst != nil ? .semibold : .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(missedFirst != nil ? tokens.statusWarning : tokens.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        Text(subtitleText(for: top, missedFirst: missedFirst, includeFare: false))
                            .font(.system(size: wm.isCompactSmall ? 9.5 : 10, weight: missedFirst != nil ? .semibold : .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(missedFirst != nil ? tokens.statusWarning : tokens.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }

                Spacer(minLength: 0)

                // Bottom: Hero ETA + Next ETA + Timestamp
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    if let primary {
                        let mins = primary.minutesFrom(entry.date)
                        Text(mins == 0 ? "即將" : "\(mins)")
                            .font(.system(size: wm.smallHeroETAFontSize, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .contentTransition(.numericText())
                            .foregroundStyle((disp.allMissed || mins <= 2) ? tokens.statusWarning : tokens.textPrimary)
                            .layoutPriority(1)
                        if mins > 0 {
                            Text("分")
                                .font(.system(wm.isCompactSmall ? .caption2 : .caption, design: .rounded, weight: .bold))
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(tokens.textSecondary)
                        }
                    } else {
                        Text("暫無")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(tokens.textMuted)
                            .lineLimit(1)
                            .fixedSize()
                    }

                    Spacer(minLength: 2)

                    VStack(alignment: .trailing, spacing: 1) {
                        if let secondary {
                            Text("下班 \(secondary.minutesFrom(entry.date))分")
                                .font(.system(size: wm.isCompactSmall ? 9 : 10, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(tokens.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        Text(Self.timeFormatter.string(from: entry.snapshot.updatedAt))
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tokens.textMuted)
                            .lineLimit(1)
                    }
                }
            }
        } else {
            fallbackView(wm: wm)
        }
    }

    @ViewBuilder
    private func routePillRow(top: RadarCandidate, compactLabel: Bool) -> some View {
        HStack(spacing: 4) {
            OperatorBadge(
                routeNo: top.routeNo,
                operatorKind: top.operatorKind,
                tokens: tokens,
                compact: true
            )

            if let transfer = top.transfer {
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(tokens.textMuted)
                Text(transfer.secondRouteNo)
                    .font(.system(.caption2, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if top.isPinned && !compactLabel {
                    Image(systemName: "star.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSkyDeep)
                }
            } else if top.isTransferRelay {
                HStack(spacing: 2) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 8, weight: .bold))
                    if !compactLabel {
                        Text("續程")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                    }
                }
                .foregroundStyle(tokens.isDark ? tokens.statusCatchable : tokens.accentSkyDeep)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Capsule().fill(tokens.isDark ? tokens.elevatedSurface : tokens.accentSkySoft))
                .fixedSize()
            } else if top.isPinned {
                HStack(spacing: 2) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 8, weight: .bold))
                    if !compactLabel {
                        Text("常用")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                    }
                }
                .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Capsule().fill(tokens.isDark ? tokens.elevatedSurface : tokens.accentSkySoft))
                .fixedSize()
            }
        }
    }

    private func destinationCyclePill(wm: AdaptiveWidgetMetrics) -> some View {
        Button(intent: CycleDestinationIntent()) {
            HStack(spacing: 4) {
                Image(systemName: entry.snapshot.destination?.icon ?? "house.fill")
                    .font(.system(size: wm.isCompactSmall ? 9 : 10, weight: .semibold))
                    .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                Text(entry.snapshot.destination?.name ?? "Kumo")
                    .font(.system(size: wm.isCompactSmall ? 10 : 11, weight: .bold, design: .rounded))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(tokens.textMuted)
            }
            .padding(.horizontal, wm.isCompactSmall ? 6 : 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(tokens.controlSurface))
            .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func subtitleText(for candidate: RadarCandidate, missedFirst: BusArrival?, includeFare: Bool) -> String {
        let farePart = includeFare ? (candidate.formattedFare.map { " · \($0)" } ?? "") : ""
        if let missed = missedFirst {
            return "\(BusArrival.missedText(minutes: missed.minutesFrom(entry.date), compact: !includeFare))\(farePart)"
        }
        if candidate.isFarPinned {
            return String(format: "距站 %.1f km%@", candidate.walkToStopMeters / 1000.0, farePart)
        } else if let transfer = candidate.transfer {
            return "轉 \(transfer.secondRouteNo) · 步\(candidate.walkToStopMinutes)分\(farePart)"
        } else {
            return "步\(candidate.walkToStopMinutes)分\(farePart)"
        }
    }

    private func fallbackView(wm: AdaptiveWidgetMetrics) -> some View {
        VStack(alignment: .leading, spacing: wm.isCompactSmall ? 6 : 8) {
            HStack {
                destinationCyclePill(wm: wm)
                Spacer()
                Button(intent: RefreshRadarIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: wm.isCompactSmall ? 10 : 11, weight: .bold))
                        .foregroundStyle(tokens.textSecondary)
                        .frame(width: wm.smallOrbSize, height: wm.smallOrbSize)
                        .background(Circle().fill(tokens.controlSurface))
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            Spacer()
            Text(entry.snapshot.statusMessage ?? "點右上刷新以偵測最快巴士")
                .font(.system(wm.isCompactSmall ? .caption2 : .caption, design: .rounded, weight: .medium))
                .foregroundStyle(tokens.textSecondary)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
            Spacer()
            Text(entry.diagnosticTag)
                .font(.system(size: 8, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tokens.textMuted.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}
