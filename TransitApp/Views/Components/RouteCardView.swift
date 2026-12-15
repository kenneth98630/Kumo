import SwiftUI

struct RouteCardView: View {
    let candidate: RadarCandidate
    let tokens: ThemeTokens
    let now: Date
    let isHero: Bool

    var body: some View {
        let disp = candidate.displayArrivals(at: now)
        let primary = disp.primary
        let secondary = disp.secondary
        let missedFirst = disp.missedFirst
        let totalMins = Int(round(candidate.estimatedTotalMinutes(at: now)))

        VStack(alignment: .leading, spacing: isHero ? 12 : 8) {
            HStack(alignment: .center, spacing: 10) {
                // Left: Route Badge + Boarding Stop Info
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        OperatorBadge(
                            routeNo: candidate.routeNo,
                            operatorKind: candidate.operatorKind,
                            tokens: tokens,
                            compact: !isHero || candidate.transfer != nil
                        )

                        if let transfer = candidate.transfer {
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(tokens.textMuted)

                            OperatorBadge(
                                routeNo: transfer.secondRouteNo,
                                operatorKind: transfer.secondOperatorKind,
                                tokens: tokens,
                                compact: true
                            )
                        }

                        if candidate.isTransferRelay {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9, weight: .bold))
                                Text("轉乘續程")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                            }
                            .foregroundStyle(tokens.isDark ? tokens.statusCatchable : tokens.accentSkyDeep)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(tokens.isDark ? tokens.elevatedSurface : tokens.accentSkySoft)
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(tokens.isDark ? tokens.borderStrong : tokens.border, lineWidth: 1)
                            )
                            .fixedSize()
                        } else if candidate.isPinned {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9, weight: .bold))
                                Text("常用")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                            }
                            .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(tokens.isDark ? tokens.elevatedSurface : tokens.accentSkySoft)
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(tokens.isDark ? tokens.borderStrong : tokens.border, lineWidth: 1)
                            )
                            .fixedSize()
                        } else if isHero && candidate.transfer == nil {
                            Text("最快方案")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSakuraDeep)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(tokens.isDark ? tokens.controlSurface : tokens.accentSakuraSoft)
                                )
                                .fixedSize()
                        }

                        if let fareText = candidate.formattedFare {
                            Text(fareText)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.textPrimary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(tokens.isDark ? tokens.elevatedSurface : tokens.recessedSurface)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(tokens.border, lineWidth: 1)
                                )
                                .fixedSize()
                        }
                    }

                    Text(stopHeadline)
                        .font(.system(isHero ? .headline : .subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    HStack(spacing: 6) {
                        if candidate.isFarPinned {
                            Label(
                                String(format: "距站 %.1f km", candidate.walkToStopMeters / 1000.0),
                                systemImage: "location"
                            )
                            .monospacedDigit()
                            if !candidate.alightingStopName.isEmpty {
                                Text("·")
                                Text("往 \(candidate.alightingStopName)")
                            }
                        } else if candidate.isPinned {
                            Label("步行 \(candidate.walkToStopMinutes) 分", systemImage: "figure.walk")
                                .monospacedDigit()
                            if !candidate.alightingStopName.isEmpty {
                                Text("·")
                                Text("往 \(candidate.alightingStopName)")
                            }
                        } else {
                            Label("步行 \(candidate.walkToStopMinutes) 分", systemImage: "figure.walk")
                                .monospacedDigit()
                            Text("·")
                            Text("\(candidate.stopsBetween) 站")
                                .monospacedDigit()
                            if primary != nil {
                                Text("·")
                                Text("約 \(totalMins) 分到")
                                    .monospacedDigit()
                            }
                        }
                    }
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                    if let missed = missedFirst {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.badge.exclamationmark")
                                .font(.system(size: 10, weight: .semibold))
                            Text("前 \(missed.minutesFrom(now)) 分趕不上")
                                .strikethrough(!disp.allMissed)
                        }
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(disp.allMissed ? tokens.statusWarning : tokens.textMuted)
                        .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                // Right: Primary Catchable ETA + Next 2 ETAs (Protected against wrapping)
                VStack(alignment: .trailing, spacing: 4) {
                    if let primary {
                        let mins = primary.minutesFrom(now)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            if candidate.operatorKind == .joint {
                                MiniOperatorTag(busOperator: primary.busOperator, tokens: tokens)
                            }
                            Text(mins == 0 ? "即將" : "\(mins)")
                                .font(.system(size: isHero ? 32 : 24, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .contentTransition(.numericText())
                                .foregroundStyle(disp.allMissed ? tokens.statusWarning : etaHighlightColor(minutes: mins))
                            if mins > 0 {
                                Text("分")
                                    .font(.system(size: isHero ? 14 : 12, weight: .semibold, design: .rounded))
                                    .lineLimit(1)
                                    .foregroundStyle(tokens.textSecondary)
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)

                        if !secondary.isEmpty {
                            HStack(spacing: 4) {
                                ForEach(Array(secondary.enumerated()), id: \.offset) { idx, item in
                                    if idx > 0 {
                                        Text("/")
                                            .foregroundStyle(tokens.textMuted)
                                    }
                                    if candidate.operatorKind == .joint {
                                        Text(item.busOperator.shortBadge)
                                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                                            .foregroundStyle(item.busOperator == .kmb ? tokens.kmbText : tokens.ctbText)
                                    }
                                    Text("\(item.minutesFrom(now))分")
                                        .monospacedDigit()
                                        .foregroundStyle(tokens.textSecondary)
                                }
                            }
                            .font(.system(.caption, design: .rounded, weight: .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    } else {
                        Text("暫無班次")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(tokens.textMuted)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            }

            if let transfer = candidate.transfer {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSkyDeep)
                    Text(transferFooterText(transfer))
                        .font(.system(.caption, design: .rounded, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            } else if isHero && !candidate.isPinned {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tokens.textMuted)
                    Text("下車：\(candidate.alightingStopName)（再步行 \(candidate.walkFromStopMinutes) 分）")
                        .font(.system(.caption, design: .rounded, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, isHero ? 18 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                .fill(tokens.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                .strokeBorder(isHero ? tokens.borderStrong : tokens.border, lineWidth: 1)
        )
        .shadow(
            color: isHero ? tokens.shadowColor : tokens.shadowColor.opacity(0.45),
            radius: isHero ? tokens.shadowRadius : 10,
            x: 0,
            y: isHero ? tokens.shadowY : 4
        )
    }

    private var stopHeadline: String {
        if candidate.isPinned && candidate.transfer == nil && !candidate.alightingStopName.isEmpty && candidate.alightingStopName != candidate.boardingStopName {
            return "\(candidate.boardingStopName) → \(candidate.alightingStopName)"
        }
        return candidate.boardingStopName
    }

    private func transferFooterText(_ transfer: TransferLegInfo) -> String {
        let estNote = candidate.isEstimatedFare ? " · 未計轉乘優惠" : ""
        if let leg2ETAs = transfer.secondArrivals, !leg2ETAs.isEmpty {
            let mins = leg2ETAs.prefix(2).map { item -> String in
                let m = item.minutesFrom(now)
                return m == 0 ? "即將" : "\(m)分"
            }.joined(separator: " / ")
            return "轉 \(transfer.secondRouteNo)（\(transfer.transferStopName)）· 即時 \(mins)\(estNote)"
        }
        return "於 \(transfer.transferStopName) 轉乘 \(transfer.secondRouteNo) → \(candidate.alightingStopName)\(estNote)"
    }

    private func etaHighlightColor(minutes: Int) -> Color {
        if minutes <= 2 {
            return tokens.statusWarning
        }
        return tokens.isDark ? tokens.textPrimary : tokens.textPrimary
    }
}
