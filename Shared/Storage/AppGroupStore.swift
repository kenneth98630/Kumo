import Foundation

final class AppGroupStore {
    static let shared = AppGroupStore()

    private let defaults: UserDefaults
    let isAppGroupAvailable: Bool
    let resolvedAppGroupID: String
    let containerURL: URL

    private enum Keys {
        static let preferences = "radar.preferences.v1"
        static let destinations = "radar.destinations.v1"
        static let pinnedRoutes = "radar.pinnedRoutes.v1"
        static let snapshot = "radar.snapshot.v1"
        static let lastLocation = "radar.lastLocation.v1"
        static let diagnostics = "radar.diagnostics.v1"
    }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {
        let candidates = Self.discoverAppGroupCandidates()
        var matchedID: String?
        var matchedURL: URL?
        var matchedDefaults: UserDefaults?

        for candidate in candidates {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate),
               let groupDefaults = UserDefaults(suiteName: candidate) {
                matchedID = candidate
                matchedURL = url
                matchedDefaults = groupDefaults
                break
            }
        }

        if let matchedID, let matchedURL, let matchedDefaults {
            self.resolvedAppGroupID = matchedID
            self.defaults = matchedDefaults
            self.containerURL = matchedURL
            self.isAppGroupAvailable = true
        } else {
            self.resolvedAppGroupID = candidates.first ?? AppConstants.appGroupID
            self.defaults = .standard
            self.containerURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.isAppGroupAvailable = false
        }
    }

    /// Dynamically resolves the active App Group ID so Sideloadly / SideStore / AltStore
    /// free-Apple-ID bundle & group rewrites work out of the box without hardcoding.
    private static func discoverAppGroupCandidates() -> [String] {
        var candidates: [String] = []
        func appendUnique(_ id: String?) {
            guard let id, !id.isEmpty, !candidates.contains(id) else { return }
            candidates.append(id)
        }

        // 1. Authoritative: parse embedded.mobileprovision Entitlements -> com.apple.security.application-groups
        if let provGroups = readAppGroupsFromEmbeddedProvision() {
            for g in provGroups { appendUnique(g) }
        }

        // 2. SideStore / AltStore Info.plist convention (ALTAppGroups) & custom AppGroupIdentifier
        if let altGroups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            for g in altGroups { appendUnique(g) }
        }
        if let infoGroup = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String {
            appendUnique(infoGroup)
        }

        // 3. Derived from rewritten Bundle ID (strips .widget suffix inside Widget Extension)
        if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            let mainBundleID: String
            if bundleID.hasSuffix(".widget") {
                mainBundleID = String(bundleID.dropLast(".widget".count))
            } else {
                mainBundleID = bundleID
            }
            appendUnique("group.\(mainBundleID)")
        }

        // 4. Default constant fallback
        appendUnique(AppConstants.appGroupID)
        return candidates
    }

    private static func readAppGroupsFromEmbeddedProvision() -> [String]? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let rawData = try? Data(contentsOf: url) else {
            return nil
        }

        // Slice binary CMS wrapper directly on Data to extract pure XML plist bytes losslessly
        let startMarker = rawData.range(of: Data("<?xml".utf8))
            ?? rawData.range(of: Data("<plist".utf8))
        guard let startRange = startMarker,
              let endRange = rawData.range(
                of: Data("</plist>".utf8),
                options: [],
                in: startRange.lowerBound..<rawData.endIndex
              ) else {
            return nil
        }

        let plistData = rawData.subdata(in: startRange.lowerBound..<endRange.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return nil
        }
        return groups
    }

    var sqliteDatabaseURL: URL {
        containerURL.appendingPathComponent("bus_index.sqlite")
    }

    // MARK: - Preferences
    func loadPreferences() -> UserPreferences {
        guard let data = defaults.data(forKey: Keys.preferences),
              let prefs = try? decoder.decode(UserPreferences.self, from: data) else {
            return UserPreferences()
        }
        return prefs
    }

    func savePreferences(_ prefs: UserPreferences, source: String = "MainApp") {
        if let data = try? encoder.encode(prefs) {
            defaults.set(data, forKey: Keys.preferences)
            touchDiagnosticsWrite(source: source)
        }
    }

    // MARK: - Destinations
    func loadDestinations() -> [SavedDestination] {
        guard let data = defaults.data(forKey: Keys.destinations),
              let list = try? decoder.decode([SavedDestination].self, from: data) else {
            return []
        }
        return list
    }

    func saveDestinations(_ list: [SavedDestination], source: String = "MainApp") {
        if let data = try? encoder.encode(list) {
            defaults.set(data, forKey: Keys.destinations)
            touchDiagnosticsWrite(source: source)
        }
    }

    // MARK: - Pinned Routes
    func loadPinnedRoutes() -> [PinnedRoute] {
        guard let data = defaults.data(forKey: Keys.pinnedRoutes),
              let list = try? decoder.decode([PinnedRoute].self, from: data) else {
            return []
        }
        return list
    }

    func savePinnedRoutes(_ list: [PinnedRoute], source: String = "MainApp") {
        if let data = try? encoder.encode(list) {
            defaults.set(data, forKey: Keys.pinnedRoutes)
            touchDiagnosticsWrite(source: source)
        }
    }

    /// Cycles activeDestinationID to the next saved destination in order (for Widget one-tap switching).
    @discardableResult
    func cycleToNextDestination(source: String = "Widget") -> SavedDestination? {
        let list = loadDestinations()
        guard !list.isEmpty else { return nil }
        var prefs = loadPreferences()
        let current = resolveActiveDestination().destination
        let next: SavedDestination
        if let current, let idx = list.firstIndex(where: { $0.id == current.id }) {
            next = list[(idx + 1) % list.count]
        } else {
            next = list[0]
        }
        prefs.activeDestinationID = next.id
        prefs.autoSwitchByTime = false
        savePreferences(prefs, source: source)
        return next
    }

    // MARK: - Active Destination Resolution (supports Auto-Switch by Hour)
    func resolveActiveDestination(at now: Date = Date()) -> (destination: SavedDestination?, isAuto: Bool) {
        let list = loadDestinations()
        guard !list.isEmpty else { return (nil, false) }
        let prefs = loadPreferences()

        if !prefs.autoSwitchByTime, let activeID = prefs.activeDestinationID,
           let matched = list.first(where: { $0.id == activeID }) {
            return (matched, false)
        }

        if prefs.autoSwitchByTime {
            let hour = Calendar.current.component(.hour, from: now)
            let wantHome = (hour >= prefs.homeSwitchHour || hour < 6)
            if wantHome, let home = list.first(where: { $0.isHome }) {
                return (home, true)
            } else if !wantHome, let work = list.first(where: { !$0.isHome }) {
                return (work, true)
            }
        }

        if let activeID = prefs.activeDestinationID,
           let matched = list.first(where: { $0.id == activeID }) {
            return (matched, false)
        }
        return (list.first(where: { $0.isHome }) ?? list.first, prefs.autoSwitchByTime)
    }

    // MARK: - Cached Radar Snapshot
    func loadSnapshot() -> RadarSnapshot? {
        guard let data = defaults.data(forKey: Keys.snapshot),
              let snap = try? decoder.decode(RadarSnapshot.self, from: data) else {
            return nil
        }
        return snap
    }

    func saveSnapshot(_ snapshot: RadarSnapshot, source: String) {
        if let data = try? encoder.encode(snapshot) {
            defaults.set(data, forKey: Keys.snapshot)
            touchDiagnosticsWrite(source: source)
        }
    }

    // MARK: - Last Known Location
    func loadLastLocation() -> GeoPoint? {
        guard let data = defaults.data(forKey: Keys.lastLocation),
              let pt = try? decoder.decode(GeoPoint.self, from: data) else {
            return nil
        }
        return pt
    }

    func saveLastLocation(_ point: GeoPoint) {
        if let data = try? encoder.encode(point) {
            defaults.set(data, forKey: Keys.lastLocation)
        }
    }

    // MARK: - Diagnostics
    func loadDiagnostics() -> DiagnosticsSnapshot {
        var diag: DiagnosticsSnapshot
        if let data = defaults.data(forKey: Keys.diagnostics),
           let decoded = try? decoder.decode(DiagnosticsSnapshot.self, from: data) {
            diag = decoded
        } else {
            diag = DiagnosticsSnapshot()
        }
        diag.appGroupAccessible = isAppGroupAvailable
        diag.resolvedAppGroupID = resolvedAppGroupID
        return diag
    }

    func saveDiagnostics(_ diag: DiagnosticsSnapshot) {
        var copy = diag
        copy.appGroupAccessible = isAppGroupAvailable
        copy.resolvedAppGroupID = resolvedAppGroupID
        if let data = try? encoder.encode(copy) {
            defaults.set(data, forKey: Keys.diagnostics)
        }
    }

    private func touchDiagnosticsWrite(source: String) {
        var diag = loadDiagnostics()
        diag.appGroupLastWriteBy = source
        diag.appGroupLastWriteAt = Date()
        saveDiagnostics(diag)
    }
}
