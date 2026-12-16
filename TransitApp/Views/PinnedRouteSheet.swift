import SwiftUI

struct PinnedRouteSheet: View {
    @ObservedObject var viewModel: RadarViewModel
    let tokens: ThemeTokens
    var startInAddMode: Bool = false
    var quickPinItem: NearbyRouteItem? = nil

    @Environment(\.dismiss) private var dismiss

    private enum EditorStep {
        case list
        case pickLeg1Route
        case pickLeg1Boarding
        case pickLeg1Alighting
        case pickLeg2Route
        case pickLeg2Stops
    }

    @State private var step: EditorStep
    @State private var editingPinnedID: UUID? = nil
    @State private var selectedDestID: UUID?
    @State private var alwaysPin: Bool = false
    @State private var autoCreateReverse: Bool = true
    @State private var cachedDirectReverse: PinnedRoute? = nil
    @State private var cachedTransferReverse: PinnedRoute? = nil

    // Leg 1 state
    @State private var routeQuery: String = ""
    @State private var routeResults: [BusRouteRecord] = []
    @State private var leg1Route: BusRouteRecord? = nil
    @State private var leg1Stops: [RouteStopOption] = []
    @State private var stopFilter: String = ""
    @State private var leg1Board: RouteStopOption? = nil
    @State private var leg1Alight: RouteStopOption? = nil

    // Leg 2 transfer state
    @State private var leg2Query: String = ""
    @State private var leg2Suggestions: [TransferRouteSuggestion] = []
    @State private var leg2SearchResults: [BusRouteRecord] = []
    @State private var leg2Route: BusRouteRecord? = nil
    @State private var leg2Stops: [RouteStopOption] = []
    @State private var leg2Board: RouteStopOption? = nil
    @State private var leg2Alight: RouteStopOption? = nil
    @State private var leg2StopFilter: String = ""

    init(
        viewModel: RadarViewModel,
        tokens: ThemeTokens,
        startInAddMode: Bool = false,
        quickPinItem: NearbyRouteItem? = nil
    ) {
        self.viewModel = viewModel
        self.tokens = tokens
        self.startInAddMode = startInAddMode
        self.quickPinItem = quickPinItem
        let openAdd = quickPinItem != nil || startInAddMode || viewModel.pinnedRoutes.isEmpty
        _step = State(initialValue: quickPinItem != nil ? .pickLeg1Alighting : (openAdd ? .pickLeg1Route : .list))
        _selectedDestID = State(initialValue: viewModel.activeDestinationResolution.destination?.id)
    }

    private var userLocation: GeoPoint? {
        viewModel.snapshot?.userLocation ?? AppGroupStore.shared.loadLastLocation()
    }

    private var boundDestinationPoint: GeoPoint? {
        guard let selectedDestID else { return nil }
        return viewModel.destinations.first(where: { $0.id == selectedDestID })?.coordinate
    }

