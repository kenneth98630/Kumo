import SwiftUI

struct PinnedRouteSheet: View {
    @ObservedObject var viewModel: RadarViewModel
    let tokens: ThemeTokens
    var startInAddMode: Bool = false

    @Environment(\.dismiss) private var dismiss

    @State private var isAdding: Bool
    @State private var selectedDestID: UUID?
    @State private var routeQuery: String = ""
    @State private var routeResults: [BusRouteRecord] = []
    @State private var selectedRoute: BusRouteRecord? = nil
    @State private var routeStops: [RouteStopOption] = []
    @State private var stopFilter: String = ""
    @State private var selectedStop: RouteStopOption? = nil
    @State private var alwaysPin: Bool = false

    init(viewModel: RadarViewModel, tokens: ThemeTokens, startInAddMode: Bool = false) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.startInAddMode = startInAddMode
        let defaultAdd = startInAddMode || viewModel.pinnedRoutes.isEmpty
        _isAdding = State(initialValue: defaultAdd)
        _selectedDestID = State(initialValue: viewModel.activeDestinationResolution.destination?.id)
    }

    private var userLocation: GeoPoint? {
        viewModel.snapshot?.userLocation ?? AppGroupStore.shared.loadLastLocation()
    }

    var body: some View {
        ZStack {
            tokens.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                // Header
                HStack {
                    Text(isAdding ? "新增常用路線" : "常用巴士路線")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(tokens.textPrimary)
                    Spacer()

                    if !viewModel.pinnedRoutes.isEmpty {
                        Button(isAdding ? "返回列表" : "＋ 新增") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if isAdding {
                                    resetAddFlow()
                                    isAdding = false
                                } else {
                                    isAdding = true
                                    loadInitialRoutes()
                                }
                            }
                        }
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(tokens.controlSurface))
                        .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                    }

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

                if isAdding {
                    addFlowView
                } else {
                    manageListView
                }
            }
        }
        .onAppear {
            if isAdding {
                loadInitialRoutes()
            }
        }
    }

    // MARK: - Manage Saved Pinned Routes
    private var manageListView: some View {
        Group {
            if viewModel.pinnedRoutes.isEmpty {
                VStack(spacing: 16) {
                    Spacer()
                    Text("尚未加入常用路線\n手動固定常搭的路線與上車站，即時看倒數")
                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("新增第一條常用線") {
                        isAdding = true
                        loadInitialRoutes()
                    }
                    .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                    Spacer()
                }
            } else {
                List {
                    ForEach(viewModel.pinnedRoutes) { pinned in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                OperatorBadge(
                                    routeNo: pinned.routeNo,
                                    operatorKind: pinned.operatorKind,
                                    tokens: tokens,
                                    compact: true
                                )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pinned.boardingStopName)
                                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    if let destName = pinned.alightingStopName, !destName.isEmpty {
                                        Text("往 \(destName)")
                                            .font(.system(.caption, design: .rounded))
                                            .foregroundStyle(tokens.textMuted)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer()

                                // Inline Destination Binding Menu
                                Menu {
                                    Button("所有目的地皆顯示") {
                                        viewModel.updatePinnedDestination(pinned, destinationID: nil)
                                    }
                                    Divider()
                                    ForEach(viewModel.destinations) { dest in
                                        Button(dest.name) {
                                            viewModel.updatePinnedDestination(pinned, destinationID: dest.id)
                                        }
                                    }
                                } label: {
                                    Text(destinationLabel(for: pinned.destinationID))
                                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.textSecondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(tokens.controlSurface))
                                        .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                                }
                            }

                            HStack {
                                Toggle(isOn: Binding(
                                    get: { pinned.alwaysPin },
                                    set: { _ in viewModel.toggleAlwaysPin(pinned) }
                                )) {
                                    Text("不限距離始終置頂")
                                        .font(.system(.caption, design: .rounded, weight: .medium))
                                        .foregroundStyle(tokens.textSecondary)
                                }
                                .tint(tokens.isDark ? Color(hex: 0x4ADE80) : tokens.accentSkyDeep)
                            }
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                                .fill(tokens.cardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                                .strokeBorder(tokens.border, lineWidth: 1)
                        )
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                viewModel.deletePinnedRoute(pinned)
                            } label: {
                                Label("刪除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    // MARK: - Add New Pinned Route Flow (Pure Local SQLite)
    private var addFlowView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Step 1: Bind Destination
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. 綁定目的地")
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(tokens.textMuted)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            destPill(id: nil, title: "全部", icon: "globe")
                            ForEach(viewModel.destinations) { dest in
                                destPill(id: dest.id, title: dest.name, icon: dest.icon)
                            }
                        }
                    }
                }

                // Step 2: Search Route in Local SQLite
                if selectedRoute == nil {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("2. 搜尋九巴 / 城巴路線號")
                            .font(.system(.caption, design: .rounded, weight: .bold))
                            .foregroundStyle(tokens.textMuted)

                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(tokens.textMuted)
                            TextField("輸入路線號（如 60X、968、101）…", text: $routeQuery)
                                .font(.system(.subheadline, design: .rounded))
                                .foregroundStyle(tokens.textPrimary)
                                .textInputAutocapitalization(.characters)
                                .onChange(of: routeQuery) { _, newValue in
                                    routeResults = BusIndexStore.shared.searchRoutes(query: newValue, limit: 40)
                                }
                            if !routeQuery.isEmpty {
                                Button {
                                    routeQuery = ""
                                    loadInitialRoutes()
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(tokens.textMuted)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                .fill(tokens.cardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                .strokeBorder(tokens.border, lineWidth: 1)
                        )

                        if !BusIndexStore.shared.hasLocalIndex {
                            Text("尚未下載離線索引，請先於首頁下載後再搜尋路線")
                                .font(.system(.caption, design: .rounded))
                                .foregroundStyle(tokens.statusWarning)
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(routeResults, id: \.routeKey) { route in
                                    Button {
                                        selectRoute(route)
                                    } label: {
                                        HStack(spacing: 10) {
                                            OperatorBadge(
                                                routeNo: route.routeNo,
                                                operatorKind: route.operatorKind,
                                                tokens: tokens,
                                                compact: true,
                                                fixedWidth: 54
                                            )
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("往 \(route.destZh)")
                                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                                    .foregroundStyle(tokens.textPrimary)
                                                    .lineLimit(1)
                                                Text("由 \(route.origZh) 開出")
                                                    .font(.system(.caption2, design: .rounded))
                                                    .foregroundStyle(tokens.textMuted)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(tokens.textMuted)
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 11)
                                        .background(
                                            RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                                                .fill(tokens.cardSurface)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                                                .strokeBorder(tokens.border, lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                } else if let route = selectedRoute {
                    // Selected Route Summary + Change button
                    HStack(spacing: 10) {
                        OperatorBadge(
                            routeNo: route.routeNo,
                            operatorKind: route.operatorKind,
                            tokens: tokens,
                            compact: false
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("往 \(route.destZh)")
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .foregroundStyle(tokens.textPrimary)
                                .lineLimit(1)
                            Text("由 \(route.origZh) 開出")
                                .font(.system(.caption2, design: .rounded))
                                .foregroundStyle(tokens.textMuted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("更換路線") {
                            selectedRoute = nil
                            selectedStop = nil
                            routeStops = []
                            stopFilter = ""
                        }
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSkyDeep)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                            .fill(tokens.cardSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                            .strokeBorder(tokens.borderStrong, lineWidth: 1)
                    )

                    // Step 3: Select Boarding Stop (with nearest GPS highlight)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("3. 選擇平常上車站（自動標註最近站點）")
                            .font(.system(.caption, design: .rounded, weight: .bold))
                            .foregroundStyle(tokens.textMuted)

                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(tokens.textMuted)
                            TextField("篩選站名…", text: $stopFilter)
                                .font(.system(.subheadline, design: .rounded))
                                .foregroundStyle(tokens.textPrimary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                .fill(tokens.cardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ThemeTokens.inputRadius, style: .continuous)
                                .strokeBorder(tokens.border, lineWidth: 1)
                        )

                        let nearestID = nearestStopID()
                        let filtered = filteredStops()

                        LazyVStack(spacing: 6) {
                            ForEach(filtered) { opt in
                                let isSelected = selectedStop?.id == opt.id
                                let isNearest = (opt.id == nearestID)
                                Button {
                                    selectedStop = opt
                                } label: {
                                    HStack(spacing: 10) {
                                        Text("\(opt.seq)")
                                            .font(.system(.caption2, design: .rounded, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(tokens.textMuted)
                                            .frame(width: 22, alignment: .trailing)

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(opt.stop.nameZh)
                                                    .font(.system(.subheadline, design: .rounded, weight: isSelected ? .bold : .medium))
                                                    .foregroundStyle(tokens.textPrimary)
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.8)
                                                if isNearest {
                                                    Text("最近")
                                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                                        .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(Capsule().fill(tokens.isDark ? tokens.elevatedSurface : tokens.accentSkySoft))
                                                }
                                            }
                                            if let distText = distanceLabel(for: opt.stop) {
                                                Text(distText)
                                                    .font(.system(.caption2, design: .rounded))
                                                    .monospacedDigit()
                                                    .foregroundStyle(tokens.textMuted)
                                            }
                                        }

                                        Spacer()

                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 18))
                                            .foregroundStyle(
                                                isSelected
                                                    ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSkyDeep)
                                                    : tokens.borderStrong
                                            )
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                                            .fill(isSelected ? tokens.controlPressed : tokens.cardSurface)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                                            .strokeBorder(isSelected ? tokens.borderStrong : tokens.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Step 4: Always-Pin toggle & Save
                    VStack(spacing: 12) {
                        Toggle(isOn: $alwaysPin) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("不限距離始終置頂")
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                    .foregroundStyle(tokens.textPrimary)
                                Text("開啟後即使距站超過 2km，仍會顯示在桌面與列表頂部")
                                    .font(.system(.caption2, design: .rounded))
                                    .foregroundStyle(tokens.textMuted)
                            }
                        }
                        .tint(tokens.isDark ? Color(hex: 0x4ADE80) : tokens.accentSkyDeep)
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                                .fill(tokens.cardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                                .strokeBorder(tokens.border, lineWidth: 1)
                        )

                        Button {
                            saveSelectedPinnedRoute(route: route)
                        } label: {
                            Text("儲存常用路線")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                        .disabled(selectedStop == nil)
                        .opacity(selectedStop == nil ? 0.5 : 1.0)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
    }

    // MARK: - Helpers
    private func destPill(id: UUID?, title: String, icon: String) -> some View {
        let selected = selectedDestID == id
        return Button {
            selectedDestID = id
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(.caption, design: .rounded, weight: .semibold))
            }
            .foregroundStyle(selected ? tokens.primaryButtonText : tokens.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(
                    selected
                        ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSky)
                        : tokens.controlSurface
                )
            )
            .overlay(Capsule().strokeBorder(tokens.border, lineWidth: selected ? 0 : 1))
        }
        .buttonStyle(.plain)
    }

    private func loadInitialRoutes() {
        routeResults = BusIndexStore.shared.searchRoutes(query: routeQuery, limit: 40)
    }

    private func selectRoute(_ route: BusRouteRecord) {
        selectedRoute = route
        routeStops = BusIndexStore.shared.stopsForRoute(route)
        stopFilter = ""
        // Auto-preselect the stop closest to user's current GPS!
        if let nearestID = nearestStopID(),
           let match = routeStops.first(where: { $0.id == nearestID }) {
            selectedStop = match
        } else {
            selectedStop = routeStops.first
        }
    }

    private func nearestStopID() -> String? {
        guard let userLocation, !routeStops.isEmpty else { return nil }
        return routeStops.min(by: {
            userLocation.distanceMeters(to: $0.stop.point) < userLocation.distanceMeters(to: $1.stop.point)
        })?.id
    }

    private func filteredStops() -> [RouteStopOption] {
        let q = stopFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return routeStops }
        return routeStops.filter {
            $0.stop.nameZh.localizedCaseInsensitiveContains(q) ||
            $0.stop.nameEn.localizedCaseInsensitiveContains(q)
        }
    }

    private func distanceLabel(for stop: BusStopRecord) -> String? {
        guard let userLocation else { return nil }
        let d = userLocation.distanceMeters(to: stop.point)
        if d < 1000 {
            return String(format: "距此 %.0fm", d)
        } else {
            return String(format: "距此 %.1fkm", d / 1000.0)
        }
    }

    private func destinationLabel(for id: UUID?) -> String {
        guard let id else { return "全部" }
        return viewModel.destinations.first(where: { $0.id == id })?.name ?? "已刪除"
    }

    private func saveSelectedPinnedRoute(route: BusRouteRecord) {
        guard let stopOpt = selectedStop else { return }
        let pinned = PinnedRoute(
            destinationID: selectedDestID,
            routeKey: route.routeKey,
            routeNo: route.routeNo,
            operators: route.operators,
            boundKMB: route.boundKMB,
            boundCTB: route.boundCTB,
            serviceType: route.serviceType,
            boardingStopID: stopOpt.stop.id,
            kmbBoardingStopID: stopOpt.kmbStopID,
            ctbBoardingStopID: stopOpt.ctbStopID,
            boardingStopName: stopOpt.stop.nameZh,
            boardingLat: stopOpt.stop.lat,
            boardingLng: stopOpt.stop.lng,
            alightingStopName: route.destZh,
            alwaysPin: alwaysPin
        )
        viewModel.upsertPinnedRoute(pinned)
        resetAddFlow()
        isAdding = false
        dismiss()
    }

    private func resetAddFlow() {
        routeQuery = ""
        selectedRoute = nil
        selectedStop = nil
        routeStops = []
        stopFilter = ""
        alwaysPin = false
    }
}
