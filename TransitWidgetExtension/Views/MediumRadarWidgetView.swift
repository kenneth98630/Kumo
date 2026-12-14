import SwiftUI
import WidgetKit
import AppIntents

struct MediumRadarWidgetView: View {
    let entry: RadarWidgetEntry
    let tokens: ThemeTokens

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Single-line Header
            HStack(spacing: 6) {
                Image(systemName: entry.snapshot.destination?.icon ?? "house.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)

                Text("Kumo · \(entry.snapshot.destination?.name ?? "回家")")
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)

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

                Button(intent: RefreshRadarIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(tokens.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(tokens.controlSurface))
                        .overlay(Circle().strokeBorder(tokens.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            if entry.snapshot.candidates.isEmpty {
                Spacer(minLength: 4)
                Text(entry.snapshot.statusMessage ?? "附近暫無直達尾班車 · 點右上刷新")
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .foregroundStyle(tokens.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer(minLength: 4)
            } else {
                // Strictly aligned 3-column Top 3 rows
                VStack(spacing: 6) {
                    ForEach(Array(entry.snapshot.candidates.prefix(3))) { candidate in
                        rowView(for: candidate)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func rowView(for candidate: RadarCandidate) -> some View {
        let split = candidate.splitArrivals(at: entry.date)
        let primary = split.catchable.first
        let secondary = split.catchable.dropFirst().first

        return HStack(spacing: 8) {
            // Column 1: Fixed-width Route Pill
            OperatorBadge(
                routeNo: candidate.routeNo,
                operatorKind: candidate.operatorKind,
                tokens: tokens,
                compact: true,
                fixedWidth: 52
            )

            // Column 2: Stop Name + Walk Time
            VStack(alignment: .leading, spacing: 1) {
                Text(candidate.boardingStopName)
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if let transfer = candidate.transfer {
                    Text("轉 \(transfer.secondRouteNo) (\(transfer.transferStopName)) · 步行 \(candidate.walkToStopMinutes) 分")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    Text("步行 \(candidate.walkToStopMinutes) 分")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textMuted)
                        .lineLimit(1)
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
                        .foregroundStyle(mins <= 2 ? tokens.statusWarning : tokens.textPrimary)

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
