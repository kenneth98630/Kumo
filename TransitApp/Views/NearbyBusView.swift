import SwiftUI

struct NearbyBusView: View {
    @ObservedObject var nearbyVM: NearbyBusViewModel
    @ObservedObject var radarVM: RadarViewModel
    let tokens: ThemeTokens
    let onQuickPin: (NearbyRouteItem) -> Void

    @Environment(\.adaptiveMetrics) private var metrics
    @State private var expandedRowID: String? = nil
    @State private var expandedStopsCache: [String: [RouteStopOption]] = [:]
    @State private var selectedHKRoute: BusRouteRecord? = nil

    private let radiusOptions: [Double] = [150, 250, 400]

    var body: some View {
        VStack(spacing: 10) {
            // Search & Mode Controls
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(tokens.textMuted)
                    TextField("搜尋全港路線號、目的地或站名（如 968、60X）…", text: $nearbyVM.searchQuery)
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(tokens.textPrimary)
                        .textInputAutocapitalization(.characters)
                        .onChange(of: nearbyVM.searchQuery) { _, newValue in
                            nearbyVM.handleSearchQueryChanged(newValue)
                        }
                    if !nearbyVM.searchQuery.isEmpty {
                        Button {
                            nearbyVM.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(tokens.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous).fill(tokens.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous).strokeBorder(tokens.border, lineWidth: 1))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        // By Route / By Stop toggle
                        HStack(spacing: 3) {
                            ForEach(NearbyViewMode.allCases) { mode in
                                let selected = nearbyVM.viewMode == mode
                                Button {
                                    nearbyVM.viewMode = mode
                                } label: {
                                    Text(mode.label)
                                        .font(.system(.caption, design: .rounded, weight: .semibold))
                                        .lineLimit(1)
                                        .fixedSize()
                                        .foregroundStyle(selected ? tokens.primaryButtonText : tokens.textSecondary)
                                        .padding(.horizontal, metrics.pillHorizontalPadding)
                                        .padding(.vertical, 6)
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
                        }
                        .padding(3)
                        .background(Capsule().fill(tokens.cardSurface))
                        .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                        .fixedSize()

                        // Night-friendly filter toggle ("僅有車")
                        Button {
                            nearbyVM.hideNoService.toggle()
                        } label: {
                            Text("僅有車")
                                .font(.system(.caption2, design: .rounded, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(nearbyVM.hideNoService ? tokens.primaryButtonText : tokens.textMuted)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(
                                        nearbyVM.hideNoService
                                            ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSky)
                                            : tokens.cardSurface
                                    )
                                )
                                .overlay(Capsule().strokeBorder(tokens.border, lineWidth: nearbyVM.hideNoService ? 0 : 1))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()

                        // Radius Selector
                        HStack(spacing: 3) {
                            ForEach(radiusOptions, id: \.self) { r in
                                let selected = nearbyVM.radiusMeters == r
                                Button {
                                    nearbyVM.radiusMeters = r
                                    Task { await nearbyVM.loadIfNeeded(force: true) }
                                } label: {
                                    Text("\(Int(r))m")
                                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                        .fixedSize()
                                        .foregroundStyle(selected ? tokens.primaryButtonText : tokens.textMuted)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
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
                        }
                        .padding(3)
                        .background(Capsule().fill(tokens.cardSurface))
                        .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                        .fixedSize()
                    }
                }
                .dynamicTypeSize(.xSmall ... .xxLarge)
            }
            .padding(.horizontal, metrics.horizontalPadding)
            .padding(.top, 4)
            .readableContentColumn()

            // Main List: HK-Wide Search Mode vs Nearby Live Mode
            if nearbyVM.isHKSearchActive {
                hkWideSearchList
            } else if nearbyVM.isLoading && nearbyVM.rows.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                        .tint(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                    Text("正在掃描附近九巴與城巴路線…")
                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                    Spacer()
                }
            } else if nearbyVM.filteredRows.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Text(nearbyVM.statusNote ?? "找不到符合條件的附近路線")
                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("重新掃描") {
                        Task { await nearbyVM.loadIfNeeded(force: true) }
                    }
                    .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                    Spacer()
                }
            } else {
                ScrollView {
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        LazyVStack(spacing: 12) {
                            if nearbyVM.viewMode == .byRoute {
                                ForEach(nearbyVM.filteredRows) { row in
                                    nearbyRouteCard(row, now: context.date)
                                }
                            } else {
                                ForEach(nearbyVM.stopGroups) { group in
                                    nearbyStopCard(group, now: context.date)
                                }
                            }

                            if nearbyVM.hasMoreUnloadedCTB {
                                Button {
                                    Task { await nearbyVM.loadMoreCTB() }
                                } label: {
                                    Text("載入更多城巴即時班次")
                                        .font(.system(.caption, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 9)
                                        .background(Capsule().fill(tokens.cardSurface))
                                        .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 4)
                            }

                            Color.clear.frame(height: 88)
                        }
                        .padding(.horizontal, metrics.horizontalPadding)
                        .padding(.top, 4)
                        .readableContentColumn()
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    await nearbyVM.loadIfNeeded(force: true)
                }
            }
        }
        .task {
            await nearbyVM.loadIfNeeded(force: false)
        }
        .sheet(item: $selectedHKRoute) { route in
            RouteDetailSheet(
                initialRoute: route,
                userLocation: nearbyVM.lastUserLocation ?? AppGroupStore.shared.loadLastLocation(),
                tokens: tokens,
                onQuickPin: onQuickPin
            )
            .presentationDetents([.large])
            .presentationCornerRadius(ThemeTokens.sheetRadius)
        }
    }

    @ViewBuilder
    private var hkWideSearchList: some View {
        if nearbyVM.isSearchingHK && nearbyVM.hkSearchResults.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                    .tint(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                Text("正在檢索全港巴士路線…")
                    .font(.system(.subheadline, design: .rounded, weight: .medium))
                    .foregroundStyle(tokens.textSecondary)
                Spacer()
            }
        } else if nearbyVM.hkSearchResults.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Text("全港離線資料庫中找不到「\(nearbyVM.searchQuery)」相關路線")
                    .font(.system(.subheadline, design: .rounded, weight: .medium))
                    .foregroundStyle(tokens.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    Text("全港離線搜尋結果（共 \(nearbyVM.hkSearchResults.count) 條 · 點擊查看完整站表與實時班次）")
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    ForEach(nearbyVM.hkSearchResults) { res in
                        Button {
                            selectedHKRoute = res.route
                        } label: {
                            HStack(spacing: 10) {
                                OperatorBadge(
                                    routeNo: res.route.routeNo,
                                    operatorKind: res.route.operatorKind,
                                    tokens: tokens,
                                    compact: true,
                                    fixedWidth: 54
                                )
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("往 \(res.route.destZh)")
                                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)

                                    Text(hkResultSubtitle(res))
                                        .font(.system(.caption2, design: .rounded, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(tokens.textMuted)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(tokens.textMuted)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous).fill(tokens.cardSurface))
                            .overlay(RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous).strokeBorder(tokens.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    Color.clear.frame(height: 88)
                }
                .padding(.horizontal, metrics.horizontalPadding)
                .padding(.top, 4)
                .readableContentColumn()
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func hkResultSubtitle(_ res: HKWideRouteSearchResult) -> String {
        if let near = res.nearestStop, let dist = res.nearestDistanceMeters, dist <= 1200 {
            let walkMin = max(1, Int(ceil((dist * AppConstants.detourMultiplier) / 75.0)))
            return "最近：\(near.nameZh) · 步行約 \(walkMin) 分"
        }
        if let matched = res.matchedStopName {
            return "途經：\(matched) · 由 \(res.route.origZh) 開出"
        }
        return "由 \(res.route.origZh) 開出"
    }

    private func nearbyRouteCard(_ row: NearbyRouteRow, now: Date) -> some View {
        let disp = row.displayArrivals(at: now)
        let isExpanded = expandedRowID == row.id

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if !row.etaLoaded && row.item.ctbStopID != nil {
                    Task { await nearbyVM.loadCTBForItem(row.item) }
                }
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isExpanded {
                        expandedRowID = nil
                    } else {
                        expandedRowID = row.id
                        if expandedStopsCache[row.item.route.routeKey] == nil {
                            expandedStopsCache[row.item.route.routeKey] = BusIndexStore.shared.stopsForRoute(row.item.route)
                        }
                    }
                }
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            OperatorBadge(
                                routeNo: row.item.route.routeNo,
                                operatorKind: row.item.route.operatorKind,
                                tokens: tokens,
                                compact: true
                            )
                            if let fareText = BusFareFormatter.format(row.item.fare) {
                                Text(fareText)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.textPrimary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(tokens.isDark ? tokens.elevatedSurface : tokens.recessedSurface))
                                    .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                                    .fixedSize()
                            }
                            Text("往 \(row.item.route.destZh)")
                                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                .foregroundStyle(tokens.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }

                        HStack(spacing: 5) {
                            Text(row.item.boardingStop.nameZh)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text("·")
                            Text("步行 \(row.walkMinutes) 分")
                                .monospacedDigit()
                            if let missed = disp.missedFirst {
                                Text("·")
                                Text(BusArrival.missedText(minutes: missed.minutesFrom(now)))
                                    .monospacedDigit()
                                    .foregroundStyle(tokens.statusWarning)
                            }
                        }
                        .font(.system(.caption, design: .rounded, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    }

                    Spacer(minLength: 6)

                    // Right ETA (protected)
                    VStack(alignment: .trailing, spacing: 2) {
                        if let primary = disp.primary {
                            let mins = primary.minutesFrom(now)
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                if row.item.route.operatorKind == .joint {
                                    MiniOperatorTag(busOperator: primary.busOperator, tokens: tokens)
                                }
                                Text(mins == 0 ? "即將" : "\(mins)")
                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle((disp.allMissed || mins <= 2) ? tokens.statusWarning : tokens.textPrimary)
                                if mins > 0 {
                                    Text("分")
                                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.textSecondary)
                                }
                            }
                            if !disp.secondary.isEmpty {
                                Text(disp.secondary.map { "\($0.minutesFrom(now))分" }.joined(separator: " / "))
                                    .font(.system(.caption2, design: .rounded, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(tokens.textMuted)
                            }
                        } else if nearbyVM.loadingItemIDs.contains(row.id) {
                            ProgressView()
                                .controlSize(.small)
                        } else if !row.etaLoaded {
                            Text("點擊載入")
                                .font(.system(.caption2, design: .rounded))
                                .foregroundStyle(tokens.textMuted)
                        } else {
                            Text("暫無班次")
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .foregroundStyle(tokens.textMuted)
                        }
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().overlay(tokens.border)
                VStack(alignment: .leading, spacing: 8) {
                    if let stops = expandedStopsCache[row.item.route.routeKey] {
                        let nextStops = stops.filter { $0.seq >= row.item.seq }.prefix(6)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(nextStops)) { opt in
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(opt.seq == row.item.seq ? (tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep) : tokens.borderStrong)
                                        .frame(width: 5, height: 5)
                                    Text("\(opt.seq). \(opt.stop.nameZh)")
                                        .font(.system(.caption, design: .rounded, weight: opt.seq == row.item.seq ? .bold : .regular))
                                        .monospacedDigit()
                                        .foregroundStyle(opt.seq == row.item.seq ? tokens.textPrimary : tokens.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }

                    Button {
                        onQuickPin(row.item)
                    } label: {
                        Label("加入常用線（自動配返程）", systemImage: "star.fill")
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous).fill(tokens.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous).strokeBorder(tokens.border, lineWidth: 1))
        .shadow(color: tokens.shadowColor.opacity(0.35), radius: 8, x: 0, y: 4)
    }

    private func nearbyStopCard(_ group: NearbyStopGroup, now: Date) -> some View {
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(group.stop.nameZh)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer()
                Text(String(format: "%.0fm", group.distanceMeters))
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tokens.textMuted)
            }

            Divider().overlay(tokens.border)

            ForEach(group.rows) { row in
                let disp = row.displayArrivals(at: now)
                HStack(spacing: 8) {
                    OperatorBadge(
                        routeNo: row.item.route.routeNo,
                        operatorKind: row.item.route.operatorKind,
                        tokens: tokens,
                        compact: true,
                        fixedWidth: 52
                    )
                    Text("往 \(row.item.route.destZh)")
                        .font(.system(.caption, design: .rounded, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let fareText = BusFareFormatter.format(row.item.fare) {
                        Text(fareText)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tokens.textMuted)
                            .fixedSize()
                    }
                    Spacer()
                    if let primary = disp.primary {
                        let mins = primary.minutesFrom(now)
                        Text(mins == 0 ? "即將" : "\(mins)分")
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle((disp.allMissed || mins <= 2) ? tokens.statusWarning : tokens.textPrimary)
                    } else if nearbyVM.loadingItemIDs.contains(row.id) {
                        ProgressView()
                            .controlSize(.small)
                    } else if !row.etaLoaded && row.item.ctbStopID != nil {
                        Button("載入") {
                            Task { await nearbyVM.loadCTBForItem(row.item) }
                        }
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSkyDeep)
                        .buttonStyle(.plain)
                    } else {
                        Text("暫無")
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(tokens.textMuted)
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous).fill(tokens.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous).strokeBorder(tokens.border, lineWidth: 1))
    }
}
