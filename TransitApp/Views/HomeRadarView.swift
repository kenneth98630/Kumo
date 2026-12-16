import SwiftUI
import UIKit

private enum MainTab {
    case radar
    case nearby
}

struct HomeRadarView: View {
    @ObservedObject var viewModel: RadarViewModel
    @StateObject private var nearbyVM = NearbyBusViewModel()
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var activeTab: MainTab = .radar
    @State private var showSettings = false
    @State private var showDestinationPicker = false
    @State private var showPinnedRoutes = false
    @State private var pendingAfterSettings: PendingSheetAction? = nil
    @State private var quickPinFromNearby: NearbyRouteItem? = nil
    @State private var editingDestination: SavedDestination? = nil
    @State private var syncCodeCopied: Bool = false
    @State private var showHiddenNoETA: Bool = false

    private enum PendingSheetAction {
        case addDestination
        case editDestination(SavedDestination)
        case managePinnedRoutes
    }

    private var tokens: ThemeTokens {
        ThemeTokens.resolve(preference: viewModel.preferences.theme, systemScheme: systemScheme)
    }

    var body: some View {
        let resolvedDest = viewModel.activeDestinationResolution

        GeometryReader { geo in
            let metrics = AdaptiveLayoutMetrics(width: geo.size.width)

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
                            if activeTab == .radar {
                                Task { await viewModel.refreshRadar(triggerHaptic: true) }
                            } else {
                                Task { await nearbyVM.loadIfNeeded(force: true) }
                            }
                        },
                        onToggleTheme: { viewModel.cycleThemeQuickly() },
                        onOpenSettings: { showSettings = true }
                    )
                    .readableContentColumn()

