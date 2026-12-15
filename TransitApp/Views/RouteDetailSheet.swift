import SwiftUI

/// Full-route stop list sheet opened from HK-wide offline search in Nearby.
/// Supports Outbound/Inbound direction switching, auto-highlighting the nearest stop,
/// tapping any stop to fetch live KMB/CTB/joint ETA, and one-tap pinning with auto-reverse.
struct RouteDetailSheet: View {
    let initialRoute: BusRouteRecord
    let userLocation: GeoPoint?
    let tokens: ThemeTokens
    let onQuickPin: (NearbyRouteItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var directions: [BusRouteRecord] = []
    @State private var activeRoute: BusRouteRecord
    @State private var stops: [RouteStopOption] = []
    @State private var selectedStopID: String? = nil
    @State private var arrivalsByStopID: [String: [BusArrival]] = [:]
    @State private var loadingStopIDs: Set<String> = []
    @State private var fareByStopID: [String: Double] = [:]

    init(
        initialRoute: BusRouteRecord,
        userLocation: GeoPoint?,
        tokens: ThemeTokens,
        onQuickPin: @escaping (NearbyRouteItem) -> Void
    ) {
        self.initialRoute = initialRoute
        self.userLocation = userLocation
        self.tokens = tokens
        self.onQuickPin = onQuickPin
        _activeRoute = State(initialValue: initialRoute)
    }

    private var nearestStopID: String? {
        guard let userLocation, !stops.isEmpty else { return nil }
        return stops.min(by: {
            userLocation.distanceMeters(to: $0.stop.point) < userLocation.distanceMeters(to: $1.stop.point)
        })?.stop.id
    }

    var body: some View {
        ZStack {
            tokens.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                // Header
                HStack(spacing: 10) {
                    OperatorBadge(
                        routeNo: activeRoute.routeNo,
                        operatorKind: activeRoute.operatorKind,
                        tokens: tokens,
                        compact: false
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("往 \(activeRoute.destZh)")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text("由 \(activeRoute.origZh) 開出")
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(tokens.textMuted)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(tokens.textSecondary)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(tokens.controlSurface))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

                // Direction Switcher (Outbound / Inbound)
                if directions.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(directions, id: \.routeKey) { dir in
                                let selected = dir.routeKey == activeRoute.routeKey
                                Button {
                                    switchDirection(to: dir)
                                } label: {
                                    Text("往 \(dir.destZh)")
                                        .font(.system(.caption, design: .rounded, weight: .semibold))
                                        .lineLimit(1)
                                        .fixedSize()
                                        .foregroundStyle(selected ? tokens.primaryButtonText : tokens.textSecondary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            Capsule().fill(
                                                selected
                                                    ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSky)
                                                    : tokens.cardSurface
                                            )
                                        )
                                        .overlay(Capsule().strokeBorder(tokens.border, lineWidth: selected ? 0 : 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.bottom, 10)
                    .dynamicTypeSize(.xSmall ... .xxLarge)
                }

                // Complete Stop List
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(stops) { opt in
                            stopRow(opt, isNearest: opt.stop.id == nearestStopID)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                }
            }
        }
        .onAppear {
            directions = BusIndexStore.shared.siblingDirections(for: initialRoute)
            loadStops(for: activeRoute)
        }
    }

    private func switchDirection(to route: BusRouteRecord) {
        activeRoute = route
        selectedStopID = nil
        arrivalsByStopID = [:]
        fareByStopID = [:]
        loadStops(for: route)
    }

    private func loadStops(for route: BusRouteRecord) {
        stops = BusIndexStore.shared.stopsForRoute(route)
        if let nearID = nearestStopID, let nearOpt = stops.first(where: { $0.stop.id == nearID }) {
            selectedStopID = nearID
            Task { await fetchStopETA(for: nearOpt) }
        }
    }

    private func stopRow(_ opt: RouteStopOption, isNearest: Bool) -> some View {
        let isExpanded = selectedStopID == opt.stop.id
        let isLoading = loadingStopIDs.contains(opt.stop.id)
        let arrivals = arrivalsByStopID[opt.stop.id]
        let distMeters = userLocation?.distanceMeters(to: opt.stop.point)
        let now = Date()

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    selectedStopID = isExpanded ? nil : opt.stop.id
                }
                if !isExpanded {
                    Task { await fetchStopETA(for: opt) }
                }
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
                                .font(.system(.subheadline, design: .rounded, weight: isExpanded ? .bold : .medium))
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
                                    .fixedSize()
                            }
                            if let f = fareByStopID[opt.stop.id], let fStr = BusFareFormatter.format(f) {
                                Text(fStr)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(tokens.textMuted)
                                    .fixedSize()
                            }
                        }

