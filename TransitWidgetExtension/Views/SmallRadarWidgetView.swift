import SwiftUI
import WidgetKit
import AppIntents

struct SmallRadarWidgetView: View {
    let entry: RadarWidgetEntry
    let tokens: ThemeTokens

    var body: some View {
        if let top = entry.snapshot.candidates.first {
            let split = top.splitArrivals(at: entry.date)
            let primary = split.catchable.first
            let secondary = split.catchable.dropFirst().first

            VStack(alignment: .leading, spacing: 6) {
                // Top Row: Route Pill (+ optional transfer route) | Instant Refresh Button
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
                    } else {
                        Image(systemName: entry.snapshot.destination?.icon ?? "house.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(tokens.textMuted)
                    }

                    Spacer(minLength: 2)

                    Button(intent: RefreshRadarIntent()) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(tokens.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(tokens.controlSurface))
                            .overlay(Circle().strokeBorder(tokens.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 2)

                // Middle: Stop Name + Walk Time
                VStack(alignment: .leading, spacing: 2) {
                    Text(top.boardingStopName)
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    if let transfer = top.transfer {
                        Text("轉 \(transfer.secondRouteNo) · 步行 \(top.walkToStopMinutes) 分")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } else {
                        Text("步行約 \(top.walkToStopMinutes) 分")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 2)

                // Bottom: Hero ETA + Next ETA + Timestamp
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    if let primary {
                        let mins = primary.minutesFrom(entry.date)
                        Text(mins == 0 ? "即將" : "\(mins)")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(mins <= 2 ? tokens.statusWarning : tokens.textPrimary)
                            .layoutPriority(1)
                        if mins > 0 {
                            Text("分")
                                .font(.system(.caption, design: .rounded, weight: .bold))
                                .foregroundStyle(tokens.textSecondary)
                        }
                    } else {
                        Text("暫無")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(tokens.textMuted)
                    }

                    Spacer(minLength: 2)

                    VStack(alignment: .trailing, spacing: 1) {
                        if let secondary {
                            Text("下班 \(secondary.minutesFrom(entry.date))分")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(tokens.textSecondary)
                                .lineLimit(1)
                        }
                        Text(Self.timeFormatter.string(from: entry.snapshot.updatedAt))
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tokens.textMuted)
                    }
                }
            }
        } else {
            fallbackView
        }
    }

    private var fallbackView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Kumo")
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .foregroundStyle(tokens.textPrimary)
                Spacer()
                Button(intent: RefreshRadarIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(tokens.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(tokens.controlSurface))
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text(entry.snapshot.statusMessage ?? "點右上刷新以偵測最快回家巴士")
                .font(.system(.caption, design: .rounded, weight: .medium))
                .foregroundStyle(tokens.textSecondary)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
            Spacer()
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}
