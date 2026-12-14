import SwiftUI

struct HomeRadarView: View {
    @ObservedObject var viewModel: RadarViewModel
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showSettings = false
    @State private var showDestinationPicker = false
    @State private var editingDestination: SavedDestination? = nil

    private var tokens: ThemeTokens {
        ThemeTokens.resolve(preference: viewModel.preferences.theme, systemScheme: systemScheme)
    }

    var body: some View {
        let resolvedDest = viewModel.activeDestinationResolution

        ZStack {
            AppCanvasBackground(tokens: tokens)

            VStack(spacing: 0) {
                FloatingPillHeader(
                    tokens: tokens,
                    destinations: viewModel.destinations,
                    activeDestination: resolvedDest.destination,
                    isAutoSelected: resolvedDest.isAuto,
                    isRefreshing: viewModel.isRefreshing,
                    themePreference: viewModel.preferences.theme,
                    onSelectDestination: { viewModel.selectDestination($0) },
                    onEnableAuto: { viewModel.enableAutoDestination() },
                    onAddDestination: {
                        editingDestination = nil
                        showDestinationPicker = true
                    },
                    onRefresh: {
                        Task { await viewModel.refreshRadar(triggerHaptic: true) }
                    },
                    onToggleTheme: { viewModel.cycleThemeQuickly() },
                    onOpenSettings: { showSettings = true }
                )

                mainContent(activeDestination: resolvedDest.destination)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: tokens.isDark)
        .sheet(isPresented: $showSettings) {
            SettingsSheet(
                viewModel: viewModel,
                tokens: tokens,
                onAddDestination: {
                    showSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        editingDestination = nil
                        showDestinationPicker = true
                    }
                },
                onEditDestination: { dest in
                    showSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        editingDestination = dest
                        showDestinationPicker = true
                    }
                }
            )
            .presentationDetents([.large])
            .presentationCornerRadius(ThemeTokens.sheetRadius)
        }
        .sheet(isPresented: $showDestinationPicker) {
            DestinationPickerSheet(
                tokens: tokens,
                existing: editingDestination,
                isFirstDestination: viewModel.destinations.isEmpty
            ) { saved in
                viewModel.upsertDestination(saved)
            }
            .presentationDetents([.large])
            .presentationCornerRadius(ThemeTokens.sheetRadius)
        }
    }

    @ViewBuilder
    private func mainContent(activeDestination: SavedDestination?) -> some View {
        if activeDestination == nil {
            emptyStateView(
                message: "還沒有設定「家」的位置喔，標記後即可隨時偵測最快回家的巴士",
                buttonTitle: "先在地圖標記你的家",
                isBusy: false
            ) {
                editingDestination = nil
                showDestinationPicker = true
            }
        } else if !viewModel.hasIndex {
            emptyStateView(
                message: viewModel.isSyncingIndex
                    ? "正在下載香港九巴與城巴離線站點索引，請稍候…"
                    : (viewModel.indexErrorMessage ?? "首次使用需要下載香港巴士離線索引（約數秒，之後免流量秒查）"),
                buttonTitle: viewModel.isSyncingIndex ? "下載中…" : "立即下載離線索引",
                isBusy: viewModel.isSyncingIndex
            ) {
                Task { await viewModel.syncBusIndex() }
            }
        } else if let snapshot = viewModel.snapshot, !snapshot.candidates.isEmpty {
            ScrollView {
                LazyVStack(spacing: 14) {
                    if let banner = snapshot.statusMessage {
                        Text(banner)
                            .font(.system(.caption, design: .rounded, weight: .medium))
                            .foregroundStyle(tokens.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                    .fill(tokens.recessedSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                    .strokeBorder(tokens.border, lineWidth: 1)
                            )
                    }

                    ForEach(Array(snapshot.candidates.enumerated()), id: \.element.id) { index, candidate in
                        RouteCardView(
                            candidate: candidate,
                            tokens: tokens,
                            now: snapshot.updatedAt,
                            isHero: index == 0
                        )
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }

                    footerStatusLine(snapshot: snapshot)
                        .padding(.top, 10)
                        .padding(.bottom, 24)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .animation(
                    reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86),
                    value: snapshot.candidates.map(\.id)
                )
            }
            .refreshable {
                await viewModel.refreshRadar(triggerHaptic: true)
            }
        } else {
            emptyStateView(
                message: viewModel.isRefreshing
                    ? "正在定位並搜尋最快回家的巴士…"
                    : (viewModel.snapshot?.statusMessage ?? "暫無候選直達路線，點下方重新搜尋"),
                buttonTitle: viewModel.isRefreshing ? "搜尋中…" : "重新偵測",
                isBusy: viewModel.isRefreshing
            ) {
                Task { await viewModel.refreshRadar(triggerHaptic: true) }
            }
        }
    }

    private func emptyStateView(
        message: String,
        buttonTitle: String,
        isBusy: Bool,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 18) {
            Spacer()
            Text(message)
                .font(.system(.body, design: .rounded, weight: .medium))
                .foregroundStyle(tokens.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            Button(action: action) {
                HStack(spacing: 8) {
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(tokens.primaryButtonText)
                    }
                    Text(buttonTitle)
                }
            }
            .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
            .disabled(isBusy)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func footerStatusLine(snapshot: RadarSnapshot) -> some View {
        let timeText = Self.timeFormatter.string(from: snapshot.updatedAt)
        var parts: [String] = ["上次更新 \(timeText)"]
        if let km = snapshot.distanceToDestinationKm {
            parts.append(String(format: "距目標 %.1f km", km))
        }
        if let ver = snapshot.indexVersion {
            parts.append("離線索引 \(ver)")
        }

        return Text(parts.joined(separator: " · "))
            .font(.system(.caption2, design: .rounded, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(tokens.textMuted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}
