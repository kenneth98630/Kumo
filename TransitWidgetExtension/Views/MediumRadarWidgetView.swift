import SwiftUI
import WidgetKit
import AppIntents

struct MediumRadarWidgetView: View {
    let entry: RadarWidgetEntry
    let tokens: ThemeTokens

    var body: some View {
        GeometryReader { proxy in
            let wm = AdaptiveWidgetMetrics(size: proxy.size)

            VStack(alignment: .leading, spacing: wm.mediumHeaderSpacing) {
                // Single-line Header with Tappable Destination Cycle Pill
                HStack(spacing: 6) {
                    Button(intent: CycleDestinationIntent()) {
                        HStack(spacing: 5) {
                            Image(systemName: entry.snapshot.destination?.icon ?? "house.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)

                            Text(entry.snapshot.destination?.name ?? "Kumo")
                                .font(.system(.caption, design: .rounded, weight: .bold))
                                .foregroundStyle(tokens.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)

                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(tokens.textMuted)
                        }
                        .padding(.horizontal, wm.isCompactMedium ? 7 : 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(tokens.controlSurface))
                        .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    if entry.snapshot.usedCachedLocation {
                        Text("· 快取位置")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(tokens.statusWarning)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Text(Self.timeFormatter.string(from: entry.snapshot.updatedAt))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textMuted)
                        .fixedSize()

                    Button(intent: RefreshRadarIntent()) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tokens.textSecondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(tokens.controlSurface))
                            .overlay(Circle().strokeBorder(tokens.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }

                let liveCandidates = entry.snapshot.candidates.filter { !$0.arrivals.isEmpty && !($0.transfer?.secondLegNoETA ?? false) }
                if liveCandidates.isEmpty {
                    Spacer(minLength: 4)
                    Text(entry.snapshot.statusMessage ?? "附近暫無實時班次 · 點右上刷新")
                        .font(.system(.caption, design: .rounded, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Text(entry.diagnosticTag)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textMuted.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .lineLimit(1)
                } else {
                    // Strictly aligned 3-column Top 3 live-ETA rows scaled to actual widget height
                    VStack(spacing: wm.mediumRowSpacing) {
                        ForEach(Array(liveCandidates.prefix(3))) { candidate in
                            rowView(for: candidate, wm: wm)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .dynamicTypeSize(.xSmall ... .large)
        }
    }

    private func rowView(for candidate: RadarCandidate, wm: AdaptiveWidgetMetrics) -> some View {
        let disp = candidate.displayArrivals(at: entry.date)
        let primary = disp.primary
        let secondary = disp.secondary.first
        let missedFirst = disp.missedFirst

        return HStack(spacing: wm.isCompactMedium ? 6 : 8) {
            // Column 1: Adaptive Fixed-width Route Pill
            OperatorBadge(
                routeNo: candidate.routeNo,
                operatorKind: candidate.operatorKind,
                tokens: tokens,
                compact: true,
                fixedWidth: wm.mediumBadgeWidth
            )

            // Column 2: Stop Name (+ minimal ★ pinned tag) + Walk / Transfer / Distance
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if candidate.isPinned {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSkyDeep)
                    }
                    let stopTitle = candidate.formattedFare.map { "\(candidate.boardingStopName) · \($0)" } ?? candidate.boardingStopName
                    Text(stopTitle)
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                if let missed = missedFirst {
                    let missedLabel = BusArrival.missedText(minutes: missed.minutesFrom(entry.date))
                    let missedSubtitle = candidate.transfer.map {
                        "\(missedLabel) · 轉 \($0.secondRouteNo)"
                    } ?? "\(missedLabel) · 步行 \(candidate.walkToStopMinutes) 分"
                    Text(missedSubtitle)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tokens.statusWarning)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else if candidate.isTransferRelay {
                    Text("轉乘續程 · 步行 \(candidate.walkToStopMinutes) 分")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tokens.isDark ? tokens.statusCatchable : tokens.accentSkyDeep)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else if candidate.isFarPinned {
                    if let transfer = candidate.transfer {
                        Text(String(format: "轉 %@ · 距站 %.1f km", transfer.secondRouteNo, candidate.walkToStopMeters / 1000.0))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tokens.textMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } else {
                        Text(String(format: "常用 · 距站 %.1f km", candidate.walkToStopMeters / 1000.0))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tokens.textMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                } else if let transfer = candidate.transfer {
                    Text("轉 \(transfer.secondRouteNo) (\(transfer.transferStopName)) · 步行 \(candidate.walkToStopMinutes) 分")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    Text(candidate.isPinned ? "常用 · 步行 \(candidate.walkToStopMinutes) 分" : "步行 \(candidate.walkToStopMinutes) 分")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            Spacer(minLength: 4)

            // Column 3: Right-aligned Primary + Secondary ETA (protected)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let primary {
                    let mins = primary.minutesFrom(entry.date)
                    Text(mins == 0 ? "即將" : "\(mins)分")
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle((disp.allMissed || mins <= 2) ? tokens.statusWarning : tokens.textPrimary)

                    if let secondary {
                        Text("/ \(secondary.minutesFrom(entry.date))分")
                            .font(.system(.caption2, design: .rounded, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(tokens.textSecondary)
                    }
                } else {
                    Text("暫無")
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.textMuted)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
        .padding(.vertical, 2)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}