    var body: some View {
        ZStack {
            tokens.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                switch step {
                case .list:
                    manageListView
                case .pickLeg1Route:
                    pickLeg1RouteView
                case .pickLeg1Boarding:
                    pickLeg1BoardingView
                case .pickLeg1Alighting:
                    pickLeg1AlightingView
                case .pickLeg2Route:
                    pickLeg2RouteView
                case .pickLeg2Stops:
                    pickLeg2StopsView
                }
            }
        }
        .onAppear {
            if let quick = quickPinItem, leg1Route == nil {
                leg1Route = quick.route
                leg1Stops = BusIndexStore.shared.stopsForRoute(quick.route)
                leg1Board = leg1Stops.first(where: { $0.stop.id == quick.boardingStop.id }) ?? leg1Stops.first
                preselectBestLeg1AlightIfNeeded()
                refreshReversePreview(includeTransfer: false)
                step = .pickLeg1Alighting
            } else if step == .pickLeg1Route {
                loadLeg1Routes()
            }
        }
    }

    // MARK: - Top Header
    private var headerBar: some View {
        HStack(spacing: 10) {
            if step != .list && (!viewModel.pinnedRoutes.isEmpty || step != .pickLeg1Route) {
                Button {
                    goBackOneStep()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(tokens.textSecondary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(tokens.controlSurface))
                        .overlay(Circle().strokeBorder(tokens.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            Text(headerTitle)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(tokens.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer()

            if step == .list {
                Button("＋ 新增") {
                    resetEditor()
                    step = .pickLeg1Route
                    loadLeg1Routes()
                }
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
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
    }

    private var headerTitle: String {
        switch step {
        case .list: return "常用巴士路線"
        case .pickLeg1Route: return editingPinnedID == nil ? "新增常用路線" : "編輯常用路線"
        case .pickLeg1Boarding: return "選擇第 1 程上車站"
        case .pickLeg1Alighting: return "下車站 / 轉車站"
        case .pickLeg2Route: return "選擇第 2 程轉乘線"
        case .pickLeg2Stops: return "確認轉乘站點"
        }
    }

    // MARK: - Manage Saved Pinned Routes
    private var manageListView: some View {
        Group {
            if viewModel.pinnedRoutes.isEmpty {
                VStack(spacing: 16) {
                    Spacer()
                    Text("尚未加入常用路線\n支援設定直達上下車站，或自訂兩程轉乘路線")
                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("新增第一條常用線") {
                        resetEditor()
                        step = .pickLeg1Route
                        loadLeg1Routes()
                    }
                    .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                    Spacer()
                }
            } else {
                List {
                    ForEach(viewModel.pinnedRoutes) { pinned in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                OperatorBadge(
                                    routeNo: pinned.routeNo,
                                    operatorKind: pinned.operatorKind,
                                    tokens: tokens,
                                    compact: true
                                )

                                if let leg2 = pinned.transferLeg {
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(tokens.textMuted)
                                    OperatorBadge(
                                        routeNo: leg2.routeNo,
                                        operatorKind: leg2.operatorKind,
                                        tokens: tokens,
                                        compact: true
                                    )
                                }

                                Spacer()

                                Button("編輯") {
                                    beginEditing(pinned)
                                }
                                .font(.system(.caption2, design: .rounded, weight: .semibold))
                                .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(tokens.controlSurface))
                                .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                                .buttonStyle(.plain)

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

                            VStack(alignment: .leading, spacing: 2) {
                                if let leg2 = pinned.transferLeg {
                                    Text("\(pinned.boardingStopName) → \(pinned.alightingStopName ?? leg2.boardingStopName)（轉 \(leg2.routeNo)）")
                                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    if let finalDest = leg2.alightingStopName, !finalDest.isEmpty {
                                        Text("最終下車：\(finalDest)")
                                            .font(.system(.caption, design: .rounded))
                                            .foregroundStyle(tokens.textMuted)
                                            .lineLimit(1)
                                    }
                                } else {
                                    let alight = (pinned.alightingStopName ?? "").isEmpty ? "" : " → \(pinned.alightingStopName!)"
                                    Text("\(pinned.boardingStopName)\(alight)")
                                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                            }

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

    // MARK: - Step 1 & 2: Destination + Leg 1 Route Search
    private var pickLeg1RouteView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                destinationPickerRow

                VStack(alignment: .leading, spacing: 10) {
                    Text("2. 搜尋第 1 程九巴 / 城巴路線號")
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(tokens.textMuted)

                    searchField(placeholder: "輸入路線號（如 60X、968、101）…", text: $routeQuery) { newValue in
                        routeResults = Self.deduplicateSearchBranches(
                            BusIndexStore.shared.searchRoutes(query: newValue, limit: 60)
                        )
                    }

                    if !BusIndexStore.shared.hasLocalIndex {
                        Text("尚未下載離線索引，請先於首頁下載後再搜尋路線")
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(tokens.statusWarning)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(routeResults, id: \.routeKey) { route in
                                routeRowButton(route: route, badgeNote: nil) {
                                    selectLeg1Route(route)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Step 3: Leg 1 Boarding Stop
    private var pickLeg1BoardingView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let route = leg1Route {
                    selectedRouteSummaryCard(route: route, changeLabel: "更換路線") {
                        step = .pickLeg1Route
                        loadLeg1Routes()
                    }
                }

                Text("3. 選擇第 1 程上車站（自動標註最近站點）")
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .foregroundStyle(tokens.textMuted)

                searchField(placeholder: "篩選上車站名…", text: $stopFilter) { _ in }

                let nearestID = nearestStopID(in: leg1Stops, to: userLocation)
                let filtered = filterStops(leg1Stops, query: stopFilter)

                LazyVStack(spacing: 6) {
                    ForEach(filtered) { opt in
                        stopRowButton(
                            opt: opt,
                            isSelected: leg1Board?.id == opt.id,
                            highlightTag: opt.id == nearestID ? "最近" : nil,
                            distanceText: distanceLabel(from: userLocation, to: opt.stop.point, prefix: "距此 ")
                        ) {
                            leg1Board = opt
                            if let curAlight = leg1Alight, curAlight.seq <= opt.seq {
                                leg1Alight = nil
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActionBar {
                Button {
                    stopFilter = ""
                    preselectBestLeg1AlightIfNeeded()
                    refreshReversePreview(includeTransfer: false)
                    step = .pickLeg1Alighting
                } label: {
                    Text("下一步：選擇下車站 / 轉車站")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                .disabled(leg1Board == nil)
                .opacity(leg1Board == nil ? 0.5 : 1.0)
            }
        }
    }

    // MARK: - Step 4: Leg 1 Alighting / Transfer Stop (seq > boardSeq)
    private var pickLeg1AlightingView: some View {
        let boardSeq = leg1Board?.seq ?? 0
        let downstreamStops = leg1Stops.filter { $0.seq > boardSeq }
        let nearestDestID = nearestStopID(in: downstreamStops, to: boundDestinationPoint)
        let filtered = filterStops(downstreamStops, query: stopFilter)

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let route = leg1Route, let board = leg1Board {
                    HStack(spacing: 8) {
                        OperatorBadge(routeNo: route.routeNo, operatorKind: route.operatorKind, tokens: tokens, compact: true)
                        Text("上車：\(board.stop.nameZh)")
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).fill(tokens.cardSurface))
                    .overlay(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).strokeBorder(tokens.border, lineWidth: 1))
                }

                Text("4. 選擇第 1 程下車站或轉車站（選填）")
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .foregroundStyle(tokens.textMuted)

                searchField(placeholder: "搜尋下車站 / 轉車站名…", text: $stopFilter) { _ in }

                LazyVStack(spacing: 6) {
                    ForEach(filtered) { opt in
                        stopRowButton(
                            opt: opt,
                            isSelected: leg1Alight?.id == opt.id,
                            highlightTag: opt.id == nearestDestID ? "近目的地" : nil,
                            distanceText: distanceLabel(from: boundDestinationPoint, to: opt.stop.point, prefix: "距目的地 ")
                        ) {
                            leg1Alight = (leg1Alight?.id == opt.id) ? nil : opt
                            refreshReversePreview(includeTransfer: false)
                        }
                    }
                }

                alwaysPinCard

                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.merge")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSkyDeep)
                    Text("已自動整合途經此區間的所有班次分支")
                        .font(.system(.caption2, design: .rounded, weight: .medium))
                        .foregroundStyle(tokens.textMuted)
                }
                .padding(.horizontal, 4)

                if editingPinnedID == nil, let revPreview = cachedDirectReverse {
                    reversePreviewCard(revPreview)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActionBar {
                VStack(spacing: 10) {
                    Button {
                        loadLeg2Suggestions()
                        step = .pickLeg2Route
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                            Text(leg2Route == nil ? "添加轉乘路線（第 2 程）" : "編輯第 2 程轉乘（\(leg2Route!.routeNo)）")
                        }
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).fill(tokens.controlSurface))
                        .overlay(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).strokeBorder(tokens.borderStrong, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(leg1Alight == nil)
                    .opacity(leg1Alight == nil ? 0.45 : 1.0)

                    Button {
                        // Save as direct pinned route (clears any previous transfer leg if user chooses direct)
                        savePinnedRoute(includeTransfer: false)
                    } label: {
                        Text("完成（存為直達常用線）")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                }
            }
        }
    }

    // MARK: - Step 5A: Pick Leg 2 Transfer Route (Smart SQLite <= 250m + Manual Search)
    private var pickLeg2RouteView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let alight = leg1Alight {
                    Text("於「\(alight.stop.nameZh)」附近 250m 可轉乘路線")
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(tokens.textMuted)
                }

                searchField(placeholder: "或手動搜尋任何九巴 / 城巴路線號…", text: $leg2Query) { newValue in
                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        leg2SearchResults = []
                    } else {
                        leg2SearchResults = BusIndexStore.shared.searchRoutes(query: trimmed, limit: 30)
                    }
                }

                if !leg2Query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    LazyVStack(spacing: 8) {
                        ForEach(leg2SearchResults, id: \.routeKey) { route in
                            routeRowButton(route: route, badgeNote: nil) {
                                selectLeg2Route(route, preselectedBoard: nil)
                            }
                        }
                    }
                } else if leg2Suggestions.isEmpty {
                    Text("該站 250m 內無推薦轉乘線，可在上方手動搜尋路線號")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(tokens.textSecondary)
                        .padding(.vertical, 12)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(leg2Suggestions) { sug in
                            let note: String? = sug.reachesDestination
                                ? "可直達目的地"
                                : String(format: "距轉車站 %.0fm", sug.distanceFromTransferMeters)
                            routeRowButton(
                                route: sug.route,
                                badgeNote: note,
                                highlightNote: sug.reachesDestination
                            ) {
                                selectLeg2Route(sug.route, preselectedBoard: sug.nearestBoardStop)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Step 5B: Confirm Leg 2 Boarding & Optional Final Alighting Stop
    private var pickLeg2StopsView: some View {
        let boardSeq = leg2Board?.seq ?? 0
        let leg2Downstream = leg2Stops.filter { $0.seq > boardSeq }
        let nearestTransferBoardID = nearestStopID(in: leg2Stops, to: leg1Alight?.stop.point)
        let nearestFinalDestID = nearestStopID(in: leg2Downstream, to: boundDestinationPoint)

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let r1 = leg1Route, let r2 = leg2Route {
                    HStack(spacing: 8) {
                        OperatorBadge(routeNo: r1.routeNo, operatorKind: r1.operatorKind, tokens: tokens, compact: true)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tokens.textMuted)
                        OperatorBadge(routeNo: r2.routeNo, operatorKind: r2.operatorKind, tokens: tokens, compact: true)
                        Spacer()
                        Button("換第 2 程") {
                            step = .pickLeg2Route
                        }
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSkyDeep)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).fill(tokens.cardSurface))
                    .overlay(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).strokeBorder(tokens.borderStrong, lineWidth: 1))
                }

                // Leg 2 Boarding Stop (auto-preselected nearest to Leg 1 alighting stop, expandable to adjust)
                VStack(alignment: .leading, spacing: 8) {
                    Text("第 2 程上車站（已自動預選最近轉車站，可點擊微調）")
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(tokens.textMuted)

                    Menu {
                        ForEach(leg2Stops) { opt in
                            Button("\(opt.seq). \(opt.stop.nameZh)\(opt.id == nearestTransferBoardID ? "（最近轉車站）" : "")") {
                                leg2Board = opt
                                if let curA = leg2Alight, curA.seq <= opt.seq {
                                    leg2Alight = nil
                                }
                                refreshReversePreview(includeTransfer: true)
                            }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(leg2Board?.stop.nameZh ?? "選擇第 2 程上車站")
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                    .foregroundStyle(tokens.textPrimary)
                                if let b = leg2Board,
                                   let distText = distanceLabel(from: leg1Alight?.stop.point, to: b.stop.point, prefix: "距第 1 程下車 ") {
                                    Text(distText)
                                        .font(.system(.caption2, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(tokens.textMuted)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(tokens.textMuted)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).fill(tokens.cardSurface))
                        .overlay(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).strokeBorder(tokens.border, lineWidth: 1))
                    }
                }

                // Optional Leg 2 Final Alighting Stop
                VStack(alignment: .leading, spacing: 8) {
                    Text("第 2 程最終下車站（選填，可略過直接儲存）")
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(tokens.textMuted)

                    searchField(placeholder: "篩選最終下車站名…", text: $leg2StopFilter) { _ in }

                    LazyVStack(spacing: 6) {
                        ForEach(filterStops(leg2Downstream, query: leg2StopFilter)) { opt in
                            stopRowButton(
                                opt: opt,
                                isSelected: leg2Alight?.id == opt.id,
                                highlightTag: opt.id == nearestFinalDestID ? "近目的地" : nil,
                                distanceText: distanceLabel(from: boundDestinationPoint, to: opt.stop.point, prefix: "距目的地 ")
                            ) {
                                leg2Alight = (leg2Alight?.id == opt.id) ? nil : opt
                                refreshReversePreview(includeTransfer: true)
                            }
                        }
                    }
                }

                alwaysPinCard

                if editingPinnedID == nil, let revPreview = cachedTransferReverse {
                    reversePreviewCard(revPreview)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActionBar {
                Button {
                    savePinnedRoute(includeTransfer: true)
                } label: {
                    Text("儲存轉乘常用路線")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                .disabled(leg2Board == nil)
                .opacity(leg2Board == nil ? 0.5 : 1.0)
            }
        }
    }

    // MARK: - Reusable Subviews
    private var destinationPickerRow: some View {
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
    }

    private func refreshReversePreview(includeTransfer: Bool) {
        guard editingPinnedID == nil else {
            cachedDirectReverse = nil
            cachedTransferReverse = nil
            return
        }
        if includeTransfer {
            cachedTransferReverse = computeReversePreview(includeTransfer: true)
        } else {
            cachedDirectReverse = computeReversePreview(includeTransfer: false)
        }
    }

    private func computeReversePreview(includeTransfer: Bool) -> PinnedRoute? {
        guard let r1 = leg1Route, let b1 = leg1Board else { return nil }
        return BusIndexStore.shared.findReversePinnedRoute(
            leg1Route: r1,
            leg1Board: b1,
            leg1Alight: leg1Alight,
            leg2Route: includeTransfer ? leg2Route : nil,
            leg2Board: includeTransfer ? leg2Board : nil,
            leg2Alight: includeTransfer ? leg2Alight : nil,
            outboundDestID: selectedDestID,
            allDestinations: viewModel.destinations,
            alwaysPin: alwaysPin
        )
    }

    private func reversePreviewCard(_ reverse: PinnedRoute) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $autoCreateReverse) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("同時自動建立返程常用線")
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(tokens.textPrimary)
                    Text(reverseSummaryText(reverse))
                        .font(.system(.caption2, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(2)
                }
            }
            .tint(tokens.isDark ? Color(hex: 0x4ADE80) : tokens.accentSkyDeep)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).fill(tokens.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).strokeBorder(tokens.borderStrong, lineWidth: 1))
    }

    private func reverseSummaryText(_ reverse: PinnedRoute) -> String {
        let destName = destinationLabel(for: reverse.destinationID)
        if let leg2 = reverse.transferLeg {
            return "\(reverse.routeNo)→\(leg2.routeNo)（\(reverse.boardingStopName) 轉 \(leg2.boardingStopName) · 綁定：\(destName)）"
        }
        let alight = reverse.alightingStopName ?? ""
        return "\(reverse.routeNo) 返程（\(reverse.boardingStopName) → \(alight) · 綁定：\(destName)）"
    }

    private var alwaysPinCard: some View {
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
        .background(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).fill(tokens.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).strokeBorder(tokens.border, lineWidth: 1))
    }

    private func bottomActionBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(tokens.border)
            content()
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 22)
        }
        .background(tokens.canvas)
    }

    private func searchField(placeholder: String, text: Binding<String>, onChange: @escaping (String) -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(tokens.textMuted)
            TextField(placeholder, text: text)
                .font(.system(.subheadline, design: .rounded))
                .foregroundStyle(tokens.textPrimary)
                .textInputAutocapitalization(.characters)
                .onChange(of: text.wrappedValue) { _, newValue in
                    onChange(newValue)
                }
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                    onChange("")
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
    }

    private func selectedRouteSummaryCard(route: BusRouteRecord, changeLabel: String, onChange: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            OperatorBadge(routeNo: route.routeNo, operatorKind: route.operatorKind, tokens: tokens, compact: false)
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
            Button(changeLabel, action: onChange)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(tokens.isDark ? tokens.textSecondary : tokens.accentSkyDeep)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous).fill(tokens.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous).strokeBorder(tokens.borderStrong, lineWidth: 1))
    }

    private func routeRowButton(
        route: BusRouteRecord,
        badgeNote: String?,
        highlightNote: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                OperatorBadge(
                    routeNo: route.routeNo,
                    operatorKind: route.operatorKind,
                    tokens: tokens,
                    compact: true,
                    fixedWidth: 54
                )
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("往 \(route.destZh)")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if let badgeNote {
                            Text(badgeNote)
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(
                                    highlightNote
                                        ? (tokens.isDark ? tokens.statusCatchable : tokens.accentSkyDeep)
                                        : tokens.textMuted
                                )
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule().fill(
                                        highlightNote
                                            ? (tokens.isDark ? tokens.elevatedSurface : tokens.accentSkySoft)
                                            : tokens.controlSurface
                                    )
                                )
                                .fixedSize()
                        }
                    }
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
            .background(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).fill(tokens.cardSurface))
            .overlay(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).strokeBorder(tokens.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func stopRowButton(
        opt: RouteStopOption,
        isSelected: Bool,
        highlightTag: String?,
        distanceText: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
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
                        if let highlightTag {
                            Text(highlightTag)
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(tokens.isDark ? tokens.textPrimary : tokens.accentSkyDeep)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(tokens.isDark ? tokens.elevatedSurface : tokens.accentSkySoft))
                                .fixedSize()
                        }
                    }
                    if let distanceText {
                        Text(distanceText)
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

    // MARK: - Actions & Logic
    private func goBackOneStep() {
        switch step {
        case .list: break
        case .pickLeg1Route: step = .list
        case .pickLeg1Boarding: step = .pickLeg1Route
        case .pickLeg1Alighting: step = .pickLeg1Boarding
        case .pickLeg2Route: step = .pickLeg1Alighting
        case .pickLeg2Stops: step = .pickLeg2Route
        }
    }

    private func loadLeg1Routes() {
        routeResults = Self.deduplicateSearchBranches(
            BusIndexStore.shared.searchRoutes(query: routeQuery, limit: 60)
        )
    }

    /// Groups multiple `serviceType` branches of the same `(routeNo, bound, destZh)` into a single clean entry
    /// (preferring `serviceType == "1"`), since all branches serving the chosen stop segment are auto-merged!
    private static func deduplicateSearchBranches(_ list: [BusRouteRecord]) -> [BusRouteRecord] {
        var order: [String] = []
        var byKey: [String: BusRouteRecord] = [:]
        for r in list {
            let bound = r.boundKMB ?? r.boundCTB ?? ""
            let key = "\(r.routeNo.uppercased())|\(bound)|\(r.destZh)"
            if let existing = byKey[key] {
                if r.serviceType == "1" && existing.serviceType != "1" {
                    byKey[key] = r
                }
            } else {
                order.append(key)
                byKey[key] = r
            }
        }
        return order.compactMap { byKey[$0] }
    }

    private func selectLeg1Route(_ route: BusRouteRecord) {
        leg1Route = route
        leg1Stops = BusIndexStore.shared.stopsForRoute(route)
        stopFilter = ""
        if let nearestID = nearestStopID(in: leg1Stops, to: userLocation),
           let match = leg1Stops.first(where: { $0.id == nearestID }) {
            leg1Board = match
        } else {
            leg1Board = leg1Stops.first
        }
        leg1Alight = nil
        step = .pickLeg1Boarding
    }

    private func preselectBestLeg1AlightIfNeeded() {
        guard leg1Alight == nil, let board = leg1Board, let destPt = boundDestinationPoint else { return }
        let downstream = leg1Stops.filter { $0.seq > board.seq }
        if let nearestID = nearestStopID(in: downstream, to: destPt),
           let match = downstream.first(where: { $0.id == nearestID }) {
            leg1Alight = match
        }
    }

    private func loadLeg2Suggestions() {
        guard let alight = leg1Alight else { return }
        leg2Query = ""
        leg2SearchResults = []
        leg2Suggestions = BusIndexStore.shared.findRoutesNearStop(
            point: alight.stop.point,
            radiusMeters: 250.0,
            destinationPoint: boundDestinationPoint,
            excludeRouteNo: leg1Route?.routeNo,
            limit: 40
        )
    }

    private func selectLeg2Route(_ route: BusRouteRecord, preselectedBoard: RouteStopOption?) {
        leg2Route = route
        leg2Stops = BusIndexStore.shared.stopsForRoute(route)
        leg2StopFilter = ""

        if let pre = preselectedBoard,
           let matched = leg2Stops.first(where: { $0.stop.id == pre.stop.id }) {
            leg2Board = matched
        } else if let nearestID = nearestStopID(in: leg2Stops, to: leg1Alight?.stop.point),
                  let matched = leg2Stops.first(where: { $0.id == nearestID }) {
            leg2Board = matched
        } else {
            leg2Board = leg2Stops.first
        }

        if let bSeq = leg2Board?.seq, let destPt = boundDestinationPoint {
            let downstream = leg2Stops.filter { $0.seq > bSeq }
            if let nearestID = nearestStopID(in: downstream, to: destPt),
               let matched = downstream.first(where: { $0.id == nearestID }) {
                leg2Alight = matched
            } else {
                leg2Alight = nil
            }
        } else {
            leg2Alight = nil
        }

        refreshReversePreview(includeTransfer: true)
        step = .pickLeg2Stops
    }

    private func beginEditing(_ pinned: PinnedRoute) {
        resetEditor()
        editingPinnedID = pinned.id
        selectedDestID = pinned.destinationID
        alwaysPin = pinned.alwaysPin

        if let r1 = BusIndexStore.shared.routeRecord(forKey: pinned.routeKey) {
            leg1Route = r1
            leg1Stops = BusIndexStore.shared.stopsForRoute(r1)
            leg1Board = leg1Stops.first(where: { $0.stop.id == pinned.boardingStopID }) ?? leg1Stops.first
            if let aID = pinned.alightingStopID {
                leg1Alight = leg1Stops.first(where: { $0.stop.id == aID })
            }
            if let tLeg = pinned.transferLeg,
               let r2 = BusIndexStore.shared.routeRecord(forKey: tLeg.routeKey) {
                leg2Route = r2
                leg2Stops = BusIndexStore.shared.stopsForRoute(r2)
                leg2Board = leg2Stops.first(where: { $0.stop.id == tLeg.boardingStopID })
                if let a2ID = tLeg.alightingStopID {
                    leg2Alight = leg2Stops.first(where: { $0.stop.id == a2ID })
                }
            }
            // Jump directly to Step 4 so user can immediately tweak alighting stop or add/edit Leg 2!
            step = .pickLeg1Alighting
        } else {
            step = .pickLeg1Route
            loadLeg1Routes()
        }
    }

    private func savePinnedRoute(includeTransfer: Bool) {
        guard let r1 = leg1Route, let b1 = leg1Board else { return }

        var transferLeg: PinnedTransferLeg? = nil
        if includeTransfer, let r2 = leg2Route, let b2 = leg2Board {
            transferLeg = PinnedTransferLeg(
                routeKey: r2.routeKey,
                routeNo: r2.routeNo,
                operators: r2.operators,
                boundKMB: r2.boundKMB,
                boundCTB: r2.boundCTB,
                serviceType: r2.serviceType,
                boardingStopID: b2.stop.id,
                kmbBoardingStopID: b2.kmbStopID,
                ctbBoardingStopID: b2.ctbStopID,
                boardingStopName: b2.stop.nameZh,
                boardingLat: b2.stop.lat,
                boardingLng: b2.stop.lng,
                alightingStopID: leg2Alight?.stop.id,
                alightingStopName: leg2Alight?.stop.nameZh ?? r2.destZh,
                alightingLat: leg2Alight?.stop.lat,
                alightingLng: leg2Alight?.stop.lng
            )
        }

        let pinned = PinnedRoute(
            id: editingPinnedID ?? UUID(),
            destinationID: selectedDestID,
            routeKey: r1.routeKey,
            routeNo: r1.routeNo,
            operators: r1.operators,
            boundKMB: r1.boundKMB,
            boundCTB: r1.boundCTB,
            serviceType: r1.serviceType,
            boardingStopID: b1.stop.id,
            kmbBoardingStopID: b1.kmbStopID,
            ctbBoardingStopID: b1.ctbStopID,
            boardingStopName: b1.stop.nameZh,
            boardingLat: b1.stop.lat,
            boardingLng: b1.stop.lng,
            boardingStopSeq: b1.seq,
            alightingStopID: leg1Alight?.stop.id,
            alightingStopName: leg1Alight?.stop.nameZh ?? r1.destZh,
            alightingStopSeq: leg1Alight?.seq,
            alightingLat: leg1Alight?.stop.lat,
            alightingLng: leg1Alight?.stop.lng,
            transferLeg: transferLeg,
            alwaysPin: alwaysPin
        )
        viewModel.upsertPinnedRoute(pinned)
        if editingPinnedID == nil && autoCreateReverse,
           let reversePinned = computeReversePreview(includeTransfer: includeTransfer) {
            viewModel.upsertPinnedRoute(reversePinned)
        }
        resetEditor()
        step = .list
        dismiss()
    }

    private func resetEditor() {
        editingPinnedID = nil
        alwaysPin = false
        routeQuery = ""
        leg1Route = nil
        leg1Stops = []
        stopFilter = ""
        leg1Board = nil
        leg1Alight = nil
        leg2Query = ""
        leg2Suggestions = []
        leg2SearchResults = []
        leg2Route = nil
        leg2Stops = []
        leg2Board = nil
        leg2Alight = nil
        leg2StopFilter = ""
        cachedDirectReverse = nil
        cachedTransferReverse = nil
    }

    private func nearestStopID(in stops: [RouteStopOption], to target: GeoPoint?) -> String? {
        guard let target, !stops.isEmpty else { return nil }
        return stops.min(by: {
            target.distanceMeters(to: $0.stop.point) < target.distanceMeters(to: $1.stop.point)
        })?.id
    }

    private func filterStops(_ stops: [RouteStopOption], query: String) -> [RouteStopOption] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return stops }
        return stops.filter {
            $0.stop.nameZh.localizedCaseInsensitiveContains(q) ||
            $0.stop.nameEn.localizedCaseInsensitiveContains(q)
        }
    }

    private func distanceLabel(from a: GeoPoint?, to b: GeoPoint, prefix: String) -> String? {
        guard let a else { return nil }
        let d = a.distanceMeters(to: b)
        if d < 1000 {
            return String(format: "%@%.0fm", prefix, d)
        } else {
            return String(format: "%@%.1fkm", prefix, d / 1000.0)
        }
    }

    private func destinationLabel(for id: UUID?) -> String {
        guard let id else { return "全部" }
        return viewModel.destinations.first(where: { $0.id == id })?.name ?? "已刪除"
    }
}