                        if let distMeters {
                            Text(distMeters < 1000
                                 ? String(format: "距此 %.0fm", distMeters)
                                 : String(format: "距此 %.1f km", distMeters / 1000.0))
                                .font(.system(.caption2, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(tokens.textMuted)
                        }
                    }

                    Spacer()

                    if isLoading {
                        ProgressView().controlSize(.small)
                    } else if let list = arrivals, let first = list.first {
                        let m = first.minutesFrom(now)
                        Text(m == 0 ? "即將" : "\(m) 分")
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(m <= 2 ? tokens.statusWarning : tokens.textPrimary)
                            .fixedSize()
                    } else if arrivals != nil {
                        Text("暫無")
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(tokens.textMuted)
                            .fixedSize()
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(tokens.textMuted)
                    }
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().overlay(tokens.border)

                if isLoading {
                    Text("正在抓取實時到站時間…")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(tokens.textMuted)
                } else if let list = arrivals, !list.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(list.prefix(3).enumerated()), id: \.offset) { idx, arr in
                            if idx > 0 {
                                Text("/").foregroundStyle(tokens.textMuted)
                            }
                            HStack(spacing: 3) {
                                if activeRoute.operatorKind == .joint {
                                    MiniOperatorTag(busOperator: arr.busOperator, tokens: tokens)
                                }
                                let m = arr.minutesFrom(now)
                                Text(m == 0 ? "即將到站" : "\(m) 分")
                                    .font(.system(.caption, design: .rounded, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(idx == 0 ? tokens.textPrimary : tokens.textSecondary)
                            }
                        }
                        Spacer()
                    }
                } else {
                    Text("目前暫無實時班次")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(tokens.textMuted)
                }

                Button {
                    let fare = fareByStopID[opt.stop.id]
                        ?? BusIndexStore.shared.fareForStop(routeKey: activeRoute.routeKey, stopID: opt.stop.id)
                    let item = NearbyRouteItem(
                        route: activeRoute,
                        boardingStop: opt.stop,
                        kmbStopID: opt.kmbStopID,
                        ctbStopID: opt.ctbStopID,
                        distanceMeters: distMeters ?? 100.0,
                        seq: opt.seq,
                        fare: fare
                    )
                    dismiss()
                    onQuickPin(item)
                } label: {
                    Label("從此站加入常用線（自動配返程）", systemImage: "star.fill")
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).fill(tokens.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous).strokeBorder(isExpanded ? tokens.borderStrong : tokens.border, lineWidth: 1))
    }

    private func fetchStopETA(for opt: RouteStopOption) async {
        guard !loadingStopIDs.contains(opt.stop.id) else { return }
        loadingStopIDs.insert(opt.stop.id)
        if fareByStopID[opt.stop.id] == nil,
           let fare = BusIndexStore.shared.fareForStop(routeKey: activeRoute.routeKey, stopID: opt.stop.id) {
            fareByStopID[opt.stop.id] = fare
        }

        let dummyMatch = DirectRouteMatch(
            route: activeRoute,
            boardingStop: opt.stop,
            alightingStop: opt.stop,
            kmbBoardingStopID: opt.kmbStopID,
            ctbBoardingStopID: opt.ctbStopID,
            stopsBetween: 1,
            totalRouteStops: max(2, stops.count),
            fare: fareByStopID[opt.stop.id]
        )
        let list = await BusETAClient.shared.fetchArrivals(for: dummyMatch)
        arrivalsByStopID[opt.stop.id] = list
        loadingStopIDs.remove(opt.stop.id)
    }
}
