import SwiftUI
import MapKit
import CoreLocation

struct DestinationPickerSheet: View {
    let tokens: ThemeTokens
    let existing: SavedDestination?
    let isFirstDestination: Bool
    let onSave: (SavedDestination) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var selectedIcon: String
    @State private var isHome: Bool
    @State private var searchQuery: String = ""
    @State private var searchResults: [MKMapItem] = []
    @State private var isSearching: Bool = false
    @State private var selectedCoordinate: CLLocationCoordinate2D
    @State private var addressNote: String
    @State private var cameraPosition: MapCameraPosition

    private let iconOptions: [(symbol: String, label: String, defaultHome: Bool)] = [
        ("house.fill", "家", true),
        ("graduationcap.fill", "學校", false),
        ("briefcase.fill", "公司", false),
        ("mappin.circle.fill", "其他", false)
    ]

    init(
        tokens: ThemeTokens,
        existing: SavedDestination?,
        isFirstDestination: Bool,
        onSave: @escaping (SavedDestination) -> Void
    ) {
        self.tokens = tokens
        self.existing = existing
        self.isFirstDestination = isFirstDestination
        self.onSave = onSave

        // Default center: Hong Kong (Tsim Sha Tsui / Victoria Harbour)
        let defaultCoord = existing?.coordinate.clCoordinate
            ?? CLLocationCoordinate2D(latitude: 22.3027, longitude: 114.1772)
        _name = State(initialValue: existing?.name ?? (isFirstDestination ? "家" : "公司"))
        _selectedIcon = State(initialValue: existing?.icon ?? (isFirstDestination ? "house.fill" : "briefcase.fill"))
        _isHome = State(initialValue: existing?.isHome ?? isFirstDestination)
        _selectedCoordinate = State(initialValue: defaultCoord)
        _addressNote = State(initialValue: existing?.addressNote ?? "")
        _cameraPosition = State(initialValue: .region(
            MKCoordinateRegion(
                center: defaultCoord,
                span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
            )
        ))
    }