                    if activeTab == .radar {
                        mainContent(activeDestination: resolvedDest.destination, metrics: metrics)
                    } else {
                        NearbyBusView(
                            nearbyVM: nearbyVM,
                            radarVM: viewModel,
                            tokens: tokens
                        ) { item in
                            quickPinFromNearby = item
                            showPinnedRoutes = true
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    floatingBottomSwitcher
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                }
            }
            .environment(\.adaptiveMetrics, metrics)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: tokens.isDark)
        .sheet(isPresented: $showSettings, onDismiss: {
            guard let pending = pendingAfterSettings else { return }
            pendingAfterSettings = nil
            switch pending {
            case .addDestination:
                editingDestination = nil
                showDestinationPicker = true
            case .editDestination(let dest):
                editingDestination = dest
                showDestinationPicker = true
            case .managePinnedRoutes:
                showPinnedRoutes = true
            }
        }) {
            SettingsSheet(
                viewModel: viewModel,
                tokens: tokens,
                onAddDestination: {
                    pendingAfterSettings = .addDestination
                    showSettings = false
                },
                onEditDestination: { dest in
                    pendingAfterSettings = .editDestination(dest)
                    showSettings = false
                },
                onManagePinnedRoutes: {
                    pendingAfterSettings = .managePinnedRoutes
                    showSettings = false
                }
            )
            .presentationDetents([.large])
            .presentationCornerRadius(ThemeTokens.sheetRadius)
        }
        .sheet(isPresented: $showPinnedRoutes, onDismiss: {
            quickPinFromNearby = nil
        }) {
            PinnedRouteSheet(
                viewModel: viewModel,
                tokens: tokens,
                quickPinItem: quickPinFromNearby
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
    private func mainContent(activeDestination: SavedDestination?, metrics: AdaptiveLayoutMetrics) -> some View {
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
                LazyVStack(spacing: metrics.cardStackSpacing) {
                    // Subtle quick-action bar for Pinned Routes (+ Free Sideload Widget Sync Code pill when C:NIL)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            if !AppGroupStore.shared.isAppGroupAvailable {
                                Button {
                                    copyWidgetSyncCode()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: syncCodeCopied ? "checkmark" : "square.on.square")
                                            .font(.system(size: 10, weight: .bold))
                                        Text(syncCodeCopied ? "已複製短碼（直接貼上免刪舊碼）" : "小組件配置碼")
                                            .font(.system(.caption, design: .rounded, weight: .semibold))
                                    }
                                    .lineLimit(1)
                                    .fixedSize()
                                    .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(tokens.isDark ? tokens.elevatedSurface : tokens.accentSkySoft))
                                    .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                            if viewModel.preferences.sortMode == .cheapest {
                                HStack(spacing: 4) {
                                    Image(systemName: "dollarsign.circle")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("價格優先")
                                        .font(.system(.caption, design: .rounded, weight: .semibold))
                                }
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(tokens.isDark ? tokens.elevatedSurface : tokens.recessedSurface))
                                .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                            }
                            Button {
                                showPinnedRoutes = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: viewModel.pinnedRoutes.isEmpty ? "plus" : "star.fill")
                                        .font(.system(size: 10, weight: .bold))
                                    Text(viewModel.pinnedRoutes.isEmpty ? "常用線" : "常用線 (\(viewModel.pinnedRoutes.count))")
                                        .font(.system(.caption, design: .rounded, weight: .semibold))
                                        .monospacedDigit()
                                }
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(tokens.textSecondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(tokens.cardSurface))
                                .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .dynamicTypeSize(.xSmall ... .xxLarge)

                    if let banner = snapshot.statusMessage {
                        Text(banner)
                            .font(.system(.caption, design: .rounded, weight: .medium))
                            .foregroundStyle(tokens.statusWarning)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        VStack(spacing: 12) {
                            ForEach(Array(snapshot.candidates.enumerated()), id: \.element.id) { index, candidate in
                                RouteCardView(
                                    candidate: candidate,
                                    tokens: tokens,
                                    now: context.date,
                                    isHero: index == 0
                                )
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                            }
                        }
                    }

                    if snapshot.distantPinnedCount > 0 {
                        Button {
                            showPinnedRoutes = true
                        } label: {
                            Text("另有 \(snapshot.distantPinnedCount) 條常用線距目前位置超過 2km（點此管理或開啟始終置頂）")
                                .font(.system(.caption2, design: .rounded, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(tokens.textMuted)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                        .fill(tokens.recessedSurface)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    if !snapshot.hiddenNoETACandidates.isEmpty {
                        VStack(spacing: 10) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showHiddenNoETA.toggle()
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: showHiddenNoETA ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 10, weight: .bold))
                                    Text(showHiddenNoETA
                                         ? "收起暫無班次路線（\(snapshot.hiddenNoETACandidates.count)）"
                                         : "已隱藏 \(snapshot.hiddenNoETACandidates.count) 條暫無班次路線（點擊查看）")
                                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                                        .monospacedDigit()
                                }
                                .foregroundStyle(tokens.textMuted)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                        .fill(tokens.recessedSurface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                        .strokeBorder(tokens.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)

                            if showHiddenNoETA {
                                ForEach(snapshot.hiddenNoETACandidates) { hidden in
                                    RouteCardView(
                                        candidate: hidden,
                                        tokens: tokens,
                                        now: snapshot.updatedAt,
                                        isHero: false
                                    )
                                }
                            }
                        }
                    }

                    footerStatusLine(snapshot: snapshot)
                        .padding(.top, 10)
                        .padding(.bottom, 8)

                    // Guaranteed bottom clearance so the last card (including expanded hidden routes)
                    // is NEVER covered by the floating "通勤 / 附近" switcher capsule.
                    Color.clear.frame(height: 88)
                }
                .padding(.horizontal, metrics.horizontalPadding)
                .padding(.top, 8)
                .readableContentColumn()
                .animation(
                    reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86),
                    value: snapshot.candidates.map(\.id)
                )
            }
            .refreshable {
                await viewModel.refreshRadar(triggerHaptic: true)
            }
        } else {
            VStack(spacing: 0) {
                emptyStateView(
                    message: viewModel.isRefreshing
                        ? "正在定位並搜尋最快的巴士…"
                        : (viewModel.snapshot?.statusMessage ?? "暫無候選路線，點下方重新搜尋或手動加入常用線"),
                    buttonTitle: viewModel.isRefreshing ? "搜尋中…" : "重新偵測",
                    isBusy: viewModel.isRefreshing
                ) {
                    Task { await viewModel.refreshRadar(triggerHaptic: true) }
                }

                if viewModel.hasIndex {
                    Button {
                        showPinnedRoutes = true
                    } label: {
                        Label("＋ 手動添加常用巴士路線", systemImage: "star")
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .foregroundStyle(tokens.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(tokens.cardSurface))
                            .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 16)
                }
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

    private var floatingBottomSwitcher: some View {
        HStack(spacing: 4) {
            tabPillButton(tab: .radar, title: "通勤", icon: "bus.fill")
            tabPillButton(tab: .nearby, title: "附近", icon: "location.circle.fill")
        }
        .padding(5)
        .background(
            Capsule()
                .fill(tokens.cardSurface.opacity(0.95))
        )
        .overlay(
            Capsule()
                .strokeBorder(tokens.borderStrong, lineWidth: 1)
        )
        .shadow(color: tokens.shadowColor, radius: 14, x: 0, y: 6)
        .dynamicTypeSize(.xSmall ... .xxLarge)
    }

    private func tabPillButton(tab: MainTab, title: String, icon: String) -> some View {
        let selected = activeTab == tab
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if reduceMotion {
                activeTab = tab
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    activeTab = tab
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
            }
            .foregroundStyle(selected ? tokens.primaryButtonText : tokens.textSecondary)
            .padding(.horizontal, 20)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(
                    selected
                        ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSky)
                        : Color.clear
                )
            )
        }
        .buttonStyle(.plain)
    }

    private func copyWidgetSyncCode() {
        guard let code = AppGroupStore.shared.generateSyncCode() else { return }
        UIPasteboard.general.string = code
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        syncCodeCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            syncCodeCopied = false
        }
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
