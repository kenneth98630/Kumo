import SwiftUI
import UIKit

struct SettingsSheet: View {
    @ObservedObject var viewModel: RadarViewModel
    let tokens: ThemeTokens
    let onAddDestination: () -> Void
    let onEditDestination: (SavedDestination) -> Void
    let onManagePinnedRoutes: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var blockedInput: String = ""
    @State private var showDebugSheet: Bool = false
    @State private var syncCodeCopied: Bool = false

    var body: some View {
        ZStack {
            tokens.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                // Header with circular close button
                HStack {
                    Text("設定")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(tokens.textPrimary)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(tokens.textSecondary)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(tokens.controlSurface))
                            .overlay(Circle().strokeBorder(tokens.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

                ScrollView {
                    VStack(spacing: 16) {
                        // 0. Free Sideload Widget Sync Code Card (only shown when App Group is unavailable / C:NIL)
                        if !AppGroupStore.shared.isAppGroupAvailable {
                            settingsCard(title: "桌面小組件同步（免費自簽專用）") {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("長按桌面小組件 → 編輯小工具 → 直接貼上即可（免刪舊碼）。\n只需貼一次，2×2、4×2 與鎖屏小組件及目的地輪換皆自動互通。")
                                        .font(.system(.caption, design: .rounded, weight: .medium))
                                        .foregroundStyle(tokens.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)

                                    Button {
                                        if let code = AppGroupStore.shared.generateSyncCode() {
                                            UIPasteboard.general.string = code
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            syncCodeCopied = true
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
                                                syncCodeCopied = false
                                            }
                                        }
                                    } label: {
                                        Label(
                                            syncCodeCopied ? "已複製短配置碼！打開編輯小工具直接貼上即可（免刪舊碼）" : "一鍵複製小組件短配置碼",
                                            systemImage: syncCodeCopied ? "checkmark" : "doc.on.doc"
                                        )
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))

                                    if let previewCode = AppGroupStore.shared.generateSyncCode(), previewCode.count > 2400 {
                                        Text("提示：目前配置碼長度 \(previewCode.count) 字元偏長，建議精簡部分不常用路線以確保小組件貼上流暢。")
                                            .font(.system(.caption2, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(tokens.statusWarning)
                                    }
                                }
                            }
                        }

                        // 1. Destinations & Schedule
                        settingsCard(title: "目的地與時段規則") {
                            VStack(spacing: 12) {
                                ForEach(viewModel.destinations) { dest in
                                    HStack(spacing: 10) {
                                        Image(systemName: dest.icon)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                                            .frame(width: 28, height: 28)
                                            .background(Circle().fill(tokens.controlSurface))

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(dest.name)
                                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                                    .foregroundStyle(tokens.textPrimary)
                                                if dest.isHome {
                                                    Text("預設回家")
                                                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                                                        .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSakuraDeep)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(Capsule().fill(tokens.isDark ? tokens.controlSurface : tokens.accentSakuraSoft))
                                                }
                                            }
                                            Text(String(format: "%.4f, %.4f", dest.coordinate.latitude, dest.coordinate.longitude))
                                                .font(.system(.caption2, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(tokens.textMuted)
                                        }

                                        Spacer()

                                        Button("編輯") {
                                            onEditDestination(dest)
                                        }
                                        .font(.system(.caption, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.textSecondary)

                                        Button {
                                            viewModel.deleteDestination(dest)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 12))
                                                .foregroundStyle(tokens.statusMissed)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                Button {
                                    onAddDestination()
                                } label: {
                                    Label("在地圖新增目的地", systemImage: "plus.circle.fill")
                                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                                .fill(tokens.controlSurface)
                                        )
                                }
                                .buttonStyle(.plain)

                                Divider().overlay(tokens.border)

                                Toggle(isOn: Binding(
                                    get: { viewModel.preferences.autoSwitchByTime },
                                    set: {
                                        viewModel.preferences.autoSwitchByTime = $0
                                        viewModel.persistPreferences(reloadWidgets: true)
                                    }
                                )) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("依時段自動切換目的地")
                                            .font(.system(.subheadline, design: .rounded, weight: .medium))
                                            .foregroundStyle(tokens.textPrimary)
                                        Text("\(viewModel.preferences.homeSwitchHour):00 後自動切回「家」")
                                            .font(.system(.caption, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(tokens.textMuted)
                                    }
                                }
                                .tint(tokens.isDark ? Color(hex: 0x4ADE80) : tokens.accentSkyDeep)
                            }
                        }

                        // 2. Pinned Custom Bus Routes Card
                        Button {
                            onManagePinnedRoutes()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("常用巴士路線（\(viewModel.pinnedRoutes.count) 條）")
                                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("手動固定常搭路線與上車站，支援不限距離置頂")
                                        .font(.system(.caption, design: .rounded))
                                        .foregroundStyle(tokens.textMuted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(tokens.textMuted)
                            }
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                                    .fill(tokens.cardSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                                    .strokeBorder(tokens.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)

                        // 3. Walk Radius & Route Preferences
                        settingsCard(title: "步行與路線偏好") {
                            VStack(alignment: .leading, spacing: 14) {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("上/下車最大步行半徑")
                                            .font(.system(.subheadline, design: .rounded, weight: .medium))
                                            .foregroundStyle(tokens.textPrimary)
                                        Spacer()
                                        Text("\(Int(viewModel.preferences.walkRadiusMeters))m")
                                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                                    }

                                    Slider(
                                        value: Binding(
                                            get: { viewModel.preferences.walkRadiusMeters },
                                            set: { viewModel.preferences.walkRadiusMeters = $0 }
                                        ),
                                        in: AppConstants.minWalkRadiusMeters...AppConstants.maxWalkRadiusMeters,
                                        step: 50,
                                        onEditingChanged: { editing in
                                            if !editing {
                                                viewModel.persistPreferences(reloadWidgets: true)
                                                Task { await viewModel.refreshRadar() }
                                            }
                                        }
                                    )
                                    .tint(tokens.isDark ? Color(hex: 0xD8DBE2) : tokens.accentSkyDeep)

                                    HStack {
                                        Text("300m")
                                        Spacer()
                                        Text("800m")
                                    }
                                    .font(.system(.caption2, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(tokens.textMuted)
                                }

                                Divider().overlay(tokens.border)

                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("步行速度（計算趕不趕得上）")
                                            .font(.system(.subheadline, design: .rounded, weight: .medium))
                                            .foregroundStyle(tokens.textPrimary)
                                        Spacer()
                                        Text("\(Int(viewModel.preferences.walkingPace.metersPerMinute)) m/分")
                                            .font(.system(.caption, design: .rounded, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(tokens.textMuted)
                                    }

                                    HStack(spacing: 6) {
                                        ForEach(WalkingPace.allCases) { pace in
                                            let selected = viewModel.preferences.walkingPace == pace
                                            Button {
                                                viewModel.preferences.walkingPace = pace
                                                viewModel.persistPreferences(reloadWidgets: true)
                                                Task { await viewModel.refreshRadar() }
                                            } label: {
                                                Text(pace.displayName)
                                                    .font(.system(.caption, design: .rounded, weight: .semibold))
                                                    .foregroundStyle(selected ? tokens.primaryButtonText : tokens.textSecondary)
                                                    .frame(maxWidth: .infinity)
                                                    .padding(.vertical, 8)
                                                    .background(
                                                        Capsule().fill(
                                                            selected
                                                                ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSky)
                                                                : tokens.controlSurface
                                                        )
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }

                                Divider().overlay(tokens.border)

                                VStack(alignment: .leading, spacing: 8) {
                                    Text("推薦排序模式")
                                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                                        .foregroundStyle(tokens.textPrimary)

                                    HStack(spacing: 8) {
                                        ForEach(RouteSortMode.allCases) { mode in
                                            let selected = viewModel.preferences.sortMode == mode
                                            Button {
                                                viewModel.preferences.sortMode = mode
                                                viewModel.persistPreferences(reloadWidgets: true)
                                                Task { await viewModel.refreshRadar() }
                                            } label: {
                                                Text(mode.displayName)
                                                    .font(.system(.caption, design: .rounded, weight: .semibold))
                                                    .foregroundStyle(selected ? tokens.primaryButtonText : tokens.textSecondary)
                                                    .frame(maxWidth: .infinity)
                                                    .padding(.vertical, 8)
                                                    .background(
                                                        Capsule().fill(
                                                            selected
                                                                ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSky)
                                                                : tokens.controlSurface
                                                        )
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }

                                    Text(viewModel.preferences.sortMode.descriptionText)
                                        .font(.system(.caption2, design: .rounded))
                                        .foregroundStyle(tokens.textMuted)
                                        .fixedSize(horizontal: false, vertical: true)

                                    if !AppGroupStore.shared.isAppGroupAvailable {
                                        Text("免費自簽提醒：更改排序後請點上方「一鍵複製小組件配置碼」同步至桌面小組件。")
                                            .font(.system(.caption2, design: .rounded, weight: .medium))
                                            .foregroundStyle(tokens.statusWarning)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }

                                if viewModel.preferences.sortMode == .fastest {
                                    Divider().overlay(tokens.border)

                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("最快到達細項")
                                            .font(.system(.subheadline, design: .rounded, weight: .medium))
                                            .foregroundStyle(tokens.textPrimary)

                                        HStack(spacing: 8) {
                                            ForEach(SortStrategy.allCases) { strategy in
                                                let selected = viewModel.preferences.sortStrategy == strategy
                                                Button {
                                                    viewModel.preferences.sortStrategy = strategy
                                                    viewModel.persistPreferences(reloadWidgets: true)
                                                    Task { await viewModel.refreshRadar() }
                                                } label: {
                                                    Text(strategy == .fastestHome ? "最快到家" : "最快來車")
                                                        .font(.system(.caption, design: .rounded, weight: .semibold))
                                                        .foregroundStyle(selected ? tokens.primaryButtonText : tokens.textSecondary)
                                                        .frame(maxWidth: .infinity)
                                                        .padding(.vertical, 8)
                                                        .background(
                                                            Capsule().fill(
                                                                selected
                                                                    ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSky)
                                                                    : tokens.controlSurface
                                                            )
                                                        )
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }

                                Divider().overlay(tokens.border)

                                // Blocked Routes
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("屏蔽慢線（例：1A、104）")
                                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                                        .foregroundStyle(tokens.textPrimary)

                                    HStack(spacing: 8) {
                                        TextField("輸入路線號…", text: $blockedInput)
                                            .font(.system(.subheadline, design: .rounded))
                                            .foregroundStyle(tokens.textPrimary)
                                            .textInputAutocapitalization(.characters)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                                    .fill(tokens.controlSurface)
                                            )

                                        Button("屏蔽") {
                                            viewModel.addBlockedRoute(blockedInput)
                                            blockedInput = ""
                                        }
                                        .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                                    }

                                    if !viewModel.preferences.blockedRoutes.isEmpty {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 8) {
                                                ForEach(viewModel.preferences.blockedRoutes, id: \.self) { routeNo in
                                                    HStack(spacing: 4) {
                                                        Text(routeNo)
                                                            .font(.system(.caption, design: .rounded, weight: .bold))
                                                            .monospacedDigit()
                                                        Button {
                                                            viewModel.removeBlockedRoute(routeNo)
                                                        } label: {
                                                            Image(systemName: "xmark")
                                                                .font(.system(size: 9, weight: .bold))
                                                        }
                                                        .buttonStyle(.plain)
                                                    }
                                                    .foregroundStyle(tokens.textSecondary)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 5)
                                                    .background(Capsule().fill(tokens.controlSurface))
                                                    .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 3. Appearance (3-Segment Capsule Selector)
                        settingsCard(title: "外觀主題") {
                            HStack(spacing: 6) {
                                ForEach(AppThemePreference.allCases) { pref in
                                    let isSelected = viewModel.preferences.theme == pref
                                    Button {
                                        viewModel.updateTheme(pref)
                                    } label: {
                                        Text(pref.displayName)
                                            .font(.system(.caption, design: .rounded, weight: .semibold))
                                            .foregroundStyle(isSelected ? tokens.primaryButtonText : tokens.textSecondary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                            .background(
                                                Capsule().fill(
                                                    isSelected
                                                        ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSky)
                                                        : Color.clear
                                                )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(4)
                            .background(Capsule().fill(tokens.controlSurface))
                        }

                        // 4. Offline Index Sync
                        settingsCard(title: "離線站點索引") {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("版本：\(viewModel.diagnostics.indexVersion)")
                                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("站點 \(viewModel.diagnostics.sqliteStopCount) · 路線 \(viewModel.diagnostics.sqliteRouteCount)")
                                        .font(.system(.caption, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(tokens.textMuted)
                                }
                                Spacer()
                                Button {
                                    Task { await viewModel.syncBusIndex() }
                                } label: {
                                    Text(viewModel.isSyncingIndex ? "同步中…" : "更新索引")
                                }
                                .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                                .disabled(viewModel.isSyncingIndex)
                            }
                        }

                        // 5. Developer Debug Entry Card
                        Button {
                            viewModel.reloadDiagnostics()
                            showDebugSheet = true
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("診斷與除錯面板（Developer Debug）")
                                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("檢視 GPS 精度、App Group 互通、API 耗時與 SQLite 狀態")
                                        .font(.system(.caption, design: .rounded))
                                        .foregroundStyle(tokens.textMuted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(tokens.textMuted)
                            }
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                                    .fill(tokens.cardSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                                    .strokeBorder(tokens.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
                .scrollDismissesKeyboard(.interactively)
                .dynamicTypeSize(.xSmall ... .xxLarge)
            }
        }
        .sheet(isPresented: $showDebugSheet) {
            DebugDiagnosticsView(
                diagnostics: viewModel.diagnostics,
                tokens: tokens,
                onRefresh: { viewModel.reloadDiagnostics() }
            )
            .presentationDetents([.large])
            .presentationCornerRadius(ThemeTokens.sheetRadius)
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(.caption, design: .rounded, weight: .bold))
                .foregroundStyle(tokens.textMuted)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                .fill(tokens.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                .strokeBorder(tokens.border, lineWidth: 1)
        )
    }
}