    var body: some View {
        GeometryReader { geo in
            let mapHeight = max(210, min(340, geo.size.height * 0.38))

            ZStack {
                tokens.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Sheet Top Bar
                    HStack {
                        Text(existing == nil ? "標記目的地" : "編輯目的地")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(tokens.textPrimary)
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
                    .padding(.top, 16)
                    .padding(.bottom, 10)

                    ScrollView {
                        VStack(spacing: 14) {
                            // Search Bar
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(tokens.textMuted)
                                TextField("搜尋香港屋苑、大廈或街道…", text: $searchQuery)
                                    .font(.system(.subheadline, design: .rounded))
                                    .foregroundStyle(tokens.textPrimary)
                                    .submitLabel(.search)
                                    .onSubmit { performSearch() }

                                if isSearching {
                                    ProgressView().controlSize(.small)
                                } else if !searchQuery.isEmpty {
                                    Button {
                                        searchQuery = ""
                                        searchResults = []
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

                            if !searchResults.isEmpty {
                                VStack(spacing: 0) {
                                    ForEach(Array(searchResults.prefix(5).enumerated()), id: \.offset) { idx, item in
                                        Button {
                                            selectMapItem(item)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.name ?? "未知地點")
                                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                                    .foregroundStyle(tokens.textPrimary)
                                                    .lineLimit(1)
                                                if let subtitle = item.placemark.title {
                                                    Text(subtitle)
                                                        .font(.system(.caption, design: .rounded))
                                                        .foregroundStyle(tokens.textSecondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 10)
                                        }
                                        .buttonStyle(.plain)
                                        if idx < min(searchResults.count, 5) - 1 {
                                            Divider().overlay(tokens.border)
                                        }
                                    }
                                }
                                .background(
                                    RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                                        .fill(tokens.cardSurface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ThemeTokens.controlRadius, style: .continuous)
                                        .strokeBorder(tokens.border, lineWidth: 1)
                                )
                            }

                            // Interactive Map with relative-centered crosshair pin
                            ZStack {
                                Map(position: $cameraPosition)
                                    .onMapCameraChange(frequency: .onEnd) { context in
                                        selectedCoordinate = context.region.center
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ThemeTokens.cardRadius, style: .continuous)
                                            .strokeBorder(tokens.border, lineWidth: 1)
                                    )

                                VStack(spacing: 2) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.system(size: 32))
                                        .foregroundStyle(tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSkyDeep)
                                        .shadow(color: Color.black.opacity(0.25), radius: 6, y: 3)
                                    Circle()
                                        .fill(Color.black.opacity(0.25))
                                        .frame(width: 8, height: 4)
                                }
                                .allowsHitTesting(false)

                                VStack {
                                    Spacer()
                                    Text(String(format: "拖動地圖微調位置 · %.5f, %.5f", selectedCoordinate.latitude, selectedCoordinate.longitude))
                                        .font(.system(.caption2, design: .rounded, weight: .medium))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .foregroundStyle(tokens.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(tokens.cardSurface.opacity(0.92)))
                                        .overlay(Capsule().strokeBorder(tokens.border, lineWidth: 1))
                                        .padding(.bottom, 10)
                                        .padding(.horizontal, 8)
                                }
                            }
                            .frame(height: mapHeight)

                            // Destination Name & Type
                            VStack(spacing: 12) {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(iconOptions, id: \.symbol) { opt in
                                            Button {
                                                selectedIcon = opt.symbol
                                                isHome = opt.defaultHome
                                                if name.isEmpty || iconOptions.contains(where: { $0.label == name }) {
                                                    name = opt.label
                                                }
                                            } label: {
                                                HStack(spacing: 5) {
                                                    Image(systemName: opt.symbol)
                                                        .font(.system(size: 12, weight: .semibold))
                                                    Text(opt.label)
                                                        .font(.system(.caption, design: .rounded, weight: .semibold))
                                                }
                                                .lineLimit(1)
                                                .fixedSize()
                                                .foregroundStyle(selectedIcon == opt.symbol ? tokens.primaryButtonText : tokens.textSecondary)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .background(
                                                    Capsule().fill(
                                                        selectedIcon == opt.symbol
                                                            ? (tokens.isDark ? Color(hex: 0xF2F3F5) : tokens.accentSky)
                                                            : tokens.controlSurface
                                                    )
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .dynamicTypeSize(.xSmall ... .xxLarge)

                                TextField("目的地名稱（例如：家、中環公司）", text: $name)
                                    .font(.system(.subheadline, design: .rounded, weight: .medium))
                                    .foregroundStyle(tokens.textPrimary)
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
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        VStack(spacing: 0) {
                            Divider().overlay(tokens.border)
                            Button {
                                let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                                let saved = SavedDestination(
                                    id: existing?.id ?? UUID(),
                                    name: finalName.isEmpty ? "家" : finalName,
                                    icon: selectedIcon,
                                    coordinate: GeoPoint(
                                        latitude: selectedCoordinate.latitude,
                                        longitude: selectedCoordinate.longitude
                                    ),
                                    addressNote: addressNote,
                                    isHome: isHome
                                )
                                onSave(saved)
                                dismiss()
                            } label: {
                                Text("儲存目的地")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RadarPrimaryButtonStyle(tokens: tokens))
                            .padding(.horizontal, 20)
                            .padding(.top, 12)
                            .padding(.bottom, 16)
                        }
                        .background(tokens.canvas)
                    }
                }
            }
        }
    }

    private func performSearch() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        // Bias to Hong Kong region
        req.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 22.3193, longitude: 114.1694),
            span: MKCoordinateSpan(latitudeDelta: 0.45, longitudeDelta: 0.45)
        )
        MKLocalSearch(request: req).start { response, _ in
            DispatchQueue.main.async {
                self.isSearching = false
                self.searchResults = response?.mapItems ?? []
            }
        }
    }

    private func selectMapItem(_ item: MKMapItem) {
        let coord = item.placemark.coordinate
        selectedCoordinate = coord
        addressNote = item.name ?? ""
        cameraPosition = .region(
            MKCoordinateRegion(
                center: coord,
                span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)
            )
        )
        searchResults = []
    }
}
