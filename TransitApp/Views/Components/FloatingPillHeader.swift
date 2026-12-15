import SwiftUI

struct FloatingPillHeader: View {
    let tokens: ThemeTokens
    let destinations: [SavedDestination]
    let activeDestination: SavedDestination?
    let isAutoSelected: Bool
    let isRefreshing: Bool
    let themePreference: AppThemePreference
    let onSelectDestination: (SavedDestination) -> Void
    let onEnableAuto: () -> Void
    let onAddDestination: () -> Void
    let onRefresh: () -> Void
    let onToggleTheme: () -> Void
    let onOpenSettings: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.adaptiveMetrics) private var metrics
    @State private var spinAngle: Double = 0

    var body: some View {
        HStack(spacing: 10) {
            // Left: Destination Floating Pill
            Menu {
                if !destinations.isEmpty {
                    Button {
                        onEnableAuto()
                    } label: {
                        Label("依時段自動切換", systemImage: isAutoSelected ? "checkmark.circle.fill" : "clock.arrow.circlepath")
                    }
                    Divider()
                    ForEach(destinations) { dest in
                        Button {
                            onSelectDestination(dest)
                        } label: {
                            Label(
                                dest.name,
                                systemImage: (!isAutoSelected && activeDestination?.id == dest.id)
                                    ? "checkmark"
                                    : dest.icon
                            )
                        }
                    }
                    Divider()
                }
                Button {
                    onAddDestination()
                } label: {
                    Label("新增 / 標記目的地", systemImage: "mappin.and.ellipse")
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: activeDestination?.icon ?? "house.fill")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)

                    Text(pillTitle)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(tokens.textMuted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    Capsule()
                        .fill(tokens.cardSurface)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(tokens.border, lineWidth: 1)
                )
                .shadow(color: tokens.shadowColor.opacity(0.6), radius: 10, x: 0, y: 4)
            }

            Spacer(minLength: 4)

            // Right: Independent Circular Orbs (Protected from left pill squeezing)
            HStack(spacing: metrics.tier == .compact ? 6 : 8) {
                orbButton(systemName: "arrow.clockwise", accessibilityLabel: "重新整理") {
                    if !reduceMotion {
                        withAnimation(.easeInOut(duration: 0.55)) {
                            spinAngle += 360
                        }
                    }
                    onRefresh()
                }
                .rotationEffect(.degrees(spinAngle))
                .disabled(isRefreshing)

                orbButton(systemName: themeIconName, accessibilityLabel: "切換外觀主題") {
                    onToggleTheme()
                }

                orbButton(systemName: "slider.horizontal.3", accessibilityLabel: "開啟設定") {
                    onOpenSettings()
                }
            }
            .fixedSize()
            .layoutPriority(1)
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .dynamicTypeSize(.xSmall ... .xxLarge)
    }

    private var pillTitle: String {
        guard let activeDestination else { return "設定目的地" }
        return isAutoSelected ? "\(activeDestination.name) · 自動" : activeDestination.name
    }

    private var themeIconName: String {
        switch themePreference {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    private func orbButton(systemName: String, accessibilityLabel: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(tokens.textPrimary)
                .frame(width: metrics.headerOrbSize, height: metrics.headerOrbSize)
                .background(
                    Circle()
                        .fill(tokens.cardSurface)
                )
                .overlay(
                    Circle()
                        .strokeBorder(tokens.border, lineWidth: 1)
                )
                .shadow(color: tokens.shadowColor.opacity(0.5), radius: 8, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}
